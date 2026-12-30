//
//  QuickItemsSheet.swift
//  PriceWatch
//
//  Favourites and recently used items; one tap puts them on the list.
//

import SwiftUI

struct QuickItemsSheet: View {
    let listId: UUID

    @ObservedObject var repo = ShoppingListRepository.shared
    @ObservedObject var kitchen = KitchenStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var showsRecents = false
    @State private var search = ""

    private var items: [QuickItem] {
        let all = showsRecents ? kitchen.recents : kitchen.favorites
        return search.isEmpty ? all : all.filter { $0.draft.name.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        NavigationStack {
            List {
                Picker("Auswahl", selection: $showsRecents) {
                    Text("Favoriten").tag(false)
                    Text("Zuletzt").tag(true)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())

                if items.isEmpty {
                    EmptyHint(symbol: showsRecents ? "clock" : "star", title: showsRecents ? "Noch nichts benutzt" : "Noch keine Favoriten",
                              text: showsRecents ? "Was du auf eine Liste setzt, erscheint hier wieder." : "Wische auf der Liste nach rechts oder tippe hier unter „Zuletzt“ auf den Stern.")
                        .listRowBackground(Color.clear)
                }
                ForEach(items) { item in
                    let isOnList = repo.openItems(for: listId).contains { QuickItem.key($0.name) == item.id }
                    HStack(spacing: 12) {
                        Button { Task { await toggle(item, isOnList: isOnList) } } label: {
                            HStack(spacing: 12) {
                                Image(systemName: isOnList ? "checkmark.circle.fill" : "plus.circle")
                                    .font(.system(size: 23)).foregroundStyle(isOnList ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.pwMuted))
                                Text(item.draft.name).font(.pw(17, .medium)).foregroundStyle(Color.pwInk)
                                Spacer()
                            }
                            .frame(minHeight: 40)
                            .contentShape(Rectangle())
                        }
                        .accessibilityValue(isOnList ? "auf der Liste" : "")
                        Button { kitchen.toggleFavorite(item.draft) } label: {
                            Image(systemName: item.isFavorite ? "star.fill" : "star").foregroundStyle(item.isFavorite ? .orange : Color.pwMuted).frame(width: 40, height: 40)
                        }
                        .accessibilityLabel(item.isFavorite ? "Aus Favoriten entfernen" : "Zu Favoriten")
                    }
                    .buttonStyle(.borderless)
                    .swipeActions { Button("Vergessen", systemImage: "trash", role: .destructive) { kitchen.forget(item) } }
                }
            }
            .pwForm()
            .searchable(text: $search, prompt: "Suchen")
            .navigationTitle("Schnell hinzufügen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
            .safeAreaInset(edge: .bottom) { UndoBar().padding(.bottom, 8) }
            .onAppear { showsRecents = kitchen.favorites.isEmpty }
        }
    }

    /// A second tap takes the item off again.
    private func toggle(_ item: QuickItem, isOnList: Bool) async {
        if isOnList {
            if let entry = repo.openItems(for: listId).first(where: { QuickItem.key($0.name) == item.id }) { await repo.deleteItem(entry) }
        } else {
            await repo.add(item.draft, to: listId)
        }
    }
}
