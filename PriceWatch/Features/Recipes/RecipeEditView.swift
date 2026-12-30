//
//  RecipeEditView.swift
//  PriceWatch
//
//  Writing or correcting a recipe, and importing one from a link or copied text.
//

import SwiftUI

struct RecipeEditView: View {
    let onSaved: (Recipe) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var recipe: Recipe
    @State private var ingredients: String
    @State private var steps: String

    private let original: Recipe

    init(recipe: Recipe, onSaved: @escaping (Recipe) -> Void) {
        self.onSaved = onSaved
        original = recipe
        _recipe = State(initialValue: recipe)
        _ingredients = State(initialValue: recipe.ingredients.map(Self.line).joined(separator: "\n"))
        _steps = State(initialValue: recipe.steps.joined(separator: "\n\n"))
    }

    private static func line(_ ingredient: Ingredient) -> String {
        [ingredient.amountLabel(), ingredient.name].compactMap { $0 }.joined(separator: " ")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section { TextField("Name des Gerichts", text: $recipe.title) }
                Section {
                    number("Vorbereiten (Minuten)", $recipe.prepMinutes)
                    number("Kochen (Minuten)", $recipe.cookMinutes)
                    Stepper("Portionen: \(recipe.servings)", value: $recipe.servings, in: 1...50)
                }
                Section {
                    TextField("200 g Mehl\n2 Eier", text: $ingredients, axis: .vertical).lineLimit(5...)
                } header: { Text("Zutaten") } footer: { Text("Eine Zutat pro Zeile, die Menge zuerst.") }
                Section {
                    TextField("Teig rühren und 10 Minuten ruhen lassen.", text: $steps, axis: .vertical).lineLimit(5...)
                } header: { Text("Zubereitung") } footer: { Text("Eine Zeile pro Schritt.") }
                Section("Notizen") { TextField("Notizen", text: $recipe.notes, axis: .vertical).lineLimit(2...) }
                Section("Bild") {
                    TextField("https://", text: Binding(get: { recipe.imageURL ?? "" }, set: { recipe.imageURL = $0.isEmpty ? nil : $0 }))
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
            }
            .pwForm()
            .navigationTitle(original.title.isEmpty ? "Neues Rezept" : "Rezept bearbeiten")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern", action: save).disabled(recipe.title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func number(_ title: String, _ value: Binding<Int?>) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField("offen", value: value, format: .number).keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(maxWidth: 80)
        }
    }

    private func save() {
        func lines(_ text: String) -> [String] {
            text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        var done = recipe
        done.title = recipe.title.trimmingCharacters(in: .whitespacesAndNewlines)
        done.prepMinutes = recipe.prepMinutes.flatMap { (1...10_000).contains($0) ? $0 : nil }
        done.cookMinutes = recipe.cookMinutes.flatMap { (1...10_000).contains($0) ? $0 : nil }
        // Untouched lines keep their exact amounts instead of the rounded ones shown here.
        let known = Dictionary(original.ingredients.map { (Self.line($0), $0) }, uniquingKeysWith: { first, _ in first })
        done.ingredients = lines(ingredients).map { line in
            var ingredient = known[line] ?? Ingredient(parsing: line)
            ingredient.id = UUID()
            return ingredient
        }
        done.steps = lines(steps)
        KitchenStore.shared.save(done)
        dismiss()
        onSaved(done)
    }
}

struct RecipeImportSheet: View {
    let onSaved: (Recipe) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var usesText = false
    @State private var address = ""
    @State private var text = ""
    @State private var problem: String?
    @State private var isLoading = false
    @State private var found: Recipe?

    var body: some View {
        NavigationStack {
            Form {
                Picker("Quelle", selection: $usesText) {
                    Text("Link").tag(false)
                    Text("Text").tag(true)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())

                Section {
                    if usesText {
                        TextField("Rezepttext mit Zutaten und Zubereitung", text: $text, axis: .vertical).lineLimit(8...18)
                    } else {
                        TextField("https://www.chefkoch.de/…", text: $address)
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.go).onSubmit(start)
                        PasteButton(payloadType: String.self) { address = $0.first ?? "" }
                    }
                } footer: {
                    if let problem { Text(problem).foregroundStyle(Color.pwUp) }
                    else { Text(usesText ? "Aus einer Nachricht, einem Video oder einem Buch. Die erste Zeile wird der Name." : "Klappt mit den meisten Rezeptseiten, zum Beispiel Chefkoch, Lecker oder Kitchen Stories.") }
                }
                Section {
                    Button(action: start) {
                        HStack { Text("Rezept übernehmen"); Spacer(); if isLoading { ProgressView() } }
                    }
                    .disabled(isLoading || (usesText ? text : address).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .pwForm()
            .navigationTitle("Rezept importieren")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } } }
            .navigationDestination(item: $found) { recipe in
                RecipeEditView(recipe: recipe) { saved in
                    dismiss()
                    onSaved(saved)
                }
                .toolbar(.hidden, for: .navigationBar)
            }
        }
    }

    private func start() {
        problem = nil
        if usesText {
            found = RecipeImporter.parse(text: text)
            if found == nil { problem = "In diesem Text steht kein Rezept." }
            return
        }
        isLoading = true
        Task {
            defer { isLoading = false }
            do { found = try await RecipeImporter.load(from: address) } catch { problem = error.localizedDescription }
        }
    }
}
