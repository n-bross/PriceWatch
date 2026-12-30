//
//  RecipeDetailView.swift
//  PriceWatch
//
//  One recipe: times, rating, ingredients for the wanted number of batches, steps,
//  notes, and the ways to shopping list and meal plan.
//

import SwiftUI

struct RecipeDetailView: View {
    let recipeId: UUID

    @ObservedObject var kitchen = KitchenStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var times = 1
    @State private var isShopping = false
    @State private var isPlanning = false
    @State private var isEditing = false
    @State private var isCooking = false
    @State private var isDeleting = false

    var body: some View {
        if let recipe = kitchen.recipe(recipeId) { page(recipe) } else { Color.pwCanvas.ignoresSafeArea() }
    }

    private func page(_ recipe: Recipe) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                hero(recipe)
                HStack(spacing: 10) {
                    Button { isShopping = true } label: { Label("Auf die Liste", systemImage: "cart.badge.plus") }.buttonStyle(.main)
                    Button { isPlanning = true } label: { Label("Planen", systemImage: "calendar.badge.plus") }.buttonStyle(.soft)
                }
                .disabled(recipe.ingredients.isEmpty && recipe.steps.isEmpty)
                times(recipe)
                if !recipe.ingredients.isEmpty { ingredients(recipe) }
                if !recipe.steps.isEmpty { steps(recipe) }
                notes(recipe)
                if let source = recipe.sourceURL.flatMap(URL.init(string:)), let host = source.host {
                    Link("Original auf \(host.replacingOccurrences(of: "www.", with: ""))", destination: source).font(.pw(15)).frame(minHeight: 44)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 40)
        }
        .background(Color.pwCanvas)
        .scrollDismissesKeyboard(.interactively)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Bearbeiten", systemImage: "pencil") { isEditing = true }
                Menu("Mehr", systemImage: "ellipsis") {
                    ShareLink(item: recipe.shareText) { Label("Senden", systemImage: "square.and.arrow.up") }
                    Button("Löschen", systemImage: "trash", role: .destructive) { isDeleting = true }
                }
            }
        }
        .sheet(isPresented: $isShopping) { IngredientsSheet(recipes: [(recipe, times)]) }
        .sheet(isPresented: $isPlanning) { MealSheet(meal: PlannedMeal(day: sqlDateToday(), slot: .dinner, recipeId: recipe.id, title: recipe.title, times: times)) }
        .sheet(isPresented: $isEditing) { RecipeEditView(recipe: recipe) { _ in } }
        .fullScreenCover(isPresented: $isCooking) { CookingView(recipe: recipe, times: times) }
        .confirmationDialog("Rezept löschen?", isPresented: $isDeleting, titleVisibility: .visible) {
            Button("Löschen", role: .destructive) {
                dismiss()
                kitchen.delete(recipe)
            }
        } message: { Text("„\(recipe.title)“ lässt sich danach nicht wiederherstellen.") }
    }

    private func hero(_ recipe: Recipe) -> some View {
        ZStack(alignment: .bottomLeading) {
            AmbientBackground(ambient: recipe.ambient)
            Color.clear.overlay { Picture(path: recipe.imageURL, fill: true) { Color.clear } }.clipped()
            LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: UnitPoint(x: 0.5, y: 0.3), endPoint: .bottom)
            VStack(alignment: .leading, spacing: 10) {
                Text(recipe.title).font(.pw(30, .bold, relativeTo: .largeTitle)).tracking(-1.1)
                HStack(spacing: 2) {
                    ForEach(1...5, id: \.self) { star in
                        Button {
                            var changed = recipe
                            changed.rating = recipe.rating == star ? 0 : star
                            kitchen.save(changed)
                        } label: {
                            Image(systemName: star <= recipe.rating ? "star.fill" : "star").font(.system(size: 21)).frame(width: 34, height: 44)
                        }
                        .accessibilityLabel(star == 1 ? "1 Stern" : "\(star) Sterne")
                        .accessibilityAddTraits(star == recipe.rating ? .isSelected : [])
                    }
                }
                .padding(.leading, -6)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 10)
        }
        .frame(height: recipe.imageURL == nil ? 200 : 320)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private func times(_ recipe: Recipe) -> some View {
        HStack(alignment: .top) {
            fact("Vorbereiten", recipe.prepMinutes.map(minutesLabel))
            fact("Kochen", recipe.cookMinutes.map(minutesLabel))
            fact("Portionen", "\(recipe.servings * times)")
        }
        .card()
    }

    private func fact(_ title: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value ?? "offen").font(.pw(19, .semibold)).tracking(-0.4).foregroundStyle(value == nil ? Color.pwMuted : Color.pwInk).monospacedDigit()
            Text(title).font(.pw(14)).foregroundStyle(Color.pwMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func ingredients(_ recipe: Recipe) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionTitle("Zutaten")
                TimesStepper(times: $times)
            }
            ForEach(recipe.ingredients) { ingredient in
                Hairline()
                IngredientLine(ingredient: ingredient, times: times)
            }
        }
        .card()
    }

    private func steps(_ recipe: Recipe) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle("Zubereitung")
            ForEach(Array(recipe.steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("\(index + 1)").font(.pw(17, .semibold)).foregroundStyle(.tint).monospacedDigit().frame(minWidth: 18, alignment: .leading)
                    Text(step).font(.pw(16)).lineSpacing(3)
                }
            }
            Button { isCooking = true } label: { Label("Kochen starten", systemImage: "play.fill") }.buttonStyle(.soft)
        }
        .foregroundStyle(Color.pwInk)
        .card()
    }

    private func notes(_ recipe: Recipe) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle("Notizen")
            TextField("Was beim nächsten Mal anders?", text: Binding(
                get: { kitchen.recipe(recipeId)?.notes ?? "" },
                set: { text in
                    guard var now = kitchen.recipe(recipeId), now.notes != text else { return }
                    now.notes = text
                    kitchen.save(now)
                }
            ), axis: .vertical)
            .font(.pw(16))
            .lineLimit(2...)
        }
        .card()
    }
}

