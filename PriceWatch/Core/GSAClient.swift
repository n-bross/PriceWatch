//
//  GSAClient.swift
//  PriceWatch
//
//  Direct HTTP client and user configuration for the self-hosted
//  German Supermarket API (GSA).
//

import Foundation

enum GSAOfferSort: String, CaseIterable, Identifiable {
    case discount
    case price
    case unitPrice = "unit_price"
    case chain

    var id: String { rawValue }

    var label: String {
        switch self {
        case .discount: "Höchster Rabatt"
        case .price: "Günstigster Preis"
        case .unitPrice: "Grundpreis"
        case .chain: "Supermarkt A–Z"
        }
    }
}

enum GSAClientError: LocalizedError {
    case invalidBaseURL
    case httpError(status: Int, detail: String?)
    case decodingFailed(String)
    case network(Error)

    var errorDescription: String? {
        switch self {
        case .invalidBaseURL:
            return "Ungültige GSA-Serveradresse. Bitte in den Einstellungen prüfen."
        case .httpError(let status, let detail):
            if status == 401 { return "Pocket-ID-Sitzung abgelaufen. Bitte erneut entsperren." }
            if let detail, !detail.isEmpty { return detail }
            return "GSA-Server meldet Fehler \(status)."
        case .decodingFailed(let msg):
            return "Antwort vom GSA-Server unverständlich (\(msg))."
        case .network(let err):
            return "GSA-Server nicht erreichbar (Tailscale/WLAN aktiv?): \(err.localizedDescription)"
        }
    }
}

/// Persisted GSA & notification preferences shared between the UI and background tasks.
@MainActor
final class GSASettingsStore: ObservableObject {
    static let shared = GSASettingsStore()
    static let defaultBaseURL = "https://shipyard-1.tail179a46.ts.net:8477"

    private enum Keys {
        static let baseURL = "gsa.base_url"
        static let zipCode = "gsa.zip_code"
        static let placeName = "gsa.place_name"
        static let radiusKm = "gsa.radius_km"
        static let preferredChains = "gsa.preferred_chains"
        static let alertsEnabled = "gsa.alerts_enabled"
        static let alertMinDiscount = "gsa.alert_min_discount"
        static let lockOnLaunch = "gsa.lock_on_launch"
    }

    @Published var baseURLString: String {
        didSet { UserDefaults.standard.set(baseURLString, forKey: Keys.baseURL) }
    }
    @Published var zipCode: String {
        didSet { UserDefaults.standard.set(zipCode, forKey: Keys.zipCode) }
    }
    @Published var placeName: String {
        didSet { UserDefaults.standard.set(placeName, forKey: Keys.placeName) }
    }
    @Published var radiusKm: Double {
        didSet { UserDefaults.standard.set(radiusKm, forKey: Keys.radiusKm) }
    }
    @Published var preferredChains: [String] {
        didSet { UserDefaults.standard.set(preferredChains, forKey: Keys.preferredChains) }
    }
    @Published var alertsEnabled: Bool {
        didSet { UserDefaults.standard.set(alertsEnabled, forKey: Keys.alertsEnabled) }
    }
    @Published var alertMinDiscount: Int {
        didSet { UserDefaults.standard.set(alertMinDiscount, forKey: Keys.alertMinDiscount) }
    }
    @Published var lockOnLaunch: Bool {
        didSet { UserDefaults.standard.set(lockOnLaunch, forKey: Keys.lockOnLaunch) }
    }

    private init() {
        let d = UserDefaults.standard
        let storedURL = d.string(forKey: Keys.baseURL)?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.baseURLString = (storedURL?.isEmpty == false) ? storedURL! : Self.defaultBaseURL
        self.zipCode = d.string(forKey: Keys.zipCode) ?? ""
        self.placeName = d.string(forKey: Keys.placeName) ?? ""
        let savedRadius = d.double(forKey: Keys.radiusKm)
        self.radiusKm = savedRadius > 0 ? savedRadius : 15
        self.preferredChains = d.stringArray(forKey: Keys.preferredChains) ?? []
        self.alertsEnabled = d.object(forKey: Keys.alertsEnabled) as? Bool ?? true
        self.alertMinDiscount = d.object(forKey: Keys.alertMinDiscount) as? Int ?? 10
        self.lockOnLaunch = d.object(forKey: Keys.lockOnLaunch) as? Bool ?? false
    }

