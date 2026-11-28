//
//  ListDetailView.swift
//  PriceWatch
//

import SwiftUI
import Supabase

@MainActor
final class ListDetailViewModel: ObservableObject {
    @Published var items: [ListItem] = []
    @Published var errorMessage: String?
    /// Best current offer per open item, keyed by lowercased item name.
    @Published var offerMatches: [String: OfferMatch] = [:]

    let list: ShoppingList

    /// Incremented per reload; only the newest reload may publish items and
    /// offer badges, so overlapping reloads can't overwrite newer state.
    private var loadGeneration = 0

    init(list: ShoppingList) {
        self.list = list
    }

    var openItems: [ListItem] { items.filter { !$0.isChecked } }
    var checkedItems: [ListItem] { items.filter { $0.isChecked } }

    /// Sum of all known prices of still-open items, in cents.
    var openTotalCents: Int { openItems.compactMap(\.priceCents).reduce(0, +) }
    var openItemsWithPriceCount: Int { openItems.filter { $0.priceCents != nil }.count }

    /// Keeps the list in sync for as long as the calling task runs (call it
    /// from the view's `.task`, which cancels on disappear).
    ///
    /// The realtime subscription is established *before* the initial snapshot
    /// so changes committed in between are not lost, and the channel is
    /// removed when the task ends, including cancellation during setup.
    func run() async {
        let channel = supabase.realtimeV2.channel("list_items_changes_\(list.id)_\(UUID().uuidString)")
        // Inserts/updates can be filtered server-side by list...
        let inserts = channel.postgresChange(
            InsertAction.self, schema: "public", table: "list_items", filter: "list_id=eq.\(list.id)"
        )
        let updates = channel.postgresChange(
            UpdateAction.self, schema: "public", table: "list_items", filter: "list_id=eq.\(list.id)"
        )
        // ...but Postgres Changes can't filter DELETE events, so listen to all
        // deletes (the old record carries only the primary key) and react to
        // the ones that concern our items.
        let deletes = channel.postgresChange(DeleteAction.self, schema: "public", table: "list_items")

        try? await channel.subscribeWithError()

        if !Task.isCancelled {
            await loadItems()
            await withTaskGroup(of: Void.self) { group in
                group.addTask { @MainActor [weak self] in
                    for await _ in inserts { await self?.loadItems() }
                }
                group.addTask { @MainActor [weak self] in
                    for await _ in updates { await self?.loadItems() }
                }
                group.addTask { @MainActor [weak self] in
                    for await action in deletes {
                        guard let self else { return }
                        let deletedId = action.oldRecord["id"]?.stringValue.flatMap(UUID.init(uuidString:))
                        if let deletedId, !self.items.contains(where: { $0.id == deletedId }) { continue }
                        await self.loadItems()
                    }
                }
            }
        }

        // Unstructured so the cleanup isn't affected by our own cancellation.
        Task { await supabase.realtimeV2.removeChannel(channel) }
    }

    func loadItems() async {
        loadGeneration += 1
        let generation = loadGeneration
        do {
            let fetched: [ListItem] = try await supabase
                .from("list_items")
                .select()
                .eq("list_id", value: list.id)
                .order("position")
                .order("created_at")
                .execute()
                .value
            guard generation == loadGeneration else { return }
            items = fetched
        } catch {
            guard generation == loadGeneration, !(error is CancellationError) else { return }
            errorMessage = error.localizedDescription
        }
        await matchOffers(generation: generation)
    }

