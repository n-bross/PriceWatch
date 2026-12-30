//
//  OffersView.swift
//  PriceWatch
//
//  The GSA offers: what is cheap now or soon, first of all from the user's own lists.
//

import SwiftUI

struct ProductLink: Hashable {
    let key: String
    let name: String
    let picture: String?
}

struct CategoryLink: Hashable {
    let slug: String
    let name: String
}

struct OffersView: View {
    @ObservedObject var settings = GSASettingsStore.shared
    @ObservedObject var repo = ShoppingListRepository.shared

    @State private var isSoon = false
    @State private var chain: String?
    @State private var deals: [GSADeal] = []
    @State private var chains: [GSADealChain] = []
    @State private var hasMore = false
    @State private var isLoading = false
    @State private var problem: String?
    @State private var path = NavigationPath()

    private struct Query: Hashable {
        let isSoon: Bool
        let chain: String?
        let region: GSARegion
        let server: String
    }

    private var query: Query { Query(isSoon: isSoon, chain: chain, region: settings.region, server: settings.baseURLString) }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 14) {
                    ScreenHeader(title: "Angebote", subtitle: settings.placeName.isEmpty ? nil : "Rund um \(settings.placeName)") { LocationPill() }
                    Picker("Zeitraum", selection: $isSoon) {
                        Text("Jetzt").tag(false)
                        Text("Demnächst").tag(true)
                    }
                    .pickerStyle(.segmented)

                    radar
                    chainPills
                    if let problem, deals.isEmpty {
                        VStack(spacing: 0) {
                            EmptyHint(symbol: "wifi.slash", title: "Angebote nicht geladen", text: problem)
                            Button("Noch einmal") { Task { await load(query) } }.buttonStyle(.soft)
                        }
                        .card()
                    } else if deals.isEmpty && !isLoading {
                        EmptyHint(symbol: "tag", title: "Keine Angebote", text: isSoon ? "Für die nächsten Tage ist hier noch nichts angekündigt." : "In diesem Umkreis läuft gerade kein Angebot.").card()
                    }
                    DealGrid(deals: deals)
                    if isLoading { ProgressView().padding(30) }
                    if hasMore && !isLoading {
                        Button("Mehr zeigen") { Task { await loadMore() } }.buttonStyle(.soft)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 40)
            }
            .background(Color.pwCanvas)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: ProductLink.self) { ProductView(link: $0) }
            .refreshable {
                await load(query)
                await repo.refreshAllDeals(notifyNewDeals: false, fresh: true)
            }
            .task(id: query) { await load(query) }
        }
    }

    // MARK: - Own lists

    private struct Hit: Identifiable {
        let item: ListItem
        let match: ItemMatch
        let line: String

        var id: UUID { item.id }
    }

    private var hits: [Hit] {
        repo.allOpenItems.compactMap { item in
            guard let match = repo.match(for: item) else { return nil }
            if isSoon { return match.outlookLabel.map { Hit(item: item, match: match, line: $0) } }
            guard match.isOffer else { return nil }
            return Hit(item: item, match: match, line: [match.shopName, match.validTo.map { "bis \(germanDateString(sqlDate: $0))" }].compactMap { $0 }.joined(separator: ", "))
        }
        .sorted { ($0.match.discountPercent ?? 0) > ($1.match.discountPercent ?? 0) }
    }

    @ViewBuilder
    private var radar: some View {
        if !hits.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle(isSoon ? "Bald wieder im Angebot" : "Von deinen Listen")
                ForEach(hits.prefix(6)) { hit in
                    Hairline()
                    NavigationLink(value: ProductLink(key: hit.match.key, name: hit.match.name, picture: hit.match.picture)) {
                        HStack(spacing: 12) {
                            Thumbnail(path: hit.match.picture, symbol: repo.category(of: hit.item).symbol)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(hit.item.name).font(.pw(16, .medium)).foregroundStyle(Color.pwInk)
                                Text(hit.line).font(.pw(14)).foregroundStyle(Color.pwMuted).multilineTextAlignment(.leading)
                            }
                            Spacer(minLength: 4)
                            if !isSoon {
                                VStack(alignment: .trailing, spacing: 1) {
                                    PriceText(cents: hit.match.priceCents, size: 19).foregroundStyle(Color.pwInk)
                                    if let percent = hit.match.discountPercent { Text("−\(percent) %").font(.pw(14, .semibold)).foregroundStyle(Color.pwDown) }
                                }
                                .fixedSize()
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .card()
        }
    }

    // MARK: - Chains

    @ViewBuilder
    private var chainPills: some View {
        if !chains.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    pill("Alle Märkte", slug: nil)
                    ForEach(chains.sorted { ($0.products ?? 0) > ($1.products ?? 0) }) { pill(ChainBrand.shortName(for: $0.slug, fallback: $0.name), slug: $0.slug) }
                }
                .padding(.horizontal, 16)
            }
            .padding(.horizontal, -16)
        }
    }

    private func pill(_ title: String, slug: String?) -> some View {
        Button { chain = slug } label: { PillLabel(text: title, isOn: chain == slug) }
            .buttonStyle(.plain)
            .accessibilityAddTraits(chain == slug ? .isSelected : [])
    }

    // MARK: - Loading

    private func load(_ wanted: Query) async {
        isLoading = true
        problem = nil
        do {
            let answer = try await GSAClient.shared.deals(region: wanted.region, soon: wanted.isSoon, chain: wanted.chain, limit: 24)
            guard wanted == query, !Task.isCancelled else { return }
            deals = answer.items
            hasMore = answer.hasMore == true
            if wanted.chain == nil { chains = answer.chains ?? [] }
        } catch {
            // A newer choice cancels this one and shows its own state.
            guard wanted == query, !Task.isCancelled else { return }
            deals = []
            hasMore = false
            problem = error.localizedDescription
        }
        isLoading = false
    }

    private func loadMore() async {
        let wanted = query
        isLoading = true
        let answer = try? await GSAClient.shared.deals(region: wanted.region, soon: wanted.isSoon, chain: wanted.chain, limit: 24, offset: deals.count)
        guard wanted == query else { return }
        isLoading = false
        guard let answer else { return }
        let known = Set(deals.map(\.key))
        deals += answer.items.filter { !known.contains($0.key) }
        hasMore = answer.hasMore == true
    }
}

