//
//  ContentView.swift
//  PriceWatch
//
//  Created by Nico Bro on 22.02.24.
//

import SwiftUI
import Supabase

struct ContentView: View {
    @State private var session: Session?
    /// Lives here (not in SettingsView) because signOut() clears the local
    /// session before contacting the server, so SettingsView is already gone
    /// when a server-side failure is reported.
    @State private var signOutError: String?

    var body: some View {
        Group {
            if let session {
                MainTabView(session: session, signOutError: $signOutError)
            } else {
                AuthView()
            }
        }
        .task {
            for await state in supabase.auth.authStateChanges {
                session = state.session
            }
        }
        .alert(
            "Abmeldung unvollständig",
            isPresented: Binding(
                get: { signOutError != nil },
                set: { if !$0 { signOutError = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(signOutError ?? "")
        }
    }
}

struct MainTabView: View {
    let session: Session
    @Binding var signOutError: String?

    var body: some View {
        TabView {
            ListsView()
                .tabItem { Label("Listen", systemImage: "checklist") }

            OffersView()
                .tabItem { Label("Angebote", systemImage: "percent") }

            SettingsView(session: session, signOutError: $signOutError)
                .tabItem { Label("Einstellungen", systemImage: "gearshape") }
        }
    }
}

struct SettingsView: View {
    let session: Session
    @Binding var signOutError: String?
    @State private var isSigningOut = false
    @State private var isConfirmingGuestSignOut = false

    private var isGuest: Bool { session.user.isAnonymous }

    private var accountLabel: String {
        session.user.email ?? "Gast (anonym)"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Angemeldet als", value: accountLabel)

                    Button(role: .destructive) {
                        if isGuest {
                            isConfirmingGuestSignOut = true
                        } else {
                            signOut()
                        }
                    } label: {
                        if isSigningOut {
                            ProgressView()
                        } else {
                            Text("Abmelden")
                        }
                    }
                    .disabled(isSigningOut)
                } header: {
                    Text("Konto")
                } footer: {
                    if isGuest {
                        Text("Gast-Konten haben keine Anmeldedaten. Nach dem Abmelden sind deine Listen nicht mehr erreichbar.")
                    }
                }

                Section {
                    LabeledContent("Version", value: appVersion)
                } footer: {
                    Text("PriceWatch — Einkaufslisten mit Angebots-Radar")
                }
            }
            .navigationTitle("Einstellungen")
            .confirmationDialog(
                "Als Gast abmelden?",
                isPresented: $isConfirmingGuestSignOut,
                titleVisibility: .visible
            ) {
                Button("Abmelden und Listen verlieren", role: .destructive) { signOut() }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text("Dein Gast-Konto lässt sich nicht wiederherstellen. Bei einer erneuten Gast-Anmeldung entsteht ein neues Konto ohne Zugriff auf deine bisherigen Listen.")
            }
        }
    }

    private func signOut() {
        isSigningOut = true
        Task {
            do {
                try await supabase.auth.signOut()
            } catch {
                // The local session is already cleared at this point; only the
                // server-side revocation failed.
                signOutError = "Du wurdest auf diesem Gerät abgemeldet, aber der Server konnte nicht erreicht werden. Die Sitzung läuft dort ggf. noch bis zu ihrem Ablauf weiter. (\(error.localizedDescription))"
            }
            isSigningOut = false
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
