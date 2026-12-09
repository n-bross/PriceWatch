//
//  ContentView.swift
//  PriceWatch
//
//  Root navigation: Pocket ID unlock gate -> 3-tab app (Listen, Angebote,
//  Einstellungen) combining hybrid Supabase list sync with live GSA pricing
//  and on-device deal notifications.
//

import SwiftUI
import Supabase
import UserNotifications

struct ContentView: View {
    @ObservedObject var pocketID = PocketIDAuth.shared
    @ObservedObject var repo = ShoppingListRepository.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if pocketID.isUnlocked {
                MainTabView()
            } else {
                UnlockView()
            }
        }
        .tint(Color.pwEmerald)
        .task {
            UNUserNotificationCenter.current().delegate = NotificationDisplayDelegate.shared
            repo.startIfNeeded()
            await DealNotificationManager.shared.refreshAuthorizationStatus()
            await pocketID.verifyStoredSession()
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                Task { await DealNotificationManager.shared.checkIfDueOnForeground() }
            case .background:
                DealNotificationManager.shared.scheduleNextBackgroundRefresh()
            default:
                break
            }
        }
    }
}

struct MainTabView: View {
    @ObservedObject var repo = ShoppingListRepository.shared

    var body: some View {
        TabView {
            ListsView()
                .tabItem { Label("Listen", systemImage: "checklist") }
                .badge(repo.totalOpenDealsCount > 0 ? repo.totalOpenDealsCount : 0)

            OffersView()
                .tabItem { Label("Angebote", systemImage: "tag.fill") }

            SettingsView()
                .tabItem { Label("Einstellungen", systemImage: "gearshape") }
        }
        .tint(Color.pwEmerald)
    }
}

struct SettingsView: View {
    @ObservedObject var pocketID = PocketIDAuth.shared
    @ObservedObject var gsaSettings = GSASettingsStore.shared
    @ObservedObject var repo = ShoppingListRepository.shared
    @ObservedObject var notifications = DealNotificationManager.shared

    @State private var isEditingLocation = false
    @State private var isShowingSupabaseAuth = false
    @State private var gsaOnline: Bool?
    @State private var isCheckingDealsNow = false
    @State private var statusBanner: String?
    @State private var draftServerURL = ""
    @State private var isEditingServer = false

