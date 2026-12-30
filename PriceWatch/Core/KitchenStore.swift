//
//  KitchenStore.swift
//  PriceWatch
//
//  Everything besides the lists themselves: favourites and recent items, recipes,
//  the meal plan, and what offers have saved so far. Kept in one file on the iPhone.
//

import Foundation

/// An item used before, offered again without typing.
struct QuickItem: Identifiable, Codable, Hashable {
    var draft: ItemDraft
    var isFavorite = false
    var lastUsed = Date()
    var uses = 0

    var id: String { Self.key(draft.name) }

    static func key(_ name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
}

struct Purchase: Codable, Hashable {
    let itemId: UUID
    let name: String
    let savedCents: Int
    let date: Date
}

@MainActor
final class KitchenStore: ObservableObject {
    static let shared = KitchenStore()

    private struct Contents: Codable {
        var quickItems: [QuickItem] = []
        var recipes: [Recipe] = []
        var meals: [PlannedMeal] = []
        var purchases: [Purchase] = []
        /// Names for barcodes the product database does not know.
        var barcodes: [String: String] = [:]
    }

    @Published private var contents: Contents { didSet { save() } }
    private let file: URL

    init(file: URL? = nil) {
        let url = file ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("pricewatch_kitchen.json")
        self.file = url
        if let data = try? Data(contentsOf: url) {
            if let stored = try? JSONDecoder().decode(Contents.self, from: data) {
                contents = stored
                return
            }
            // Unreadable, perhaps from a newer version: keep it instead of overwriting the recipes.
            try? FileManager.default.moveItem(at: url, to: url.deletingPathExtension()
                .appendingPathExtension("defekt-\(Int(Date().timeIntervalSince1970)).json"))
        }
        contents = Contents()
    }

    private func save() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(contents) else { return }
        try? data.write(to: file, options: .atomic)
    }

    // MARK: - Favourites and recents

    var favorites: [QuickItem] {
        contents.quickItems.filter(\.isFavorite).sorted { $0.draft.name.localizedStandardCompare($1.draft.name) == .orderedAscending }
    }

    var recents: [QuickItem] {
        contents.quickItems.filter { $0.uses > 0 }.sorted { $0.lastUsed > $1.lastUsed }
    }

    /// Known items starting with or containing the text, most used first.
    func suggestions(for text: String) -> [QuickItem] {
        let key = QuickItem.key(text)
        guard !key.isEmpty else { return [] }
        return contents.quickItems
            .filter { $0.id.contains(key) }
            .sorted { ($0.id.hasPrefix(key) ? 1 : 0, $0.uses) > ($1.id.hasPrefix(key) ? 1 : 0, $1.uses) }
    }

    func isFavorite(_ name: String) -> Bool {
        contents.quickItems.contains { $0.id == QuickItem.key(name) && $0.isFavorite }
    }

    func remember(_ draft: ItemDraft) {
        if let index = contents.quickItems.firstIndex(where: { $0.id == QuickItem.key(draft.name) }) {
            contents.quickItems[index].uses += 1
            contents.quickItems[index].lastUsed = Date()
            // A bare name typed again must not wipe the details of a favourite.
            if draft.quantity != nil || draft.productKey != nil || draft.store != nil { contents.quickItems[index].draft = draft }
        } else {
            contents.quickItems.append(QuickItem(draft: draft, uses: 1))
        }
        let surplus = recents.dropFirst(150).filter { !$0.isFavorite }.map(\.id)
        if !surplus.isEmpty { contents.quickItems.removeAll { surplus.contains($0.id) } }
    }

    func toggleFavorite(_ draft: ItemDraft) {
        if let index = contents.quickItems.firstIndex(where: { $0.id == QuickItem.key(draft.name) }) {
            contents.quickItems[index].isFavorite.toggle()
            if contents.quickItems[index].isFavorite { contents.quickItems[index].draft = draft }
        } else {
            contents.quickItems.append(QuickItem(draft: draft, isFavorite: true))
        }
    }

    func forget(_ item: QuickItem) {
        contents.quickItems.removeAll { $0.id == item.id }
    }

    // MARK: - Savings

    var totalSavedCents: Int { contents.purchases.map(\.savedCents).reduce(0, +) }

    func savedCents(since date: Date) -> Int {
        contents.purchases.filter { $0.date >= date }.map(\.savedCents).reduce(0, +)
    }

    /// Only purchases that saved something are kept.
    func recordPurchase(of item: ListItem, savedCents: Int) {
        guard savedCents > 0 else { return }
        contents.purchases.removeAll { $0.itemId == item.id }
        contents.purchases.append(Purchase(itemId: item.id, name: item.name, savedCents: savedCents, date: Date()))
    }

    func forgetPurchase(of itemId: UUID) {
        guard contents.purchases.contains(where: { $0.itemId == itemId }) else { return }
        contents.purchases.removeAll { $0.itemId == itemId }
    }

    // MARK: - Recipes

    var recipes: [Recipe] { contents.recipes }

    func recipe(_ id: UUID?) -> Recipe? {
        contents.recipes.first { $0.id == id }
    }

    func save(_ recipe: Recipe) {
        if let index = contents.recipes.firstIndex(where: { $0.id == recipe.id }) {
            contents.recipes[index] = recipe
        } else {
            contents.recipes.insert(recipe, at: 0)
        }
    }

    func delete(_ recipe: Recipe) {
        // Planned meals keep their title, so the week stays readable.
        contents.recipes.removeAll { $0.id == recipe.id }
    }

    // MARK: - Meal plan

    func meals(on day: String) -> [PlannedMeal] {
        let order = MealSlot.allCases
        return contents.meals.filter { $0.day == day }.sorted { order.firstIndex(of: $0.slot)! < order.firstIndex(of: $1.slot)! }
    }

    func save(_ meal: PlannedMeal) {
        if let index = contents.meals.firstIndex(where: { $0.id == meal.id }) {
            contents.meals[index] = meal
        } else {
            contents.meals.append(meal)
        }
    }

    func delete(_ meal: PlannedMeal) {
        contents.meals.removeAll { $0.id == meal.id }
    }

    /// Ingredients of a recipe cooked `times` times, ready for the list.
    static func drafts(for recipe: Recipe, times: Int, only ids: Set<UUID>? = nil) -> [ItemDraft] {
        recipe.ingredients.filter { ids?.contains($0.id) ?? true }.map { ingredient in
            ItemDraft(name: ingredient.shoppingName, quantity: ingredient.amount.map { $0 * Double(times) }, unit: ingredient.unit)
        }
    }

    // MARK: - Barcodes

    func name(forBarcode code: String) -> String? { contents.barcodes[code] }

    func learn(barcode: String, name: String) { contents.barcodes[barcode] = name }
}
