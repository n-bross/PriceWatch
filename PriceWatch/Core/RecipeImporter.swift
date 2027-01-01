//
//  RecipeImporter.swift
//  PriceWatch
//
//  Reads recipes from web pages (schema.org data that recipe sites publish for search
//  engines) and from pasted text.
//

import Foundation

enum RecipeImportError: LocalizedError {
    case badAddress, noRecipe, unreachable(String)

    var errorDescription: String? {
        switch self {
        case .badAddress: "Das ist keine Webadresse."
        case .noRecipe: "Auf dieser Seite steht kein lesbares Rezept. Kopiere den Text und füge ihn unter „Text“ ein."
        case .unreachable(let reason): "Die Seite lässt sich nicht laden: \(reason)"
        }
    }
}

enum RecipeImporter {
    static func load(from address: String) async throws -> Recipe {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        // Sharing from other apps often adds text around the link.
        if let link = text.split(whereSeparator: \.isWhitespace).first(where: { $0.hasPrefix("http") }) { text = String(link) }
        if !text.contains("://") { text = "https://" + text }
        guard var parts = URLComponents(string: text), let host = parts.host, host.contains(".") else { throw RecipeImportError.badAddress }
        if parts.scheme == "http" { parts.scheme = "https" }
        guard parts.scheme == "https", let url = parts.url else { throw RecipeImportError.badAddress }

        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        request.setValue("de-DE,de;q=0.9,en;q=0.5", forHTTPHeaderField: "Accept-Language")
        let data: Data
        do {
            let (body, response) = try await URLSession.shared.data(for: request)
            if let status = (response as? HTTPURLResponse)?.statusCode, status >= 400 { throw RecipeImportError.unreachable("Fehler \(status)") }
            data = body
        } catch let error as RecipeImportError {
            throw error
        } catch {
            throw RecipeImportError.unreachable(error.localizedDescription)
        }
        let html = String(decoding: data, as: UTF8.self)
        guard var recipe = parse(html: html) else { throw RecipeImportError.noRecipe }
        recipe.sourceURL = url.absoluteString
        return recipe
    }

    // MARK: - Web pages

    static func parse(html: String) -> Recipe? {
        let pattern = #/<script[^>]*application/ld\+json[^>]*>(.*?)</script>/#.dotMatchesNewlines().ignoresCase()
        for block in html.matches(of: pattern) {
            // Some sites leave raw line breaks inside strings, which strict JSON forbids.
            let json = String(block.1).replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\t", with: " ")
            if let object = try? JSONSerialization.jsonObject(with: Data(json.utf8), options: .fragmentsAllowed),
               let found = findRecipe(in: object), var recipe = recipe(from: found) {
                if recipe.imageURL == nil, let tag = html.firstMatch(of: #/<meta[^>]*property="og:image"[^>]*>/#.ignoresCase()),
                   let link = String(tag.0).firstMatch(of: /content="([^"]+)"/) { recipe.imageURL = image(plain(String(link.1))) }
                return recipe
            }
        }
        return nil
    }

    private static func findRecipe(in object: Any, depth: Int = 0) -> [String: Any]? {
        guard depth < 12 else { return nil }
        if let list = object as? [Any] { return list.lazy.compactMap { findRecipe(in: $0, depth: depth + 1) }.first }
        guard let entry = object as? [String: Any] else { return nil }
        let types = (entry["@type"] as? [String]) ?? [(entry["@type"] as? String) ?? ""]
        if types.contains(where: { $0.hasSuffix("Recipe") }) { return entry }
        for key in ["@graph", "mainEntity", "mainEntityOfPage", "itemListElement", "item"] {
            if let child = entry[key], let found = findRecipe(in: child, depth: depth + 1) { return found }
        }
        return nil
    }