struct IngredientLine: View {
    let ingredient: Ingredient
    let times: Int

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(ingredient.name)
            Spacer()
            if let amount = ingredient.amountLabel(times: Double(times)) { Text(amount).foregroundStyle(Color.pwMuted).monospacedDigit() }
        }
        .font(.pw(16))
        .foregroundStyle(Color.pwInk)
        .accessibilityElement(children: .combine)
    }
}

/// How often the recipe is cooked.
struct TimesStepper: View {
    @Binding var times: Int

    var body: some View {
        HStack(spacing: 0) {
            Button { times = max(1, times - 1) } label: { Image(systemName: "minus").frame(width: 42, height: 40) }.disabled(times <= 1)
            Text("\(times)×").font(.pw(16, .semibold)).monospacedDigit().frame(minWidth: 30)
            Button { times = min(30, times + 1) } label: { Image(systemName: "plus").frame(width: 42, height: 40) }.disabled(times >= 30)
        }
        .font(.system(size: 14, weight: .bold))
        .foregroundStyle(Color.pwInk)
        .background(Color.pwFill, in: Capsule())
        .buttonStyle(.borderless)
        .fixedSize()
        .accessibilityElement()
        .accessibilityLabel("Wie oft kochen")
        .accessibilityValue("\(times) Mal")
        .accessibilityAdjustableAction { times = $0 == .increment ? min(30, times + 1) : max(1, times - 1) }
    }
}

/// Ingredients of one or more recipes on their way to a shopping list.
struct IngredientsSheet: View {
    let recipes: [(recipe: Recipe, times: Int)]

    @ObservedObject var repo = ShoppingListRepository.shared
    @Environment(\.dismiss) private var dismiss
    @State private var counts: [Int]
    @State private var skipped: Set<UUID> = []
    @State private var listId: UUID?

    init(recipes: [(Recipe, Int)]) {
        self.recipes = recipes.map { (recipe: $0.0, times: $0.1) }
        _counts = State(initialValue: recipes.map(\.1))
    }