/// GSA's grid: one large tile, then pairs, now and then a wide one again.
struct DealGrid: View {
    let deals: [GSADeal]

    private var rows: [[GSADeal]] {
        var out: [[GSADeal]] = [], rest = deals[...]
        while !rest.isEmpty {
            let count = out.count % 4 == 0 ? 1 : 2
            out.append(Array(rest.prefix(count)))
            rest = rest.dropFirst(count)
        }
        return out
    }

    var body: some View {
        LazyVStack(spacing: 12) {
            ForEach(rows, id: \.first!.key) { row in
                HStack(spacing: 12) {
                    ForEach(row) { deal in
                        NavigationLink(value: ProductLink(key: deal.key, name: deal.name, picture: deal.picture)) { tile(deal, wide: row.count == 1) }.buttonStyle(.tile)
                    }
                }
            }
        }
    }

    private func tile(_ deal: GSADeal, wide: Bool) -> some View {
        let offer = deal.offers.filter { $0.priceCents != nil }.min { $0.priceCents! < $1.priceCents! }
        let shop = offer.map { ChainBrand.shortName(for: $0.chain, fallback: $0.chainName) }
        var note: String?
        if offer?.upcoming == true, let from = offer?.validFrom { note = "ab \(germanDateString(sqlDate: from))" }
        else if let regular = offer?.regularPriceCents, let price = offer?.priceCents, regular > price { note = "statt \(euroString(cents: regular))" }
        else if let to = offer?.validTo { note = "bis \(germanDateString(sqlDate: to))" }
        return ProductTile(key: deal.key, name: deal.name, detail: [offer?.size?.label, shop].compactMap { $0 }.joined(separator: ", "),
                           picture: deal.picture, priceCents: offer?.priceCents, note: note, wide: wide)
    }
}
