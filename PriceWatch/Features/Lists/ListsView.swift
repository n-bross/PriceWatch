//
//  ListsView.swift
//  PriceWatch
//

import SwiftUI

struct ListsView: View {
    @StateObject private var viewModel = ListsViewModel()
    @State private var isAddingList = false

    var body: some View {
        NavigationStack {
            Group {
                if viewModel.lists.isEmpty {
                    ContentUnavailableView(
                        "Noch keine Listen",
                        systemImage: "cart",
                        description: Text("Erstelle mit + deine erste Einkaufsliste.")
                    )
                } else {
                    List {
                        ForEach(viewModel.lists) { list in
                            NavigationLink(value: list) {
                                ListRowView(list: list)
                            }
                            .swipeActions(edge: .trailing) {
                                // Only owners may delete; members would be
                                // silently filtered out by row-level security.
                                if viewModel.isOwner(of: list) {
                                    Button(role: .destructive) {
                                        Task { await viewModel.deleteList(list) }
                                    } label: {
                                        Label("Löschen", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("Meine Listen")
            .navigationDestination(for: ShoppingList.self) { list in
                ListDetailView(list: list)
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        isAddingList = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Neue Liste")
                }
            }
            .task { await viewModel.run() }
            .sheet(isPresented: $isAddingList) {
                NewListSheet { name, color, icon in
                    try await viewModel.createList(name: name, color: color, icon: icon)
                }
                .presentationDetents([.medium])
            }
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
}

struct ListRowView: View {
    let list: ShoppingList

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(Color(listSlug: list.color).gradient)
                    .frame(width: 42, height: 42)
                Image(systemName: list.icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
            }
            Text(list.name)
                .font(.headline)
        }
        .padding(.vertical, 4)
    }
}

struct NewListSheet: View {
    let onCreate: (String, String, String) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var color = ListStyleOptions.colorSlugs[0]
    @State private var icon = ListStyleOptions.icons[0]
    @State private var isCreating = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name der Liste", text: $name)
                } footer: {
                    if let errorMessage {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                    }
                }

                Section("Farbe") {
                    HStack(spacing: 12) {
                        ForEach(ListStyleOptions.colorSlugs, id: \.self) { slug in
                            Button {
                                color = slug
                            } label: {
                                Circle()
                                    .fill(Color(listSlug: slug).gradient)
                                    .frame(width: 32, height: 32)
                                    .overlay {
                                        if slug == color {
                                            Image(systemName: "checkmark")
                                                .font(.caption.bold())
                                                .foregroundStyle(.white)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(ListStyleOptions.colorName(for: slug))
                            .accessibilityAddTraits(slug == color ? .isSelected : [])
                        }
                    }
                }

                Section("Symbol") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 8), spacing: 12) {
                        ForEach(ListStyleOptions.icons, id: \.self) { symbol in
                            Button {
                                icon = symbol
                            } label: {
                                Image(systemName: symbol)
                                    .font(.system(size: 18))
                                    .frame(width: 32, height: 32)
                                    .background(
                                        symbol == icon ? Color(listSlug: color).opacity(0.25) : .clear,
                                        in: RoundedRectangle(cornerRadius: 8)
                                    )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(ListStyleOptions.iconName(for: symbol))
                            .accessibilityAddTraits(symbol == icon ? .isSelected : [])
                        }
                    }
                }
            }
            .navigationTitle("Neue Liste")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Erstellen") {
                        let trimmed = name.trimmingCharacters(in: .whitespaces)
                        guard !trimmed.isEmpty, !isCreating else { return }
                        // Set synchronously so a second tap can't start a duplicate insert.
                        isCreating = true
                        errorMessage = nil
                        Task {
                            defer { isCreating = false }
                            do {
                                try await onCreate(trimmed, color, icon)
                                dismiss()
                            } catch {
                                errorMessage = error.localizedDescription
                            }
                        }
                    }
                    .fontWeight(.semibold)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || isCreating)
                }
            }
        }
    }
}

#Preview {
    ListsView()
}
