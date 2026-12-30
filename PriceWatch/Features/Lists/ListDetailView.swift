//
//  ListDetailView.swift
//  PriceWatch
//
//  One shopping list: total and savings, quick adding with suggestions, filters by
//  shop and kind, and the finished items.
//

import SwiftUI

enum ListGrouping: String, CaseIterable, Identifiable {
    case category = "Nach Art"
    case shop = "Nach Markt"
    case none = "Eigene Reihenfolge"

    var id: String { rawValue }
}

struct ListDetailView: View {
    let listId: UUID

    @ObservedObject var repo = ShoppingListRepository.shared
    @ObservedObject var kitchen = KitchenStore.shared
    @AppStorage("pw.list_grouping") private var grouping: ListGrouping = .category
    @AppStorage("pw.show_checked") private var showsChecked = true

    @State private var text = ""
    @State private var shopFilter: String?
    @State private var categoryFilter: GroceryCategory?
    @State private var onlyOffers = false
    @State private var opened: ListItem?
    @State private var isPicking = false
    @State private var isScanning = false
    @State private var isSharing = false
    @State private var isReminding = false
    @FocusState private var isTyping: Bool
    @Environment(\.dismiss) private var dismiss

    private var list: ShoppingList? { repo.lists.first { $0.id == listId } }
    private var open: [ListItem] { repo.openItems(for: listId) }
    private var checked: [ListItem] { repo.checkedItems(for: listId).sorted { ($0.checkedAt ?? .distantPast) > ($1.checkedAt ?? .distantPast) } }

    private var shown: [ListItem] {
        open.filter { item in
            (shopFilter == nil || repo.shop(of: item)?.slug == shopFilter)
                && (categoryFilter == nil || repo.category(of: item) == categoryFilter)
                && (!onlyOffers || repo.match(for: item)?.isOffer == true)
        }
    }

    private var isFiltered: Bool { shopFilter != nil || categoryFilter != nil || onlyOffers }

    var body: some View {
        List {
            Section {
                ScreenHeader(title: list?.name ?? "Liste")
                if !open.isEmpty { totalTile }
                if open.count > 1 || isFiltered { filters }
            }
            .plainRow()

            if open.isEmpty && checked.isEmpty {
                EmptyHint(symbol: "basket", title: "Noch nichts drauf", text: "Tippe unten, was du brauchst. „2 l Milch“ versteht die Liste auch.")
                    .plainRow()
            } else if shown.isEmpty && isFiltered {
                VStack(spacing: 0) {
                    EmptyHint(symbol: "line.3.horizontal.decrease", title: "Nichts gefunden", text: "Kein offener Artikel passt zu dieser Auswahl.")
                    Button("Alle zeigen", action: resetFilters).buttonStyle(.soft)
                }
                .plainRow()
            }

            ForEach(groups, id: \.title) { group in
                Section {
                    ForEach(group.items) { row($0) }
                } header: {
                    if !group.title.isEmpty { groupHeader(group.title, cents: repo.totalCost(of: group.items)) }
                }
            }

            if !checked.isEmpty {
                Section {
                    if showsChecked { ForEach(checked) { row($0) } }
                } header: {
                    HStack {
                        Button { withAnimation { showsChecked.toggle() } } label: {
                            HStack(spacing: 6) {
                                Text("Erledigt, \(checked.count)").font(.pw(17, .semibold))
                                Image(systemName: "chevron.down").font(.system(size: 12, weight: .bold)).rotationEffect(.degrees(showsChecked ? 0 : -90))
                            }
                            .foregroundStyle(Color.pwInk)
                            .frame(minHeight: 40)
                        }
                        .accessibilityValue(showsChecked ? "sichtbar" : "ausgeblendet")
                        Spacer()
                        Button("Entfernen") { Task { await repo.clearCheckedItems(in: listId) } }
                            .font(.pw(15, .medium)).foregroundStyle(Color.pwMuted).frame(minHeight: 40)
                    }
                    .textCase(nil)
                }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(6)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(Color.pwCanvas)
        .safeAreaInset(edge: .bottom, spacing: 0) { addArea }
        .toolbar(.hidden, for: .tabBar)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if repo.isRefreshingDeals { ProgressView().accessibilityLabel("Preise werden geladen") }
                Button("Teilen", systemImage: "square.and.arrow.up") { isSharing = true }
                Button("An Markt erinnern", systemImage: "location") { isReminding = true }
            }
        }
        .refreshable {
            await repo.loadItems(for: listId, triggerDealRefresh: false)
            await repo.refreshDeals(for: open, notifyNewDeals: false, fresh: true)
        }
        .task {
            UserDefaults.standard.set(listId.uuidString, forKey: "pw.last_list")
            repo.observeItems(for: listId)
            await repo.loadItems(for: listId, triggerDealRefresh: true)
        }
        .onDisappear { repo.stopObservingItems(for: listId) }
        .onChange(of: list == nil) { _, isGone in if isGone { dismiss() } }
        .sheet(item: $opened) { ItemDetailSheet(item: $0) }
        .sheet(isPresented: $isPicking) { QuickItemsSheet(listId: listId) }
        .sheet(isPresented: $isScanning) { ScanSheet(listId: listId) }
        .sheet(isPresented: $isSharing) { if let list { ShareListSheet(list: list) } }
        .sheet(isPresented: $isReminding) { if let list { RemindersSheet(list: list) } }
    }

