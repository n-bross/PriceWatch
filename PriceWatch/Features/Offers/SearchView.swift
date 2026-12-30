//
//  SearchView.swift
//  PriceWatch
//
//  Product search with price comparison, by name, by kind or by barcode.
//

import SwiftUI

struct SearchView: View {
    @ObservedObject var settings = GSASettingsStore.shared
    @State private var text = ""
    @State private var categories: [GSACategory] = []
    @State private var problem: String?
    @State private var isScanning = false
    @State private var path = NavigationPath()

    private var wanted: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 14) {
                    if wanted.count > 1 {
                        ProductList(text: wanted, category: nil)
                    } else {
                        ScreenHeader(title: "Was suchst du?", subtitle: "Preise aus Prospekten und Läden in deiner Nähe") {
                            Button { isScanning = true } label: { RoundIcon(symbol: "barcode.viewfinder") }.accessibilityLabel("Barcode scannen")
                        }
                        if let problem { EmptyHint(symbol: "wifi.slash", title: "Nicht geladen", text: problem).card() }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                            ForEach(categories) { category in
                                NavigationLink(value: CategoryLink(slug: category.slug, name: category.name)) { CategoryTile(category: category) }.buttonStyle(.tile)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 40)
            }
            .background(Color.pwCanvas)
            .scrollDismissesKeyboard(.immediately)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $text, prompt: "Produkt oder Marke")
            .navigationDestination(for: ProductLink.self) { ProductView(link: $0) }
            .navigationDestination(for: CategoryLink.self) { link in
                ScrollView {
                    VStack(spacing: 14) {
                        ScreenHeader(title: link.name)
                        ProductList(text: nil, category: link.slug)
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 40)
                }
                .background(Color.pwCanvas)
                .navigationBarTitleDisplayMode(.inline)
            }
            .sheet(isPresented: $isScanning) { ScanSheet(onSearch: { text = $0 }) }
            .task(id: "\(settings.region)|\(settings.baseURLString)") {
                problem = nil
                do { categories = try await GSAClient.shared.categories(region: settings.region) } catch {
                    if !Task.isCancelled && categories.isEmpty { problem = error.localizedDescription }
                }
            }
        }
    }
}

private struct CategoryTile: View {
    let category: GSACategory
    @State private var ambient: Ambient?

    var body: some View {
        AmbientTile(key: category.slug, ambient: ambient, center: UnitPoint(x: 0.75, y: 0.7)) {
            ZStack(alignment: .topLeading) {
                Picture(path: category.picture, onAmbient: { ambient = $0 }) { Color.clear }
                    .frame(width: 84, height: 84).shadow(color: .black.opacity(0.3), radius: 8, y: 6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                Text(category.name).font(.pw(16, .semibold)).tracking(-0.3).lineLimit(3).multilineTextAlignment(.leading)
            }
            .padding(14)
            .frame(height: 150)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Ranked products: the cheapest per kilo or litre first.
struct ProductList: View {
    let text: String?
    let category: String?

    @ObservedObject var settings = GSASettingsStore.shared
    @State private var items: [GSAFamily] = []
    @State private var chain: String?
    @State private var onlyOffers = false
    @State private var perBrand = true
    @State private var isLoading = true
    @State private var problem: String?

    private var query: String { "\(text ?? "")|\(category ?? "")|\(chain ?? "")|\(onlyOffers)|\(perBrand)|\(settings.region)" }

    var body: some View {
        VStack(spacing: 14) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Menu {
                        Picker("Markt", selection: $chain) {
                            Text("Alle Märkte").tag(String?.none)
                            ForEach(ChainBrand.common, id: \.slug) { Text($0.name).tag(Optional($0.slug)) }
                        }
                    } label: { PillLabel(text: chain.map(ChainBrand.name) ?? "Alle Märkte", isOn: chain != nil, isMenu: true) }
                    Button { onlyOffers.toggle() } label: { PillLabel(text: "Nur Angebote", isOn: onlyOffers) }.accessibilityAddTraits(onlyOffers ? .isSelected : [])
                    Button { perBrand.toggle() } label: { PillLabel(text: "Beste je Marke", isOn: perBrand) }.accessibilityAddTraits(perBrand ? .isSelected : [])
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)
            }
            .padding(.horizontal, -16)

            if let problem {
                EmptyHint(symbol: "wifi.slash", title: "Suche nicht möglich", text: problem).card()
            } else if items.isEmpty && !isLoading {
                EmptyHint(symbol: "magnifyingglass", title: "Nichts gefunden", text: "Versuch ein kürzeres Wort oder weniger Filter.").card()
            } else if items.isEmpty {
                ProgressView().padding(40)
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(Array(items.enumerated()), id: \.element.key) { index, item in
                        if index > 0 { Hairline() }
                        NavigationLink(value: ProductLink(key: item.key, name: item.name, picture: item.picture)) { row(item) }.buttonStyle(.plain)
                    }
                }
                .card()
                .opacity(isLoading ? 0.5 : 1)
            }
        }
        .task(id: query) { await load() }
    }

    private func row(_ item: GSAFamily) -> some View {
        HStack(spacing: 12) {
            Thumbnail(path: item.picture, symbol: "basket", size: 50)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.pw(16, .medium)).foregroundStyle(Color.pwInk).lineLimit(2).multilineTextAlignment(.leading)
                Text([item.best?.size?.label, item.best.flatMap { best in best.chainName.map { ChainBrand.shortName(for: best.chain ?? "", fallback: $0) } }].compactMap { $0 }.joined(separator: ", "))
                    .font(.pw(14)).foregroundStyle(Color.pwMuted).lineLimit(1)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 1) {
                if let cents = item.best?.priceCents { PriceText(cents: cents, size: 19).foregroundStyle(item.best?.offer == true ? Color.pwDown : Color.pwInk) }
                if let unit = item.best?.unitPrice { Text(unit.formatted).font(.pw(13)).foregroundStyle(Color.pwMuted).monospacedDigit() }
            }
            .fixedSize()
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func load() async {
        isLoading = true
        do {
            if text != nil { try await Task.sleep(for: .milliseconds(300)) }
            let found = try await GSAClient.shared.families(text, region: settings.region, chain: chain, category: category, perBrand: perBrand, onlyOffers: onlyOffers)
            guard !Task.isCancelled else { return }
            items = found.items.filter { $0.best?.priceCents != nil }
            problem = nil
        } catch {
            guard !Task.isCancelled else { return }
            items = []
            problem = error.localizedDescription
        }
        isLoading = false
    }
}
