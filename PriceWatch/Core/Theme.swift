//
//  Theme.swift
//  PriceWatch
//
//  "Warm Market Precision" design system: adaptive warm paper & slate surfaces,
//  Forest Emerald primary accent, Deal Vermilion strictly for active offers/drops,
//  and German supermarket chain badges.
//

import SwiftUI

// MARK: - Design Tokens

extension Color {
    /// Warm paper canvas in light mode, deep slate in dark mode.
    static let pwCanvas = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.06, green: 0.07, blue: 0.09, alpha: 1)
            : UIColor(red: 0.965, green: 0.96, blue: 0.945, alpha: 1)
    })

    /// Elevated crisp card surface.
    static let pwSurface = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.11, green: 0.13, blue: 0.155, alpha: 1)
            : UIColor.white
    })

    /// Subtle tinted secondary container.
    static let pwSubtle = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.15, green: 0.175, blue: 0.21, alpha: 1)
            : UIColor(red: 0.935, green: 0.93, blue: 0.91, alpha: 1)
    })

    /// Hairline border that adapts cleanly across light and dark mode.
    static let pwBorder = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.white.withAlphaComponent(0.09)
            : UIColor.black.withAlphaComponent(0.07)
    })

    /// Signature Forest Emerald accent (>5.5:1 contrast with white text).
    static let pwEmerald = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.20, green: 0.78, blue: 0.49, alpha: 1)
            : UIColor(red: 0.08, green: 0.43, blue: 0.27, alpha: 1)
    })

    /// Soft tint behind emerald badges and active chips.
    static let pwEmeraldTint = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.20, green: 0.78, blue: 0.49, alpha: 0.18)
            : UIColor(red: 0.08, green: 0.43, blue: 0.27, alpha: 0.11)
    })

    /// Reserved strictly for active deals, discount percentages, and price drops.
    static let pwDeal = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.98, green: 0.42, blue: 0.34, alpha: 1)
            : UIColor(red: 0.78, green: 0.22, blue: 0.16, alpha: 1)
    })

    static let pwDealTint = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.98, green: 0.42, blue: 0.34, alpha: 0.18)
            : UIColor(red: 0.78, green: 0.22, blue: 0.16, alpha: 0.10)
    })

    /// Warm amber for App-Prices (Lidl Plus, Kaufland Card, PENNY App) & notices.
    static let pwAmber = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.96, green: 0.68, blue: 0.16, alpha: 1)
            : UIColor(red: 0.69, green: 0.37, blue: 0.03, alpha: 1)
    })

    static let pwAmberTint = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.96, green: 0.68, blue: 0.16, alpha: 0.18)
            : UIColor(red: 0.69, green: 0.37, blue: 0.03, alpha: 0.11)
    })

    /// Preserved alias with WCAG AA contrast for white caption text.
    static let offerBadge = Color(red: 0.08, green: 0.43, blue: 0.27)
}

// MARK: - German Supermarket Chain Styling

struct ChainStyle {
    let background: Color
    let foreground: Color
}

enum ChainBrand {
    static func shortName(for slug: String, fallback: String) -> String {
        switch slug.lowercased() {
        case "netto-md", "netto_md": return "Netto"
        case "netto-nord", "netto_nord": return "Netto"
        case "rewe": return "REWE"
        case "lidl": return "Lidl"
        case "aldi-sued", "aldi_sued": return "ALDI SÜD"
        case "aldi-nord", "aldi_nord": return "ALDI Nord"
        case "edeka": return "EDEKA"
        case "kaufland": return "Kaufland"
        case "penny": return "PENNY"
        case "globus": return "Globus"
        case "knuspr": return "Knuspr"
        case "dm": return "dm"
        case "rossmann": return "Rossmann"
        case "norma": return "NORMA"
        default:
            if fallback.lowercased().hasPrefix("rewe ") { return "REWE" }
            if fallback.lowercased().hasPrefix("edeka ") { return "EDEKA" }
            return fallback
        }
    }

