//
//  PriceWatchTests.swift
//  PriceWatchTests
//
//  Created by Nico Bro on 22.02.24.
//

import XCTest
@testable import PriceWatch

final class PriceWatchTests: XCTestCase {

    // MARK: - cents(fromEuros:)

    func testCentsFromEurosRoundsNormalPrices() {
        XCTAssertEqual(cents(fromEuros: 2.49), 249)
        XCTAssertEqual(cents(fromEuros: 0), 0)
        XCTAssertEqual(cents(fromEuros: 0.005), 1)
    }

    func testCentsFromEurosRejectsOutOfRangeValuesInsteadOfTrapping() {
        XCTAssertNil(cents(fromEuros: -1))
        XCTAssertNil(cents(fromEuros: 1e300))
        XCTAssertNil(cents(fromEuros: .infinity))
        XCTAssertNil(cents(fromEuros: .nan))
        // Just above the 32-bit integer column limit.
        XCTAssertNil(cents(fromEuros: Double(Int32.max) / 100 + 1))
        XCTAssertEqual(cents(fromEuros: Double(Int32.max) / 100), Int(Int32.max))
    }

    // MARK: - Dates

    func testGermanDateStringKeepsGregorianDayAndMonth() {
        XCTAssertEqual(germanDateString(sqlDate: "2026-07-13"), "13.07.")
        XCTAssertEqual(germanDateString(sqlDate: "2026-12-31"), "31.12.")
        XCTAssertEqual(germanDateString(sqlDate: "kaputt"), "")
    }

    func testSqlDateTodayUsesGivenTimeZone() {
        // 2026-07-13 23:30 UTC is already the 14th in Berlin.
        let instant = Date(timeIntervalSince1970: 1_783_985_400)
        XCTAssertEqual(sqlDateToday(now: instant, timeZone: TimeZone(identifier: "UTC")!), "2026-07-13")
        XCTAssertEqual(sqlDateToday(now: instant, timeZone: TimeZone(identifier: "Europe/Berlin")!), "2026-07-14")
    }

    // MARK: - Config

    func testValidatedSupabaseURL() {
        XCTAssertNotNil(validatedSupabaseURL("https://abc.supabase.co"))
        XCTAssertNil(validatedSupabaseURL("abc.supabase.co"))
        XCTAssertNil(validatedSupabaseURL("http://abc.supabase.co"))
        XCTAssertNil(validatedSupabaseURL("https://"))
        XCTAssertNil(validatedSupabaseURL(""))
    }

    // MARK: - GSA Models

    func testGSAOfferDecodingAndBestPrice() throws {
        let json = """
        {
            "id": 40596347,
            "report_count": 0,
            "chain": "netto-md",
            "chain_name": "Netto Marken-Discount",
            "title": "Paulaner Spezi",
            "brand": "Paulaner",
            "price_cents": 69,
            "regular_price_cents": 99,
            "discount_percent": 30.3,
            "app_price_cents": 59,
            "valid_from": "2026-12-07",
            "valid_to": "2026-12-12",
            "unit_price": { "cents": 209, "eur": 2.09, "per": "l" },
            "location": { "status": "near", "distance_km": 2.8, "store": null }
        }
        """
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let offer = try decoder.decode(GSAOffer.self, from: Data(json.utf8))

        XCTAssertEqual(offer.chainName, "Netto Marken-Discount")
        XCTAssertEqual(offer.bestPriceCents, 59)
        XCTAssertEqual(offer.formattedDiscount, "−30%")
        XCTAssertEqual(offer.validityLabel, "bis 12.12.")
        XCTAssertEqual(offer.location?.badgeText, "2,8 km")
    }

    // MARK: - Primary List Resolution

    func testResolvePrimaryListPrefersPreferredThenWocheneinkaufThenFirst() {
        let now = Date()
        let owner = UUID()
        let hardware = ShoppingList(id: UUID(), ownerId: owner, name: "Baumarkt", color: "blue", icon: "house", createdAt: now, updatedAt: now)
        let weekly = ShoppingList(id: UUID(), ownerId: owner, name: "Wocheneinkauf", color: "green", icon: "cart", createdAt: now, updatedAt: now)
        let party = ShoppingList(id: UUID(), ownerId: owner, name: "Party", color: "orange", icon: "gift", createdAt: now, updatedAt: now)

        XCTAssertNil(ShoppingListRepository.resolvePrimaryList(in: [], preferredId: nil))
        XCTAssertEqual(ShoppingListRepository.resolvePrimaryList(in: [hardware, weekly, party], preferredId: nil)?.id, weekly.id)
        XCTAssertEqual(ShoppingListRepository.resolvePrimaryList(in: [hardware, weekly, party], preferredId: party.id)?.id, party.id)
        XCTAssertEqual(ShoppingListRepository.resolvePrimaryList(in: [hardware, weekly, party], preferredId: UUID())?.id, weekly.id)
        XCTAssertEqual(ShoppingListRepository.resolvePrimaryList(in: [hardware, party], preferredId: nil)?.id, hardware.id)
    }
}
