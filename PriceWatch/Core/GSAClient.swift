//
//  GSAClient.swift
//  PriceWatch
//
//  Direct HTTP client and user configuration for the self-hosted
//  German Supermarket API (GSA).
//

import Foundation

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
            if status == 429 { return "GSA hat gerade zu viele Anfragen. Bitte kurz warten." }
            if let detail, !detail.isEmpty { return detail }
            return "GSA-Server meldet Fehler \(status)."
        case .decodingFailed(let msg):
            return "Antwort vom GSA-Server unverständlich (\(msg))."
        case .network(let err):
            return "GSA ist gerade nicht erreichbar: \(err.localizedDescription)"
        }
    }
}

/// Persisted GSA & notification preferences shared between the UI and background tasks.
@MainActor
final class GSASettingsStore: ObservableObject {
    static let shared = GSASettingsStore()
    /// Public price server; works without Tailscale and without a login.
    static let defaultBaseURL = "https://t3os-vps.tail179a46.ts.net:8443"
    /// Collecting server in the tailnet. The Pocket ID login lives here; its price search is too slow for the app.
    static let loginBaseURL = URL(string: "https://shipyard-1.tail179a46.ts.net:8477")!

    private enum Keys {
        static let baseURL = "gsa.base_url"
        static let zipCode = "gsa.zip_code"
        static let placeName = "gsa.place_name"
        static let radiusKm = "gsa.radius_km"
        static let preferredChains = "gsa.preferred_chains"
        static let alertsEnabled = "gsa.alerts_enabled"
        static let alertMinDiscount = "gsa.alert_min_discount"
        static let lockOnLaunch = "gsa.lock_on_launch"
        static let appPrices = "gsa.app_prices"
        static let delivery = "gsa.delivery"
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
    /// Also count prices that need a shop's app or loyalty card.
    @Published var appPrices: Bool {
        didSet { UserDefaults.standard.set(appPrices, forKey: Keys.appPrices) }
    }
    /// Also count delivery services without a shop nearby.
    @Published var delivery: Bool {
        didSet { UserDefaults.standard.set(delivery, forKey: Keys.delivery) }
    }

    private init() {
        let d = UserDefaults.standard
        let storedURL = d.string(forKey: Keys.baseURL)?.trimmingCharacters(in: .whitespacesAndNewlines)
        // The former default has no product search; whoever had saved it moves to the new server.
        let usable = storedURL.flatMap { $0.isEmpty || $0.contains(":8477") || $0.contains(":8077") ? nil : $0 }
        self.baseURLString = usable ?? Self.defaultBaseURL
        self.zipCode = d.string(forKey: Keys.zipCode) ?? ""
        self.placeName = d.string(forKey: Keys.placeName) ?? ""
        let savedRadius = d.double(forKey: Keys.radiusKm)
        self.radiusKm = savedRadius > 0 ? savedRadius : 25
        self.preferredChains = d.stringArray(forKey: Keys.preferredChains) ?? []
        self.alertsEnabled = d.object(forKey: Keys.alertsEnabled) as? Bool ?? true
        self.alertMinDiscount = d.object(forKey: Keys.alertMinDiscount) as? Int ?? 10
        self.lockOnLaunch = d.object(forKey: Keys.lockOnLaunch) as? Bool ?? false
        self.appPrices = d.bool(forKey: Keys.appPrices)
        self.delivery = d.bool(forKey: Keys.delivery)
    }

