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
}
