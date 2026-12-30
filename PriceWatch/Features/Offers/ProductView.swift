//
//  ProductView.swift
//  PriceWatch
//
//  One product: price now, all shops, price history and the next expected offer.
//

import Charts
import SwiftUI

struct ProductView: View {
    let link: ProductLink

    @ObservedObject var settings = GSASettingsStore.shared
    @ObservedObject var repo = ShoppingListRepository.shared
    @State private var product: GSAFamilyPrices?
    @State private var sizeId: String?
    @State private var ambient: Ambient?
    @State private var problem: String?

    /// The best buy first, then by size, packs without a current price last.
    private var sizes: [GSASizePrices] {
        let all = (product?.sizes ?? []).filter { !$0.rows.isEmpty }
            .sorted { ($0.cheapest() == nil ? 1 : 0, $0.total ?? .infinity) < ($1.cheapest() == nil ? 1 : 0, $1.total ?? .infinity) }
        guard let best = bestSize else { return all }
        return [best] + all.filter { $0.id != best.id }
    }

    private var bestSize: GSASizePrices? {
        guard let product, let best = GSAClient.bestMatch(itemId: UUID(), in: product, size: nil, store: nil, region: settings.region) else { return nil }
        return product.sizes.first { $0.label == best.sizeLabel && $0.cheapest(at: best.chain)?.priceCents == best.priceCents }
    }

    private var size: GSASizePrices? {
        sizes.first { $0.id == sizeId } ?? sizes.first
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                hero
                addButton
                if let problem { EmptyHint(symbol: "wifi.slash", title: "Preise nicht geladen", text: problem).card() }
                if product == nil && problem == nil { ProgressView().padding(30) }
                if sizes.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(sizes) { option in
                                Button { sizeId = option.id } label: { PillLabel(text: option.title, isOn: option.id == size?.id) }
                                    .buttonStyle(.plain).accessibilityAddTraits(option.id == size?.id ? .isSelected : [])
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                    .padding(.horizontal, -16)
                }
                if let size {
                    if let next = size.next?.label {
                        Label("Nächstes Angebot: \(next)", systemImage: "calendar").font(.pw(16, .medium)).foregroundStyle(Color.pwInk).card()
                    }
                    shops(size)
                    PriceHistory(size: size)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 100)
        }
        .background(Color.pwCanvas)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(link.key)|\(settings.region)") {
            do {
                product = try await GSAClient.shared.prices(key: link.key, region: settings.region)
                problem = nil
            } catch { if !Task.isCancelled { problem = error.localizedDescription } }
        }
    }

    private var hero: some View {
        AmbientTile(key: link.key, ambient: ambient, center: UnitPoint(x: 0.5, y: 0.35)) {
            VStack(alignment: .leading, spacing: 8) {
                Picture(path: link.picture ?? product?.picture, onAmbient: { ambient = $0 }) {
                    Image(systemName: "basket").font(.system(size: 50, weight: .light)).opacity(0.5)
                }
                .frame(maxWidth: .infinity).frame(height: 190).shadow(color: .black.opacity(0.34), radius: 16, y: 12)
                Text(link.name).font(.pw(24, .bold, relativeTo: .title)).tracking(-0.8)
                if let row = size?.cheapest(), let cents = row.priceCents {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        PriceText(cents: cents, size: 54)
                        if let unit = row.unitPrice { Text(unit.formatted).font(.pw(16)).opacity(0.85).monospacedDigit() }
                    }
                    Text([size?.title, row.chainName, row.offer?.validTo.map { "bis \(germanDateString(sqlDate: $0))" }].compactMap { $0 }.joined(separator: ", ")).font(.pw(16)).opacity(0.88)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var draft: ItemDraft { ItemDraft(name: link.name, productKey: link.key) }

    @ViewBuilder
    private var addButton: some View {
        if repo.lists.count > 1 {
            Menu {
                ForEach(repo.lists) { list in Button(list.name, systemImage: list.icon) { Task { await repo.add(draft, to: list.id) } } }
            } label: { Text("Auf die Liste").font(.pw(17, .semibold)).foregroundStyle(Color.pwOnAccent).frame(maxWidth: .infinity, minHeight: 52).background(.tint, in: Capsule()) }
        } else {
            Button("Auf die Liste") { Task { if let id = await repo.ensurePrimaryList()?.id { await repo.add(draft, to: id) } } }.buttonStyle(.main)
        }
    }

    private func shops(_ size: GSASizePrices) -> some View {
        let now = size.rows.filter(\.isCurrent).sorted { $0.priceCents! < $1.priceCents! }
        let soon = size.rows.filter { $0.upcoming == true && $0.priceCents != nil }.sorted { ($0.offer?.validFrom ?? "") < ($1.offer?.validFrom ?? "") }
        return VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Preisvergleich")
            if now.isEmpty { Text("Gerade ist kein aktueller Preis bekannt.").font(.pw(15)).foregroundStyle(Color.pwMuted) }
            ForEach(Array(now.enumerated()), id: \.offset) { shopRow($0.element) }
            if !soon.isEmpty {
                SectionTitle("Angekündigt").padding(.top, 10)
                ForEach(Array(soon.enumerated()), id: \.offset) { shopRow($0.element) }
            }
        }
        .card()
    }

    private func shopRow(_ row: GSAPriceRow) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Hairline()
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.chainName).font(.pw(16, .medium)).foregroundStyle(Color.pwInk)
                    if let detail = detail(row) { Text(detail).font(.pw(14)).foregroundStyle(Color.pwMuted) }
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 1) {
                    PriceText(cents: row.priceCents ?? 0, size: 19).foregroundStyle(row.offer == nil ? Color.pwInk : Color.pwDown)
                    if let regular = row.regularPriceCents, regular > (row.priceCents ?? 0) {
                        Text("statt \(euroString(cents: regular))").font(.pw(13)).foregroundStyle(Color.pwMuted).monospacedDigit()
                    }
                }
                .fixedSize()
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func detail(_ row: GSAPriceRow) -> String? {
        var parts: [String] = []
        if row.upcoming == true, let from = row.offer?.validFrom { parts.append("ab \(germanDateString(sqlDate: from))") }
        else if let to = row.offer?.validTo { parts.append("bis \(germanDateString(sqlDate: to))") }
        if let km = row.distanceKm { parts.append("\(km.formatted(.number.precision(.fractionLength(1)))) km") }
        if let conditions = row.offer?.conditions, !conditions.isEmpty { parts.append(conditions) }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}