    static func style(for slug: String) -> ChainStyle {
        switch slug.lowercased() {
        case "rewe":
            return ChainStyle(background: Color(red: 0.80, green: 0.08, blue: 0.12), foreground: .white)
        case "lidl":
            return ChainStyle(background: Color(red: 0.00, green: 0.31, blue: 0.64), foreground: Color(red: 1.0, green: 0.86, blue: 0.10))
        case "aldi-sued", "aldi_sued", "aldi":
            return ChainStyle(background: Color(red: 0.04, green: 0.24, blue: 0.56), foreground: .white)
        case "aldi-nord", "aldi_nord":
            return ChainStyle(background: Color(red: 0.00, green: 0.36, blue: 0.68), foreground: .white)
        case "edeka":
            return ChainStyle(background: Color(red: 0.05, green: 0.34, blue: 0.64), foreground: Color(red: 1.0, green: 0.88, blue: 0.15))
        case "kaufland":
            return ChainStyle(background: Color(red: 0.82, green: 0.07, blue: 0.14), foreground: .white)
        case "penny":
            return ChainStyle(background: Color(red: 0.72, green: 0.07, blue: 0.11), foreground: .white)
        case "netto-md", "netto_md", "netto":
            return ChainStyle(background: Color(red: 0.95, green: 0.78, blue: 0.05), foreground: Color(red: 0.72, green: 0.07, blue: 0.07))
        case "dm":
            return ChainStyle(background: Color(red: 0.16, green: 0.20, blue: 0.48), foreground: .white)
        case "rossmann":
            return ChainStyle(background: Color(red: 0.76, green: 0.06, blue: 0.18), foreground: .white)
        case "globus":
            return ChainStyle(background: Color(red: 0.86, green: 0.42, blue: 0.05), foreground: .white)
        case "knuspr":
            return ChainStyle(background: Color(red: 0.13, green: 0.52, blue: 0.24), foreground: .white)
        case "norma":
            return ChainStyle(background: Color(red: 0.84, green: 0.36, blue: 0.05), foreground: .white)
        default:
            return ChainStyle(background: Color.pwSubtle, foreground: Color.primary)
        }
    }
}

struct ChainBadge: View {
    let slug: String
    let name: String

    var body: some View {
        let style = ChainBrand.style(for: slug)
        Text(name)
            .font(.caption2.weight(.bold))
            .foregroundStyle(style.foreground)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(style.background, in: Capsule())
            .lineLimit(1)
    }
}

// MARK: - List Styling Options

enum ListStyleOptions {
    /// Color slugs stored in shopping_lists.color.
    static let colorSlugs = ["green", "blue", "orange", "red", "purple", "teal", "pink", "indigo"]

    /// SF Symbol names stored in shopping_lists.icon.
    static let icons = ["cart", "basket", "fork.knife", "house", "leaf", "gift", "pills", "pawprint"]

    /// Spoken name of a color slug (VoiceOver).
    static func colorName(for slug: String) -> String {
        switch slug {
        case "red": "Rot"
        case "green": "Smaragd"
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

extension Color {
    init(listSlug: String) {
        switch listSlug {
        case "red": self = Color(red: 0.78, green: 0.22, blue: 0.16)
        case "green": self = .pwEmerald
        case "orange": self = Color(red: 0.84, green: 0.44, blue: 0.08)
        case "purple": self = Color(red: 0.45, green: 0.27, blue: 0.72)
        case "pink": self = Color(red: 0.78, green: 0.22, blue: 0.48)
        case "teal": self = Color(red: 0.07, green: 0.49, blue: 0.52)
        case "indigo": self = Color(red: 0.24, green: 0.30, blue: 0.74)
        default: self = Color(red: 0.13, green: 0.42, blue: 0.76)
        }
    }
}

// MARK: - Price Helpers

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
