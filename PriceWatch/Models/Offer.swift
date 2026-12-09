//
//  Offer.swift
//  PriceWatch
//
//  Domain models for live German Supermarket API (GSA) offers, listings,
//  stores, postcode metadata, and batch shopping-list price matches.
//

import Foundation

// MARK: - Shared GSA Primitives

struct GSAUnitPrice: Codable, Hashable {
    let cents: Int
    let eur: Double?
    let per: String

    var formatted: String {
        "\(euroString(cents: cents)) / \(per)"
    }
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
        let parts = [street, [zip, city].compactMap { $0 }.joined(separator: " ")]
            .compactMap { $0?.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}

struct GSALocation: Codable, Hashable {
    let status: String
    let distanceKm: Double?
    let store: GSAStore?

    var badgeText: String? {
        if let km = distanceKm {
            return String(format: "%.1f km", km).replacingOccurrences(of: ".", with: ",")
        }
        switch status {
        case "online": return "Online"
        default: return nil
        }
    }
}

// MARK: - Offers

struct GSAOffer: Identifiable, Codable, Hashable {
    let id: Int
    let reportCount: Int?
    let chain: String
    let chainName: String
    let title: String
    let brand: String?
    let description: String?
    let priceCents: Int?
    let eur: Double?
    let regularPriceCents: Int?
    let regularEur: Double?
    let discountPercent: Double?
    let basePrice: String?
    let quantity: String?
    let conditions: String?
    let requiresApp: Bool?
    let appPriceCents: Int?
    let appEur: Double?
    let category: String?
    let validFrom: String?
    let validTo: String?
    let imageUrl: String?
    let listingId: Int?
    let productId: Int?
    let source: String?
    let unitPrice: GSAUnitPrice?
    let location: GSALocation?

    /// Lowest available price in cents (considers app/loyalty card price).
    var bestPriceCents: Int? {
        switch (priceCents, appPriceCents) {
        case let (p?, a?): return min(p, a)
        case let (p?, nil): return p
        case let (nil, a?): return a
        case (nil, nil): return nil
        }
    }

    var formattedDiscount: String? {
        guard let d = discountPercent, d >= 1 else { return nil }
        return "−\(Int(d.rounded()))%"
    }

    var unitPriceLabel: String? {
        if let unitPrice { return unitPrice.formatted }
        if let basePrice, !basePrice.isEmpty { return basePrice }
        return nil
    }

    var validityLabel: String? {
        guard let validTo else { return nil }
        let formatted = germanDateString(sqlDate: validTo)
        return formatted.isEmpty ? nil : "bis \(formatted)"
    }
}

struct GSAOffersResponse: Codable {
    let validOn: String?
    let count: Int
    let items: [GSAOffer]
    let place: GSAPlace?
}

// MARK: - Product Listings & Price Comparison

struct GSAListingPrice: Codable, Hashable {
    let id: Int?
    let priceCents: Int
    let eur: Double?
    let regularPriceCents: Int?
    let storeName: String?
    let storeCity: String?
    let source: String?
    let unitPrice: GSAUnitPrice?
    let store: GSAStore?
}

struct GSAListing: Identifiable, Codable, Hashable {
    let id: Int
    let chain: String
    let chainName: String
    let gtin: String?
    let productId: Int?
    let name: String
    let brand: String?
    let quantity: Double?
    let unit: String?
    let category: String?
    let url: String?
    let imageUrl: String?
    let price: GSAListingPrice?
    let location: GSALocation?

    var packSizeLabel: String? {
        guard let quantity, let unit, !unit.isEmpty else { return unit }
        return "\(quantity.formatted()) \(unit)"
    }
}

struct GSASearchResponse: Codable {
    let query: String
    let count: Int
    let items: [GSAListing]?
    let place: GSAPlace?
}

struct GSAPriceEntry: Identifiable, Codable, Hashable {
    let priceId: Int
    let listingId: Int
    let chain: String
    let chainName: String
    let name: String
    let url: String?
    let quantity: Double?
    let unit: String?
    let priceCents: Int
    let regularPriceCents: Int?
    let unitPrice: GSAUnitPrice?
    let distanceKm: Double?
    let status: String?
    let source: String?
    let store: GSAStore?

    var id: Int { priceId }
}

struct GSAPricesResponse: Codable {
    let count: Int
    let prices: [GSAPriceEntry]
}

// MARK: - Chains & Postcodes

struct GSAChain: Identifiable, Codable, Hashable {
    let slug: String
    let name: String
    let companyGroup: String?
    let chainType: String?
    let storeCount: Int?

    var id: String { slug }
}

struct GSAPlace: Codable, Hashable {
    let zip: String
    let place: String
    let state: String?
    let radiusKm: Double?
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
    let state: String?
    let radiusKm: Double
    let chains: [GSANearChain]
}

// MARK: - Batch Shopping-List Match

struct GSAShoppingMatchRequestItem: Encodable {
    let id: String
    let name: String
    let targetPriceCents: Int?
    let currentPriceCents: Int?
}

struct GSAShoppingMatchRequest: Encodable {
    let items: [GSAShoppingMatchRequestItem]
    let zip: String?
    let radiusKm: Double
    let chains: [String]?
    let maxOffersPerItem: Int
}

struct GSAShoppingItemMatch: Codable, Hashable {
    let itemId: String
    let query: String
    let bestOffer: GSAOffer?
    let offers: [GSAOffer]
    let cheapestListing: GSAListing?
    let effectivePriceCents: Int?
    let isOnOffer: Bool
    let isCheaperThanTarget: Bool
    let savingsCents: Int?
    let dealFingerprint: String?

    /// True if this item should be highlighted as a deal (either an active offer or below saved price).
    var hasHighlightableDeal: Bool {
        bestOffer != nil || isCheaperThanTarget
    }

    var headlineChainName: String? {
        bestOffer?.chainName ?? cheapestListing?.chainName
    }

    var headlinePriceCents: Int? {
        bestOffer?.bestPriceCents ?? effectivePriceCents
    }
}

struct GSAShoppingMatchResponse: Codable {
    let checkedAt: String
    let count: Int
    let matches: [GSAShoppingItemMatch]
    let place: GSAPlace?
}

// MARK: - Auth Responses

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

// MARK: - Date Helpers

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
