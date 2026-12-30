//
//  BarcodeLookup.swift
//  PriceWatch
//
//  Turns a barcode into a product name: names learned on this iPhone first, then
//  Open Food Facts (free, open database). Only the barcode itself is sent.
//

import Foundation

struct ScannedProduct: Identifiable, Hashable {
    let code: String
    var name: String
    var amount: String?

    var id: String { code }
}

enum BarcodeLookup {
    private struct Answer: Decodable {
        struct Product: Decodable {
            let product_name_de: String?
            let product_name: String?
            let brands: String?
            let quantity: String?
        }
        let product: Product?
    }

    /// Checks the digits, so a misread code is not looked up. Accepts EAN-13, EAN-8 and UPC-A.
    static func isValid(_ code: String) -> Bool {
        guard [8, 12, 13].contains(code.count), code.allSatisfy({ $0.isASCII && $0.isNumber }) else { return false }
        let digits = code.compactMap(\.wholeNumberValue)
        let sum = digits.dropLast().reversed().enumerated().reduce(0) { $0 + $1.element * ($1.offset.isMultiple(of: 2) ? 3 : 1) }
        return (10 - sum % 10) % 10 == digits.last
    }

    /// nil if the database does not know the product.
    static func product(for code: String) async throws -> ScannedProduct? {
        if let known = await KitchenStore.shared.name(forBarcode: code) { return ScannedProduct(code: code, name: known) }
        guard isValid(code), let url = URL(string: "https://world.openfoodfacts.org/api/v2/product/\(code)?fields=product_name_de,product_name,brands,quantity") else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("ShoppingListApp/1.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if (response as? HTTPURLResponse)?.statusCode == 404 { return nil }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        guard let product = try JSONDecoder().decode(Answer.self, from: data).product else { return nil }
        return name(brand: product.brands, german: product.product_name_de, other: product.product_name)
            .map { ScannedProduct(code: code, name: $0, amount: product.quantity) }
    }

    static func name(brand: String?, german: String?, other: String?) -> String? {
        guard let title = [german, other].compactMap({ $0?.trimmingCharacters(in: .whitespaces) }).first(where: { !$0.isEmpty }) else { return nil }
        let brand = brand?.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        return brand.isEmpty || title.localizedCaseInsensitiveContains(brand) ? title : "\(brand) \(title)"
    }
}
