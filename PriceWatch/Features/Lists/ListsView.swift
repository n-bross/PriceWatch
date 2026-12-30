//
//  ListsView.swift
//  PriceWatch
//
//  Opens straight into the main list. One step back are all lists as colour tiles,
//  with what offers have saved so far.
//

import SwiftUI

struct ListsView: View {
    @ObservedObject var repo = ShoppingListRepository.shared
    @ObservedObject var kitchen = KitchenStore.shared

    /// The user went back from the open list to the overview.
    @State private var showsAll = false
    @State private var isAddingList = false
    @State private var isJoining = false
    @State private var isShowingSettings = false
    @State private var editing: ShoppingList?
    @State private var sharing: ShoppingList?
    @State private var deleting: ShoppingList?

    /// The open list follows the active one, also when signing in swaps all lists.
    private var path: Binding<[UUID]> {
        Binding(get: { showsAll ? [] : repo.activeList.map { [$0.id] } ?? [] }, set: { showsAll = $0.isEmpty })
    }

    private func open(_ list: ShoppingList) {
        repo.selectList(list)
        showsAll = false
    }

    private func create(name: String, color: String, icon: String) async throws {
        if let list = try await repo.createList(name: name, color: color, icon: icon) { open(list) }
    }

    var body: some View {
        NavigationStack(path: path) {
            ScrollView {
                VStack(spacing: 14) {
                    ScreenHeader(title: "Listen", subtitle: subtitle) {
                        Menu {
                            Button("Neue Liste", systemImage: "plus") { isAddingList = true }
                            Button("Einladung annehmen", systemImage: "person.badge.plus") { isJoining = true }
                        } label: { RoundIcon(symbol: "plus") }
                            .accessibilityLabel("Liste hinzufügen")
                        Button { isShowingSettings = true } label: { RoundIcon(symbol: "gearshape") }
                            .accessibilityLabel("Einstellungen")
                    }
                    HStack { LocationPill(); Spacer() }

                    if !repo.waitingLocalLists.isEmpty { waitingCard }

                    if repo.lists.isEmpty {
                        VStack(spacing: 0) {
                            EmptyHint(symbol: "checklist", title: "Noch keine Liste", text: "Leg eine an und füge hinzu, was du brauchst. Preise und Angebote kommen von selbst dazu.")
                            Button("Neue Liste") { isAddingList = true }.buttonStyle(.main)
                        }
                        .card()
                    }
                    ForEach(repo.lists) { list in
                        Button { open(list) } label: { ListTile(list: list) }
                            .buttonStyle(.tile)
                            .contextMenu { menu(for: list) }
                    }
                    if kitchen.totalSavedCents > 0 { savedCard }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 100)
            }
            .background(Color.pwCanvas)
            .undoable()
            .toolbar(.hidden, for: .navigationBar)
            .navigationTitle("Listen")
            .navigationDestination(for: UUID.self) { ListDetailView(listId: $0).id($0) }
            .refreshable {
                await repo.loadLists()
                await repo.refreshAllDeals(notifyNewDeals: true, fresh: true)
            }
            .task(id: repo.lists.isEmpty && !repo.isLoadingLists) {
                // Lists from before signing in come first: they may hold the main list already.
                if !showsAll && repo.lists.isEmpty && !repo.isLoadingLists && repo.waitingLocalLists.isEmpty { await repo.ensurePrimaryList() }
            }
            .onChange(of: repo.waitingLocalLists.isEmpty) { _, isEmpty in if !isEmpty { showsAll = true } }
            .sheet(isPresented: $isAddingList) {
                ListFormSheet(onSave: create)
            }
            .sheet(item: $editing) { list in
                ListFormSheet(existing: list) { try await repo.updateList(list, name: $0, color: $1, icon: $2) }
            }
            .sheet(item: $sharing) { ShareListSheet(list: $0) }
            .sheet(isPresented: $isJoining) { JoinListSheet() }
            .sheet(isPresented: $isShowingSettings) { SettingsView() }
            .confirmationDialog(
                "„\(deleting?.name ?? "")“ löschen?",
                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                titleVisibility: .visible, presenting: deleting
            ) { list in
                Button("Für alle löschen", role: .destructive) { Task { await repo.deleteList(list) } }
            } message: { _ in
                Text("Die Liste verschwindet auch bei allen, mit denen du sie teilst. Das lässt sich nicht rückgängig machen.")
            }
            .alert("Das hat nicht geklappt", isPresented: Binding(get: { repo.errorMessage != nil }, set: { if !$0 { repo.errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(repo.errorMessage ?? "") }
        }
    }

    private var subtitle: String {
        let open = repo.allOpenItems
        guard !open.isEmpty else { return "Alles erledigt" }
        let deals = open.filter { repo.match(for: $0)?.isOffer == true }.count
        return deals > 0 ? "\(open.count) offen, \(deals) davon im Angebot" : "\(open.count) offen"
    }

    @ViewBuilder
    private func menu(for list: ShoppingList) -> some View {
        Button("Teilen", systemImage: "square.and.arrow.up") { sharing = list }
        Button("Bearbeiten", systemImage: "pencil") { editing = list }
        if !repo.isOwner(of: list) {
            Button("Liste verlassen", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) { Task { await repo.leave(list) } }
        } else {
            Button("Löschen", systemImage: "trash", role: .destructive) {
                // On the iPhone alone deleting can be undone; in the cloud it cannot.
                if repo.storageMode.isCloud { deleting = list } else { Task { await repo.deleteList(list) } }
            }
        }
    }

    private var waitingCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Listen von diesem iPhone").font(.pw(17, .semibold))
            Text("\(repo.waitingLocalLists.map(\.name).formatted()) \(repo.waitingLocalLists.count == 1 ? "ist" : "sind") noch nicht in deinem Konto.")
                .font(.pw(15)).foregroundStyle(Color.pwMuted)
            HStack {
                Button("Übernehmen") { Task { await repo.uploadLocalLists() } }.buttonStyle(.main)
                Button("Nicht nötig") { repo.skipLocalLists() }.buttonStyle(.soft)
            }
        }
        .card()
    }

    private var savedCard: some View {
        let month = Calendar.current.dateInterval(of: .month, for: Date())?.start ?? Date()
        return HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Mit Angeboten gespart").font(.pw(16, .semibold))
                Text("Diesen Monat \(euroString(cents: kitchen.savedCents(since: month)))").font(.pw(14)).foregroundStyle(Color.pwMuted)
            }
            Spacer()
            PriceText(cents: kitchen.totalSavedCents, size: 26).foregroundStyle(Color.pwDown)
        }
        .card()
        .accessibilityElement(children: .combine)
    }
}

