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

    // MARK: - Ingredients and amounts

    func testIngredientLines() {
        func check(_ line: String, _ amount: Double?, _ unit: String?, _ name: String, line at: UInt = #line) {
            let read = Ingredient(parsing: line)
            XCTAssertEqual(read.amount, amount, line, line: at)
            XCTAssertEqual(read.unit, unit, line, line: at)
            XCTAssertEqual(read.name, name, line, line: at)
        }
        check("200 g Mehl", 200, "g", "Mehl")
        check("200g Mehl", 200, "g", "Mehl")
        check("1 ½ TL Salz", 1.5, "TL", "Salz")
        check("1/2 Zitrone", 0.5, nil, "Zitrone")
        check("2-3 Eier", 3, nil, "Eier")
        check("1,5 l Milch", 1.5, "l", "Milch")
        check("Pfeffer", nil, nil, "Pfeffer")
        check("7up", nil, nil, "7up")
        check("3,5% Milch", nil, nil, "3,5% Milch")
        check("2 Knoblauchzehe(n)", 2, "Zehen", "Knoblauch")
        XCTAssertEqual(Ingredient(name: "Zwiebel(n), gewürfelt").shoppingName, "Zwiebel")
        XCTAssertEqual(Ingredient(name: "Neutrales Öl zum Braten").shoppingName, "Neutrales Öl")
    }

    func testPacksCoverTheAmount() {
        XCTAssertEqual(Units.packs(quantity: 1.5, unit: "kg", packTotal: 500, packUnit: "g"), 3)
        XCTAssertEqual(Units.packs(quantity: 6, unit: nil, packTotal: 10, packUnit: "stk"), 1)
        XCTAssertEqual(Units.packs(quantity: 12, unit: nil, packTotal: 10, packUnit: "stk"), 2)
        XCTAssertEqual(Units.packs(quantity: 2, unit: "EL", packTotal: 250, packUnit: "g"), 1)
        XCTAssertEqual(Units.packs(quantity: nil, unit: nil, packTotal: 250, packUnit: "g"), 1)
        XCTAssertEqual(Units.packs(quantity: 2, unit: nil, packTotal: 250, packUnit: "g"), 2, "two packs of butter")
        XCTAssertEqual(Units.packs(quantity: 3, unit: nil, packTotal: 1000, packUnit: "g", pieceGrams: 120), 1, "three carrots")
        XCTAssertEqual(Units.packs(quantity: 6, unit: nil, packTotal: 250, packUnit: "g", pieceGrams: 100), 3, "six sausages")
    }

    func testAmountsAddUp() {
        let kilo = Units.sum((800, "g"), (0.5, "kg"))
        XCTAssertEqual(kilo?.0 ?? 0, 1.3, accuracy: 0.0001)
        XCTAssertEqual(kilo?.1, "kg")
        XCTAssertNil(Units.sum((1, "Bund"), (200, "g")).flatMap { $0 })
    }

    // MARK: - Kinds of products

    func testRecognisesCategories() {
        for (name, kind) in [("Tomaten", GroceryCategory.recognise("Tomate").category), ("Bio Bananen", GroceryCategory.recognise("Banane").category)] {
            XCTAssertEqual(GroceryCategory.recognise(name).category, kind, name)
        }
        XCTAssertEqual(GroceryCategory.recognise("Neutrales Öl zum Braten").category, .backen)
        XCTAssertEqual(GroceryCategory.recognise("passierte Tomaten").category, .vorrat)
        XCTAssertEqual(GroceryCategory.recognise("Tomaten").category, .gemuese)
        XCTAssertNotEqual(GroceryCategory.recognise("Tomaten").category, GroceryCategory.recognise("Toilettenpapier").category)
        XCTAssertNotEqual(GroceryCategory.recognise("Milch").category, GroceryCategory.recognise("Zahnpasta").category)
    }

    // MARK: - Prices

    private func price(_ chain: String, _ cents: Int, unit: Int, regular: Int? = nil, offer: Bool = false, upcoming: Bool = false, km: Double? = 2) -> GSAPriceRow {
        GSAPriceRow(chain: chain, chainName: chain, name: nil, priceCents: cents, regularPriceCents: regular, unitPrice: GSAUnitPrice(cents: unit, per: "l"),
                    store: nil, distanceKm: km, url: nil,
                    offer: offer ? GSARowOffer(id: 1, validFrom: "2026-12-28", validTo: "2027-01-02", conditions: nil, appPriceCents: nil) : nil,
                    upcoming: upcoming, stale: false)
    }

    func testBestMatchPicksCheapestAllowedShop() throws {
        let size = GSASizePrices(key: "1l", label: "1 l", total: 1000, unit: "ml", kind: nil, priceCents: nil,
                                 rows: [price("rewe", 129, unit: 129), price("lidl", 89, unit: 89, regular: 119, offer: true),
                                        price("aldi", 69, unit: 69, offer: true, upcoming: true), price("flink", 50, unit: 50, km: nil)],
                                 next: nil, history: nil)
        let product = GSAFamilyPrices(key: "milch", name: "Milch", brand: nil, category: nil, picture: nil, sizes: [size])
        let region = GSARegion(zip: "85567", radiusKm: 25, chains: [], appPrices: false, delivery: false)
        let best = try XCTUnwrap(GSAClient.bestMatch(itemId: UUID(), in: product, size: nil, store: nil, region: region))
        XCTAssertEqual(best.chain, "lidl")
        XCTAssertEqual(best.savingsCents, 30)
        XCTAssertEqual(best.discountPercent, 25)
        XCTAssertEqual(best.upcoming?.cents, 69)
        XCTAssertEqual(GSAClient.bestMatch(itemId: UUID(), in: product, size: nil, store: "rewe", region: region)?.priceCents, 129)
        XCTAssertNil(GSAClient.bestMatch(itemId: UUID(), in: product, size: nil, store: "edeka", region: region))
    }

    func testPriceHistoryRisesAgainAfterAnOffer() {
        let history = [GSAChainHistory(chain: "a", chainName: nil, points: [
            GSAPricePoint(from: "2026-11-01", to: "2026-11-30", cents: 200, offer: false),
            GSAPricePoint(from: "2026-11-10", to: "2026-11-15", cents: 150, offer: true),
        ])]
        XCTAssertEqual(PriceHistory.points(history).map(\.euros), [2, 1.5, 1.5, 2, 2])
    }

    func testNextOfferIsOnlyShownIfWaitingPays() {
        func match(_ cents: Int, offer: Bool) -> ItemMatch {
            ItemMatch(itemId: UUID(), key: "k", name: "n", category: nil, picture: nil, chain: "lidl", chainName: "Lidl", distanceKm: nil, sizeLabel: nil,
                      sizeTotal: nil, sizeUnit: nil, priceCents: cents, unitPrice: nil, isOffer: offer, regularCents: nil, validTo: nil, upcoming: nil,
                      next: GSANextOffer(announced: true, from: "2027-01-08", to: nil, cents: 349, chance: nil, chain: "lidl"))
        }
        XCTAssertNil(match(329, offer: false).outlookLabel)
        XCTAssertNotNil(match(499, offer: false).outlookLabel)
        XCTAssertNotNil(match(329, offer: true).outlookLabel)
    }

    // MARK: - Recipes

    func testRecipeFromWebPage() throws {
        let html = """
        <html><script type="application/ld+json">{"@context":"https://schema.org","@graph":[{"@type":"WebPage"},{"@type":["Recipe"],
        "name":"Pfannkuchen &amp; Apfel","recipeYield":["4 Portionen"],"prepTime":"PT10M","cookTime":"PT1H5M","image":[{"@type":"ImageObject","url":"https://example.com/a.jpg"}],
        "recipeIngredient":["250 g Mehl","3 Eier"],"recipeInstructions":[{"@type":"HowToSection","itemListElement":[{"@type":"HowToStep","text":"Schritt 1 : Rühren."},{"@type":"HowToStep","text":"Backen."}]}]}]}</script></html>
        """
        let recipe = try XCTUnwrap(RecipeImporter.parse(html: html))
        XCTAssertEqual(recipe.title, "Pfannkuchen & Apfel")
        XCTAssertEqual(recipe.servings, 4)
        XCTAssertEqual(recipe.prepMinutes, 10)
        XCTAssertEqual(recipe.cookMinutes, 65)
        XCTAssertEqual(recipe.imageURL, "https://example.com/a.jpg")
        XCTAssertEqual(recipe.ingredients.map(\.name), ["Mehl", "Eier"])
        XCTAssertEqual(recipe.steps, ["Rühren.", "Backen."])
        XCTAssertNil(RecipeImporter.parse(html: "<html><p>Hallo</p></html>"))
        let bare = #"<meta property="og:image" content="https://example.com/b.jpg?a=1&amp;b=2"><script type="application/ld+json">{"@type":"Recipe","name":"X","recipeIngredient":["1 Ei"]}</script>"#
        XCTAssertEqual(RecipeImporter.parse(html: bare)?.imageURL, "https://example.com/b.jpg?a=1&b=2")
    }

    func testRecipeDurationRejectsHugeNumbers() {
        XCTAssertEqual(RecipeImporter.minutes("PT1H30M"), 90)
        XCTAssertEqual(RecipeImporter.minutes("P1DT2H"), 1560)
        XCTAssertNil(RecipeImporter.minutes("PT9223372036854775807H"))
        XCTAssertNil(RecipeImporter.minutes("P9223372036854775807D"))
        XCTAssertNil(RecipeImporter.minutes("PT99999999999999999999M"))
    }

    func testRecipeFromText() throws {
        let recipe = try XCTUnwrap(RecipeImporter.parse(text: "Rührei\nZutaten:\n4 Eier\n1 Prise Salz\nZubereitung:\nEier verquirlen.\nBraten."))
        XCTAssertEqual(recipe.title, "Rührei")
        XCTAssertEqual(recipe.ingredients.count, 2)
        XCTAssertEqual(recipe.steps.count, 2)
    }

    // MARK: - Barcodes and invitations

    func testBarcodeCheckDigit() {
        XCTAssertTrue(BarcodeLookup.isValid("4006381333931"))
        XCTAssertTrue(BarcodeLookup.isValid("96385074"))
        XCTAssertFalse(BarcodeLookup.isValid("4006381333932"))
        XCTAssertFalse(BarcodeLookup.isValid("12"))
    }

    func testInvitationCodes() {
        XCTAssertEqual(InviteLink.code(in: "pricewatch://liste?code=ABCDEFGH23"), "ABCDEFGH23")
        XCTAssertEqual(InviteLink.code(in: " abcde fgh23 "), "ABCDEFGH23")
        XCTAssertNil(InviteLink.code(in: "ABC"))
        XCTAssertEqual(InviteLink.code(in: InviteLink.url(code: "ABCDEFGH23").absoluteString), "ABCDEFGH23")
    }

    // MARK: - Kitchen

    @MainActor
    func testKitchenKeepsWhatWasSaved() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let store = KitchenStore(file: file)
        store.remember(ItemDraft(name: "Milch"))
        store.toggleFavorite(ItemDraft(name: "Brot"))
        var recipe = Recipe()
        recipe.title = "Suppe"
        recipe.ingredients = [Ingredient(amount: 200, unit: "g", name: "Linsen, rot")]
        store.save(recipe)
        store.save(PlannedMeal(day: "2026-12-30", slot: .dinner, recipeId: recipe.id, title: "Suppe", times: 2))

        let again = KitchenStore(file: file)
        XCTAssertEqual(again.favorites.map(\.draft.name), ["Brot"])
        XCTAssertTrue(again.recents.contains { $0.draft.name == "Milch" })
        XCTAssertEqual(again.recipes.first?.title, "Suppe")
        XCTAssertEqual(again.meals(on: "2026-12-30").first?.times, 2)
        let drafts = KitchenStore.drafts(for: recipe, times: 3)
        XCTAssertEqual(drafts.first?.name, "Linsen")
        XCTAssertEqual(drafts.first?.quantity, 600)
    }

    func testWeekStartsOnMonday() {
        let wednesday = Date(timeIntervalSince1970: 1_798_632_000)  // 2026-12-30 12:00 UTC
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let days = Week.days(offset: 0, now: wednesday, calendar: calendar).map { sqlDateToday(now: $0, timeZone: calendar.timeZone) }
        XCTAssertEqual(days.first, "2026-12-28")
        XCTAssertEqual(days.last, "2027-01-03")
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
