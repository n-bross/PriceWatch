//
//  OffersView.swift
//  PriceWatch
//
//  Live GSA offers browser & regular-price search with postcode/radius filter,
//  chain chips, sorting, detail sheet, and one-tap add to shopping list.
//

import SwiftUI

enum OffersBrowseMode: String, CaseIterable, Identifiable {
    case offers = "Angebote"
    case search = "Preissuche"

    var id: String { rawValue }
}

@MainActor
final class OffersViewModel: ObservableObject {
    @Published var mode: OffersBrowseMode = .offers
    @Published var offers: [GSAOffer] = []
    @Published var listings: [GSAListing] = []
    @Published var selectedChain: String?
    @Published var sort: GSAOfferSort = .discount
    @Published var isLoading = false
    @Published var errorMessage: String?

    private var loadGeneration = 0

    static let featuredChains: [(slug: String, name: String)] = [
        ("rewe", "REWE"),
        ("lidl", "Lidl"),
        ("aldi-sued", "ALDI SÜD"),
        ("edeka", "EDEKA"),
        ("kaufland", "Kaufland"),
        ("penny", "PENNY"),
        ("netto-md", "Netto"),
        ("dm", "dm"),
        ("globus", "Globus"),
        ("knuspr", "Knuspr"),
        ("aldi-nord", "ALDI Nord"),
        ("rossmann", "Rossmann"),
    ]

    func load(query: String) async {
        loadGeneration += 1
        let generation = loadGeneration
        let settings = GSASettingsStore.shared
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let chainFilter = selectedChain.map { [$0] } ?? []

        if mode == .search && trimmed.count < 2 {
            listings = []
            isLoading = false
            return
        }

        isLoading = true
        errorMessage = nil

        do {
            switch mode {
            case .offers:
                let response = try await GSAClient.shared.fetchOffers(
                    query: trimmed.isEmpty ? nil : trimmed,
                    chains: chainFilter,
                    zip: settings.normalizedZip,
                    radiusKm: settings.radiusKm,
                    sort: sort,
                    limit: 80
                )
                guard generation == loadGeneration else { return }
                offers = response.items
            case .search:
                let sortParam: String = switch sort {
                case .price: "price"
                case .unitPrice: "unit_price"
                default: "relevance"
                }
                let response = try await GSAClient.shared.searchListings(
                    query: trimmed,
                    chains: chainFilter,
                    zip: settings.normalizedZip,
                    radiusKm: settings.radiusKm,
                    sort: sortParam,
                    limit: 50
                )
                guard generation == loadGeneration else { return }
                listings = response.items ?? []
            }
        } catch {
            guard generation == loadGeneration else { return }
            if !(error is CancellationError) {
                errorMessage = error.localizedDescription
            }
        }
        if generation == loadGeneration {
            isLoading = false
        }
    }
}

struct OffersView: View {
    @StateObject private var viewModel = OffersViewModel()
    @ObservedObject var gsaSettings = GSASettingsStore.shared
    @ObservedObject var repo = ShoppingListRepository.shared

