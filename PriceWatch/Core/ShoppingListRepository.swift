//
//  ShoppingListRepository.swift
//  PriceWatch
//
//  Hybrid shopping-list repository:
//    - Primary cloud sync via Supabase Realtime when a Supabase session is active.
//    - Seamless local JSON persistence fallback when Supabase is signed out or
//      unavailable, so shopping lists + live GSA deal matching & notifications
//      always work offline and out of the box.
//

import Foundation
import Supabase

enum ListStorageMode: Equatable {
    case supabase(email: String?)
    case local

    var badgeLabel: String {
        switch self {
        case .supabase: "Supabase Sync"
        case .local: "Lokal"
        }
    }

    var isCloud: Bool {
        if case .supabase = self { return true }
        return false
    }
}

/// Something that can be undone for a few seconds.
struct UndoAction: Identifiable {
    static let seconds = 6

    let id = UUID()
    let message: String
    let until = Date().addingTimeInterval(TimeInterval(seconds))
    /// false for a mere notice.
    var canRevert = true
    let revert: @MainActor () async -> Void
}

struct ListPerson: Identifiable, Codable, Hashable {
    let userId: UUID
    let name: String
    let role: String

    var id: UUID { userId }
}

private struct LocalShoppingSnapshot: Codable {
    var lists: [ShoppingList]
    var itemsByList: [String: [ListItem]]
}

@MainActor
final class ShoppingListRepository: ObservableObject {
    static let shared = ShoppingListRepository()

    @Published private(set) var lists: [ShoppingList] = []
    @Published private(set) var activeListId: UUID?
    @Published private(set) var itemsByList: [UUID: [ListItem]] = [:]
    @Published private(set) var matchesByItemId: [UUID: ItemMatch] = [:]
    @Published private(set) var storageMode: ListStorageMode = .local
    @Published private var runningRefreshes = 0
    var isRefreshingDeals: Bool { runningRefreshes > 0 }
    @Published private(set) var isLoadingLists = false
    @Published private(set) var isEnsuringPrimaryList = false
    @Published private(set) var lastDealCheckAt: Date?
    @Published var errorMessage: String?
    /// The last change, as long as it can be taken back.
    @Published private(set) var undo: UndoAction?
    /// GSA could not be reached at the last check.
    @Published private(set) var dealsUnavailable = false

    nonisolated static let defaultListName = "Wocheneinkauf"

    private var undoTimer: Task<Void, Never>?
    private var supabaseSession: Session?
    private var authTask: Task<Void, Never>?
    private var listsRealtimeTask: Task<Void, Never>?
    private var itemRealtimeTasks: [UUID: Task<Void, Never>] = [:]
    private var hasStarted = false

    private static let localUserId = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    private static let openItemsCacheKey = "pw.cached_open_items_v1"
    private static let activeListIdKey = "pw.active_list_id_v1"

    private init() {
        activeListId = UserDefaults.standard
            .string(forKey: Self.activeListIdKey)
            .flatMap(UUID.init(uuidString:))
        loadLocalSnapshot()
        loadLastMatches()
    }

    // MARK: - Lifecycle

    func startIfNeeded() {
        guard !hasStarted else { return }
        hasStarted = true

        authTask = Task { [weak self] in
            for await state in supabase.auth.authStateChanges {
                guard let self else { return }
                await self.handleSupabaseSession(state.session)
            }
        }
    }

    private func handleSupabaseSession(_ session: Session?) async {
        supabaseSession = session
        listsRealtimeTask?.cancel()
        itemRealtimeTasks.values.forEach { $0.cancel() }
        itemRealtimeTasks.removeAll()

        if let session {
            storageMode = .supabase(email: session.user.email)
            isLoadingLists = true
            await loadLists()
            if lists.isEmpty && errorMessage == nil && waitingLocalLists.isEmpty {
                _ = await ensurePrimaryList()
            }
            isLoadingLists = false
            startListsRealtime()
        } else {
            storageMode = .local
            loadLocalSnapshot()
            persistOpenItemsForBackground()
        }
        await refreshAllDeals(notifyNewDeals: false)
    }