    // MARK: - Total

    private var totalTile: some View {
        let savings = repo.totalSavings(of: shown), unknown = shown.filter { repo.cost(of: $0) == nil }.count
        return AmbientTile(key: listId.uuidString, ambient: .list(list?.color ?? ""), center: UnitPoint(x: 0.85, y: 0.1)) {
            VStack(alignment: .leading, spacing: 6) {
                Text(isFiltered ? "Diese Auswahl kostet etwa" : "Der Einkauf kostet etwa").font(.pw(15)).opacity(0.85)
                PriceText(cents: repo.totalCost(of: shown), size: 54)
                if savings > 0 {
                    Text("\(euroString(cents: savings)) gespart durch Angebote").font(.pw(16, .semibold)).monospacedDigit()
                }
                if repo.dealsUnavailable {
                    Text("GSA ist gerade nicht erreichbar.").font(.pw(14)).opacity(0.85)
                } else if unknown > 0 && !repo.isRefreshingDeals {
                    Text(unknown == 1 ? "Für 1 Artikel ist kein Preis bekannt." : "Für \(unknown) Artikel ist kein Preis bekannt.").font(.pw(14)).opacity(0.85)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Filters

    private var filters: some View {
        let shops = Dictionary(grouping: open.compactMap(repo.shop), by: \.slug).compactMap { slug, all in all.first.map { (slug: slug, name: $0.name, count: all.count) } }
            .sorted { ($0.count, $1.name) > ($1.count, $0.name) }
        let kinds = GroceryCategory.allCases.filter { kind in open.contains { repo.category(of: $0) == kind } }
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    Picker("Markt", selection: $shopFilter) {
                        Text("Alle Märkte").tag(String?.none)
                        ForEach(shops, id: \.slug) { Text("\($0.name) (\($0.count))").tag(Optional($0.slug)) }
                    }
                } label: {
                    PillLabel(text: shops.first { $0.slug == shopFilter }?.name ?? shopFilter.map(ChainBrand.name) ?? "Alle Märkte", isOn: shopFilter != nil, isMenu: true)
                }
                Menu {
                    Picker("Art", selection: $categoryFilter) {
                        Text("Alle Arten").tag(GroceryCategory?.none)
                        ForEach(kinds) { Label($0.title, systemImage: $0.symbol).tag(Optional($0)) }
                    }
                } label: { PillLabel(text: categoryFilter?.title ?? "Alle Arten", isOn: categoryFilter != nil, isMenu: true) }
                Button { onlyOffers.toggle() } label: { PillLabel(text: "Nur Angebote", isOn: onlyOffers) }
                    .accessibilityAddTraits(onlyOffers ? .isSelected : [])
                Menu {
                    Picker("Sortierung", selection: $grouping) { ForEach(ListGrouping.allCases) { Text($0.rawValue).tag($0) } }
                } label: { PillLabel(text: grouping.rawValue, symbol: "arrow.up.arrow.down") }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
        }
        .padding(.horizontal, -16)
    }

    private func resetFilters() {
        shopFilter = nil
        categoryFilter = nil
        onlyOffers = false
    }

    // MARK: - Rows

    private var groups: [(title: String, items: [ListItem])] {
        guard !shown.isEmpty else { return [] }
        switch grouping {
        case .none:
            return [("", shown)]
        case .category:
            return GroceryCategory.allCases.compactMap { kind in
                let items = shown.filter { repo.category(of: $0) == kind }
                return items.isEmpty ? nil : (kind.title, items)
            }
        case .shop:
            let byShop = Dictionary(grouping: shown) { repo.shop(of: $0)?.name ?? "Ohne Markt" }
            return byShop.map { (title: $0.key, items: $0.value) }.sorted { a, b in
                if (a.title == "Ohne Markt") != (b.title == "Ohne Markt") { return b.title == "Ohne Markt" }
                return (a.items.count, b.title) > (b.items.count, a.title)
            }
        }
    }

    private func groupHeader(_ title: String, cents: Int) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.pw(17, .semibold)).foregroundStyle(Color.pwInk)
            Spacer()
            if cents > 0 { Text(euroString(cents: cents)).font(.pw(15)).monospacedDigit().foregroundStyle(Color.pwMuted) }
        }
        .textCase(nil)
        .padding(.vertical, 2)
    }

    private func row(_ item: ListItem) -> some View {
        ItemRowView(item: item, onToggle: { Task { await repo.toggleChecked(item) } }, onOpen: { opened = item })
            .listRowBackground(Color.pwSurface)
            .listRowInsets(EdgeInsets(top: 3, leading: 10, bottom: 3, trailing: 16))
            .listRowSeparatorTint(Color.pwLine)
            .swipeActions(edge: .trailing) {
                Button("Löschen", systemImage: "trash", role: .destructive) { Task { await repo.deleteItem(item) } }
            }
            .swipeActions(edge: .leading) {
                Button(kitchen.isFavorite(item.name) ? "Kein Favorit" : "Favorit", systemImage: kitchen.isFavorite(item.name) ? "star.slash" : "star") {
                    kitchen.toggleFavorite(ItemDraft(item))
                }
                .tint(.orange)
            }
    }

    // MARK: - Adding

    private var addArea: some View {
        VStack(spacing: 8) {
            UndoBar()
            if isTyping && !suggestions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(suggestions) { item in
                            Button { add(item.draft) } label: { PillLabel(text: item.draft.name, symbol: item.isFavorite ? "star.fill" : "clock") }
                                .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
            HStack(spacing: 4) {
                Button { isPicking = true } label: { Image(systemName: "star").frame(width: 44, height: 50) }
                    .accessibilityLabel("Favoriten und zuletzt benutzt")
                TextField("Hinzufügen", text: $text)
                    .font(.pw(17))
                    .focused($isTyping)
                    .submitLabel(.done)
                    .onSubmit(addTyped)
                if text.trimmingCharacters(in: .whitespaces).isEmpty {
                    Button { isScanning = true } label: { Image(systemName: "barcode.viewfinder").frame(width: 44, height: 50) }
                        .accessibilityLabel("Barcode scannen")
                } else {
                    Button(action: addTyped) {
                        Image(systemName: "arrow.up").font(.system(size: 17, weight: .bold)).foregroundStyle(Color.pwOnAccent)
                            .frame(width: 38, height: 38).background(.tint, in: Circle())
                    }
                    .accessibilityLabel("Auf die Liste")
                }
            }
            .font(.system(size: 19, weight: .medium))
            .foregroundStyle(Color.pwInk)
            .padding(.horizontal, 8)
            .frame(minHeight: 54)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.pwInk.opacity(0.1), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.14), radius: 14, y: 6)
            .padding(.horizontal, 16)
        }
        .padding(.vertical, 8)
    }

    private var suggestions: [QuickItem] {
        let onList = Set(open.map { QuickItem.key($0.name) })
        let known = text.trimmingCharacters(in: .whitespaces).isEmpty ? kitchen.recents : kitchen.suggestions(for: text)
        return Array(known.filter { !onList.contains($0.id) }.prefix(12))
    }

    private func addTyped() {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return }
        text = ""
        isTyping = true
        Task {
            let added = await repo.add(ItemDraft(typed: typed), to: listId)
            if !added && text.isEmpty { text = typed }
        }
    }

    private func add(_ draft: ItemDraft) {
        text = ""
        Task { await repo.add(draft, to: listId) }
    }
}

private extension View {
    func plainRow() -> some View {
        self.listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
    }
}
