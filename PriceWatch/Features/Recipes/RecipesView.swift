//
//  RecipesView.swift
//  PriceWatch
//
//  The recipe collection.
//

import SwiftUI

enum RecipeOrder: String, CaseIterable, Identifiable {
    case newest = "Neueste"
    case best = "Beste"
    case fastest = "Schnellste"

    var id: String { rawValue }
}

struct RecipesView: View {
    @ObservedObject var kitchen = KitchenStore.shared
    @AppStorage("pw.recipe_order") private var order: RecipeOrder = .newest
    @State private var search = ""
    @State private var isImporting = false
    @State private var isWriting = false
    @State private var path: [UUID] = []

    private var recipes: [Recipe] {
        let found = search.isEmpty ? kitchen.recipes : kitchen.recipes.filter { recipe in
            recipe.title.localizedCaseInsensitiveContains(search) || recipe.ingredients.contains { $0.name.localizedCaseInsensitiveContains(search) }
        }
        switch order {
        case .newest: return found.sorted { $0.createdAt > $1.createdAt }
        case .best: return found.sorted { ($0.rating, $0.createdAt) > ($1.rating, $1.createdAt) }
        case .fastest: return found.sorted { ($0.totalMinutes ?? .max) < ($1.totalMinutes ?? .max) }
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 14) {
                    ScreenHeader(title: "Rezepte", subtitle: kitchen.recipes.isEmpty ? nil : kitchen.recipes.count == 1 ? "1 Rezept" : "\(kitchen.recipes.count) Rezepte") {
                        Menu {
                            Button("Aus dem Internet oder Text", systemImage: "square.and.arrow.down") { isImporting = true }
                            Button("Selbst schreiben", systemImage: "square.and.pencil") { isWriting = true }
                        } label: { RoundIcon(symbol: "plus") }
                            .accessibilityLabel("Rezept hinzufügen")
                    }
                    if kitchen.recipes.isEmpty {
                        VStack(spacing: 10) {
                            EmptyHint(symbol: "fork.knife", title: "Noch keine Rezepte", text: "Füge den Link einer Rezeptseite ein. Zutaten, Zeiten und Schritte werden übernommen.")
                            Button("Rezept importieren") { isImporting = true }.buttonStyle(.main)
                            Button("Selbst schreiben") { isWriting = true }.buttonStyle(.soft)
                        }
                        .card()
                    } else {
                        HStack(spacing: 8) {
                            HStack(spacing: 8) {
                                Image(systemName: "magnifyingglass").foregroundStyle(Color.pwMuted)
                                TextField("Gericht oder Zutat", text: $search).font(.pw(16)).autocorrectionDisabled()
                            }
                            .padding(.horizontal, 15).frame(minHeight: 44).background(Color.pwFill, in: Capsule())
                            Menu {
                                Picker("Reihenfolge", selection: $order) { ForEach(RecipeOrder.allCases) { Text($0.rawValue).tag($0) } }
                            } label: { PillLabel(text: order.rawValue, isMenu: true) }
                                .buttonStyle(.plain)
                        }
                        if recipes.isEmpty { EmptyHint(symbol: "magnifyingglass", title: "Nichts gefunden", text: "Kein Rezept passt zu „\(search)“.") }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 12)], spacing: 12) {
                            ForEach(recipes) { recipe in
                                NavigationLink(value: recipe.id) { RecipeTile(recipe: recipe) }.buttonStyle(.tile)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 40)
            }
            .background(Color.pwCanvas)
            .scrollDismissesKeyboard(.immediately)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: UUID.self) { RecipeDetailView(recipeId: $0) }
            .sheet(isPresented: $isImporting) { RecipeImportSheet { path = [$0.id] } }
            .sheet(isPresented: $isWriting) { RecipeEditView(recipe: Recipe()) { path = [$0.id] } }
        }
    }
}

struct RecipeTile: View {
    let recipe: Recipe

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            AmbientBackground(ambient: recipe.ambient)
            Color.clear.overlay {
                Picture(path: recipe.imageURL, fill: true) {
                    Image(systemName: "fork.knife").font(.system(size: 34, weight: .light)).foregroundStyle(.white.opacity(0.4)).padding(.bottom, 50)
                }
            }
            .clipped()
            LinearGradient(colors: [.clear, .black.opacity(0.72)], startPoint: UnitPoint(x: 0.5, y: 0.35), endPoint: .bottom)
            VStack(alignment: .leading, spacing: 3) {
                Text(recipe.title).font(.pw(17, .semibold)).tracking(-0.3).lineLimit(3).multilineTextAlignment(.leading)
                HStack(spacing: 10) {
                    if let total = recipe.totalMinutes { Text(minutesLabel(total)) }
                    if recipe.rating > 0 { Label("\(recipe.rating)", systemImage: "star.fill").labelStyle(.titleAndIcon).accessibilityLabel("\(recipe.rating) von 5 Sternen") }
                }
                .font(.pw(14)).opacity(0.9)
            }
            .foregroundStyle(.white)
            .padding(14)
        }
        .frame(height: 220)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