struct ListTile: View {
    let list: ShoppingList
    @ObservedObject var repo = ShoppingListRepository.shared

    var body: some View {
        let open = repo.openItems(for: list.id), deals = repo.dealCount(for: list.id), total = repo.totalCost(of: open)
        AmbientTile(key: list.name, ambient: .list(list.color), center: UnitPoint(x: 0.85, y: 0.2)) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(list.name).font(.pw(22, .semibold, relativeTo: .title2)).tracking(-0.7).lineLimit(2).multilineTextAlignment(.leading)
                        Text(open.isEmpty ? "Alles erledigt" : deals > 0 ? "\(open.count) offen, \(deals) im Angebot" : "\(open.count) offen")
                            .font(.pw(14)).opacity(0.82)
                    }
                    Spacer()
                    Image(systemName: list.icon).font(.system(size: 26, weight: .medium)).opacity(0.9)
                }
                Spacer(minLength: 14)
                if total > 0 { PriceText(cents: total, size: 40) }
            }
            .padding(20)
            .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        }
        .accessibilityElement(children: .combine)
    }
}

struct ListFormSheet: View {
    let existing: ShoppingList?
    let onSave: (String, String, String) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var color: String
    @State private var icon: String
    @State private var isSaving = false
    @State private var problem: String?
    @FocusState private var nameFocused: Bool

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
                    TextField("Name", text: $name).focused($nameFocused)
                } footer: {
                    if let problem { Text(problem).foregroundStyle(Color.pwUp) }
                }
                Section("Farbe") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 12) {
                        ForEach(ListStyleOptions.colorSlugs, id: \.self) { slug in
                            Button { color = slug } label: {
                                AmbientBackground(ambient: .list(slug))
                                    .frame(height: 44)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay { if slug == color { Image(systemName: "checkmark").font(.body.bold()).foregroundStyle(.white) } }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(ListStyleOptions.colorName(for: slug))
                            .accessibilityAddTraits(slug == color ? .isSelected : [])
                        }
                    }
                }
                Section("Symbol") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 12) {
                        ForEach(ListStyleOptions.icons, id: \.self) { symbol in
                            Button { icon = symbol } label: {
                                Image(systemName: symbol).font(.system(size: 20, weight: .medium))
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .foregroundStyle(symbol == icon ? Color.pwCanvas : Color.pwInk)
                                    .background(symbol == icon ? Color.pwInk : Color.pwFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(ListStyleOptions.iconName(for: symbol))
                            .accessibilityAddTraits(symbol == icon ? .isSelected : [])
                        }
                    }
                }
            }
            .pwForm()
            .navigationTitle(existing == nil ? "Neue Liste" : "Liste bearbeiten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern", action: save).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || isSaving)
                }
            }
            .onAppear { nameFocused = existing == nil }
        }
    }

    private func save() {
        isSaving = true
        problem = nil
        Task {
            defer { isSaving = false }
            do {
                try await onSave(name, color, icon)
                dismiss()
            } catch { problem = error.localizedDescription }
        }
    }
}
