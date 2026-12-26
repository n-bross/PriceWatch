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
    @Published private(set) var matchesByItemId: [UUID: GSAShoppingItemMatch] = [:]
    @Published private(set) var storageMode: ListStorageMode = .local
    @Published private(set) var isLoadingLists = false
    @Published private(set) var isEnsuringPrimaryList = false
    @Published private(set) var isRefreshingDeals = false
    @Published private(set) var lastDealCheckAt: Date?
    @Published var errorMessage: String?

    nonisolated static let defaultListName = "Wocheneinkauf"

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
            if lists.isEmpty && errorMessage == nil {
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

    private func syncActiveListSelection() {
        if let resolved = Self.resolvePrimaryList(in: lists, preferredId: activeListId) {
            if activeListId != resolved.id {
                selectList(id: resolved.id)
            }
        } else {
            activeListId = nil
        }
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

    func match(for item: ListItem) -> GSAShoppingItemMatch? {
        matchesByItemId[item.id]
    }

    func dealCount(for listId: UUID) -> Int {
        openItems(for: listId).filter { matchesByItemId[$0.id]?.hasHighlightableDeal == true }.count
    }

    var totalOpenDealsCount: Int {
        allOpenItems.filter { matchesByItemId[$0.id]?.hasHighlightableDeal == true }.count
    }

    var totalEstimatedSavingsCents: Int {
        allOpenItems.compactMap { matchesByItemId[$0.id]?.savingsCents }.reduce(0, +)
    }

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
            syncActiveListSelection()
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
            let existingIds = Set(lists.map(\.id))
            try await supabase
                .from("shopping_lists")
                .insert(NewShoppingList(ownerId: session.user.id, name: trimmed, color: color, icon: icon))
                .execute()
            await loadLists()
            let created = lists.first(where: { !existingIds.contains($0.id) })
                ?? lists.last(where: { $0.name == trimmed })
                ?? lists.last
            if let created {
                selectList(created)
            }
            return created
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
            lists.removeAll { $0.id == list.id }
            itemsByList.removeValue(forKey: list.id)
            syncActiveListSelection()
            saveLocalSnapshot()
            persistOpenItemsForBackground()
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

    @discardableResult
    func addItem(
        to listId: UUID,
        name: String,
        quantity: Double? = nil,
        unit: String? = nil,
        priceCents: Int? = nil
    ) async -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        let nextPos = ((itemsByList[listId] ?? []).map(\.position).max() ?? -1) + 1
        if let session = supabaseSession {
            do {
                let newItem = NewListItem(
                    listId: listId,
                    name: trimmed,
                    createdBy: session.user.id,
                    quantity: quantity,
                    unit: unit,
                    priceCents: priceCents,
                    position: nextPos
                )
                try await supabase.from("list_items").insert(newItem).execute()
                await loadItems(for: listId, triggerDealRefresh: true)
                return true
            } catch {
                errorMessage = error.localizedDescription
                return false
            }
        } else {
            let now = Date()
            let item = ListItem(
                id: UUID(),
                listId: listId,
                name: trimmed,
                quantity: quantity,
                unit: unit,
                priceCents: priceCents,
                isChecked: false,
                position: nextPos,
                createdBy: Self.localUserId,
                createdAt: now,
                updatedAt: now,
                checkedAt: nil
            )
            itemsByList[listId, default: []].append(item)
            saveLocalSnapshot()
            persistOpenItemsForBackground()
            await refreshDeals(for: [item], notifyNewDeals: false)
            return true
        }
    }

    /// Adds a GSA offer directly onto the chosen list (or the active/primary list if none given).
    @discardableResult
    func addOffer(_ offer: GSAOffer, to listId: UUID? = nil) async -> Bool {
        var targetId = listId ?? activeList?.id
        if targetId == nil {
            targetId = await ensurePrimaryList()?.id
        }
        guard let targetId else { return false }
        let label = [offer.brand, offer.title]
            .compactMap { $0?.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .reduce(into: [String]()) { acc, part in
                if acc.isEmpty || !part.localizedCaseInsensitiveContains(acc[0]) {
                    acc.append(part)
                }
            }
            .joined(separator: " ")
        return await addItem(
            to: targetId,
            name: label.isEmpty ? offer.title : label,
            quantity: nil,
            unit: offer.quantity,
            priceCents: offer.bestPriceCents
        )
    }

    func toggleChecked(_ item: ListItem) async {
        if supabaseSession != nil {
            let update: [String: AnyJSON] = [
                "is_checked": .bool(!item.isChecked),
                "checked_at": item.isChecked ? .null : .string(ISO8601DateFormatter().string(from: Date())),
            ]
            do {
                try await supabase
                    .from("list_items")
                    .update(update)
                    .eq("id", value: item.id)
                    .execute()
                await loadItems(for: item.listId, triggerDealRefresh: false)
            } catch {
                errorMessage = error.localizedDescription
            }
        } else if var arr = itemsByList[item.listId], let idx = arr.firstIndex(where: { $0.id == item.id }) {
            arr[idx].isChecked.toggle()
            arr[idx].checkedAt = arr[idx].isChecked ? Date() : nil
            arr[idx].updatedAt = Date()
            itemsByList[item.listId] = arr
            saveLocalSnapshot()
            persistOpenItemsForBackground()
        }
    }

    func updateItem(
        _ item: ListItem,
        name: String,
        quantity: Double?,
        unit: String?,
        priceCents: Int?
    ) async throws {
        if supabaseSession != nil {
            let update: [String: AnyJSON] = [
                "name": .string(name),
                "quantity": quantity.map { .double($0) } ?? .null,
                "unit": unit.map { .string($0) } ?? .null,
                "price_cents": priceCents.map { .integer($0) } ?? .null,
            ]
            try await supabase
                .from("list_items")
                .update(update)
                .eq("id", value: item.id)
                .execute()
            await loadItems(for: item.listId, triggerDealRefresh: true)
        } else if var arr = itemsByList[item.listId], let idx = arr.firstIndex(where: { $0.id == item.id }) {
            arr[idx].name = name
            arr[idx].quantity = quantity
            arr[idx].unit = unit
            arr[idx].priceCents = priceCents
            arr[idx].updatedAt = Date()
            itemsByList[item.listId] = arr
            saveLocalSnapshot()
            persistOpenItemsForBackground()
            await refreshDeals(for: [arr[idx]], notifyNewDeals: false)
        }
    }

    func deleteItem(_ item: ListItem) async {
        if supabaseSession != nil {
            do {
                try await supabase.from("list_items").delete().eq("id", value: item.id).execute()
                matchesByItemId.removeValue(forKey: item.id)
                await loadItems(for: item.listId, triggerDealRefresh: false)
            } catch {
                errorMessage = error.localizedDescription
            }
        } else if var arr = itemsByList[item.listId] {
            arr.removeAll { $0.id == item.id }
            itemsByList[item.listId] = arr
            matchesByItemId.removeValue(forKey: item.id)
            saveLocalSnapshot()
            persistOpenItemsForBackground()
        }
    }

    func clearCheckedItems(in listId: UUID) async {
        let checked = checkedItems(for: listId)
        guard !checked.isEmpty else { return }
        for item in checked {
            await deleteItem(item)
        }
    }

    // MARK: - Live GSA Deal Matching

    func refreshAllDeals(notifyNewDeals: Bool) async {
        let open = allOpenItems
        guard !open.isEmpty else {
            matchesByItemId = [:]
            return
        }
        await refreshDeals(for: open, notifyNewDeals: notifyNewDeals)
    }

    func refreshDeals(for items: [ListItem], notifyNewDeals: Bool) async {
        let open = items.filter { !$0.isChecked }
        guard !open.isEmpty else { return }

        isRefreshingDeals = true
        defer { isRefreshingDeals = false }

        let settings = GSASettingsStore.shared
        do {
            let response = try await GSAClient.shared.matchShoppingItems(
                open,
                zip: settings.normalizedZip,
                radiusKm: settings.radiusKm,
                chains: settings.preferredChains
            )
            for match in response.matches {
                if let uuid = UUID(uuidString: match.itemId) {
                    matchesByItemId[uuid] = match
                }
            }
            lastDealCheckAt = Date()

            if notifyNewDeals && settings.alertsEnabled {
                _ = await DealNotificationManager.shared.evaluateAndNotify(
                    items: open,
                    matches: response.matches,
                    minDiscountPercent: settings.alertMinDiscount
                )
            }
        } catch {
            // Matching is best-effort; don't interrupt list editing if offline.
        }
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

    private func loadLocalSnapshot() {
        if let data = try? Data(contentsOf: localStoreURL),
           let snap = try? JSONDecoder().decode(LocalShoppingSnapshot.self, from: data) {
            lists = snap.lists
            itemsByList = Dictionary(uniqueKeysWithValues: snap.itemsByList.compactMap { key, val in
                UUID(uuidString: key).map { ($0, val) }
            })
            syncActiveListSelection()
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
        let starterNames: [(String, Double?, String?, Int?)] = [
            ("Paulaner Spezi", 1, "Kasten", 1499),
            ("Butter", 250, "g", 249),
            ("Nutella", 450, "g", 399),
            ("Vollmilch 3,5%", 2, "Liter", 129),
            ("Bio Bananen", 1, "kg", 199),
        ]
        let starterItems = starterNames.enumerated().map { idx, tuple in
            ListItem(
                id: UUID(),
                listId: starterList.id,
                name: tuple.0,
                quantity: tuple.1,
                unit: tuple.2,
                priceCents: tuple.3,
                isChecked: false,
                position: idx,
                createdBy: Self.localUserId,
                createdAt: now,
                updatedAt: now,
                checkedAt: nil
            )
        }
        lists = [starterList]
        itemsByList = [starterList.id: starterItems]
        syncActiveListSelection()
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
