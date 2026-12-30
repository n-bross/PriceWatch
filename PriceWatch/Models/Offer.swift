//
//  Offer.swift
//  PriceWatch
//
//  Answers of the GSA price pages (/v1/families, /v1/families/prices, /v1/deals …)
//  and the result of comparing one shopping-list item with them.
//

import Foundation

struct GSAUnitPrice: Codable, Hashable {
    let cents: Int
    let per: String

    var formatted: String { "\(euroString(cents: cents))/\(per == "stk" ? "Stück" : per)" }
}

struct GSAStore: Codable, Hashable {
    let name: String?
    let street: String?
    let zip: String?
    let city: String?
    let lat: Double?
    let lon: Double?
    let website: String?
    let mapsUrl: String?

    var shortAddress: String? {
        let place = [zip, city].compactMap { $0 }.joined(separator: " ")
        let parts = [street ?? "", place].filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}

struct GSASize: Codable, Hashable {
    let key: String?
    let label: String?
    let total: Double?
    let unit: String?
}

// MARK: - Products

struct GSABest: Codable, Hashable {
    let size: GSASize?
    let offer: Bool?
    let priceCents: Int?
    let unitPrice: GSAUnitPrice?
    let chain: String?
    let chainName: String?
    let distanceKm: Double?
}

struct GSAFamily: Identifiable, Codable, Hashable {
    let key: String
    let name: String
    let picture: String?
    let sizes: [String]?
    let chains: [String]?
    let best: GSABest?
    let upcomingCount: Int?
    let brand: String?
    let category: String?

    var id: String { key }
}

struct GSAFamilySearch: Codable {
    let items: [GSAFamily]
    let total: Int?
}

struct GSARowOffer: Codable, Hashable {
    let id: Int?
    let validFrom: String?
    let validTo: String?
    let conditions: String?
    let appPriceCents: Int?
}

struct GSAPriceRow: Codable, Hashable {
    let chain: String
    let chainName: String
    let name: String?
    let priceCents: Int?
    let regularPriceCents: Int?
    let unitPrice: GSAUnitPrice?
    let store: GSAStore?
    let distanceKm: Double?
    let url: String?
    let offer: GSARowOffer?
    let upcoming: Bool?
    let stale: Bool?

    var isCurrent: Bool { priceCents != nil && upcoming != true && stale != true }
}

/// The most likely next offer of a pack size: announced in a leaflet or estimated from past offers.
struct GSANextOffer: Codable, Hashable {
    let announced: Bool?
    let from: String?
    let to: String?
    let cents: Int?
    let chance: Double?
    let chain: String?
}

struct GSAPricePoint: Codable, Hashable {
    let from: String
    let to: String
    let cents: Int
    let offer: Bool?
}

struct GSAChainHistory: Codable, Hashable {
    let chain: String
    let chainName: String?
    let points: [GSAPricePoint]
}

struct GSASizePrices: Codable, Hashable, Identifiable {
    let key: String
    let label: String
    let total: Double?
    let unit: String?
    let kind: String?
    let priceCents: Int?
    let rows: [GSAPriceRow]
    let next: GSANextOffer?
    let history: [GSAChainHistory]?

    var id: String { key + (kind ?? "") }

    /// "0,33 l Zero": variants of a product share their pack sizes.
    var title: String { [label, kind ?? ""].filter { !$0.isEmpty }.joined(separator: " ") }

    /// Cheapest current price; shops nearby before delivery services.
    func cheapest(at chain: String? = nil) -> GSAPriceRow? {
        rows.filter { $0.isCurrent && (chain == nil || $0.chain == chain) }.min { $0.priceCents! < $1.priceCents! }
    }

    /// What the pack costs without the offer: the shop's own normal price, otherwise the cheapest normal price around.
    func regularCents(for row: GSAPriceRow) -> Int? {
        row.regularPriceCents ?? rows.filter { $0.isCurrent && $0.offer == nil }.compactMap(\.priceCents).min()
    }
}

struct GSAFamilyPrices: Codable, Hashable {
    let key: String
    let name: String
    let brand: String?
    let category: String?
    let picture: String?
    let sizes: [GSASizePrices]
}

// MARK: - Deals, categories, places

struct GSADealOffer: Codable, Hashable {
    let id: Int?
    let chain: String
    let chainName: String
    let distanceKm: Double?
    let size: GSASize?
    let priceCents: Int?
    let regularPriceCents: Int?
    let unitPrice: GSAUnitPrice?
    let upcoming: Bool?
    let validFrom: String?
    let validTo: String?
}

struct GSADeal: Identifiable, Codable, Hashable {
    let key: String
    let name: String
    let offers: [GSADealOffer]
    let picture: String?
    let category: String?

