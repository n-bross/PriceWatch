//
//  ListDetailView.swift
//  PriceWatch
//
//  Shopping list detail with quick-add bar, live GSA offer matching per item,
//  multi-retailer deal comparison sheet, and savings footer.
//

import SwiftUI

struct ListDetailView: View {
    let list: ShoppingList

    @ObservedObject var repo = ShoppingListRepository.shared
    @State private var newItemName = ""
    @State private var editingItem: ListItem?
    @State private var dealsItem: ListItem?
    @FocusState private var addFieldFocused: Bool

    private var accentColor: Color { Color(listSlug: list.color) }
    private var openItems: [ListItem] { repo.openItems(for: list.id) }
    private var checkedItems: [ListItem] { repo.checkedItems(for: list.id) }

    private var openTotalCents: Int {
        openItems.compactMap { item -> Int? in
            if let match = repo.match(for: item), match.isCheaperThanTarget, let better = match.headlinePriceCents {
                return better
            }
            return item.priceCents ?? repo.match(for: item)?.headlinePriceCents
        }.reduce(0, +)
    }

    private var listDealsCount: Int { repo.dealCount(for: list.id) }

    private var listSavingsCents: Int {
        openItems.compactMap { repo.match(for: $0)?.savingsCents }.reduce(0, +)
    }

    var body: some View {
        VStack(spacing: 0) {
            addBar

            List {
                if openItems.isEmpty && checkedItems.isEmpty {
                    ContentUnavailableView(
                        "Noch keine Artikel",
                        systemImage: list.icon,
                        description: Text("Füge oben deinen ersten Artikel hinzu — Angebote aus GSA werden automatisch erkannt.")
                    )
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }

                if !openItems.isEmpty {
                    Section {
                        ForEach(openItems) { item in
                            row(for: item)
                        }
                    } header: {
                        HStack {
                            Text("Zu kaufen (\(openItems.count))")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            if repo.isRefreshingDeals {
                                HStack(spacing: 5) {
                                    ProgressView().controlSize(.mini)
                                    Text("Prüfe GSA …")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .textCase(nil)
                    }
                }

                if !checkedItems.isEmpty {
                    Section {
                        ForEach(checkedItems) { item in
                            row(for: item)
                        }
                    } header: {
                        HStack {
                            Text("Erledigt (\(checkedItems.count))")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Leeren") {
                                Task { await repo.clearCheckedItems(in: list.id) }
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.pwDeal)
                        }
                        .textCase(nil)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .safeAreaInset(edge: .bottom) { totalBar }
        }
        .background(Color.pwCanvas)
        .navigationTitle(list.name)
        .navigationBarTitleDisplayMode(.large)
        .tint(accentColor)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await repo.refreshDeals(for: openItems, notifyNewDeals: true) }
                } label: {
                    Image(systemName: "tag")
                }
                .accessibilityLabel("GSA-Angebote aktualisieren")
            }
        }
        .task {
            repo.observeItems(for: list.id)
            await repo.loadItems(for: list.id, triggerDealRefresh: true)
        }
        .onDisappear {
            repo.stopObservingItems(for: list.id)
        }
        .sheet(item: $editingItem) { item in
            ItemEditSheet(item: item, accentColor: accentColor) { name, quantity, unit, priceCents in
                try await repo.updateItem(item, name: name, quantity: quantity, unit: unit, priceCents: priceCents)
            }
            .presentationDetents([.medium])
        }
        .sheet(item: $dealsItem) { item in
            if let match = repo.match(for: item) {
                ItemDealsSheet(item: item, match: match) { selectedPrice in
                    try? await repo.updateItem(
                        item,
                        name: item.name,
                        quantity: item.quantity,
                        unit: item.unit,
                        priceCents: selectedPrice
                    )
                }
            }
        }
    }

    private func row(for item: ListItem) -> some View {
        ItemRowView(
            item: item,
            accentColor: accentColor,
            match: repo.match(for: item),
            onToggle: { Task { await repo.toggleChecked(item) } },
            onEdit: { editingItem = item },
            onTapDeals: { dealsItem = item }
        )
        .listRowBackground(Color.pwSurface)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
                Task { await repo.deleteItem(item) }
            } label: {
                Label("Löschen", systemImage: "trash")
            }
        }
    }

    private var addBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                TextField("Artikel hinzufügen …", text: $newItemName)
                    .focused($addFieldFocused)
                    .textFieldStyle(.plain)
                    .submitLabel(.done)
                    .onSubmit(addCurrentItem)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(Color.pwSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.pwBorder))

            if !newItemName.trimmingCharacters(in: .whitespaces).isEmpty {
                Button(action: addCurrentItem) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 32))
                        .foregroundStyle(accentColor)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Artikel hinzufügen")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.pwCanvas.opacity(0.96))
    }

    private var totalBar: some View {
        HStack(spacing: 12) {
            if listDealsCount > 0 {
                HStack(spacing: 5) {
                    Image(systemName: "tag.fill")
                        .font(.caption2)
                    Text(listSavingsCents > 0
                         ? "\(listDealsCount) Angebote · −\(euroString(cents: listSavingsCents))"
                         : "\(listDealsCount) Angebote gefunden")
                        .font(.caption.weight(.semibold).monospacedDigit())
                }
                .foregroundStyle(Color.pwDeal)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.pwDealTint, in: Capsule())
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 1) {
                Text("Geschätzt")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(euroString(cents: openTotalCents))
                    .font(.subheadline.weight(.bold).monospacedDigit())
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) {
            Divider().overlay(Color.pwBorder)
        }
    }

    private func addCurrentItem() {
        let name = newItemName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        newItemName = ""
        addFieldFocused = true
        Task {
            let added = await repo.addItem(to: list.id, name: name)
            if !added && newItemName.isEmpty {
                newItemName = name
            }
        }
    }
}