    var isSignedIn: Bool { supabaseSession != nil }

    // MARK: - Active List Selection

    /// Resolves the list to open directly in the Listen tab:
    /// 1. Previously selected list (if it still exists)
    /// 2. "Wocheneinkauf" (case-insensitive)
    /// 3. First available list
    nonisolated static func resolvePrimaryList(in lists: [ShoppingList], preferredId: UUID?) -> ShoppingList? {
        if let preferredId, let match = lists.first(where: { $0.id == preferredId }) {
            return match
        }
        if let weekly = lists.first(where: {
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines)
                .localizedCaseInsensitiveCompare(defaultListName) == .orderedSame
        }) {
            return weekly
        }
        return lists.first
    }

    var activeList: ShoppingList? {
        Self.resolvePrimaryList(in: lists, preferredId: activeListId)
    }

    func selectList(_ list: ShoppingList) {
        selectList(id: list.id)
    }

    func selectList(id: UUID) {
        activeListId = id
        UserDefaults.standard.set(id.uuidString, forKey: Self.activeListIdKey)
    }

    /// Returns the active list or auto-creates "Wocheneinkauf" if no list exists yet.
    @discardableResult
    func ensurePrimaryList() async -> ShoppingList? {
        if let existing = activeList {
            return existing
        }
        guard !isEnsuringPrimaryList else { return activeList }
        isEnsuringPrimaryList = true
        defer { isEnsuringPrimaryList = false }

        do {
            let created = try await createList(name: Self.defaultListName, color: "green", icon: "cart")
            return created ?? activeList
        } catch {
            if !(error is CancellationError) {
                errorMessage = error.localizedDescription
            }
            return activeList
        }
    }

    // MARK: - Computed Metrics

    var allOpenItems: [ListItem] {
        itemsByList.values.flatMap { $0 }.filter { !$0.isChecked }
    }

    func items(for listId: UUID) -> [ListItem] {
        itemsByList[listId] ?? []
    }

    func openItems(for listId: UUID) -> [ListItem] {
        items(for: listId).filter { !$0.isChecked }
    }

    func checkedItems(for listId: UUID) -> [ListItem] {
        items(for: listId).filter { $0.isChecked }
    }

    func match(for item: ListItem) -> ItemMatch? {
        matchesByItemId[item.id]
    }

    /// Kind of an item: picked by the user, recognised from the name, or taken from the matching product.
    func category(of item: ListItem) -> GroceryCategory {
        let own = item.groceryCategory
        guard own == .sonstiges, item.category == nil, let slug = match(for: item)?.category else { return own }
        return GroceryCategory(gsaSlug: slug)
    }

    /// Where the item is bought: the assigned shop, otherwise the cheapest one.
    func shop(of item: ListItem) -> (slug: String, name: String)? {
        if let store = item.store { return (store, ChainBrand.name(for: store)) }
        return match(for: item).map { ($0.chain, $0.shopName) }
    }

    /// Expected cost: packages times current price, or times the user's own price if GSA has none.
    func cost(of item: ListItem) -> Int? {
        if let match = match(for: item) { return match.priceCents * match.packs(for: item) }
        return item.priceCents.map { $0 * Units.packs(quantity: item.quantity, unit: item.unit, packTotal: nil, packUnit: nil) }
    }

    func savings(of item: ListItem) -> Int {
        match(for: item).map { $0.savingsCents * $0.packs(for: item) } ?? 0
    }

    func dealCount(for listId: UUID) -> Int {
        openItems(for: listId).filter { matchesByItemId[$0.id]?.isOffer == true }.count
    }

    func totalCost(of items: [ListItem]) -> Int { items.compactMap(cost).reduce(0, +) }

    func totalSavings(of items: [ListItem]) -> Int { items.map(savings).reduce(0, +) }

    func isOwner(of list: ShoppingList) -> Bool {
        guard let session = supabaseSession else { return true }
        return list.ownerId == session.user.id
    }

    // MARK: - Lists CRUD

    func loadLists() async {
        guard supabaseSession != nil else {
            loadLocalSnapshot()
            return
        }
        isLoadingLists = true
        defer { isLoadingLists = false }
        do {
            let fetched: [ShoppingList] = try await supabase
                .from("shopping_lists")
                .select()
                .order("created_at")
                .execute()
                .value
            lists = fetched
            for list in fetched {
                await loadItems(for: list.id, triggerDealRefresh: false)
            }
            persistOpenItemsForBackground()
        } catch {
            if !(error is CancellationError) {
                errorMessage = error.localizedDescription
            }
        }
    }

    @discardableResult
    func createList(name: String, color: String, icon: String) async throws -> ShoppingList? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let session = supabaseSession {
            let new = NewShoppingList(ownerId: session.user.id, name: trimmed, color: color, icon: icon)
            try await supabase.from("shopping_lists").insert(new).execute()
            selectList(id: new.id)
            await loadLists()
            return lists.first { $0.id == new.id }
        } else {
            let now = Date()
            let list = ShoppingList(
                id: UUID(),
                ownerId: Self.localUserId,
                name: trimmed,
                color: color,
                icon: icon,
                createdAt: now,
                updatedAt: now
            )
            lists.append(list)
            itemsByList[list.id] = []
            selectList(list)
            saveLocalSnapshot()
            return list
        }
    }

    func updateList(_ list: ShoppingList, name: String, color: String, icon: String) async throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if supabaseSession != nil {
            let update: [String: AnyJSON] = [
                "name": .string(trimmed),
                "color": .string(color),
                "icon": .string(icon),
                "updated_at": .string(ISO8601DateFormatter().string(from: Date())),
            ]
            try await supabase
                .from("shopping_lists")
                .update(update)
                .eq("id", value: list.id)
                .execute()
            await loadLists()
        } else if let idx = lists.firstIndex(where: { $0.id == list.id }) {
            lists[idx].name = trimmed
            lists[idx].color = color
            lists[idx].icon = icon
            lists[idx].updatedAt = Date()
            saveLocalSnapshot()
        }
    }

    func deleteList(_ list: ShoppingList) async {
        guard isOwner(of: list) else {
            errorMessage = "Nur der Besitzer kann diese Liste löschen."
            return
        }
        if supabaseSession != nil {
            do {
                let deleted: [ShoppingList] = try await supabase
                    .from("shopping_lists")
                    .delete()
                    .eq("id", value: list.id)
                    .select()
                    .execute()
                    .value
                if deleted.isEmpty {
                    errorMessage = "Die Liste konnte nicht gelöscht werden."
                }
                itemsByList.removeValue(forKey: list.id)
                await loadLists()
            } catch {
                errorMessage = error.localizedDescription
            }
        } else {
            let items = itemsByList[list.id] ?? []
            let index = lists.firstIndex { $0.id == list.id } ?? 0
            lists.removeAll { $0.id == list.id }
            itemsByList.removeValue(forKey: list.id)
            saveLocalSnapshot()
            persistOpenItemsForBackground()
            offerUndo("Liste „\(list.name)“ gelöscht") { [weak self] in
                guard let self else { return }
                self.lists.insert(list, at: min(index, self.lists.count))
                self.itemsByList[list.id] = items
                self.saveLocalSnapshot()
                self.persistOpenItemsForBackground()
            }
        }
    }

    // MARK: - Items CRUD

    func observeItems(for listId: UUID) {
        guard supabaseSession != nil else { return }
        guard itemRealtimeTasks[listId] == nil else { return }

        itemRealtimeTasks[listId] = Task { [weak self] in
            let channel = supabase.realtimeV2.channel("list_items_\(listId)_\(UUID().uuidString)")
            let inserts = channel.postgresChange(InsertAction.self, schema: "public", table: "list_items", filter: "list_id=eq.\(listId)")
            let updates = channel.postgresChange(UpdateAction.self, schema: "public", table: "list_items", filter: "list_id=eq.\(listId)")
            let deletes = channel.postgresChange(DeleteAction.self, schema: "public", table: "list_items")

            try? await channel.subscribeWithError()
            if !Task.isCancelled {
                await self?.loadItems(for: listId, triggerDealRefresh: true)
                await withTaskGroup(of: Void.self) { group in
                    group.addTask { @MainActor [weak self] in
                        for await _ in inserts { await self?.loadItems(for: listId, triggerDealRefresh: true) }
                    }
                    group.addTask { @MainActor [weak self] in
                        for await _ in updates { await self?.loadItems(for: listId, triggerDealRefresh: true) }
                    }
                    group.addTask { @MainActor [weak self] in
                        for await action in deletes {
                            guard let self else { return }
                            let deletedId = action.oldRecord["id"]?.stringValue.flatMap(UUID.init(uuidString:))
                            if let deletedId, !(self.itemsByList[listId]?.contains(where: { $0.id == deletedId }) ?? false) {
                                continue
                            }
                            await self.loadItems(for: listId, triggerDealRefresh: true)
                        }
                    }
                }
            }
            Task { await supabase.realtimeV2.removeChannel(channel) }
        }
    }

    func stopObservingItems(for listId: UUID) {
        itemRealtimeTasks.removeValue(forKey: listId)?.cancel()
    }

    func loadItems(for listId: UUID, triggerDealRefresh: Bool = true) async {
        if supabaseSession != nil {
            do {
                let fetched: [ListItem] = try await supabase
                    .from("list_items")
                    .select()
                    .eq("list_id", value: listId)
                    .order("position")
                    .order("created_at")
                    .execute()
                    .value
                itemsByList[listId] = fetched
                persistOpenItemsForBackground()
            } catch {
                if !(error is CancellationError) {
                    errorMessage = error.localizedDescription
                }
            }
        }
        if triggerDealRefresh {
            await refreshDeals(for: openItems(for: listId), notifyNewDeals: false)
        }
    }

    /// Puts something on a list. The same open item is not added twice, its amount grows instead.
    @discardableResult
    func add(_ draft: ItemDraft, to listId: UUID, undoable: Bool = true) async -> Bool {
        await add([draft], to: listId, undoable: undoable) == 1
    }

    /// Returns how many entries arrived on the list.
    @discardableResult
    func add(_ drafts: [ItemDraft], to listId: UUID, undoable: Bool = true) async -> Int {
        var created: [ListItem] = [], changed: [(before: ListItem, after: ListItem)] = []
        var position = (items(for: listId).map(\.position).max() ?? -1) + 1
        let now = Date()

        for draft in drafts {
            var draft = draft
            draft.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !draft.name.isEmpty else { continue }
            KitchenStore.shared.remember(draft)

            func same(_ item: ListItem) -> Bool {
                item.name.localizedCaseInsensitiveCompare(draft.name) == .orderedSame && item.productKey == draft.productKey
            }
            func grown(_ item: ListItem) -> ListItem? {
                guard let sum = Units.sum((item.quantity, item.unit), (draft.quantity, draft.unit)) else { return nil }
                var item = item
                (item.quantity, item.unit) = sum
                item.updatedAt = now
                return item
            }
            if let index = created.firstIndex(where: same), let bigger = grown(created[index]) {
                created[index] = bigger
            } else if let index = changed.firstIndex(where: { same($0.after) }), let bigger = grown(changed[index].after) {
                changed[index].after = bigger
            } else if let open = openItems(for: listId).first(where: same), let bigger = grown(open) {
                // Typing a name again without an amount means "still needed", not "one more".
                if draft.quantity != nil { changed.append((open, bigger)) } else { changed.append((open, open)) }
            } else {
                created.append(ListItem(
                    id: UUID(), listId: listId, name: draft.name, quantity: draft.quantity, unit: draft.unit,
                    priceCents: draft.priceCents, isChecked: false, position: position,
                    createdBy: supabaseSession?.user.id ?? Self.localUserId, createdAt: now, updatedAt: now, checkedAt: nil,
                    category: draft.category, store: draft.store, productKey: draft.productKey
                ))
                position += 1
            }
        }

        let growing = changed.filter { $0.before != $0.after }
        guard await insert(created) else { return 0 }
        for change in growing { await save(change.after) }

        let count = created.count + changed.count
        if undoable, count > 0 {
            let first = created.first?.name ?? changed[0].after.name
            let message: String
            if count > 1 { message = "\(count) Artikel hinzugefügt" }
            else if created.isEmpty && growing.isEmpty { message = "\(first) steht schon auf der Liste" }
            else { message = created.isEmpty ? "\(first): Menge erhöht" : "\(first) hinzugefügt" }
            offerUndo(message, canRevert: !created.isEmpty || !growing.isEmpty) { [weak self] in
                await self?.remove(created)
                for change in growing { await self?.save(change.before) }
            }
        }
        Task { await refreshDeals(for: created + growing.map(\.after), notifyNewDeals: false) }
        return count
    }

    func toggleChecked(_ item: ListItem) async {
        var changed = item
        changed.isChecked.toggle()
        changed.checkedAt = changed.isChecked ? Date() : nil
        changed.updatedAt = Date()
        if changed.isChecked {
            KitchenStore.shared.recordPurchase(of: item, savedCents: savings(of: item))
            offerUndo("\(item.name) erledigt") { [weak self] in
                KitchenStore.shared.forgetPurchase(of: item.id)
                await self?.save(item)
            }
        } else {
            KitchenStore.shared.forgetPurchase(of: item.id)
        }
        await save(changed)
        if !changed.isChecked { await refreshDeals(for: [changed], notifyNewDeals: false) }
    }

    /// Stores an edited item.
    func update(_ item: ListItem) async {
        var changed = item
        changed.updatedAt = Date()
        matchesByItemId.removeValue(forKey: item.id)
        await save(changed)
        await refreshDeals(for: [changed], notifyNewDeals: false)
    }

    func deleteItem(_ item: ListItem) async {
        await remove([item])
        offerUndo("\(item.name) gelöscht") { [weak self] in
            _ = await self?.insert([item])
            await self?.refreshDeals(for: [item], notifyNewDeals: false)
        }
    }

    func clearCheckedItems(in listId: UUID) async {
        let checked = checkedItems(for: listId)
        guard !checked.isEmpty else { return }
        await remove(checked)
        offerUndo("\(checked.count) erledigte Artikel entfernt") { [weak self] in _ = await self?.insert(checked) }
    }

    // MARK: - Undo

    func offerUndo(_ message: String, canRevert: Bool = true, revert: @escaping @MainActor () async -> Void = {}) {
        let action = UndoAction(message: message, canRevert: canRevert, revert: revert)
        undo = action
        undoTimer?.cancel()
        undoTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(UndoAction.seconds))
            guard !Task.isCancelled, self?.undo?.id == action.id else { return }
            self?.undo = nil
        }
    }

    func performUndo() async {
        guard let action = undo else { return }
        undo = nil
        undoTimer?.cancel()
        await action.revert()
    }

    func dismissUndo() {
        undoTimer?.cancel()
        undo = nil
    }

    // MARK: - Storage of single items (shown at once, then written; reloaded if writing fails)

    private func insert(_ new: [ListItem]) async -> Bool {
        guard !new.isEmpty else { return true }
        for item in new { itemsByList[item.listId, default: []].append(item) }
        for listId in Set(new.map(\.listId)) { itemsByList[listId]?.sort { ($0.position, $0.createdAt) < ($1.position, $1.createdAt) } }
        return await write(listIds: Set(new.map(\.listId))) { session in
            let rows = new.map { item in
                NewListItem(id: item.id, listId: item.listId, name: item.name, createdBy: session.user.id, quantity: item.quantity,
                            unit: item.unit, priceCents: item.priceCents, position: item.position, isChecked: item.isChecked,
                            checkedAt: item.checkedAt, category: item.category, store: item.store, productKey: item.productKey)
            }
            // One by one: PostgREST wants the same columns in every row of a batch, but empty ones are left out.
            for row in rows { try await supabase.from("list_items").insert(row).execute() }
        }
    }

    @discardableResult
    private func save(_ item: ListItem) async -> Bool {
        let before = itemsByList[item.listId]?.first { $0.id == item.id }
        if let index = itemsByList[item.listId]?.firstIndex(where: { $0.id == item.id }) { itemsByList[item.listId]?[index] = item }
        return await write(listIds: [item.listId]) { _ in
            let stamp = ISO8601DateFormatter()
            var values: [String: AnyJSON] = [
                "name": .string(item.name),
                "quantity": item.quantity.map { .double($0) } ?? .null,
                "unit": item.unit.map { .string($0) } ?? .null,
                "price_cents": item.priceCents.map { .integer($0) } ?? .null,
                "is_checked": .bool(item.isChecked),
                "checked_at": item.checkedAt.map { .string(stamp.string(from: $0)) } ?? .null,
                "updated_at": .string(stamp.string(from: item.updatedAt)),
            ]
            // Only sent when changed, so lists keep working on a database without migration 0005.
            if before?.category != item.category { values["category"] = item.category.map { .string($0) } ?? .null }
            if before?.store != item.store { values["store"] = item.store.map { .string($0) } ?? .null }
            if before?.productKey != item.productKey { values["product_key"] = item.productKey.map { .string($0) } ?? .null }
            try await supabase.from("list_items").update(values).eq("id", value: item.id).execute()
        }
    }

    @discardableResult
    private func remove(_ old: [ListItem]) async -> Bool {
        guard !old.isEmpty else { return true }
        let ids = Set(old.map(\.id))
        for listId in Set(old.map(\.listId)) { itemsByList[listId]?.removeAll { ids.contains($0.id) } }
        return await write(listIds: Set(old.map(\.listId))) { _ in
            try await supabase.from("list_items").delete().in("id", values: Array(ids)).execute()
        }
    }

    private func write(listIds: Set<UUID>, _ cloud: (Session) async throws -> Void) async -> Bool {
        defer {
            persistOpenItemsForBackground()
            StoreReminders.shared.reschedule()
        }
        guard let session = supabaseSession else {
            saveLocalSnapshot()
            return true
        }
        do {
            try await cloud(session)
            return true
        } catch {
            errorMessage = error.localizedDescription
            for listId in listIds { await loadItems(for: listId, triggerDealRefresh: false) }
            return false
        }
    }

    // MARK: - Sharing

    /// Creates a code others can join the list with. It works for seven days.
    func createInvite(for list: ShoppingList) async throws -> String {
        try await supabase.rpc("create_list_invite", params: ["p_list_id": list.id.uuidString]).execute().value
    }

    func people(on list: ShoppingList) async throws -> [ListPerson] {
        try await supabase.rpc("list_people", params: ["p_list_id": list.id.uuidString]).execute().value
    }

    func joinList(code: String) async throws {
        let id: UUID = try await supabase.rpc("join_list", params: ["p_code": code.uppercased()]).execute().value
        await loadLists()
        if let list = lists.first(where: { $0.id == id }) {
            selectList(list)
            offerUndo("Du bist jetzt bei „\(list.name)“ dabei") { [weak self] in await self?.leave(list) }
        }
    }

    func removePerson(_ person: ListPerson, from list: ShoppingList) async throws {
        try await supabase.from("list_members").delete().eq("list_id", value: list.id).eq("user_id", value: person.userId).execute()
    }

    func leave(_ list: ShoppingList) async {
        do {
            try await supabase.rpc("leave_list", params: ["p_list_id": list.id.uuidString]).execute()
            await loadLists()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Lists that were made on this iPhone before signing in and are not in the cloud yet.
    var waitingLocalLists: [ShoppingList] {
        guard supabaseSession != nil, let snapshot = readLocalSnapshot() else { return [] }
        let done = Set(UserDefaults.standard.stringArray(forKey: Self.uploadedKey) ?? [])
        return snapshot.lists.filter { !done.contains($0.id.uuidString) }
    }

    func skipLocalLists() {
        markUploaded(waitingLocalLists)
    }

    func uploadLocalLists() async {
        guard let session = supabaseSession, let snapshot = readLocalSnapshot() else { return }
        for list in waitingLocalLists {
            do {
                // A list created by an earlier, interrupted upload is reused and only its missing items are added.
                var destinations = UserDefaults.standard.dictionary(forKey: Self.destinationsKey) as? [String: String] ?? [:]
                var listId: UUID?
                var present = Set<UUID>()
                if let saved = destinations[list.id.uuidString].flatMap(UUID.init(uuidString:)) {
                    let found: [IdRow] = try await supabase.from("shopping_lists").select("id").eq("id", value: saved).execute().value
                    if !found.isEmpty {
                        listId = saved
                        let rows: [IdRow] = try await supabase.from("list_items").select("id").eq("list_id", value: saved).execute().value
                        present = Set(rows.map(\.id))
                    }
                }
                if listId == nil {
                    let created = NewShoppingList(ownerId: session.user.id, name: list.name, color: list.color, icon: list.icon)
                    try await supabase.from("shopping_lists").insert(created).execute()
                    destinations[list.id.uuidString] = created.id.uuidString
                    UserDefaults.standard.set(destinations, forKey: Self.destinationsKey)
                    listId = created.id
                }
                guard let listId else { break }
                // The local item ids are kept, so a retry can tell which items already made it.
                let copies = (snapshot.itemsByList[list.id.uuidString] ?? []).filter { !present.contains($0.id) }.map { item in
                    ListItem(id: item.id, listId: listId, name: item.name, quantity: item.quantity, unit: item.unit,
                             priceCents: item.priceCents, isChecked: item.isChecked, position: item.position, createdBy: session.user.id,
                             createdAt: item.createdAt, updatedAt: item.updatedAt, checkedAt: item.checkedAt,
                             category: item.category, store: item.store, productKey: item.productKey)
                }
                guard await insert(copies) else { break }
                markUploaded([list])
            } catch {
                errorMessage = error.localizedDescription
                break
            }
        }
        await loadLists()
        await refreshAllDeals(notifyNewDeals: false)
    }

    private static let uploadedKey = "pw.uploaded_local_lists"
    /// Local list id -> id of the cloud list made from it, so an interrupted upload can resume.
    private static let destinationsKey = "pw.local_list_destinations"
    private struct IdRow: Decodable { let id: UUID }

    private func markUploaded(_ done: [ShoppingList]) {
        let known = UserDefaults.standard.stringArray(forKey: Self.uploadedKey) ?? []
        UserDefaults.standard.set(Array(Set(known + done.map(\.id.uuidString))), forKey: Self.uploadedKey)
        objectWillChange.send()
    }

    // MARK: - Live GSA prices

    func refreshAllDeals(notifyNewDeals: Bool, fresh: Bool = false) async {
        let open = allOpenItems
        let ids = Set(open.map(\.id))
        matchesByItemId = matchesByItemId.filter { ids.contains($0.key) }
        await refreshDeals(for: open, notifyNewDeals: notifyNewDeals, fresh: fresh)
    }

    func refreshDeals(for items: [ListItem], notifyNewDeals: Bool, fresh: Bool = false) async {
        let open = items.filter { !$0.isChecked }
        guard !open.isEmpty else { return }

        runningRefreshes += 1
        defer { runningRefreshes -= 1 }

        let settings = GSASettingsStore.shared
        do {
            let matches = try await GSAClient.shared.match(open, region: settings.region, fresh: fresh) { [weak self] id, match in
                // The item may have been changed or removed while its price was looked up.
                guard let self, let asked = open.first(where: { $0.id == id }),
                      let now = self.itemsByList[asked.listId]?.first(where: { $0.id == id }),
                      now.name == asked.name, now.store == asked.store, now.productKey == asked.productKey else { return }
                self.matchesByItemId[id] = match
            }
            lastDealCheckAt = Date()
            dealsUnavailable = false
            try? JSONEncoder().encode(Array(matchesByItemId.values)).write(to: Self.matchesURL, options: .atomic)

            if notifyNewDeals && settings.alertsEnabled {
                _ = await DealNotificationManager.shared.evaluateAndNotify(
                    items: open,
                    matches: matches,
                    minDiscountPercent: settings.alertMinDiscount
                )
            }
        } catch {
            // Prices are an extra; the list keeps working offline.
            if !(error is CancellationError) { dealsUnavailable = true }
        }
    }

    /// Last known prices, shown at once on the next start while new ones load.
    private static let matchesURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("pricewatch_prices.json")

    private func loadLastMatches() {
        guard let data = try? Data(contentsOf: Self.matchesURL), let known = try? JSONDecoder().decode([ItemMatch].self, from: data) else { return }
        let today = sqlDateToday()
        matchesByItemId = Dictionary(known.filter { ($0.validTo ?? today) >= today }.map { ($0.itemId, $0) }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: - Realtime (Supabase Lists)

    private func startListsRealtime() {
        listsRealtimeTask?.cancel()
        listsRealtimeTask = Task { [weak self] in
            let channel = supabase.realtimeV2.channel("shopping_lists_\(UUID().uuidString)")
            let changes = channel.postgresChange(AnyAction.self, schema: "public", table: "shopping_lists")
            try? await channel.subscribeWithError()
            if !Task.isCancelled {
                for await _ in changes {
                    await self?.loadLists()
                }
            }
            Task { await supabase.realtimeV2.removeChannel(channel) }
        }
    }

    // MARK: - Local Persistence & Background Snapshot

    private var localStoreURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("local_shopping_store.json")
    }

    private func readLocalSnapshot() -> LocalShoppingSnapshot? {
        (try? Data(contentsOf: localStoreURL)).flatMap { try? JSONDecoder().decode(LocalShoppingSnapshot.self, from: $0) }
    }

    private func loadLocalSnapshot() {
        if let snap = readLocalSnapshot() {
            lists = snap.lists
            itemsByList = Dictionary(uniqueKeysWithValues: snap.itemsByList.compactMap { key, val in
                UUID(uuidString: key).map { ($0, val) }
            })
            persistOpenItemsForBackground()
            return
        }

        // First-run starter list so live GSA deal matching is visible right away.
        let now = Date()
        let starterList = ShoppingList(
            id: UUID(),
            ownerId: Self.localUserId,
            name: Self.defaultListName,
            color: "green",
            icon: "cart",
            createdAt: now,
            updatedAt: now
        )
        let starters = [
            ItemDraft(name: "Paulaner Spezi", quantity: 1, unit: "Kasten"),
            ItemDraft(name: "Butter", quantity: 250, unit: "g"),
            ItemDraft(name: "Nutella"),
            ItemDraft(name: "Vollmilch 3,5%", quantity: 2, unit: "l"),
            ItemDraft(name: "Bananen", quantity: 1, unit: "kg"),
        ]
        let starterItems = starters.enumerated().map { index, draft in
            ListItem(id: UUID(), listId: starterList.id, name: draft.name, quantity: draft.quantity, unit: draft.unit, priceCents: nil,
                     isChecked: false, position: index, createdBy: Self.localUserId, createdAt: now, updatedAt: now, checkedAt: nil)
        }
        lists = [starterList]
        itemsByList = [starterList.id: starterItems]
        saveLocalSnapshot()
        persistOpenItemsForBackground()
    }

    private func saveLocalSnapshot() {
        let keyed = Dictionary(uniqueKeysWithValues: itemsByList.map { ($0.key.uuidString, $0.value) })
        let snap = LocalShoppingSnapshot(lists: lists, itemsByList: keyed)
        if let data = try? JSONEncoder().encode(snap) {
            try? data.write(to: localStoreURL, options: .atomic)
        }
    }

    /// Saves a compact snapshot of all open items so BGAppRefreshTask can check
    /// GSA offers even when the app wakes up in the background without UI.
    private func persistOpenItemsForBackground() {
        if let data = try? JSONEncoder().encode(allOpenItems) {
            UserDefaults.standard.set(data, forKey: Self.openItemsCacheKey)
        }
    }

    nonisolated static func cachedOpenItemsForBackground() -> [ListItem] {
        guard let data = UserDefaults.standard.data(forKey: openItemsCacheKey),
              let items = try? JSONDecoder().decode([ListItem].self, from: data)
        else { return [] }
        return items
    }
}
