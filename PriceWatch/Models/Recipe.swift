//
//  Recipe.swift
//  PriceWatch
//
//  Recipes, their ingredients, and planned meals.
//

import Foundation

struct Ingredient: Identifiable, Codable, Hashable {
    var id = UUID()
    var amount: Double?
    var unit: String?
    var name: String

    init(amount: Double? = nil, unit: String? = nil, name: String) {
        self.amount = amount
        self.unit = unit
        self.name = name
    }

    /// Reads a line such as "200 g Mehl", "1 ½ TL Salz", "2-3 Eier" or "etwas Pfeffer".
    /// A range counts with its upper end, so nothing is missing when cooking.
    init(parsing line: String) {
        var rest = line.replacingOccurrences(of: "\u{00a0}", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "•-–*▢☐ "))
        let original = rest
        for word in ["ca. ", "ca ", "etwa ", "circa "] where rest.lowercased().hasPrefix(word) {
            rest = String(rest.dropFirst(word.count))
        }

        var amount: Double?
        if let first = Self.takeNumber(&rest) {
            amount = first
            let afterFirst = rest
            let trimmed = rest.trimmingCharacters(in: .whitespaces)
            if let dash = trimmed.first, "-–—".contains(dash) {
                rest = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
                if let second = Self.takeNumber(&rest) { amount = second } else { rest = afterFirst }
            } else if trimmed.lowercased().hasPrefix("bis ") {
                rest = String(trimmed.dropFirst(4))
                if let second = Self.takeNumber(&rest) { amount = second } else { rest = afterFirst }
            }
        }

        var unit: String?
        let attached = rest.first.map { !$0.isWhitespace } ?? false
        rest = rest.trimmingCharacters(in: .whitespaces)
        if amount != nil {
            let word = rest.prefix { !$0.isWhitespace }
            let plain = word.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".()"))
            if let known = Self.units[plain], word.count < rest.count {
                unit = known.isEmpty ? nil : known
                rest = String(rest.dropFirst(word.count)).trimmingCharacters(in: .whitespaces)
            } else if attached {  // "7up", "3,5% Milch": part of the name
                self.init(name: original)
                return
            }
        }
        if unit == nil, amount != nil, let clove = rest.range(of: "knoblauchzehe(\\(n\\)|n)?", options: [.regularExpression, .caseInsensitive]) {
            unit = "Zehen"
            rest.replaceSubrange(clove, with: "Knoblauch")
        }
        self.init(amount: amount, unit: unit, name: rest.isEmpty ? original : rest)
        if rest.isEmpty { self.amount = nil }
    }

    private static let fractions: [Character: Double] = [
        "½": 0.5, "¼": 0.25, "¾": 0.75, "⅓": 1.0 / 3, "⅔": 2.0 / 3, "⅛": 0.125, "⅜": 0.375, "⅝": 0.625, "⅞": 0.875, "⅕": 0.2,
    ]

    private static let units: [String: String] = [
        "g": "g", "gr": "g", "gramm": "g", "kg": "kg", "kilo": "kg", "ml": "ml", "cl": "cl", "dl": "dl", "l": "l", "liter": "l",
        "el": "EL", "esslöffel": "EL", "tl": "TL", "teelöffel": "TL", "prise": "Prise", "prisen": "Prise", "prise(n)": "Prise", "msp": "Msp.",
        "bund": "Bund", "zehe": "Zehen", "zehen": "Zehen", "zehe(n": "Zehen", "dose": "Dose", "dosen": "Dose", "dose(n": "Dose", "glas": "Glas", "gläser": "Glas",
        "packung": "Packung", "packungen": "Packung", "pck": "Packung", "pkg": "Packung", "pkt": "Packung", "päckchen": "Packung", "pack": "Packung", "packung(en": "Packung",
        "becher": "Becher", "flasche": "Flasche", "flaschen": "Flasche", "kasten": "Kasten", "kästen": "Kasten", "beutel": "Beutel", "tüte": "Tüte", "netz": "Netz",
        "scheibe": "Scheiben", "scheiben": "Scheiben", "stück": "", "stk": "", "x": "", "×": "", "tasse": "Tasse", "tassen": "Tasse",
        "handvoll": "Handvoll", "stange": "Stange", "stangen": "Stange", "zweig": "Zweig", "zweige": "Zweig", "blatt": "Blatt", "würfel": "Würfel", "kopf": "Kopf",
    ]

    /// Takes a leading number ("1", "1,5", "1/2", "½", "1 ½") off the text.
    private static func takeNumber(_ text: inout String) -> Double? {
        var rest = Substring(text).drop { $0 == " " }
        func digits() -> Double? {
            let part = rest.prefix { $0.isASCII && ($0.isNumber || $0 == "," || $0 == ".") }
            guard let first = part.first, first.isNumber else { return nil }
            let number = part.last!.isNumber ? part : part.dropLast()
            guard let value = Double(number.replacingOccurrences(of: ",", with: ".")) else { return nil }
            rest = rest.dropFirst(number.count)
            return value
        }
        var value = digits()
        if let whole = value, rest.first == "/" {
            let saved = rest
            rest = rest.dropFirst()
            if let below = digits(), below > 0 { value = whole / below } else { rest = saved }
        } else {
            let saved = rest
            if value != nil { rest = rest.drop { $0 == " " } }
            if let first = rest.first, let part = fractions[first] {
                value = (value ?? 0) + part
                rest = rest.dropFirst()
            } else if let whole = value, let top = digits(), rest.first == "/" {
                rest = rest.dropFirst()
                if let below = digits(), below > 0 { value = whole + top / below } else { rest = saved }
            } else {
                rest = saved
            }
        }
        guard let value, value.isFinite, value > 0, value < 1_000_000 else { return nil }
        text = String(rest)
        return value
    }

    func amountLabel(times factor: Double = 1) -> String? {
        guard let amount else { return unit }
        let value = (amount * factor).formatted(.number.precision(.fractionLength(0...2)))
        return unit.map { "\(value) \($0)" } ?? value
    }

    /// "Zwiebel(n), gewürfelt" belongs on the list as "Zwiebel".
    var shoppingName: String {
        var out = name
        while let open = out.firstIndex(of: "("), let close = out[open...].firstIndex(of: ")") {
            out.removeSubrange(open...close)
        }
        out = String(out.split(separator: ",").first ?? Substring(out))
        out = GroceryCategory.withoutPurpose(out)
        out = out.split(separator: " ").joined(separator: " ")
        return out.isEmpty ? name : out
    }
}