    /// Fetches the best matching current offer for every open item
    /// (server-side pg_trgm matching). Best-effort: failures never surface.
    private func matchOffers(generation: Int) async {
        let names = Array(Set(openItems.map(\.name)))
        guard !names.isEmpty else {
            offerMatches = [:]
            return
        }
        let matches: [OfferMatch]
        do {
            matches = try await supabase
                .rpc("match_offers", params: ["p_names": names])
                .execute()
                .value
        } catch {
            matches = []
        }
        guard generation == loadGeneration else { return }
        offerMatches = Dictionary(
            matches.filter { $0.similarity >= 0.25 }
                .map { ($0.queryName.lowercased(), $0) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    func offer(for item: ListItem) -> OfferMatch? {
        offerMatches[item.name.lowercased()]
    }

    /// Adds an item at the end of the list. Returns false (and sets
    /// `errorMessage`) on failure so the caller can restore the input.
    @discardableResult
    func addItem(name: String) async -> Bool {
        do {
            let session = try await supabase.auth.session
            // Positions have gaps after deletions, so append after the current
            // maximum rather than at `items.count`.
            let newItem = NewListItem(
                listId: list.id,
                name: name,
                createdBy: session.user.id,
                position: (items.map(\.position).max() ?? -1) + 1
            )
            try await supabase.from("list_items").insert(newItem).execute()
            await loadItems()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func toggleChecked(_ item: ListItem) async {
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
            await loadItems()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Throws on failure so the edit sheet can stay open and keep the draft.
    func updateItem(_ item: ListItem, name: String, quantity: Double?, unit: String?, priceCents: Int?) async throws {
        // Explicit AnyJSON values so clearing a field sends a real NULL
        // (Encodable structs drop nil keys entirely).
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
        await loadItems()
    }

    func deleteItem(_ item: ListItem) async {
        do {
            try await supabase
                .from("list_items")
                .delete()
                .eq("id", value: item.id)
                .execute()
            await loadItems()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct ListDetailView: View {
    @StateObject private var viewModel: ListDetailViewModel
    @State private var newItemName = ""
    @State private var editingItem: ListItem?
    @FocusState private var addFieldFocused: Bool

    private let accentColor: Color

    init(list: ShoppingList) {
        _viewModel = StateObject(wrappedValue: ListDetailViewModel(list: list))
        accentColor = Color(listSlug: list.color)
    }

    var body: some View {
        List {
            if viewModel.items.isEmpty {
                ContentUnavailableView(
                    "Noch keine Artikel",
                    systemImage: viewModel.list.icon,
                    description: Text("Füge oben deinen ersten Artikel hinzu.")
                )
                .listRowSeparator(.hidden)
            }

            if !viewModel.openItems.isEmpty {
                Section {
                    ForEach(viewModel.openItems) { item in
                        row(for: item)
                    }
                } header: {
                    banner("Zu kaufen (\(viewModel.openItems.count))", color: accentColor)
                }
            }

            if !viewModel.checkedItems.isEmpty {
                Section {
                    ForEach(viewModel.checkedItems) { item in
                        row(for: item)
                    }
                } header: {
                    banner("Erledigt (\(viewModel.checkedItems.count))", color: Color(.systemGray3))
                }
            }
        }
        .listStyle(.insetGrouped)
        .safeAreaInset(edge: .top) {
            addBar
        }
        .safeAreaInset(edge: .bottom) {
            totalBar
        }
        .navigationTitle(viewModel.list.name)
        .navigationBarTitleDisplayMode(.large)
        .tint(accentColor)
        .task { await viewModel.run() }
        .sheet(item: $editingItem) { item in
            ItemEditSheet(item: item, accentColor: accentColor) { name, quantity, unit, priceCents in
                try await viewModel.updateItem(item, name: name, quantity: quantity, unit: unit, priceCents: priceCents)
            }
            .presentationDetents([.medium])
        }
        .alert(
            "Fehler",
            isPresented: Binding(
                get: { viewModel.errorMessage != nil },
                set: { if !$0 { viewModel.errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
    }

    private func row(for item: ListItem) -> some View {
        ItemRowView(
            item: item,
            accentColor: accentColor,
            offer: viewModel.offer(for: item),
            onToggle: { Task { await viewModel.toggleChecked(item) } },
            onEdit: { editingItem = item }
        )
        .contentShape(Rectangle())
        .onTapGesture { Task { await viewModel.toggleChecked(item) } }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                Task { await viewModel.deleteItem(item) }
            } label: {
                Label("Löschen", systemImage: "trash")
            }
        }
    }

    /// AnyList-style colored section banner.
    private func banner(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.footnote.weight(.semibold))
            .textCase(nil)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .background(color, in: RoundedRectangle(cornerRadius: 6))
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 6, trailing: 0))
    }

    private var addBar: some View {
        HStack(spacing: 8) {
            TextField("＋ Artikel hinzufügen …", text: $newItemName)
                .focused($addFieldFocused)
                .textFieldStyle(.plain)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Color(.systemBackground), in: Capsule())
                .overlay(Capsule().strokeBorder(Color(.systemGray4)))
                .onSubmit(addCurrentItem)

            if !newItemName.trimmingCharacters(in: .whitespaces).isEmpty {
                Button(action: addCurrentItem) {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(accentColor)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }

    /// AnyList-style bottom bar: remaining estimated total, always visible.
    private var totalBar: some View {
        HStack {
            if viewModel.openItemsWithPriceCount < viewModel.openItems.count && viewModel.openItemsWithPriceCount > 0 {
                Text("\(viewModel.openItemsWithPriceCount) von \(viewModel.openItems.count) mit Preis")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text("Verbleibend: \(euroString(cents: viewModel.openTotalCents))")
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private func addCurrentItem() {
        let name = newItemName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        newItemName = ""
        addFieldFocused = true
        Task {
            let added = await viewModel.addItem(name: name)
            // Don't silently lose the entry: put it back unless the user has
            // already started typing something else.
            if !added && newItemName.isEmpty {
                newItemName = name
            }
        }
    }
}

struct ItemEditSheet: View {
    let item: ListItem
    let accentColor: Color
    let onSave: (String, Double?, String?, Int?) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var quantity: Double?
    @State private var unit: String
    @State private var priceEuros: Double?
    @State private var isSaving = false
    @State private var errorMessage: String?

    init(item: ListItem, accentColor: Color, onSave: @escaping (String, Double?, String?, Int?) async throws -> Void) {
        self.item = item
        self.accentColor = accentColor
        self.onSave = onSave
        _name = State(initialValue: item.name)
        _quantity = State(initialValue: item.quantity)
        _unit = State(initialValue: item.unit ?? "")
        _priceEuros = State(initialValue: item.priceCents.map { Double($0) / 100 })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Artikel") {
                    TextField("Name", text: $name)
                }
                Section {
                    TextField("Menge", value: $quantity, format: .number)
                        .keyboardType(.decimalPad)
                    TextField("Einheit (z. B. kg, Stück)", text: $unit)
                    TextField("Preis in €", value: $priceEuros, format: .number)
                        .keyboardType(.decimalPad)
                } header: {
                    Text("Details")
                } footer: {
                    if let errorMessage {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Artikel bearbeiten")
            .navigationBarTitleDisplayMode(.inline)
            .tint(accentColor)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern") {
                        let trimmedName = name.trimmingCharacters(in: .whitespaces)
                        let trimmedUnit = unit.trimmingCharacters(in: .whitespaces)
                        guard !trimmedName.isEmpty, !isSaving else { return }
                        var priceCents: Int?
                        if let priceEuros {
                            guard let validCents = cents(fromEuros: priceEuros) else {
                                errorMessage = "Bitte einen gültigen Preis zwischen 0 und \(euroString(cents: maxPriceCents)) eingeben."
                                return
                            }
                            priceCents = validCents
                        }
                        isSaving = true
                        errorMessage = nil
                        Task {
                            defer { isSaving = false }
                            do {
                                try await onSave(
                                    trimmedName,
                                    quantity,
                                    trimmedUnit.isEmpty ? nil : trimmedUnit,
                                    priceCents
                                )
                                dismiss()
                            } catch {
                                errorMessage = error.localizedDescription
                            }
                        }
                    }
                    .fontWeight(.semibold)
                    .disabled(isSaving)
                }
            }
        }
    }
}
