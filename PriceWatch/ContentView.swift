//
//  ContentView.swift
//  PriceWatch
//
//  Root: Pocket ID unlock, then lists, recipes, meal plan, offers and search.
//

import SwiftUI
import UserNotifications

struct ContentView: View {
    @ObservedObject var pocketID = PocketIDAuth.shared
    @ObservedObject var repo = ShoppingListRepository.shared
    @ObservedObject var theme = ThemeStore.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var invitation: Invitation?

    private struct Invitation: Identifiable {
        let id: String
    }

    var body: some View {
        Group {
            if pocketID.isUnlocked { MainTabView() } else { UnlockView() }
        }
        .font(.pw(16))
        .tint(theme.accent.color)
        .preferredColorScheme(theme.appearance.colorScheme)
        .task {
            UNUserNotificationCenter.current().delegate = NotificationDisplayDelegate.shared
            repo.startIfNeeded()
            await DealNotificationManager.shared.refreshAuthorizationStatus()
            await pocketID.verifyStoredSession()
        }
        .onOpenURL { url in
            if url.host == "liste", let code = InviteLink.code(in: url.absoluteString) { invitation = Invitation(id: code) }
        }
        .sheet(item: Binding(get: { pocketID.isUnlocked ? invitation : nil }, set: { invitation = $0 })) { JoinListSheet(code: $0.id) }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: Task { await DealNotificationManager.shared.checkIfDueOnForeground() }
            case .background: DealNotificationManager.shared.scheduleNextBackgroundRefresh()
            default: break
            }
        }
    }
}

struct MainTabView: View {
    var body: some View {
        TabView {
            Tab("Listen", systemImage: "checklist") { ListsView() }
            Tab("Rezepte", systemImage: "fork.knife") { RecipesView().undoable() }
            Tab("Woche", systemImage: "calendar") { MealPlanView().undoable() }
            Tab("Angebote", systemImage: "tag") { OffersView().undoable() }
            Tab(role: .search) { SearchView().undoable() }
        }
    }
}

extension View {
    /// Shows the undo bar above the tab bar. An open list draws its own above the add field.
    func undoable() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) { UndoBar().padding(.bottom, 8) }
    }
}

#Preview {
    ContentView()
}