    var id: String { key }
}

struct GSADealChain: Identifiable, Codable, Hashable {
    let slug: String
    let name: String
    let products: Int?

    var id: String { slug }
}

struct GSADeals: Codable {
    let items: [GSADeal]
    let chains: [GSADealChain]?
    let hasMore: Bool?
}

struct GSACategory: Identifiable, Codable, Hashable {
    let slug: String
    let name: String
    let products: Int?
    let picture: String?

    var id: String { slug }
}

struct GSACategories: Codable {
    let items: [GSACategory]
}

struct GSANearChain: Identifiable, Codable, Hashable {
    let slug: String
    let name: String
    let distanceKm: Double?
    let store: GSAStore?

    var id: String { slug }
}

struct GSAPostcodeInfo: Codable, Hashable {
    let zip: String
    let place: String
    let radiusKm: Double
    let chains: [GSANearChain]
}

// MARK: - Item match

struct UpcomingOffer: Codable, Hashable {
    let chainName: String
    let cents: Int
    let from: String?
    let to: String?
}

/// The cheapest way to buy one list item right now, and when it gets cheaper.
struct ItemMatch: Codable, Hashable {
    let itemId: UUID
    let key: String
    let name: String
    let category: String?
    let picture: String?
    let chain: String
    let chainName: String
    let distanceKm: Double?
    let sizeLabel: String?
    let sizeTotal: Double?
    let sizeUnit: String?
    let priceCents: Int
    let unitPrice: GSAUnitPrice?
    let isOffer: Bool
    let regularCents: Int?
    let validTo: String?
    let upcoming: UpcomingOffer?
    let next: GSANextOffer?

    var shopName: String { ChainBrand.shortName(for: chain, fallback: chainName) }

    /// Saved per package by the current offer.
    var savingsCents: Int {
        guard isOffer, let regularCents else { return 0 }
        return max(0, regularCents - priceCents)
    }

    var discountPercent: Int? {
        guard let regularCents, regularCents > 0, savingsCents > 0 else { return nil }
        return Int((Double(savingsCents) / Double(regularCents) * 100).rounded())
    }

    /// Identifies this very offer, so it is reported once only.
    var fingerprint: String { "\(key)|\(chain)|\(validTo ?? "")|\(priceCents)" }

    /// Number of packages needed for the amount on the list.
    func packs(for item: ListItem) -> Int {
        Units.packs(quantity: item.quantity, unit: item.unit, packTotal: sizeTotal, packUnit: sizeUnit, pieceGrams: pieceGrams)
    }

    /// Typical weight of one piece where a bare number means pieces: "3 Karotten" are not three bags.
    private var pieceGrams: Double? {
        guard let category else { return nil }
        if category.contains("wuerstchen") { return 100 }
        return category.hasPrefix("obst-gemuese") ? 120 : nil
    }

