//
//  Offer.swift
//  PriceWatch
//

import Foundation

/// A current retail offer, written by the ingestion worker (Phase 2).
/// valid_from/valid_until are plain SQL dates ("2026-07-13"), which the
/// Supabase date decoder does not parse — kept as strings and formatted
/// for display via `germanDateString`.
struct Offer: Identifiable, Codable, Hashable {
    let id: UUID
    var retailer: String
    var name: String
    var priceCents: Int
    var regularPriceCents: Int?
    var unit: String?
    var validFrom: String
    var validUntil: String
}

/// One row of the match_offers() RPC: best current offer for a queried
/// list-item name.
struct OfferMatch: Codable, Hashable {
    var queryName: String
    var offerId: UUID
    var retailer: String
    var offerName: String
    var priceCents: Int
    var unit: String?
    var validUntil: String
    var similarity: Double
}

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