    private static func recipe(from entry: [String: Any]) -> Recipe? {
        var recipe = Recipe()
        recipe.title = plain(entry["name"] as? String ?? "")
        let lines = (entry["recipeIngredient"] ?? entry["ingredients"]) as? [Any] ?? []
        recipe.ingredients = lines.compactMap { $0 as? String }.map(plain).filter { !$0.isEmpty }.map(Ingredient.init(parsing:))
        // The app numbers the steps itself.
        recipe.steps = steps(entry["recipeInstructions"]).map { $0.replacing(#/^\s*Schritt\s*\d+\s*[:.)–-]?\s*/#.ignoresCase(), with: "") }.filter { !$0.isEmpty }
        guard !recipe.title.isEmpty, !recipe.ingredients.isEmpty || !recipe.steps.isEmpty else { return nil }
        recipe.imageURL = image(entry["image"])
        recipe.prepMinutes = minutes(entry["prepTime"])
        recipe.cookMinutes = minutes(entry["cookTime"])
        if recipe.totalMinutes == nil { recipe.cookMinutes = minutes(entry["totalTime"]) }
        let yield = (entry["recipeYield"] as? [Any])?.first ?? entry["recipeYield"]
        if let text = yield.map({ "\($0)" }), let number = text.firstMatch(of: /\d+/).flatMap({ Int($0.0) }), (1...100).contains(number) {
            recipe.servings = number
        }
        return recipe
    }

    private static func image(_ value: Any?) -> String? {
        let address: String?
        switch value {
        case let text as String: address = text
        case let list as [Any]: return image(list.first)
        case let entry as [String: Any]: address = entry["url"] as? String
        default: address = nil
        }
        guard let address, address.hasPrefix("http") else { return nil }
        return address.replacingOccurrences(of: "http://", with: "https://")
    }

    private static func steps(_ value: Any?) -> [String] {
        switch value {
        case let text as String:
            return splitSteps(text)
        case let list as [Any]:
            let all = list.flatMap(steps)
            return all.count == 1 ? splitSteps(all[0]) : all
        case let entry as [String: Any]:
            if let children = entry["itemListElement"] { return steps(children) }
            let text = plain(entry["text"] as? String ?? entry["name"] as? String ?? "")
            return text.isEmpty ? [] : [text]
        default:
            return []
        }
    }

    /// One long text becomes steps at its paragraphs; without any it stays whole.
    private static func splitSteps(_ text: String) -> [String] {
        let marked = text.replacing(#/<br\s*/?>|</p>|</li>/#.ignoresCase(), with: "\n")
        return marked.components(separatedBy: .newlines).map(plain).filter { !$0.isEmpty }
    }

    /// "PT1H30M" -> 90
    static func minutes(_ value: Any?) -> Int? {
        guard let text = value as? String,
              let found = text.wholeMatch(of: /P(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:[\d.]+S)?)?/) else { return nil }
        // Each part is bounded before multiplying, so a huge number on a web page cannot overflow.
        func part(_ digits: Substring?, _ factor: Int) -> Int? {
            guard let digits else { return 0 }
            guard let number = Int(digits), number < 100_000 else { return nil }
            return number * factor
        }
        guard let days = part(found.1, 1440), let hours = part(found.2, 60), let mins = part(found.3, 1) else { return nil }
        let total = days + hours + mins
        return total > 0 && total < 100_000 ? total : nil
    }

    /// Removes tags and decodes the entities that occur in recipe texts.
    static func plain(_ text: String) -> String {
        var out = text.replacing(/<[^>]+>/, with: " ")
        for (entity, character) in ["&nbsp;": " ", "&quot;": "\"", "&apos;": "'", "&lt;": "<", "&gt;": ">", "&auml;": "ä", "&ouml;": "ö", "&uuml;": "ü",
                                    "&Auml;": "Ä", "&Ouml;": "Ö", "&Uuml;": "Ü", "&szlig;": "ß", "&frac12;": "½", "&frac14;": "¼", "&frac34;": "¾",
                                    "&deg;": "°", "&ndash;": "–", "&eacute;": "é", "&egrave;": "è"] {
            out = out.replacingOccurrences(of: entity, with: character)
        }
        out = out.replacing(/&#(x?)([0-9a-fA-F]+);/) { found in
            UInt32(found.2, radix: found.1.isEmpty ? 10 : 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? ""
        }
        return out.replacingOccurrences(of: "&amp;", with: "&").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // MARK: - Pasted text

    /// First line = title, then ingredients up to a heading such as "Zubereitung", then steps.
    static func parse(text: String) -> Recipe? {
        var lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard lines.count > 1 else { return nil }
        var recipe = Recipe()
        recipe.title = lines.removeFirst()
        enum Part { case intro, ingredients, steps }
        var part = Part.intro
        for line in lines {
            let word = line.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ":#* "))
            if let found = line.firstMatch(of: /(\d+)\s*(?:Portion|Person)/.ignoresCase()), let number = Int(found.1), (1...100).contains(number) {
                recipe.servings = number
            }
            if word.hasPrefix("zutaten") || word.hasPrefix("ingredients") { part = .ingredients; continue }
            if ["zubereitung", "anleitung", "so geht", "schritte", "instructions", "directions"].contains(where: word.hasPrefix), line.count < 40 { part = .steps; continue }
            switch part {
            case .steps:
                recipe.steps.append(line.replacing(/^(?:Schritt\s*)?\d+[.):]\s*/, with: ""))
            case .ingredients:
                recipe.ingredients.append(Ingredient(parsing: line))
            case .intro:
                // Without headings: short lines with an amount are ingredients, long ones are steps.
                let ingredient = Ingredient(parsing: line)
                if ingredient.amount != nil && line.count < 60 { recipe.ingredients.append(ingredient) }
                else if line.count >= 40 { recipe.steps.append(line) }
            }
        }
        return recipe.ingredients.isEmpty && recipe.steps.isEmpty ? nil : recipe
    }
}
