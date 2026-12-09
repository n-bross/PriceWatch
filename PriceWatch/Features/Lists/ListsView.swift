//
//  ListsView.swift
//  PriceWatch
//
//  Shopping lists overview with live GSA deal counts, savings summary,
//  and hybrid Supabase/local storage indicator.
//

import SwiftUI

struct ListsView: View {
    @ObservedObject var repo = ShoppingListRepository.shared
    @ObservedObject var gsaSettings = GSASettingsStore.shared

    @State private var isAddingList = false
    @State private var editingList: ShoppingList?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    if !repo.lists.isEmpty {
                        summaryBar
                    }

                    if repo.lists.isEmpty {
                        emptyState
                    } else {
                        VStack(spacing: 10) {
                            ForEach(repo.lists) { list in
                                NavigationLink(value: list) {
                                    ListCardRow(
                                        list: list,
                                        openCount: repo.openItems(for: list.id).count,
                                        dealCount: repo.dealCount(for: list.id)
                                    )
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button {
                                        editingList = list
                                    } label: {
                                        Label("Bearbeiten", systemImage: "pencil")
                                    }
                                    if repo.isOwner(of: list) {
                                        Button(role: .destructive) {
                                            Task { await repo.deleteList(list) }
                                        } label: {
                                            Label("Löschen", systemImage: "trash")
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .background(Color.pwCanvas)
            .navigationTitle("Listen")
            .navigationDestination(for: ShoppingList.self) { list in
                ListDetailView(list: list)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        Task { await repo.refreshAllDeals(notifyNewDeals: true) }
                    } label: {
                        if repo.isRefreshingDeals {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                        }
                    }
                    .accessibilityLabel("GSA-Angebote für alle Listen prüfen")
                }

                ToolbarItem(placement: .primaryAction) {
                    Button {
                        isAddingList = true
                    } label: {
                        Image(systemName: "plus")
                            .fontWeight(.semibold)
                    }
                    .accessibilityLabel("Neue Liste")
                }
            }
            .refreshable {
                await repo.loadLists()
                await repo.refreshAllDeals(notifyNewDeals: true)
            }
            .sheet(isPresented: $isAddingList) {
                NewListSheet { name, color, icon in
                    try await repo.createList(name: name, color: color, icon: icon)
                }
                .presentationDetents([.medium])
            }
            .sheet(item: $editingList) { list in
                NewListSheet(existing: list) { name, color, icon in
                    try await repo.updateList(list, name: name, color: color, icon: icon)
                }
                .presentationDetents([.medium])
            }
            .alert(
                "Fehler",
                isPresented: Binding(
                    get: { repo.errorMessage != nil },
                    set: { if !$0 { repo.errorMessage = nil } }
                )
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(repo.errorMessage ?? "")
            }
        }
    }

    private var summaryBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text("\(repo.allOpenItems.count) offen")
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                    if repo.totalOpenDealsCount > 0 {
                        Text("·")
                            .foregroundStyle(.secondary)
                        Text("\(repo.totalOpenDealsCount) im Angebot")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.pwDeal)
                            .monospacedDigit()
                    }
                }
                HStack(spacing: 6) {
                    Image(systemName: repo.storageMode.isCloud ? "icloud.fill" : "internaldrive")
                        .font(.caption2)
                    Text("\(repo.storageMode.badgeLabel) · \(gsaSettings.locationSummary)")
                        .font(.caption)
                }
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }

            Spacer()

            if repo.totalEstimatedSavingsCents > 0 {
                VStack(alignment: .trailing, spacing: 1) {
                    Text("−\(euroString(cents: repo.totalEstimatedSavingsCents))")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(Color.pwEmerald)
                    Text("Sparpotenzial")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .background(Color.pwSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.pwBorder))
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "checklist")
                .font(.system(size: 38, weight: .light))
                .foregroundStyle(.secondary)
            Text("Noch keine Einkaufsliste")
                .font(.headline)
            Text("Erstelle eine Liste — PriceWatch gleicht offene Artikel automatisch mit aktuellen GSA-Angeboten ab.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                isAddingList = true
            } label: {
                Text("Erste Liste erstellen")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(Color.pwEmerald, in: Capsule())
            }
            .padding(.top, 4)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 48)
        .frame(maxWidth: .infinity)
        .background(Color.pwSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.pwBorder))
    }
}

struct ListCardRow: View {
    let list: ShoppingList
    let openCount: Int
    let dealCount: Int

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(listSlug: list.color))
                    .frame(width: 44, height: 44)
                Image(systemName: list.icon)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(list.name)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(openCount == 0 ? "Alles erledigt" : "\(openCount) Artikel offen")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Spacer()

            if dealCount > 0 {
                HStack(spacing: 4) {
                    Image(systemName: "tag.fill")
                        .font(.system(size: 10, weight: .bold))
                    Text("\(dealCount)")
                        .font(.caption.weight(.bold).monospacedDigit())
                }
                .foregroundStyle(Color.pwDeal)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Color.pwDealTint, in: Capsule())
            }

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Color.pwSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.pwBorder))
    }
}

struct NewListSheet: View {
    let existing: ShoppingList?
    let onSave: (String, String, String) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var color: String
    @State private var icon: String
    @State private var isSaving = false
    @State private var errorMessage: String?

    init(existing: ShoppingList? = nil, onSave: @escaping (String, String, String) async throws -> Void) {
        self.existing = existing
        self.onSave = onSave
        _name = State(initialValue: existing?.name ?? "")
        _color = State(initialValue: existing?.color ?? ListStyleOptions.colorSlugs[0])
        _icon = State(initialValue: existing?.icon ?? ListStyleOptions.icons[0])
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name der Liste", text: $name)
                } footer: {
                    if let errorMessage {
                        Text(errorMessage).foregroundStyle(Color.pwDeal)
                    }
                }

                Section("Farbe") {
                    HStack(spacing: 12) {
                        ForEach(ListStyleOptions.colorSlugs, id: \.self) { slug in
                            Button {
                                color = slug
                            } label: {
                                Circle()
                                    .fill(Color(listSlug: slug))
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
                                    .frame(width: 34, height: 34)
                                    .foregroundStyle(symbol == icon ? Color(listSlug: color) : .primary)
                                    .background(
                                        symbol == icon ? Color(listSlug: color).opacity(0.16) : .clear,
                                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(ListStyleOptions.iconName(for: symbol))
                            .accessibilityAddTraits(symbol == icon ? .isSelected : [])
                        }
                    }
                }
            }
            .navigationTitle(existing == nil ? "Neue Liste" : "Liste bearbeiten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(existing == nil ? "Erstellen" : "Sichern") {
                        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty, !isSaving else { return }
                        isSaving = true
                        errorMessage = nil
                        Task {
                            defer { isSaving = false }
                            do {
                                try await onSave(trimmed, color, icon)
                                dismiss()
                            } catch {
                                errorMessage = error.localizedDescription
                            }
                        }
                    }
                    .fontWeight(.semibold)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSaving)
                }
            }
        }
    }
}

#Preview {
    ListsView()
}
