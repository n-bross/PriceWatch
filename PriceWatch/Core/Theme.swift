//
//  Theme.swift
//  PriceWatch
//
//  Shared styling helpers for the AnyList-style look: list colors/icons
//  and price formatting.
//

import SwiftUI

enum ListStyleOptions {
    /// Color slugs stored in shopping_lists.color.
    static let colorSlugs = ["blue", "red", "green", "orange", "purple", "pink", "teal", "indigo"]

    /// SF Symbol names stored in shopping_lists.icon.
    static let icons = ["cart", "basket", "fork.knife", "house", "gift", "pills", "pawprint", "leaf"]

    /// Spoken name of a color slug (VoiceOver).
    static func colorName(for slug: String) -> String {
        switch slug {
        case "red": "Rot"
        case "green": "Grün"
        case "orange": "Orange"
        case "purple": "Lila"
        case "pink": "Pink"
        case "teal": "Türkis"
        case "indigo": "Indigo"
        default: "Blau"
        }
    }

    /// Spoken name of a list symbol (VoiceOver).
    static func iconName(for symbol: String) -> String {
        switch symbol {
        case "cart": "Einkaufswagen"
        case "basket": "Korb"
        case "fork.knife": "Besteck"
        case "house": "Haus"
        case "gift": "Geschenk"
        case "pills": "Medikamente"
        case "pawprint": "Pfote"
        case "leaf": "Blatt"
        default: symbol
        }
    }
}

/// White text on the system green is ~2.2:1 in light mode. This darker green
/// keeps white caption text above 4.5:1 in both appearances.
extension Color {
    static let offerBadge = Color(red: 0.0, green: 0.45, blue: 0.2)
}

extension Color {
    init(listSlug: String) {
        switch listSlug {
        case "red": self = .red
        case "green": self = .green
        case "orange": self = .orange
        case "purple": self = .purple
        case "pink": self = .pink
        case "teal": self = .teal
        case "indigo": self = .indigo
        default: self = .blue
        }
    }
}

/// Formats cents as a localized Euro amount, e.g. 249 -> "2,49 €".
func euroString(cents: Int) -> String {
    (Decimal(cents) / 100).formatted(.currency(code: "EUR"))
}

/// Largest price the database accepts (`price_cents` is a 32-bit integer).
let maxPriceCents = Int(Int32.max)

/// Converts a user-entered Euro amount to cents. Returns nil for negative,
/// non-finite, or too-large values instead of trapping on overflow.
func cents(fromEuros euros: Double) -> Int? {
    let rounded = (euros * 100).rounded()
    guard rounded.isFinite, let value = Int(exactly: rounded), (0...maxPriceCents).contains(value) else {
        return nil
    }
    return value
}
