//
//  ListItem.swift
//  PriceWatch
//

import Foundation

struct ListItem: Identifiable, Codable, Hashable {
    let id: UUID
    var listId: UUID
    var name: String
    var quantity: Double?
    var unit: String?
    /// The user's own target price for one package.
    var priceCents: Int?
    var isChecked: Bool
    var position: Int
    /// nil once the creator's account has been deleted.
    var createdBy: UUID?
    var createdAt: Date
    var updatedAt: Date
    var checkedAt: Date?
    /// Category picked by the user (GroceryCategory raw value); nil = recognised from the name.
    var category: String?
    /// Chain slug if the item should be bought at one particular supermarket.
    var store: String?
    /// GSA product key if the item stands for one exact product instead of a general name.
    var productKey: String?

    var groceryCategory: GroceryCategory {
        category.flatMap(GroceryCategory.init(rawValue:)) ?? GroceryCategory.recognise(name).category
    }

    var amountLabel: String? {
        guard let quantity else { return unit }
        return "\(quantity.formatted()) \(unit ?? "×")"
    }
}

struct NewListItem: Encodable {
    let id: UUID
    let listId: UUID
    let name: String
    let createdBy: UUID
    var quantity: Double?
    var unit: String?
    var priceCents: Int?
    var position: Int
    var isChecked: Bool
    var checkedAt: Date?
    var category: String?
    var store: String?
    var productKey: String?
}

/// What is needed to put something on a list; also the form favourites and recents are kept in.
struct ItemDraft: Codable, Hashable {
    var name: String
    var quantity: Double?
    var unit: String?
    var priceCents: Int?
    var category: String?
    var store: String?
    var productKey: String?

    init(name: String, quantity: Double? = nil, unit: String? = nil, priceCents: Int? = nil,
         category: String? = nil, store: String? = nil, productKey: String? = nil) {
        self.name = name
        self.quantity = quantity
        self.unit = unit
        self.priceCents = priceCents
        self.category = category
        self.store = store
        self.productKey = productKey
    }

    init(_ item: ListItem) {
        self.init(name: item.name, quantity: item.quantity, unit: item.unit, priceCents: item.priceCents,
                  category: item.category, store: item.store, productKey: item.productKey)
    }

    /// "2 l Milch" typed into the add field becomes amount, unit and name.
    init(typed text: String) {
        let parsed = Ingredient(parsing: text)
        self.init(name: parsed.name, quantity: parsed.amount, unit: parsed.unit)
    }
}