    /// One line about the next offer, e.g. "ab 07.01. bei Lidl für 7,49 €". Nil if waiting saves nothing.
    var outlookLabel: String? {
        if let upcoming {
            let from = upcoming.from.map { "ab \(germanDateString(sqlDate: $0)) " } ?? "bald "
            return "\(from)bei \(upcoming.chainName) für \(euroString(cents: upcoming.cents))"
        }
        guard let next, isOffer || (next.cents ?? .max) < priceCents else { return nil }
        return next.label
    }
}

extension GSANextOffer {
    var label: String? {
        guard let cents, let from else { return nil }
        let shop = chain.map { " bei \(ChainBrand.name(for: $0))" } ?? ""
        if announced == true {
            return "ab \(germanDateString(sqlDate: from))\(shop) für \(euroString(cents: cents))"
        }
        guard let chance, chance >= 0.2, let to else { return nil }
        return "\(Int((chance * 100).rounded())) % Chance bis \(germanDateString(sqlDate: to))\(shop), zuletzt \(euroString(cents: cents))"
    }
}

// MARK: - Units

enum Units {
    /// Converts to grams, millilitres or pieces; nil for amounts like "1 Prise".
    static func base(_ quantity: Double, _ unit: String?) -> (amount: Double, unit: String)? {
        switch unit?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". ")) {
        case "g", "gr", "gramm": (quantity, "g")
        case "kg", "kilo", "kilogramm": (quantity * 1000, "g")
        case "ml", "milliliter": (quantity, "ml")
        case "cl": (quantity * 10, "ml")
        case "dl": (quantity * 100, "ml")
        case "l", "liter": (quantity * 1000, "ml")
        case nil, "", "x", "×", "stück", "stk", "st", "stuck": (quantity, "stk")
        default: nil
        }
    }

    private static let spoonfuls: Set<String> = ["tl", "el", "prise", "prisen", "msp", "zehe", "zehen", "bund", "scheibe", "scheiben", "blatt", "blätter", "tropfen", "handvoll", "stängel", "zweig", "zweige", "tasse", "tassen", "schuss"]

    /// How many packages cover the wanted amount. Always at least one.
    static func packs(quantity: Double?, unit: String?, packTotal: Double?, packUnit: String?, pieceGrams: Double? = nil) -> Int {
        guard let quantity, quantity > 0, quantity < 10_000 * 100 else { return 1 }
        if let unit, spoonfuls.contains(unit.lowercased()) { return 1 }
        guard let wanted = base(quantity, unit) else {
            return max(1, Int(quantity.rounded(.up)))  // "2 Dosen", "3 Packungen"
        }
        if wanted.unit == "stk" {
            // "6 Eier" with a box of 10 is one box; "2 ×" of a 250 g pack are two packs.
            if packUnit == "stk", let packTotal, packTotal > 1, quantity > 2 || unit != nil {
                return max(1, Int((quantity / packTotal).rounded(.up)))
            }
            if packUnit == "g", let packTotal, packTotal > 0, let pieceGrams {
                return min(999, max(1, Int((quantity * pieceGrams / packTotal).rounded(.up))))
            }
            return min(999, max(1, Int(quantity.rounded(.up))))
        }
        guard packUnit == wanted.unit, let packTotal, packTotal > 0 else { return 1 }
        return min(999, max(1, Int((wanted.amount / packTotal - 0.001).rounded(.up))))
    }

    /// Adds two amounts; nil if the units don't go together.
    static func sum(_ a: (Double?, String?), _ b: (Double?, String?)) -> (Double?, String?)? {
        let unitA = a.1?.lowercased() ?? "", unitB = b.1?.lowercased() ?? ""
        if unitA == unitB {
            if a.0 == nil && b.0 == nil { return a }
            return ((a.0 ?? 1) + (b.0 ?? 1), a.1)
        }
        guard let qa = a.0, let qb = b.0, let x = base(qa, a.1), let y = base(qb, b.1), x.unit == y.unit, x.unit != "stk" else { return nil }
        let total = x.amount + y.amount
        return total >= 1000 ? (total / 1000, x.unit == "g" ? "kg" : "l") : (total, x.unit)
    }
}

// MARK: - Login answers

struct GSAAuthMe: Codable {
    let loginEnabled: Bool
    let user: String?
    let scopes: [String]
}

struct GSAAppExchangeResponse: Codable {
    let token: String
    let expiresIn: Int
    let user: String
    let email: String?
    let scopes: [String]
}

// MARK: - Dates

/// "2026-07-13" -> "13.07.", empty string if unparseable.
///
/// Both formatters use the Gregorian calendar and UTC so the date-only SQL
/// value keeps its day and month regardless of the device's calendar
/// (e.g. Hebrew or Islamic) and time zone.
func germanDateString(sqlDate: String) -> String {
    guard let date = sqlDateFormatter(format: "yyyy-MM-dd").date(from: sqlDate) else { return "" }
    return sqlDateFormatter(format: "dd.MM.").string(from: date)
}

/// Today's date as an SQL date string ("2026-07-13") in the device's time zone.
func sqlDateToday(now: Date = Date(), timeZone: TimeZone = .current) -> String {
    let formatter = sqlDateFormatter(format: "yyyy-MM-dd")
    formatter.timeZone = timeZone
    return formatter.string(from: now)
}

private func sqlDateFormatter(format: String) -> DateFormatter {
    let formatter = DateFormatter()
    formatter.dateFormat = format
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.timeZone = TimeZone(identifier: "UTC")
    return formatter
}