    private var drafts: [ItemDraft] {
        recipes.indices.flatMap { index in
            KitchenStore.drafts(for: recipes[index].recipe, times: counts[index], only: Set(recipes[index].recipe.ingredients.map(\.id)).subtracting(skipped))
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if repo.lists.count > 1 {
                    Picker("Liste", selection: $listId) { ForEach(repo.lists) { Text($0.name).tag(Optional($0.id)) } }
                }
                ForEach(recipes.indices, id: \.self) { index in
                    Section {
                        ForEach(recipes[index].recipe.ingredients) { ingredient in
                            let isOn = !skipped.contains(ingredient.id)
                            Button { if isOn { skipped.insert(ingredient.id) } else { skipped.remove(ingredient.id) } } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: isOn ? "checkmark.circle.fill" : "circle").font(.system(size: 21))
                                        .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.pwMuted))
                                    IngredientLine(ingredient: ingredient, times: counts[index]).opacity(isOn ? 1 : 0.5)
                                }
                            }
                            .accessibilityAddTraits(isOn ? .isSelected : [])
                        }
                    } header: {
                        HStack {
                            Text(recipes[index].recipe.title).font(.pw(17, .semibold)).foregroundStyle(Color.pwInk).textCase(nil)
                            Spacer()
                            TimesStepper(times: $counts[index]).textCase(nil)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .pwForm()
            .navigationTitle("Zutaten einkaufen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                Button(drafts.count == 1 ? "1 Zutat hinzufügen" : "\(drafts.count) Zutaten hinzufügen") {
                    let chosen = drafts, target = listId
                    dismiss()
                    Task {
                        var id = target
                        if id == nil { id = await repo.ensurePrimaryList()?.id }
                        if let id { await repo.add(chosen, to: id) }
                    }
                }
                .buttonStyle(.main)
                .disabled(drafts.isEmpty)
                .padding(16)
                .background(.bar)
            }
            .task { if !repo.lists.isEmpty { listId = await repo.ensurePrimaryList()?.id } }
        }
    }
}

/// Large type, one step at a time, and the display stays on.
struct CookingView: View {
    let recipe: Recipe
    let times: Int

    @Environment(\.dismiss) private var dismiss
    @State private var step = 0
    @State private var showsIngredients = false

    var body: some View {
        ZStack {
            AmbientBackground(ambient: recipe.ambient, center: UnitPoint(x: 0.8, y: 0.1)).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Schritt \(step + 1) von \(recipe.steps.count)").font(.pw(16, .semibold)).monospacedDigit()
                    Spacer()
                    Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44).background(.white.opacity(0.18), in: Circle()) }
                        .accessibilityLabel("Kochen beenden")
                }
                TabView(selection: $step) {
                    ForEach(Array(recipe.steps.enumerated()), id: \.offset) { index, text in
                        ScrollView {
                            Text(text).font(.pw(29, .semibold, relativeTo: .title)).tracking(-0.7).lineSpacing(5)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12)
                        }
                        .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                HStack(spacing: 10) {
                    Button { withAnimation { step -= 1 } } label: { arrow("chevron.left") }.disabled(step == 0).opacity(step == 0 ? 0.4 : 1).accessibilityLabel("Vorheriger Schritt")
                    Button { showsIngredients = true } label: {
                        Text("Zutaten").font(.pw(17, .semibold)).frame(maxWidth: .infinity, minHeight: 56).background(.white.opacity(0.18), in: Capsule())
                    }
                    Button { if step + 1 < recipe.steps.count { withAnimation { step += 1 } } else { dismiss() } } label: {
                        arrow(step + 1 < recipe.steps.count ? "chevron.right" : "checkmark")
                    }
                    .accessibilityLabel(step + 1 < recipe.steps.count ? "Nächster Schritt" : "Fertig")
                }
            }
            .foregroundStyle(.white)
            .padding(20)
        }
        .environment(\.colorScheme, .dark)
        .sheet(isPresented: $showsIngredients) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    SectionTitle(times > 1 ? "Zutaten für \(times)×" : "Zutaten")
                    ForEach(recipe.ingredients) { IngredientLine(ingredient: $0, times: times) }
                }
                .padding(20)
            }
            .presentationDetents([.medium, .large])
        }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private func arrow(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 20, weight: .bold)).frame(width: 72, height: 56).background(.white.opacity(0.18), in: Capsule())
    }
}