// MARK: - Item Deals Comparison Sheet

struct ItemDealsSheet: View {
    let item: ListItem
    let match: GSAShoppingItemMatch
    let onAdoptPrice: (Int) async -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if !match.offers.isEmpty {
                    Section("Aktuelle GSA-Angebote") {
                        ForEach(match.offers) { offer in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(alignment: .top, spacing: 12) {
                                    OfferThumbnail(urlString: offer.imageUrl, size: 52)

                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            ChainBadge(slug: offer.chain, name: offer.chainName)
                                            if let km = offer.location?.badgeText {
                                                Text(km)
                                                    .font(.caption2.monospacedDigit())
                                                    .foregroundStyle(.secondary)
                                            }
                                            if let pct = offer.formattedDiscount {
                                                Text(pct)
                                                    .font(.caption2.weight(.bold).monospacedDigit())
                                                    .foregroundStyle(Color.pwDeal)
                                            }
                                        }

                                        Text(offer.title)
                                            .font(.subheadline.weight(.semibold))
                                            .lineLimit(2)

                                        HStack(spacing: 6) {
                                            if let unit = offer.unitPriceLabel {
                                                Text(unit)
                                            }
                                            if let valid = offer.validityLabel {
                                                Text("· \(valid)")
                                            }
                                        }
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    }

                                    Spacer()

                                    VStack(alignment: .trailing, spacing: 2) {
                                        if let p = offer.priceCents {
                                            Text(euroString(cents: p))
                                                .font(.headline.weight(.bold).monospacedDigit())
                                                .foregroundStyle(Color.pwDeal)
                                        }
                                        if let reg = offer.regularPriceCents {
                                            Text(euroString(cents: reg))
                                                .font(.caption.monospacedDigit())
                                                .foregroundStyle(.secondary)
                                                .strikethrough()
                                        }
                                    }
                                }

                                if let appCents = offer.appPriceCents {
                                    HStack(spacing: 6) {
                                        Image(systemName: "iphone.gen3")
                                            .font(.caption2)
                                        Text("Mit App: \(euroString(cents: appCents))\(offer.conditions.map { " — \($0)" } ?? "")")
                                            .font(.caption.weight(.medium))
                                    }
                                    .foregroundStyle(Color.pwAmber)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.pwAmberTint, in: RoundedRectangle(cornerRadius: 8))
                                }

                                HStack(spacing: 10) {
                                    if let best = offer.bestPriceCents {
                                        Button {
                                            Task {
                                                await onAdoptPrice(best)
                                                dismiss()
                                            }
                                        } label: {
                                            HStack(spacing: 5) {
                                                Image(systemName: "checkmark.circle.fill")
                                                Text("Preis übernehmen")
                                            }
                                            .font(.caption.weight(.semibold))
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .tint(Color.pwEmerald)
                                        .controlSize(.small)
                                    }

                                    if let mapsStr = offer.location?.store?.mapsUrl, let mapsURL = URL(string: mapsStr) {
                                        Link(destination: mapsURL) {
                                            HStack(spacing: 5) {
                                                Image(systemName: "map")
                                                Text("Route")
                                            }
                                            .font(.caption.weight(.medium))
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }

                if let listing = match.cheapestListing, let price = listing.price {
                    Section("Günstigster Regalpreis (GSA)") {
                        HStack(spacing: 12) {
                            OfferThumbnail(urlString: listing.imageUrl, size: 46)
                            VStack(alignment: .leading, spacing: 3) {
                                ChainBadge(slug: listing.chain, name: listing.chainName)
                                Text(listing.name)
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(2)
                                if let up = price.unitPrice?.formatted {
                                    Text(up)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 4) {
                                Text(euroString(cents: price.priceCents))
                                    .font(.headline.weight(.bold).monospacedDigit())
                                    .foregroundStyle(Color.pwEmerald)
                                Button("Übernehmen") {
                                    Task {
                                        await onAdoptPrice(price.priceCents)
                                        dismiss()
                                    }
                                }
                                .font(.caption2.weight(.semibold))
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .navigationTitle(item.name)
            .navigationBarTitleDisplayMode(.inline)
            .scrollContentBackground(.hidden)
            .background(Color.pwCanvas)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Color.pwCanvas)
    }
}

// MARK: - Edit Item Sheet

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
                    TextField("Ziel- / Referenzpreis in €", value: $priceEuros, format: .number)
                        .keyboardType(.decimalPad)
                } header: {
                    Text("Details & Preisalarm")
                } footer: {
                    if let errorMessage {
                        Text(errorMessage).foregroundStyle(Color.pwDeal)
                    } else {
                        Text("Wenn GSA diesen Artikel günstiger als deinen Zielpreis oder im Angebot findet, wirst du automatisch benachrichtigt.")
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
                        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        let trimmedUnit = unit.trimmingCharacters(in: .whitespacesAndNewlines)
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