/// Cheapest known price per day over all shops.
struct PriceHistory: View {
    let size: GSASizePrices

    struct Point: Identifiable, Equatable {
        let date: Date
        let euros: Double
        var id: Date { date }
    }

    static func points(_ history: [GSAChainHistory]) -> [Point] {
        let all = history.flatMap(\.points)
        func day(_ text: String) -> Date? { try? Date(text.prefix(10) + "T00:00:00Z", strategy: .iso8601) }
        // The cheapest price only changes on days where some price starts or has just ended.
        let ranges = all.compactMap { point in day(point.from).flatMap { from in day(point.to).map { (from: from, to: max($0, from), cents: point.cents) } } }
        let edges = Set(ranges.flatMap { [$0.from, $0.to, $0.to.addingTimeInterval(86_400)] }).sorted()
        return edges.compactMap { edge in
            ranges.filter { $0.from <= edge && edge <= $0.to }.map(\.cents).min().map { Point(date: edge, euros: Double($0) / 100) }
        }
    }

    var body: some View {
        let points = Self.points(size.history ?? [])
        if points.count > 2, let low = points.map(\.euros).min(), let high = points.map(\.euros).max() {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle("Preisverlauf")
                Text("Günstigster Preis am Tag, zwischen \(low.formatted(.currency(code: "EUR"))) und \(high.formatted(.currency(code: "EUR")))").font(.pw(15)).foregroundStyle(Color.pwMuted)
                Chart(points) { point in
                    AreaMark(x: .value("Tag", point.date), yStart: .value("Boden", low * 0.92), yEnd: .value("Preis", point.euros))
                        .interpolationMethod(.stepEnd)
                        .foregroundStyle(LinearGradient(colors: [Color.pwDown.opacity(0.25), Color.pwDown.opacity(0)], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("Tag", point.date), y: .value("Preis", point.euros))
                        .interpolationMethod(.stepEnd)
                        .foregroundStyle(Color.pwDown)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                }
                .chartYScale(domain: low * 0.92...max(high * 1.04, low * 0.92 + 0.01))
                .chartYAxis {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine().foregroundStyle(Color.pwLine)
                        AxisValueLabel { if let euros = value.as(Double.self) { Text(euros.formatted(.currency(code: "EUR"))).font(.pw(12)) } }
                    }
                }
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { AxisValueLabel(format: .dateTime.day().month(.abbreviated).locale(german)) } }
                .frame(height: 170)
            }
            .card()
        }
    }
}