    var region: GSARegion {
        GSARegion(zip: normalizedZip, radiusKm: radiusKm, chains: preferredChains, appPrices: appPrices, delivery: delivery)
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

/// Where and how prices are looked up.
struct GSARegion: Hashable, Sendable {
    var zip: String?
    var radiusKm: Double
    var chains: [String]
    var appPrices: Bool
    var delivery: Bool

    fileprivate func queryItems(chain: String? = nil) -> [URLQueryItem] {
        var items: [URLQueryItem] = []
        if let zip {
            items += [URLQueryItem(name: "zip", value: zip), URLQueryItem(name: "radius_km", value: String(Int(radiusKm)))]
        }
        if appPrices { items.append(URLQueryItem(name: "app", value: "true")) }
        for slug in chain.map({ [$0] }) ?? chains { items.append(URLQueryItem(name: "chain", value: slug)) }
        return items
    }

    /// Without a postcode every shop counts, because nobody knows what is near.
    fileprivate func allows(distanceKm: Double?) -> Bool { delivery || zip == nil || distanceKm != nil }
}

/// Answers of the last two hours, so opening a list does not ask for everything again.
/// Prices change once a day; pulling down asks anew.
private actor MatchCache {
    private var entries: [String: (at: Date, match: ItemMatch?)] = [:]

    private var running: [String: Task<ItemMatch?, Error>] = [:]

    func value(_ key: String, fresh: Bool, load: @escaping @Sendable () async throws -> ItemMatch?) async throws -> ItemMatch? {
        if !fresh, let entry = entries[key], Date().timeIntervalSince(entry.at) < 2 * 3600 { return entry.match }
        // Two screens asking at the same time share one request.
        if let task = running[key] { return try await task.value }
        let task = Task { try await load() }
        running[key] = task
        defer { running[key] = nil }
        let match = try await task.value
        if entries.count > 400 { entries.removeAll() }
        entries[key] = (Date(), match)
        return match
    }
}

/// Async HTTP client for GSA. Safe to call from foreground views or BGAppRefreshTask.
final class GSAClient: Sendable {
    static let shared = GSAClient()

    private let session: URLSession
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder
    private let matches = MatchCache()

    init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = 20
            cfg.timeoutIntervalForResource = 30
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
            // URLComponents leaves "+" alone, but servers read it as a space; product keys are full of it.
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = components.url else { throw GSAClientError.invalidBaseURL }
        return url
    }

    private func perform<T: Decodable>(_ request: URLRequest, bearerToken: String? = nil) async throws -> T {
        var req = request
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let bearerToken, !bearerToken.isEmpty {
            req.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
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

    func fetchPostcode(_ zip: String, radiusKm: Double) async throws -> GSAPostcodeInfo {
        try await get("v1/postcodes/\(zip)", [URLQueryItem(name: "radius_km", value: String(Int(radiusKm)))])
    }

    func categories(region: GSARegion) async throws -> [GSACategory] {
        var place = region
        place.chains = []
        place.appPrices = false
        let answer: GSACategories = try await get("v1/categories", place.queryItems())
        return answer.items
    }

    /// Current (`now`) or announced (`soon`) offers, best discount first.
    func deals(region: GSARegion, soon: Bool, chain: String? = nil, category: String? = nil, limit: Int = 40, offset: Int = 0) async throws -> GSADeals {
        var place = region
        place.chains = []
        var query = place.queryItems(chain: chain)
        query += [URLQueryItem(name: "when", value: soon ? "soon" : "now"), URLQueryItem(name: "limit", value: String(limit)),
                  URLQueryItem(name: "offset", value: String(offset))]
        if let category { query.append(URLQueryItem(name: "category", value: category)) }
        return try await get("v1/deals", query)
    }

    /// Product search. `perBrand` returns the cheapest product of each brand, sorted by unit price.
    func families(_ text: String?, region: GSARegion, chain: String? = nil, category: String? = nil,
                  perBrand: Bool = false, onlyOffers: Bool = false, limit: Int = 40) async throws -> GSAFamilySearch {
        var query = region.queryItems(chain: chain) + [URLQueryItem(name: "limit", value: String(limit))]
        if let text { query.append(URLQueryItem(name: "q", value: text)) }
        if let category { query.append(URLQueryItem(name: "category", value: category)) }
        if perBrand { query.append(URLQueryItem(name: "per_brand", value: "true")) }
        if onlyOffers { query.append(URLQueryItem(name: "only_offers", value: "true")) }
        return try await get("v1/families", query)
    }

    /// All prices of one product with history and the next expected offer.
    func prices(key: String, region: GSARegion) async throws -> GSAFamilyPrices {
        var place = region
        place.chains = []
        return try await get("v1/families/prices", place.queryItems() + [URLQueryItem(name: "key", value: key)])
    }

    /// Pictures come as addresses relative to the server.
    static func pictureURL(_ path: String?, base: URL?) -> URL? {
        guard let path, !path.isEmpty else { return nil }
        if path.hasPrefix("https://") { return URL(string: path) }
        guard path.hasPrefix("/"), let base else { return nil }
        return URL(string: path, relativeTo: base)?.absoluteURL
    }

    // MARK: - Shopping list

    /// Products that could be meant by a list item, best unit price first.
    func candidates(for item: ListItem, region: GSARegion, limit: Int = 12) async throws -> [GSAFamily] {
        let slug = item.category == nil ? GroceryCategory.recognise(item.name).gsaSlug : nil
        let name = Self.searchName(item.name)
        var found: [GSAFamily] = []
        if let slug {
            found = try await families(name, region: region, chain: item.store, category: slug, perBrand: true, limit: limit).items
        }
        if found.isEmpty {
            found = try await families(name, region: region, chain: item.store, perBrand: true, limit: limit).items
        }
        // Wet wipes are cheaper per piece than toilet paper and would always win.
        let wantsWet = name.localizedCaseInsensitiveContains("feucht")
        return found.filter {
            $0.best?.priceCents != nil && region.allows(distanceKm: $0.best?.distanceKm)
                && (wantsWet || !$0.name.localizedCaseInsensitiveContains("feucht"))
        }
    }

    /// Everyday words the shops don't print on their products.
    static func searchName(_ name: String) -> String {
        let everyday = ["klopapier": "Toilettenpapier", "klorollen": "Toilettenpapier", "möhre": "Karotten", "möhren": "Karotten", "zewa": "Küchenrolle",
                        "spüli": "Spülmittel", "o-saft": "Orangensaft", "porree": "Lauch"]
        return everyday[name.lowercased().trimmingCharacters(in: .whitespaces)] ?? name
    }

    /// Cheapest current way to buy the item, or nil if GSA knows no price for it.
    func match(_ item: ListItem, region: GSARegion, fresh: Bool = false) async throws -> ItemMatch? {
        let cacheKey = [item.productKey ?? item.name.lowercased(), item.store ?? "", item.category ?? "", "\(region)"].joined(separator: "|")
        return try await matches.value(cacheKey, fresh: fresh) { try await self.lookUp(item, region: region) }?.assigned(to: item.id)
    }

    private func lookUp(_ item: ListItem, region: GSARegion) async throws -> ItemMatch? {
        var key = item.productKey, size: String?
        if key == nil, let best = try await candidates(for: item, region: region, limit: 6).first {
            key = best.key
            size = best.best?.size?.key
        }
        guard let key else { return nil }
        return Self.bestMatch(itemId: item.id, in: try await prices(key: key, region: region), size: size, store: item.store, region: region)
    }

    /// Picks the pack and shop from a product's price table.
    static func bestMatch(itemId: UUID, in product: GSAFamilyPrices, size: String?, store: String?, region: GSARegion) -> ItemMatch? {
        func allowed(_ row: GSAPriceRow) -> Bool {
            guard region.allows(distanceKm: row.distanceKm) else { return false }
            if let store { return row.chain == store }
            return region.chains.isEmpty || region.chains.contains(row.chain)
        }
        func cheapest(_ size: GSASizePrices) -> GSAPriceRow? {
            size.rows.filter { $0.isCurrent && allowed($0) }.min { $0.priceCents! < $1.priceCents! }
        }
        let options = product.sizes.compactMap { size in cheapest(size).map { (size: size, row: $0) } }
        // A named pack first; otherwise the best price per kilo or litre, packs without one last.
        guard let choice = options.first(where: { $0.size.key == size })
            ?? options.min(by: { ($0.row.unitPrice?.cents ?? .max, $0.row.priceCents!) < ($1.row.unitPrice?.cents ?? .max, $1.row.priceCents!) }),
            let price = choice.row.priceCents else { return nil }
        let row = choice.row
        let soon = choice.size.rows
            .filter { $0.upcoming == true && allowed($0) && ($0.priceCents ?? .max) < price }
            .min { $0.priceCents! < $1.priceCents! }
        return ItemMatch(
            itemId: itemId, key: product.key, name: product.name, category: product.category, picture: product.picture,
            chain: row.chain, chainName: row.chainName, distanceKm: row.distanceKm,
            sizeLabel: choice.size.key == "?" ? nil : choice.size.label, sizeTotal: choice.size.total, sizeUnit: choice.size.unit,
            priceCents: price, unitPrice: row.unitPrice, isOffer: row.offer != nil,
            regularCents: row.offer == nil ? nil : choice.size.regularCents(for: row), validTo: row.offer?.validTo,
            upcoming: soon.map { UpcomingOffer(chainName: $0.chainName, cents: $0.priceCents!, from: $0.offer?.validFrom, to: $0.offer?.validTo) },
            next: choice.size.next
        )
    }

    /// Matches a whole list, four items at a time. Throws only if nothing could be looked up.
    func match(_ items: [ListItem], region: GSARegion, fresh: Bool = false,
               onResult: (@MainActor @Sendable (UUID, ItemMatch?) -> Void)? = nil) async throws -> [ItemMatch] {
        var found: [ItemMatch] = [], failure: Error?, answered = 0
        try await withThrowingTaskGroup(of: (UUID, Result<ItemMatch?, Error>).self) { group in
            var waiting = items.makeIterator()
            func start(_ item: ListItem) {
                group.addTask {
                    do { return (item.id, .success(try await self.match(item, region: region, fresh: fresh))) }
                    catch { return (item.id, .failure(error)) }
                }
            }
            for _ in 0..<4 { if let item = waiting.next() { start(item) } }
            while let (id, result) = try await group.next() {
                try Task.checkCancellation()
                switch result {
                case .success(let match):
                    answered += 1
                    if let match { found.append(match) }
                    await onResult?(id, match)
                case .failure(let error):
                    failure = error
                }
                if let item = waiting.next() { start(item) }
            }
        }
        if answered == 0, let failure { throw failure }
        return found
    }

    private func get<T: Decodable>(_ path: String, _ query: [URLQueryItem]) async throws -> T {
        try await perform(URLRequest(url: try await makeURL(path: path, queryItems: query)))
    }
}

private extension ItemMatch {
    /// The same answer for another list item with the same name.
    func assigned(to id: UUID) -> ItemMatch {
        ItemMatch(itemId: id, key: key, name: name, category: category, picture: picture, chain: chain, chainName: chainName,
                  distanceKm: distanceKm, sizeLabel: sizeLabel, sizeTotal: sizeTotal, sizeUnit: sizeUnit, priceCents: priceCents,
                  unitPrice: unitPrice, isOffer: isOffer, regularCents: regularCents, validTo: validTo, upcoming: upcoming, next: next)
    }
}