struct Recipe: Identifiable, Codable, Hashable {
    var id = UUID()
    var title = ""
    var imageURL: String?
    var sourceURL: String?
    var servings = 4
    var prepMinutes: Int?
    var cookMinutes: Int?
    var ingredients: [Ingredient] = []
    var steps: [String] = []
    var notes = ""
    /// 0 = not rated yet.
    var rating = 0
    var createdAt = Date()

    var totalMinutes: Int? {
        let total = (prepMinutes ?? 0) + (cookMinutes ?? 0)
        return total > 0 ? total : nil
    }

    var ambient: Ambient { Ambient.seeded(title.isEmpty ? "Rezept" : title) }

    var shareText: String {
        var lines = [title, ""]
        lines += ingredients.map { [$0.amountLabel(), $0.name].compactMap { $0 }.joined(separator: " ") }
        lines += [""] + steps.enumerated().map { "\($0.offset + 1). \($0.element)" }
        if let sourceURL { lines += ["", sourceURL] }
        return lines.joined(separator: "\n")
    }
}

func minutesLabel(_ minutes: Int) -> String {
    minutes < 60 ? "\(minutes) min" : (minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min")
}

enum MealSlot: String, Codable, CaseIterable, Identifiable {
    case breakfast, lunch, dinner

    var id: String { rawValue }

    var title: String {
        switch self {
        case .breakfast: "Frühstück"
        case .lunch: "Mittag"
        case .dinner: "Abend"
        }
    }
}

struct PlannedMeal: Identifiable, Codable, Hashable {
    var id = UUID()
    /// Calendar day "2026-12-30"; a meal belongs to a day, not to a moment.
    var day: String
    var slot: MealSlot
    var recipeId: UUID?
    var title: String
    var times = 1
}
