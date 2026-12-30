//
//  ItemDetailSheet.swift
//  PriceWatch
//
//  Everything about one list item: best price now, next offer, amount, shop, kind,
//  target price, and which product is meant.
//

import SwiftUI

struct ItemDetailSheet: View {
    let item: ListItem

    @ObservedObject var repo = ShoppingListRepository.shared
    @ObservedObject var kitchen = KitchenStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var draft: ListItem
    @State private var euros: Double?
    @State private var ambient: Ambient?
    @State private var options: [GSAFamily] = []
    @State private var isLoadingOptions = true
    @State private var problem: String?
    @State private var path: [ProductLink] = []

    init(item: ListItem) {
        self.item = item
        _draft = State(initialValue: item)
        _euros = State(initialValue: item.priceCents.map { Double($0) / 100 })
    }

    private var match: ItemMatch? { repo.match(for: item) }

    var body: some View {
        NavigationStack(path: $path) {
            Form {
                if let match {
                    Section { hero(match) }.listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                }
                Section {
                    TextField("Name", text: $draft.name)
                    HStack {
                        TextField("Menge", value: $draft.quantity, format: .number).keyboardType(.decimalPad)
                        Divider()
                        TextField("Einheit", text: Binding(get: { draft.unit ?? "" }, set: { draft.unit = $0.isEmpty ? nil : $0 }))
                            .textInputAutocapitalization(.never)
                        Stepper("Menge", value: Binding(get: { draft.quantity ?? 1 }, set: { draft.quantity = $0 }), in: 0.5...9999, step: 1).labelsHidden()
                    }
                }
                Section {
                    Picker("Markt", selection: $draft.store) {
                        Text("Der günstigste").tag(String?.none)
                        ForEach(ChainBrand.common, id: \.slug) { Text($0.name).tag(Optional($0.slug)) }
                        if let store = draft.store, !ChainBrand.common.contains(where: { $0.slug == store }) { Text(ChainBrand.name(for: store)).tag(Optional(store)) }
                    }
                    Picker("Art", selection: $draft.category) {
                        Text("Automatisch").tag(String?.none)
                        ForEach(GroceryCategory.allCases) { Label($0.title, systemImage: $0.symbol).tag(Optional($0.rawValue)) }
                    }
                    HStack {
                        Text("Wunschpreis")
                        Spacer()
                        TextField("keiner", value: $euros, format: .number.precision(.fractionLength(0...2)))
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 110)
                        Text("€").foregroundStyle(Color.pwMuted)
                    }
                } footer: {
                    if let problem { Text(problem).foregroundStyle(Color.pwUp) }
                    else { Text("Liegt ein Preis unter deinem Wunschpreis, bekommst du eine Mitteilung.") }
                }
                productSection
                Section {
                    Button(kitchen.isFavorite(item.name) ? "Aus Favoriten entfernen" : "Zu Favoriten", systemImage: kitchen.isFavorite(item.name) ? "star.fill" : "star") {
                        kitchen.toggleFavorite(ItemDraft(item))
                    }
                    Button("Löschen", systemImage: "trash", role: .destructive) {
                        dismiss()
                        Task { await repo.deleteItem(item) }
                    }
                }
            }
            .pwForm()
            .navigationTitle(item.name)
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: ProductLink.self) { ProductView(link: $0) }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern", action: save).disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .task(id: "\(draft.store ?? "")|\(draft.category ?? "")") {
                isLoadingOptions = true
                options = (try? await GSAClient.shared.candidates(for: draft, region: GSASettingsStore.shared.region)) ?? []
                isLoadingOptions = false
            }
        }
    }

    private func hero(_ match: ItemMatch) -> some View {
        Button { path = [ProductLink(key: match.key, name: match.name, picture: match.picture)] } label: {
            AmbientTile(key: match.key, ambient: ambient) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(match.name).font(.pw(18, .semibold)).tracking(-0.3).lineLimit(3)
                            Text([match.sizeLabel, match.chainName].compactMap { $0 }.joined(separator: ", ")).font(.pw(14)).opacity(0.82)
                        }
                        Spacer()
                        Picture(path: match.picture, onAmbient: { ambient = $0 }) { Color.clear }
                            .frame(width: 110, height: 110).shadow(color: .black.opacity(0.34), radius: 10, y: 8)
                    }
                    PriceText(cents: match.priceCents, size: 50)
                    if match.isOffer {
                        Text([match.savingsCents > 0 ? "statt \(euroString(cents: match.regularCents!))" : "im Angebot",
                              match.validTo.map { "bis \(germanDateString(sqlDate: $0))" }].compactMap { $0 }.joined(separator: ", "))
                            .font(.pw(15, .medium))
                    }
                    if let outlook = match.outlookLabel {
                        Label(outlook, systemImage: "calendar").font(.pw(15)).opacity(0.92)
                    }
                    Text("Alle Preise und Verlauf").font(.pw(15, .semibold)).underline().padding(.top, 4)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .buttonStyle(.tile)
    }

    @ViewBuilder
    private var productSection: some View {
        Section {
            choice(title: "Immer das günstigste", detail: "Passende Produkte aller Marken", cents: nil, picture: nil, isOn: draft.productKey == nil) { draft.productKey = nil }
            if let key = draft.productKey, !options.contains(where: { $0.key == key }) {
                choice(title: match?.name ?? "Gewähltes Produkt", detail: "Fest gewählt", cents: nil, picture: match?.picture, isOn: true) {}
            }
            ForEach(options) { option in
                choice(title: option.name, detail: [option.best?.size?.label, option.best?.chainName].compactMap { $0 }.joined(separator: ", "),
                       cents: option.best?.priceCents, picture: option.picture, isOn: draft.productKey == option.key) { draft.productKey = option.key }
            }
            if isLoadingOptions && options.isEmpty { ProgressView().frame(maxWidth: .infinity) }
        } header: { Text("Welches Produkt?") }
    }

    private func choice(title: String, detail: String, cents: Int?, picture: String?, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.pwMuted))
                if picture != nil { Thumbnail(path: picture, symbol: "basket", size: 36) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.pw(16, .medium)).foregroundStyle(Color.pwInk).lineLimit(2)
                    Text(detail).font(.pw(14)).foregroundStyle(Color.pwMuted).lineLimit(1)
                }
                Spacer()
                if let cents { PriceText(cents: cents, size: 17).foregroundStyle(Color.pwInk) }
            }
        }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func save() {
        var changed = draft
        changed.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        changed.unit = draft.unit?.trimmingCharacters(in: .whitespaces)
        if let quantity = draft.quantity, !(quantity > 0 && quantity < 100_000) { changed.quantity = nil }
        changed.priceCents = nil
        if let euros {
            guard let price = cents(fromEuros: euros) else {
                problem = "Bitte gib einen gültigen Preis ein."
                return
            }
            changed.priceCents = price
        }
        // Only what was edited here is taken over; someone else may have ticked the item meanwhile.
        if let now = repo.items(for: item.listId).first(where: { $0.id == item.id }) {
            changed.isChecked = now.isChecked
            changed.checkedAt = now.checkedAt
        }
        dismiss()
        if changed != item { Task { await repo.update(changed) } }
    }
}
