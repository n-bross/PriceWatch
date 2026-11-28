//
//  OffersView.swift
//  PriceWatch
//
//  Browse current retail offers, grouped by retailer.
//

import SwiftUI
import Supabase

@MainActor
final class OffersViewModel: ObservableObject {
    @Published var offers: [Offer] = []
    @Published var errorMessage: String?
    @Published var isLoading = false

    /// Incremented per load; only the newest load may publish results and
    /// clear `isLoading`, so overlapping loads (initial + pull-to-refresh)
    /// can't overwrite each other.
    private var loadGeneration = 0

    var retailers: [String] {
        Array(Set(offers.map(\.retailer))).sorted()
    }

    func offers(for retailer: String) -> [Offer] {
        offers.filter { $0.retailer == retailer }.sorted { $0.name < $1.name }
    }

    func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        isLoading = true
        // Only offers that are active today: started already and not yet expired.
        let today = sqlDateToday()
        do {
            let fetched: [Offer] = try await supabase
                .from("offers")
                .select("id, retailer, name, price_cents, regular_price_cents, unit, valid_from, valid_until")
                .lte("valid_from", value: today)
                .gte("valid_until", value: today)
                .order("retailer")
                .execute()
                .value
            guard generation == loadGeneration else { return }
            offers = fetched
        } catch {
            guard generation == loadGeneration else { return }
            if !(error is CancellationError) {
                errorMessage = error.localizedDescription
            }
        }
        isLoading = false
    }
}

struct OffersView: View {
    @StateObject private var viewModel = OffersViewModel()
    @State private var searchText = ""

    var body: some View {
        NavigationStack {
            // The list stays mounted (also when empty) so pull-to-refresh
            // keeps working; the empty state is only an overlay.
            List {
                ForEach(filteredRetailers, id: \.self) { retailer in
                    Section(retailer) {
                        ForEach(filteredOffers(for: retailer)) { offer in
                            OfferRowView(offer: offer)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .overlay {
                if viewModel.offers.isEmpty && !viewModel.isLoading {
                    ContentUnavailableView {
                        Label("Keine Angebote", systemImage: "percent")
                    } description: {
                        Text("Aktuell sind keine Angebote verfügbar.")
                    } actions: {
                        Button("Erneut laden") {
                            Task { await viewModel.load() }
                        }
                    }
                }
            }
            .navigationTitle("Angebote")
            .searchable(text: $searchText, prompt: "Angebote durchsuchen")
            .refreshable { await viewModel.load() }
            .task { await viewModel.load() }
            .alert(
                "Fehler",
                isPresented: Binding(
                    get: { viewModel.errorMessage != nil },
                    set: { if !$0 { viewModel.errorMessage = nil } }
                )
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(viewModel.errorMessage ?? "")
            }
        }
    }

    private var filteredRetailers: [String] {
        viewModel.retailers.filter { !filteredOffers(for: $0).isEmpty }
    }

    private func filteredOffers(for retailer: String) -> [Offer] {
        let all = viewModel.offers(for: retailer)
        guard !searchText.isEmpty else { return all }
        return all.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
    }
}

struct OfferRowView: View {
    let offer: Offer

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(offer.name)
                HStack(spacing: 6) {
                    if let unit = offer.unit {
                        Text(unit)
                    }
                    Text("bis \(germanDateString(sqlDate: offer.validUntil))")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text(euroString(cents: offer.priceCents))
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.green)
                if let regular = offer.regularPriceCents {
                    Text(euroString(cents: regular))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .strikethrough()
                }
            }
        }
        .padding(.vertical, 2)
    }
}

#Preview {
    OffersView()
}