    @State private var searchText = ""
    @State private var selectedOffer: GSAOffer?
    @State private var isEditingLocation = false
    @State private var toastMessage: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                controlsHeader
                contentBody
            }
            .background(Color.pwCanvas)
            .navigationTitle("Angebote")
            .searchable(
                text: $searchText,
                prompt: viewModel.mode == .offers ? "Angebote durchsuchen …" : "Regalpreise suchen …"
            )
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Sortierung", selection: $viewModel.sort) {
                            ForEach(GSAOfferSort.allCases) { option in
                                Text(option.label).tag(option)
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                    }
                    .accessibilityLabel("Sortieren")
                }
            }
            .task(id: reloadTrigger) {
                if !searchText.isEmpty {
                    try? await Task.sleep(for: .milliseconds(250))
                }
                guard !Task.isCancelled else { return }
                await viewModel.load(query: searchText)
            }
            .sheet(item: $selectedOffer) { offer in
                OfferDetailSheet(offer: offer) { listId in
                    let added = await repo.addOffer(offer, to: listId)
                    if added {
                        showToast("„\(offer.title)“ auf Liste gesetzt")
                    }
                }
            }
            .sheet(isPresented: $isEditingLocation) {
                LocationPickerSheet()
            }
            .overlay(alignment: .bottom) {
                if let toastMessage {
                    Text(toastMessage)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color.pwEmerald, in: Capsule())
                        .shadow(color: .black.opacity(0.18), radius: 10, x: 0, y: 4)
                        .padding(.bottom, 14)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.22), value: toastMessage)
        }
    }

    private var reloadTrigger: String {
        "\(viewModel.mode.rawValue)|\(viewModel.selectedChain ?? "")|\(viewModel.sort.rawValue)|\(gsaSettings.zipCode)|\(Int(gsaSettings.radiusKm))|\(searchText)"
    }

    private var controlsHeader: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Picker("Modus", selection: $viewModel.mode) {
                    ForEach(OffersBrowseMode.allCases) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .pickerStyle(.segmented)

                Button {
                    isEditingLocation = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "mappin.and.ellipse")
                            .font(.caption.weight(.semibold))
                        Text(gsaSettings.normalizedZip.map { "\($0) · \(Int(gsaSettings.radiusKm)) km" } ?? "PLZ")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .lineLimit(1)
                    }
                    .foregroundStyle(gsaSettings.normalizedZip != nil ? Color.pwEmerald : .secondary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(
                        gsaSettings.normalizedZip != nil ? Color.pwEmeraldTint : Color.pwSurface,
                        in: Capsule()
                    )
                    .overlay(Capsule().strokeBorder(Color.pwBorder))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chainChip(slug: nil, label: "Alle Märkte")
                    ForEach(OffersViewModel.featuredChains, id: \.slug) { chain in
                        chainChip(slug: chain.slug, label: chain.name)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
        .padding(.vertical, 8)
        .background(Color.pwCanvas)
    }

    private func chainChip(slug: String?, label: String) -> some View {
        let selected = viewModel.selectedChain == slug
        return Button {
            viewModel.selectedChain = selected ? nil : slug
        } label: {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(selected ? .white : .primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(selected ? Color.pwEmerald : Color.pwSurface, in: Capsule())
                .overlay(
                    Capsule().strokeBorder(selected ? Color.clear : Color.pwBorder)
                )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var contentBody: some View {
        if let error = viewModel.errorMessage, viewModel.offers.isEmpty && viewModel.listings.isEmpty {
            ScrollView {
                ContentUnavailableView {
                    Label("GSA nicht erreichbar", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(error)
                } actions: {
                    Button("Erneut laden") {
                        Task { await viewModel.load(query: searchText) }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.pwEmerald)
                }
                .padding(.top, 48)
            }
            .refreshable { await viewModel.load(query: searchText) }
        } else if viewModel.mode == .offers {
            offersList
        } else {
            listingsList
        }
    }

    private var offersList: some View {
        List {
            ForEach(viewModel.offers) { offer in
                GSAOfferRow(offer: offer) {
                    Task {
                        let added = await repo.addOffer(offer)
                        if added { showToast("„\(offer.title)“ auf Liste gesetzt") }
                    }
                }
                .listRowBackground(Color.pwSurface)
                .contentShape(Rectangle())
                .onTapGesture { selectedOffer = offer }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .refreshable { await viewModel.load(query: searchText) }
        .overlay {
            if viewModel.isLoading && viewModel.offers.isEmpty {
                ProgressView("Lade Live-Angebote aus GSA …")
                    .font(.subheadline)
            } else if !viewModel.isLoading && viewModel.offers.isEmpty {
                ContentUnavailableView(
                    "Keine Angebote gefunden",
                    systemImage: "percent",
                    description: Text("Versuche einen anderen Suchbegriff, Markt oder einen größeren Umkreis.")
                )
            }
        }
    }

    private var listingsList: some View {
        List {
            ForEach(viewModel.listings) { listing in
                GSAListingRow(listing: listing) {
                    Task {
                        guard let listId = await repo.ensurePrimaryList()?.id else { return }
                        let added = await repo.addItem(
                            to: listId,
                            name: listing.name,
                            quantity: listing.quantity,
                            unit: listing.unit,
                            priceCents: listing.price?.priceCents
                        )
                        if added { showToast("„\(listing.name)“ auf Liste gesetzt") }
                    }
                }
                .listRowBackground(Color.pwSurface)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .refreshable { await viewModel.load(query: searchText) }
        .overlay {
            if searchText.trimmingCharacters(in: .whitespaces).count < 2 {
                ContentUnavailableView(
                    "Regalpreise vergleichen",
                    systemImage: "magnifyingglass",
                    description: Text("Suche nach Produkten (z. B. „Vollmilch“, „Paulaner Spezi“, „Butter“), um über 117.000 GSA-Preise zu vergleichen.")
                )
            } else if viewModel.isLoading && viewModel.listings.isEmpty {
                ProgressView("Durchsuche GSA …")
                    .font(.subheadline)
            } else if !viewModel.isLoading && viewModel.listings.isEmpty {
                ContentUnavailableView(
                    "Keine Artikel gefunden",
                    systemImage: "tray",
                    description: Text("Für „\(searchText)“ gab es keinen Treffer im gewählten Filter.")
                )
            }
        }
    }

    private func showToast(_ text: String) {
        toastMessage = text
        Task {
            try? await Task.sleep(for: .seconds(2.1))
            if toastMessage == text { toastMessage = nil }
        }
    }
}

// MARK: - Shared Offer & Listing Rows

struct OfferThumbnail: View {
    let urlString: String?
    var size: CGFloat = 56

    var body: some View {
        Group {
            if let urlString, let url = URL(string: urlString) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFit()
                            .padding(3)
                    default:
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .background(Color.pwSubtle, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.pwBorder))
    }

    private var placeholder: some View {
        Image(systemName: "tag")
            .font(.system(size: size * 0.34))
            .foregroundStyle(.tertiary)
    }
}

struct GSAOfferRow: View {
    let offer: GSAOffer
    let onQuickAdd: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            OfferThumbnail(urlString: offer.imageUrl, size: 54)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    ChainBadge(slug: offer.chain, name: offer.chainName)
                    if let km = offer.location?.badgeText {
                        Text(km)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    if let pct = offer.formattedDiscount {
                        Text(pct)
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(Color.pwDeal)
                    }
                }

                Text(offer.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)

                HStack(spacing: 5) {
                    if let unit = offer.unitPriceLabel {
                        Text(unit)
                            .lineLimit(1)
                    } else if let qty = offer.quantity, !qty.isEmpty {
                        Text(qty)
                            .lineLimit(1)
                    }
                    if let valid = offer.validityLabel {
                        Text("· \(valid)")
                            .lineLimit(1)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            VStack(alignment: .trailing, spacing: 3) {
                if let p = offer.priceCents {
                    Text(euroString(cents: p))
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(Color.pwDeal)
                }
                if let reg = offer.regularPriceCents {
                    Text(euroString(cents: reg))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .strikethrough()
                }
                if let appCents = offer.appPriceCents {
                    Text("App \(euroString(cents: appCents))")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Color.pwAmber)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.pwAmberTint, in: Capsule())
                }

                Button(action: onQuickAdd) {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(Color.pwEmerald)
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
                .accessibilityLabel("\(offer.title) auf Einkaufsliste")
            }
        }
        .padding(.vertical, 4)
    }
}

struct GSAListingRow: View {
    let listing: GSAListing
    let onQuickAdd: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            OfferThumbnail(urlString: listing.imageUrl, size: 50)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    ChainBadge(slug: listing.chain, name: listing.chainName)
                    if let km = listing.location?.badgeText {
                        Text(km)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Text(listing.name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)

                HStack(spacing: 6) {
                    if let size = listing.packSizeLabel {
                        Text(size)
                    }
                    if let up = listing.price?.unitPrice?.formatted {
                        Text("· \(up)")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }

            Spacer(minLength: 4)

            VStack(alignment: .trailing, spacing: 4) {
                if let price = listing.price {
                    Text(euroString(cents: price.priceCents))
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(Color.pwEmerald)
                }
                Button(action: onQuickAdd) {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(Color.pwEmerald)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(listing.name) auf Einkaufsliste")
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Offer Detail Sheet

struct OfferDetailSheet: View {
    let offer: GSAOffer
    let onAddToList: (UUID?) async -> Void

    @ObservedObject var repo = ShoppingListRepository.shared
    @Environment(\.dismiss) private var dismiss
    @State private var selectedListId: UUID?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .top, spacing: 16) {
                        OfferThumbnail(urlString: offer.imageUrl, size: 96)

                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                ChainBadge(slug: offer.chain, name: offer.chainName)
                                if let pct = offer.formattedDiscount {
                                    Text(pct)
                                        .font(.caption.weight(.bold).monospacedDigit())
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3)
                                        .background(Color.pwDeal, in: Capsule())
                                }
                            }

                            Text(offer.title)
                                .font(.title3.weight(.bold))

                            if let brand = offer.brand, !brand.isEmpty {
                                Text(brand)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    // Price block
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            if let price = offer.priceCents {
                                Text(euroString(cents: price))
                                    .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(Color.pwDeal)
                            }
                            if let regular = offer.regularPriceCents {
                                Text(euroString(cents: regular))
                                    .font(.title3.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .strikethrough()
                            }
                            Spacer()
                            if let unit = offer.unitPriceLabel {
                                Text(unit)
                                    .font(.footnote.weight(.medium).monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }

                        if let appCents = offer.appPriceCents {
                            HStack(spacing: 8) {
                                Image(systemName: "iphone.gen3")
                                Text("Mit Kunden-App: \(euroString(cents: appCents))")
                                    .fontWeight(.semibold)
                            }
                            .font(.subheadline)
                            .foregroundStyle(Color.pwAmber)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.pwAmberTint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }

                        if let conditions = offer.conditions, !conditions.isEmpty {
                            Text(conditions)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }

                        if let valid = offer.validityLabel {
                            Label("Gültig \(valid)", systemImage: "calendar")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(16)
                    .background(Color.pwSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.pwBorder))

                    // Nearest Store Card
                    if let store = offer.location?.store {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Label(store.name ?? offer.chainName, systemImage: "storefront")
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                if let km = offer.location?.badgeText {
                                    Text(km)
                                        .font(.caption.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(Color.pwEmerald)
                                }
                            }
                            if let addr = store.shortAddress {
                                Text(addr)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            if let mapsStr = store.mapsUrl, let url = URL(string: mapsStr) {
                                Link(destination: url) {
                                    Label("In Karten öffnen", systemImage: "map")
                                        .font(.footnote.weight(.semibold))
                                }
                                .tint(Color.pwEmerald)
                            }
                        }
                        .padding(16)
                        .background(Color.pwSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.pwBorder))
                    }

                    // Add to shopping list
                    VStack(spacing: 10) {
                        if repo.lists.count > 1 {
                            Picker("Einkaufsliste", selection: $selectedListId) {
                                ForEach(repo.lists) { list in
                                    Text(list.name).tag(Optional(list.id))
                                }
                            }
                            .pickerStyle(.menu)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        Button {
                            Task {
                                await onAddToList(selectedListId ?? repo.activeList?.id)
                                dismiss()
                            }
                        } label: {
                            Label("Auf Einkaufsliste setzen", systemImage: "cart.badge.plus")
                                .font(.body.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .frame(height: 50)
                                .foregroundStyle(.white)
                                .background(Color.pwEmerald, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }
                }
                .padding(16)
            }
            .background(Color.pwCanvas)
            .navigationTitle("Angebotsdetails")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
            .onAppear {
                selectedListId = repo.activeList?.id
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Postcode & Radius Picker Sheet

struct LocationPickerSheet: View {
    @ObservedObject var gsaSettings = GSASettingsStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var draftZip = ""
    @State private var draftRadius: Double = 15
    @State private var lookupInfo: GSAPostcodeInfo?
    @State private var lookupError: String?
    @State private var isChecking = false

    private let radii: [Double] = [5, 10, 15, 25, 50]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField("Postleitzahl (z. B. 85567)", text: $draftZip)
                            .keyboardType(.numberPad)
                        if isChecking {
                            ProgressView().controlSize(.small)
                        }
                    }

                    Picker("Umkreis", selection: $draftRadius) {
                        ForEach(radii, id: \.self) { r in
                            Text("\(Int(r)) km").tag(r)
                        }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Standort für Angebote & Preis-Alarme")
                } footer: {
                    if let lookupError {
                        Text(lookupError).foregroundStyle(Color.pwDeal)
                    } else if let info = lookupInfo {
                        Text("\(info.place) — \(info.chains.count) Supermarkt-Ketten im Umkreis von \(Int(info.radiusKm)) km.")
                    } else {
                        Text("Ohne PLZ zeigt GSA bundesweite Angebote.")
                    }
                }

                if let info = lookupInfo, !info.chains.isEmpty {
                    Section("Märkte in der Nähe") {
                        ForEach(info.chains.prefix(12)) { chain in
                            HStack {
                                ChainBadge(slug: chain.slug, name: chain.name)
                                Spacer()
                                if let km = chain.distanceKm {
                                    Text(String(format: "%.1f km", km).replacingOccurrences(of: ".", with: ","))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }

                if !draftZip.isEmpty {
                    Section {
                        Button("Standortfilter entfernen (Deutschlandweit)", role: .destructive) {
                            draftZip = ""
                            gsaSettings.zipCode = ""
                            gsaSettings.placeName = ""
                            lookupInfo = nil
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle("Standort")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Speichern") {
                        gsaSettings.zipCode = draftZip.trimmingCharacters(in: .whitespacesAndNewlines)
                        gsaSettings.radiusKm = draftRadius
                        if let info = lookupInfo {
                            gsaSettings.placeName = info.place
                        } else if gsaSettings.zipCode.isEmpty {
                            gsaSettings.placeName = ""
                        }
                        dismiss()
                        Task { await ShoppingListRepository.shared.refreshAllDeals(notifyNewDeals: false) }
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                draftZip = gsaSettings.zipCode
                draftRadius = gsaSettings.radiusKm
            }
            .task(id: "\(draftZip)|\(Int(draftRadius))") {
                let trimmed = draftZip.trimmingCharacters(in: .whitespacesAndNewlines)
                guard trimmed.count == 5, trimmed.allSatisfy(\.isNumber) else {
                    lookupInfo = nil
                    lookupError = nil
                    return
                }
                isChecking = true
                lookupError = nil
                do {
                    lookupInfo = try await GSAClient.shared.fetchPostcode(trimmed, radiusKm: draftRadius)
                } catch {
                    lookupInfo = nil
                    lookupError = error.localizedDescription
                }
                isChecking = false
            }
        }
    }
}

#Preview {
    OffersView()
}
