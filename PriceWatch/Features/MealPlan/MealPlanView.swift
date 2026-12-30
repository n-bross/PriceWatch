//
//  MealPlanView.swift
//  PriceWatch
//
//  What is cooked on which day, and the week's ingredients on the list.
//

import SwiftUI

enum Week {
    /// Seven SQL days starting on Monday of the week `offset` weeks from now.
    static func days(offset: Int, now: Date = Date(), calendar base: Calendar = .current) -> [Date] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = base.timeZone
        calendar.firstWeekday = 2
        let start = calendar.dateInterval(of: .weekOfYear, for: now)!.start
        return (0..<7).map { calendar.date(byAdding: .day, value: offset * 7 + $0, to: start)! }
    }
}

struct MealPlanView: View {
    @ObservedObject var kitchen = KitchenStore.shared
    @State private var offset = 0
    @State private var editing: PlannedMeal?
    @State private var isShopping = false
    @State private var path: [UUID] = []

    private var days: [Date] { Week.days(offset: offset) }

    /// Past days are not shopped for any more.
    private var cookable: [(Recipe, Int)] {
        days.map { sqlDateToday(now: $0) }.filter { $0 >= sqlDateToday() }.flatMap(kitchen.meals).compactMap { meal in
            kitchen.recipe(meal.recipeId).flatMap { $0.ingredients.isEmpty ? nil : ($0, meal.times) }
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(spacing: 12) {
                        ScreenHeader(title: "Wochenplan", subtitle: range) {
                            Button { offset -= 1 } label: { RoundIcon(symbol: "chevron.left") }.accessibilityLabel("Vorherige Woche")
                            Button { offset += 1 } label: { RoundIcon(symbol: "chevron.right") }.accessibilityLabel("Nächste Woche")
                        }
                        if offset != 0 {
                            HStack { Button { offset = 0 } label: { PillLabel(text: "Diese Woche", symbol: "arrow.uturn.backward") }.buttonStyle(.plain); Spacer() }
                        }
                        if !cookable.isEmpty {
                            Button { isShopping = true } label: { Label("Zutaten auf die Liste", systemImage: "cart.badge.plus") }.buttonStyle(.main)
                        }
                        ForEach(days, id: \.self) { day in dayCard(day).id(sqlDateToday(now: day)) }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 40)
                }
                .background(Color.pwCanvas)
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: UUID.self) { RecipeDetailView(recipeId: $0) }
            .sheet(item: $editing) { MealSheet(meal: $0) }
            .sheet(isPresented: $isShopping) { IngredientsSheet(recipes: cookable) }
        }
    }

    private var range: String {
        let format = Date.FormatStyle.dateTime.day().month(.wide).locale(german)
        return "\(days[0].formatted(format)) bis \(days[6].formatted(format))"
    }

    private func dayCard(_ date: Date) -> some View {
        let day = sqlDateToday(now: date), meals = kitchen.meals(on: day), isToday = day == sqlDateToday()
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(isToday ? "Heute" : date.formatted(.dateTime.weekday(.wide).locale(german))).font(.pw(18, .semibold)).foregroundStyle(isToday ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.pwInk))
                Text(date.formatted(.dateTime.day().month(.abbreviated).locale(german))).font(.pw(15)).foregroundStyle(Color.pwMuted)
                Spacer()
                Button { editing = PlannedMeal(day: day, slot: free(meals), title: "") } label: {
                    Image(systemName: "plus").font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.pwInk).frame(width: 44, height: 36)
                }
                .accessibilityLabel("Gericht für \(date.formatted(.dateTime.weekday(.wide).locale(german))) planen")
            }
            ForEach(meals) { meal in
                Hairline()
                HStack(spacing: 12) {
                    Button { if kitchen.recipe(meal.recipeId) != nil { path = [meal.recipeId!] } else { editing = meal } } label: {
                        HStack(spacing: 12) {
                            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.clear).frame(width: 46, height: 46)
                                .background { AmbientBackground(ambient: .seeded(meal.title)) }
                                .overlay { Picture(path: kitchen.recipe(meal.recipeId)?.imageURL, fill: true) { Image(systemName: "fork.knife").foregroundStyle(.white.opacity(0.8)) } }
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(meal.title).font(.pw(16, .medium)).foregroundStyle(Color.pwInk).multilineTextAlignment(.leading)
                                Text(meal.times > 1 ? "\(meal.slot.title), \(meal.times)×" : meal.slot.title).font(.pw(14)).foregroundStyle(Color.pwMuted)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Menu {
                        Button("Ändern oder verschieben", systemImage: "pencil") { editing = meal }
                        Button("Entfernen", systemImage: "trash", role: .destructive) { remove(meal) }
                    } label: { Image(systemName: "ellipsis").foregroundStyle(Color.pwMuted).frame(width: 44, height: 44) }
                        .accessibilityLabel("Mehr zu \(meal.title)")
                }
            }
        }
        .card(padding: 14)
    }

    private func free(_ meals: [PlannedMeal]) -> MealSlot {
        [.dinner, .lunch, .breakfast].first { slot in !meals.contains { $0.slot == slot } } ?? .dinner
    }

    private func remove(_ meal: PlannedMeal) {
        kitchen.delete(meal)
        ShoppingListRepository.shared.offerUndo("„\(meal.title)“ entfernt") { KitchenStore.shared.save(meal) }
    }
}

struct MealSheet: View {
    @ObservedObject var kitchen = KitchenStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var meal: PlannedMeal
    @State private var date: Date
    @State private var search = ""

    init(meal: PlannedMeal) {
        _meal = State(initialValue: meal)
        let parts = meal.day.split(separator: "-").compactMap { Int($0) }
        _date = State(initialValue: Calendar(identifier: .gregorian).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) ?? Date())
    }

    private var recipes: [Recipe] {
        search.isEmpty ? kitchen.recipes : kitchen.recipes.filter { $0.title.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Tag", selection: $date, displayedComponents: .date)
                    Picker("Mahlzeit", selection: $meal.slot) { ForEach(MealSlot.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                    if meal.recipeId != nil { HStack { Text("Wie oft kochen"); Spacer(); TimesStepper(times: $meal.times) } }
                }
                Section("Eigener Eintrag") {
                    TextField("Reste, Pizza bestellen …", text: Binding(
                        get: { meal.recipeId == nil ? meal.title : "" },
                        set: { if meal.recipeId == nil || !$0.isEmpty { meal.title = $0; meal.recipeId = nil } }
                    ))
                }
                if !kitchen.recipes.isEmpty {
                    Section("Oder ein Rezept") {
                        if kitchen.recipes.count > 6 { TextField("Suchen", text: $search).autocorrectionDisabled() }
                        ForEach(recipes) { recipe in
                            Button {
                                meal.recipeId = recipe.id
                                meal.title = recipe.title
                            } label: {
                                HStack {
                                    Text(recipe.title).foregroundStyle(Color.pwInk)
                                    Spacer()
                                    if let total = recipe.totalMinutes { Text(minutesLabel(total)).foregroundStyle(Color.pwMuted) }
                                    if meal.recipeId == recipe.id { Image(systemName: "checkmark").foregroundStyle(.tint) }
                                }
                            }
                            .accessibilityAddTraits(meal.recipeId == recipe.id ? .isSelected : [])
                        }
                    }
                }
            }
            .pwForm()
            .navigationTitle("Gericht planen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern") {
                        meal.day = sqlDateToday(now: date)
                        meal.title = meal.title.trimmingCharacters(in: .whitespacesAndNewlines)
                        kitchen.save(meal)
                        dismiss()
                    }
                    .disabled(meal.title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}
