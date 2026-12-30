//
//  ShoppingList.swift
//  PriceWatch
//

import Foundation

struct ShoppingList: Identifiable, Codable, Hashable {
    let id: UUID
    var ownerId: UUID
    var name: String
    var color: String
    var icon: String
    var createdAt: Date
    var updatedAt: Date
}

struct NewShoppingList: Encodable {
    /// Set here because the new row may not be read back while inserting: its owner becomes a member only afterwards.
    var id = UUID()
    let ownerId: UUID
    let name: String
    let color: String
    let icon: String
}