    var normalizedZip: String? {
        let trimmed = zipCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 5, trimmed.allSatisfy(\.isNumber) else { return nil }
        return trimmed
    }

    var resolvedBaseURL: URL? {
        let trimmed = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = url.host, !host.isEmpty
        else { return nil }
        return url
    }

    var locationSummary: String {
        if let zip = normalizedZip {
            let place = placeName.isEmpty ? zip : "\(zip) \(placeName)"
            return "\(place) · \(Int(radiusKm)) km"
        }
        return "Deutschlandweit"
    }
}

/// Stateless async HTTP client for GSA. Safe to call from foreground views or BGAppRefreshTask.
final class GSAClient: Sendable {
    static let shared = GSAClient()

    private let session: URLSession
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = 12
            cfg.timeoutIntervalForResource = 25
            self.session = URLSession(configuration: cfg)
        }

        let dec = JSONDecoder()
        dec.keyDecodingStrategy = .convertFromSnakeCase
        self.decoder = dec

        let enc = JSONEncoder()
        enc.keyEncodingStrategy = .convertToSnakeCase
        self.encoder = enc
    }

    private func currentBaseURL() async throws -> URL {
        let url = await MainActor.run { GSASettingsStore.shared.resolvedBaseURL }
        guard let url else { throw GSAClientError.invalidBaseURL }
        return url
    }

    private func currentBearerToken() async -> String? {
        await MainActor.run { PocketIDAuth.shared.session?.token }
    }

    private func makeURL(path: String, queryItems: [URLQueryItem] = [], baseURL: URL? = nil) async throws -> URL {
        let root: URL
        if let baseURL {
            root = baseURL
        } else {
            root = try await currentBaseURL()
        }
        guard var components = URLComponents(url: root.appendingPathComponent(path), resolvingAgainstBaseURL: false) else {
            throw GSAClientError.invalidBaseURL
        }
        let nonEmpty = queryItems.filter { $0.value != nil }
        if !nonEmpty.isEmpty {
            components.queryItems = nonEmpty
        }
        guard let url = components.url else { throw GSAClientError.invalidBaseURL }
        return url
    }

    private func perform<T: Decodable>(_ request: URLRequest, bearerToken: String? = nil) async throws -> T {
        var req = request
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let token: String?
        if let bearerToken {
            token = bearerToken
        } else {
            token = await currentBearerToken()
        }
        if let token, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            if error is CancellationError { throw error }
            throw GSAClientError.network(error)
        }

        guard let http = response as? HTTPURLResponse else {
            throw GSAClientError.httpError(status: 0, detail: nil)
        }
        guard (200...299).contains(http.statusCode) else {
            let detail = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["detail"] as? String
            throw GSAClientError.httpError(status: http.statusCode, detail: detail)
        }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw GSAClientError.decodingFailed(error.localizedDescription)
        }
    }

    // MARK: - Endpoints

    func checkHealth(baseURL: URL? = nil) async -> Bool {
        struct Health: Decodable { let status: String }
        guard let url = try? await makeURL(path: "v1/health", baseURL: baseURL) else { return false }
        let res: Health? = try? await perform(URLRequest(url: url))
        return res?.status == "ok"
    }

    func fetchAuthMe(token: String? = nil, baseURL: URL? = nil) async throws -> GSAAuthMe {
        let url = try await makeURL(path: "auth/me", baseURL: baseURL)
        return try await perform(URLRequest(url: url), bearerToken: token)
    }

    func exchangeAppCode(_ code: String, baseURL: URL? = nil) async throws -> GSAAppExchangeResponse {
        struct Body: Encodable { let code: String }
        let url = try await makeURL(path: "auth/app/exchange", baseURL: baseURL)
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try encoder.encode(Body(code: code))
        return try await perform(req)
    }

    func fetchChains() async throws -> [GSAChain] {
        let url = try await makeURL(path: "v1/chains")
        return try await perform(URLRequest(url: url))
    }

    func fetchPostcode(_ zip: String, radiusKm: Double) async throws -> GSAPostcodeInfo {
        let url = try await makeURL(
            path: "v1/postcodes/\(zip)",
            queryItems: [URLQueryItem(name: "radius_km", value: String(radiusKm))]
        )
        return try await perform(URLRequest(url: url))
    }

    func fetchOffers(
        query: String? = nil,
        chains: [String] = [],
        zip: String? = nil,
        radiusKm: Double = 15,
        sort: GSAOfferSort = .discount,
        minDiscount: Double? = nil,
        limit: Int = 80
    ) async throws -> GSAOffersResponse {
        var items: [URLQueryItem] = [
            URLQueryItem(name: "sort", value: sort.rawValue),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "dedupe", value: "true"),
        ]
        if let q = query?.trimmingCharacters(in: .whitespacesAndNewlines), !q.isEmpty {
            items.append(URLQueryItem(name: "q", value: q))
        }
        for c in chains {
            items.append(URLQueryItem(name: "chain", value: c))
        }
        if let zip {
            items.append(URLQueryItem(name: "zip", value: zip))
            items.append(URLQueryItem(name: "radius_km", value: String(radiusKm)))
        }
        if let minDiscount, minDiscount > 0 {
            items.append(URLQueryItem(name: "min_discount", value: String(minDiscount)))
        }
        let url = try await makeURL(path: "v1/offers", queryItems: items)
        return try await perform(URLRequest(url: url))
    }

    func searchListings(
        query: String,
        chains: [String] = [],
        zip: String? = nil,
        radiusKm: Double = 15,
        sort: String = "relevance",
        limit: Int = 40
    ) async throws -> GSASearchResponse {
        var items: [URLQueryItem] = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "sort", value: sort),
            URLQueryItem(name: "limit", value: String(limit)),
        ]
        for c in chains {
            items.append(URLQueryItem(name: "chain", value: c))
        }
        if let zip {
            items.append(URLQueryItem(name: "zip", value: zip))
            items.append(URLQueryItem(name: "radius_km", value: String(radiusKm)))
        }
        let url = try await makeURL(path: "v1/products/search", queryItems: items)
        return try await perform(URLRequest(url: url))
    }

    func fetchPrices(
        productId: Int?,
        listingId: Int?,
        zip: String? = nil,
        radiusKm: Double = 15
    ) async throws -> GSAPricesResponse {
        var items: [URLQueryItem] = []
        if let productId {
            items.append(URLQueryItem(name: "product_id", value: String(productId)))
        }
        if let listingId {
            items.append(URLQueryItem(name: "listing_id", value: String(listingId)))
        }
        if let zip {
            items.append(URLQueryItem(name: "zip", value: zip))
            items.append(URLQueryItem(name: "radius_km", value: String(radiusKm)))
        }
        let url = try await makeURL(path: "v1/prices", queryItems: items)
        return try await perform(URLRequest(url: url))
    }

    func matchShoppingItems(
        _ listItems: [ListItem],
        zip: String?,
        radiusKm: Double,
        chains: [String]? = nil
    ) async throws -> GSAShoppingMatchResponse {
        let payloadItems = listItems.prefix(60).map { item in
            GSAShoppingMatchRequestItem(
                id: item.id.uuidString,
                name: item.name,
                targetPriceCents: item.priceCents,
                currentPriceCents: item.priceCents
            )
        }
        let body = GSAShoppingMatchRequest(
            items: payloadItems,
            zip: zip,
            radiusKm: radiusKm,
            chains: (chains?.isEmpty == false) ? chains : nil,
            maxOffersPerItem: 5
        )
        let url = try await makeURL(path: "v1/shopping/match")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try encoder.encode(body)
        return try await perform(req)
    }
}