    var body: some View {
        NavigationStack {
            Form {
                pocketIDSection
                gsaSection
                notificationsSection
                supabaseSection
                aboutSection
            }
            .scrollContentBackground(.hidden)
            .background(Color.pwCanvas)
            .navigationTitle("Einstellungen")
            .task {
                gsaOnline = await GSAClient.shared.checkHealth()
                await notifications.refreshAuthorizationStatus()
            }
            .sheet(isPresented: $isEditingLocation) {
                LocationPickerSheet()
            }
            .sheet(isPresented: $isShowingSupabaseAuth) {
                AuthView()
            }
            .sheet(isPresented: $isEditingServer) {
                NavigationStack {
                    Form {
                        Section("GSA-Serveradresse") {
                            TextField(GSASettingsStore.defaultBaseURL, text: $draftServerURL)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                        Section("Schnellauswahl") {
                            Button("Tailnet (HTTPS)") {
                                draftServerURL = GSASettingsStore.defaultBaseURL
                            }
                            Button("Heimnetz (LAN)") {
                                draftServerURL = "http://192.168.1.100:8077"
                            }
                        }
                    }
                    .navigationTitle("GSA-Server")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Abbrechen") { isEditingServer = false }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Speichern") {
                                gsaSettings.baseURLString = draftServerURL.trimmingCharacters(in: .whitespacesAndNewlines)
                                isEditingServer = false
                                Task {
                                    gsaOnline = await GSAClient.shared.checkHealth()
                                    await repo.refreshAllDeals(notifyNewDeals: false)
                                }
                            }
                            .fontWeight(.semibold)
                        }
                    }
                }
                .presentationDetents([.medium])
            }
        }
    }

    // MARK: - Sections

    private var pocketIDSection: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: pocketID.hasStoredSession ? "person.badge.key.fill" : "lock.open")
                    .font(.title3)
                    .foregroundStyle(pocketID.hasStoredSession ? Color.pwEmerald : .secondary)
                    .frame(width: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(pocketID.displayName)
                        .font(.body.weight(.semibold))
                    if let email = pocketID.session?.email {
                        Text(email)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if pocketID.isReadOnlyGuest {
                        Text("Nur-Lesen-Modus aktiv")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if pocketID.hasStoredSession {
                Toggle("Bei jedem Start sperren", isOn: $gsaSettings.lockOnLaunch)

                Button {
                    pocketID.lock()
                } label: {
                    Label("App jetzt sperren", systemImage: "lock.fill")
                }

                Button("Von Pocket ID abmelden", role: .destructive) {
                    pocketID.signOut()
                }
            } else {
                Button {
                    Task { await pocketID.signInWithPocketID() }
                } label: {
                    Label("Mit Pocket ID anmelden", systemImage: "person.badge.key.fill")
                }
            }
        } header: {
            Text("Pocket ID & Entsperrung")
        }
    }

    private var gsaSection: some View {
        Section {
            Button {
                draftServerURL = gsaSettings.baseURLString
                isEditingServer = true
            } label: {
                HStack {
                    Label("GSA-Server", systemImage: "server.rack")
                        .foregroundStyle(.primary)
                    Spacer()
                    HStack(spacing: 6) {
                        Circle()
                            .fill(gsaOnline == true ? Color.pwEmerald : (gsaOnline == false ? Color.pwDeal : .secondary))
                            .frame(width: 8, height: 8)
                        Text(gsaOnline == true ? "Verbunden" : (gsaOnline == false ? "Offline" : "…"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Button {
                isEditingLocation = true
            } label: {
                HStack {
                    Label("Standort & Umkreis", systemImage: "mappin.and.ellipse")
                        .foregroundStyle(.primary)
                    Spacer()
                    Text(gsaSettings.locationSummary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("GSA-Datenquelle")
        } footer: {
            Text(gsaSettings.baseURLString)
                .font(.caption2)
        }
    }

    private var notificationsSection: some View {
        Section {
            Toggle("Automatische Preis-Alarme", isOn: $gsaSettings.alertsEnabled)
                .onChange(of: gsaSettings.alertsEnabled) { _, enabled in
                    if enabled {
                        Task {
                            _ = await notifications.requestAuthorization()
                            notifications.scheduleNextBackgroundRefresh()
                        }
                    } else {
                        notifications.scheduleNextBackgroundRefresh()
                    }
                }

            if gsaSettings.alertsEnabled {
                if notifications.authorizationStatus != .authorized {
                    Button {
                        Task { _ = await notifications.requestAuthorization() }
                    } label: {
                        Label("iOS-Mitteilungen erlauben", systemImage: "bell.badge.fill")
                            .foregroundStyle(Color.pwEmerald)
                    }
                }

                Picker("Mindest-Rabatt", selection: $gsaSettings.alertMinDiscount) {
                    Text("Alle Angebote").tag(0)
                    Text("Ab 10 % Rabatt").tag(10)
                    Text("Ab 20 % Rabatt").tag(20)
                    Text("Ab 30 % Rabatt").tag(30)
                }

                Button {
                    isCheckingDealsNow = true
                    statusBanner = nil
                    Task {
                        await repo.refreshAllDeals(notifyNewDeals: true)
                        isCheckingDealsNow = false
                        let count = repo.totalOpenDealsCount
                        statusBanner = count > 0
                            ? "\(count) passende Angebote auf deinen Listen gefunden."
                            : "Aktuell keine neuen Angebote für deine offenen Artikel."
                    }
                } label: {
                    HStack {
                        Label("Jetzt auf Angebote prüfen", systemImage: "bell.and.waves.left.and.right")
                        Spacer()
                        if isCheckingDealsNow { ProgressView().controlSize(.small) }
                    }
                }
                .disabled(isCheckingDealsNow)

                Button {
                    Task {
                        await notifications.sendTestNotification()
                        statusBanner = "Test-Benachrichtigung gesendet."
                    }
                } label: {
                    Label("Test-Benachrichtigung senden", systemImage: "paperplane")
                }
            }

            if !notifications.recentAlerts.isEmpty {
                DisclosureGroup("Letzte Preis-Alarme (\(notifications.recentAlerts.count))") {
                    ForEach(notifications.recentAlerts.prefix(8)) { alert in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(alert.itemName)
                                    .font(.subheadline.weight(.medium))
                                Text("\(alert.retailer) · \(alert.reason)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(euroString(cents: alert.priceCents))
                                .font(.subheadline.weight(.bold).monospacedDigit())
                                .foregroundStyle(Color.pwDeal)
                        }
                    }
                    Button("Verlauf zurücksetzen", role: .destructive) {
                        notifications.resetNotifiedHistory()
                    }
                    .font(.caption)
                }
            }
        } header: {
            Text("Benachrichtigungen (iOS-intern)")
        } footer: {
            if let statusBanner {
                Text(statusBanner).foregroundStyle(Color.pwEmerald)
            } else {
                Text("Prüft deine offenen Listenartikel per iOS Background App Refresh gegen GSA und meldet neue Angebote sowie Preissenkungen unter deinem Zielpreis.")
            }
        }
    }

    private var supabaseSection: some View {
        Section {
            HStack {
                Label("Listen-Speicher", systemImage: repo.storageMode.isCloud ? "icloud.fill" : "internaldrive")
                Spacer()
                Text(repo.storageMode.badgeLabel)
                    .font(.subheadline)
                    .foregroundStyle(repo.storageMode.isCloud ? Color.pwEmerald : .secondary)
            }

            if case .supabase(let email) = repo.storageMode {
                if let email {
                    LabeledContent("Supabase-Konto", value: email)
                }
                Button("Supabase-Sync trennen", role: .destructive) {
                    Task { try? await supabase.auth.signOut() }
                }
            } else {
                Button {
                    isShowingSupabaseAuth = true
                } label: {
                    Label("Mit Supabase verbinden", systemImage: "arrow.triangle.2.circlepath.icloud")
                }
            }
        } header: {
            Text("Einkaufslisten-Sync (Hybrid)")
        } footer: {
            Text("Ohne aktive Supabase-Sitzung werden Listen lokal auf dem iPhone gespeichert und trotzdem live mit GSA abgeglichen.")
        }
    }

    private var aboutSection: some View {
        Section {
            LabeledContent("Version", value: appVersion)
        } footer: {
            Text("PriceWatch — Einkaufslisten mit Live-GSA-Preisradar")
        }
    }

    private var appVersion: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(version) (\(build))"
    }
}

#Preview {
    ContentView()
}
