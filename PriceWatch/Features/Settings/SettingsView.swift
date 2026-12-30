//
//  SettingsView.swift
//  PriceWatch
//

import Supabase
import SwiftUI

struct SettingsView: View {
    @ObservedObject var theme = ThemeStore.shared
    @ObservedObject var pocketID = PocketIDAuth.shared
    @ObservedObject var settings = GSASettingsStore.shared
    @ObservedObject var repo = ShoppingListRepository.shared
    @ObservedObject var notifications = DealNotificationManager.shared
    @Environment(\.dismiss) private var dismiss

    @State private var isEditingLocation = false
    @State private var isSigningIn = false
    @State private var isEditingServer = false
    @State private var isOnline: Bool?
    @State private var isChecking = false
    @State private var notice: String?

    var body: some View {
        NavigationStack {
            Form {
                look
                place
                alerts
                sharing
                access
                Section { LabeledContent("Version", value: version) } footer: { Text("Preise von GSA. Produktnamen beim Scannen von Open Food Facts (ODbL). Schrift Geist (OFL).") }
            }
            .pwForm()
            .navigationTitle("Einstellungen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
            .task {
                await notifications.refreshAuthorizationStatus()
                isOnline = await GSAClient.shared.checkHealth()
            }
            .sheet(isPresented: $isEditingLocation) { LocationSheet() }
            .sheet(isPresented: $isSigningIn) { AuthView() }
            .sheet(isPresented: $isEditingServer) {
                ServerSheet {
                    isOnline = nil
                    Task {
                        isOnline = await GSAClient.shared.checkHealth()
                        await repo.refreshAllDeals(notifyNewDeals: false)
                    }
                }
            }
        }
        // A sheet doesn't follow the root's scheme while it is open.
        .preferredColorScheme(theme.appearance.colorScheme)
        .tint(theme.accent.color)
    }

    private var look: some View {
        Section("Aussehen") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 14) {
                ForEach(AccentTheme.all) { accent in
                    Button { theme.accentId = accent.id } label: {
                        VStack(spacing: 6) {
                            Circle().fill(accent.color).frame(width: 40, height: 40)
                                .overlay { if accent.id == theme.accentId { Image(systemName: "checkmark").font(.body.bold()).foregroundStyle(Color.pwOnAccent) } }
                            Text(accent.name).font(.pw(14)).foregroundStyle(Color.pwInk)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(accent.id == theme.accentId ? .isSelected : [])
                }
            }
            .padding(.vertical, 6)
            Picker("Helligkeit", selection: $theme.appearance) { ForEach(AppAppearance.allCases) { Text($0.label).tag($0) } }.pickerStyle(.segmented)
        }
    }

    private var place: some View {
        Section {
            Button { isEditingLocation = true } label: { LabeledContent("Ort und Märkte", value: settings.locationSummary) }.foregroundStyle(Color.pwInk)
            Toggle("Preise mit Markt-App", isOn: $settings.appPrices)
            Toggle("Lieferdienste", isOn: $settings.delivery)
            Button { isEditingServer = true } label: {
                LabeledContent("GSA-Server", value: isOnline == nil ? "Prüfe …" : isOnline == true ? "Verbunden" : "Nicht erreichbar")
            }
            .foregroundStyle(Color.pwInk)
        } header: { Text("Preise") } footer: { Text("GSA kennt Märkte im Umkreis von etwa 50 km um Grafing. Anderswo fehlen Preise.") }
            .onChange(of: settings.appPrices) { refresh() }
            .onChange(of: settings.delivery) { refresh() }
    }

    private var alerts: some View {
        Section {
            Toggle("Neue Angebote melden", isOn: $settings.alertsEnabled)
                .onChange(of: settings.alertsEnabled) { _, isOn in
                    Task {
                        if isOn { _ = await notifications.requestAuthorization() }
                        notifications.scheduleNextBackgroundRefresh()
                    }
                }
            if settings.alertsEnabled {
                if notifications.authorizationStatus != .authorized {
                    Button("Mitteilungen erlauben") { Task { _ = await notifications.requestAuthorization() } }
                }
                Picker("Ab Rabatt", selection: $settings.alertMinDiscount) {
                    Text("Jedes Angebot").tag(0)
                    ForEach([10, 20, 30], id: \.self) { Text("\($0) %").tag($0) }
                }
                Button {
                    isChecking = true
                    Task {
                        await repo.refreshAllDeals(notifyNewDeals: true, fresh: true)
                        isChecking = false
                        let count = repo.allOpenItems.filter { repo.match(for: $0)?.isOffer == true }.count
                        notice = repo.dealsUnavailable ? "GSA ist gerade nicht erreichbar." : count == 0 ? "Gerade ist nichts von deinen Listen im Angebot." : "\(count) von deinen Listen im Angebot."
                    }
                } label: { HStack { Text("Jetzt prüfen"); Spacer(); if isChecking { ProgressView() } } }
                    .disabled(isChecking)
                if !notifications.recentAlerts.isEmpty {
                    DisclosureGroup("Letzte Meldungen") {
                        ForEach(notifications.recentAlerts.prefix(8)) { alert in
                            LabeledContent { Text(euroString(cents: alert.priceCents)).monospacedDigit() } label: {
                                Text(alert.itemName)
                                Text("\(alert.retailer), \(alert.reason)")
                            }
                        }
                        Button("Verlauf löschen", role: .destructive) { notifications.resetNotifiedHistory() }
                    }
                }
            }
        } header: { Text("Mitteilungen") } footer: { Text(notice ?? "Die App prüft im Hintergrund, was auf deinen Listen günstiger wird. Wann genau, entscheidet iOS.") }
    }

    private var sharing: some View {
        Section {
            if case .supabase(let email) = repo.storageMode {
                LabeledContent("Konto", value: email ?? "Gast")
                Button("Abmelden", role: .destructive) { Task { try? await supabase.auth.signOut() } }
            } else {
                Button("Anmelden") { isSigningIn = true }
            }
        } header: { Text("Gemeinsame Listen") } footer: {
            Text(repo.storageMode.isCloud ? "Listen liegen in deinem Konto. Rezepte, Wochenplan und Favoriten bleiben auf diesem iPhone." : "Mit einem Konto kannst du Listen teilen. Ohne bleibt alles auf diesem iPhone.")
        }
    }

    private var access: some View {
        Section("Pocket ID") {
            LabeledContent("Angemeldet als", value: pocketID.displayName)
            if pocketID.hasStoredSession {
                Toggle("Bei jedem Start sperren", isOn: $settings.lockOnLaunch)
                Button("Jetzt sperren") { dismiss(); pocketID.lock() }
                Button("Von Pocket ID abmelden", role: .destructive) { dismiss(); pocketID.signOut() }
            } else {
                Button("Mit Pocket ID anmelden") { Task { await pocketID.signInWithPocketID() } }
            }
        }
    }

    private func refresh() { Task { await repo.refreshAllDeals(notifyNewDeals: false) } }

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }
}

struct ServerSheet: View {
    let onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var address = GSASettingsStore.shared.baseURLString

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(GSASettingsStore.defaultBaseURL, text: $address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Standard benutzen") { address = GSASettingsStore.defaultBaseURL }
                } footer: { Text("Der Standardserver ist auch ohne Tailscale erreichbar.") }
            }
            .pwForm()
            .navigationTitle("GSA-Server")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern") {
                        GSASettingsStore.shared.baseURLString = address.trimmingCharacters(in: .whitespacesAndNewlines)
                        dismiss()
                        onSaved()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
