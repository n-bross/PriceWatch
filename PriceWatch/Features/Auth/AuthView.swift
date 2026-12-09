//
//  AuthView.swift
//  PriceWatch
//
//  Pocket ID unlock screen (primary app gate) plus optional Supabase Cloud-Sync
//  sheet (accessible from Settings for hybrid real-time list sync).
//

import SwiftUI

struct UnlockView: View {
    @ObservedObject var pocketID = PocketIDAuth.shared
    @ObservedObject var gsaSettings = GSASettingsStore.shared

    @State private var gsaReachable: Bool?
    @State private var isEditingServer = false
    @State private var draftServerURL = ""

    var body: some View {
        ZStack {
            Color.pwCanvas.ignoresSafeArea()

            VStack(spacing: 0) {
                HStack {
                    connectionBadge
                    Spacer()
                    Button {
                        draftServerURL = gsaSettings.baseURLString
                        isEditingServer = true
                    } label: {
                        Image(systemName: "server.rack")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(9)
                            .background(Color.pwSurface, in: Circle())
                            .overlay(Circle().strokeBorder(Color.pwBorder))
                    }
                    .accessibilityLabel("GSA-Server konfigurieren")
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)

                Spacer()

                VStack(spacing: 16) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .fill(Color.pwEmerald)
                            .frame(width: 82, height: 82)
                            .shadow(color: Color.pwEmerald.opacity(0.24), radius: 18, x: 0, y: 8)

                        Image(systemName: "basket.fill")
                            .font(.system(size: 36, weight: .semibold))
                            .foregroundStyle(.white)
                    }

                    VStack(spacing: 6) {
                        Text("PriceWatch")
                            .font(.system(size: 34, weight: .bold, design: .rounded))
                            .tracking(-0.6)

                        Text("Einkaufslisten & Live-Preise aus GSA")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.bottom, 36)

                VStack(spacing: 12) {
                    if let stored = pocketID.session {
                        VStack(spacing: 4) {
                            Text("Angemeldet als \(stored.user)")
                                .font(.footnote.weight(.semibold))
                            if let email = stored.email {
                                Text(email)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.bottom, 4)

                        Button {
                            Task { await pocketID.unlockWithBiometrics() }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "faceid")
                                    .font(.body.weight(.semibold))
                                Text("Entsperren")
                                    .font(.body.weight(.semibold))
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                            .foregroundStyle(.white)
                            .background(Color.pwEmerald, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .disabled(pocketID.isAuthenticating)

                        Button {
                            Task { await pocketID.signInWithPocketID() }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "person.badge.key.fill")
                                Text("Neu mit Pocket ID anmelden")
                            }
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .foregroundStyle(Color.pwEmerald)
                            .background(Color.pwSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.pwBorder))
                        }
                        .disabled(pocketID.isAuthenticating)
                    } else {
                        Button {
                            Task { await pocketID.signInWithPocketID() }
                        } label: {
                            HStack(spacing: 10) {
                                if pocketID.isAuthenticating {
                                    ProgressView().tint(.white)
                                } else {
                                    Image(systemName: "person.badge.key.fill")
                                        .font(.body.weight(.semibold))
                                }
                                Text("Mit Pocket ID entsperren")
                                    .font(.body.weight(.semibold))
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 54)
                            .foregroundStyle(.white)
                            .background(Color.pwEmerald, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .disabled(pocketID.isAuthenticating)

                        Button {
                            pocketID.continueReadOnly()
                        } label: {
                            Text("Ohne Login fortfahren (nur Lesen)")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 10)
                        }
                        .disabled(pocketID.isAuthenticating)
                    }

                    if let error = pocketID.errorMessage {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(Color.pwDeal)
                            .multilineTextAlignment(.center)
                            .padding(.top, 4)
                    }
                }
                .padding(.horizontal, 28)

                Spacer()
                Spacer()

                Text("Passkey-Login über Pocket ID & GSA")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.bottom, 18)
            }
        }
        .task {
            gsaReachable = await GSAClient.shared.checkHealth()
        }
        .sheet(isPresented: $isEditingServer) {
            NavigationStack {
                Form {
                    Section("GSA-Serveradresse") {
                        TextField("https://shipyard-1.tail179a46.ts.net:8477", text: $draftServerURL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    Section("Schnellauswahl") {
                        Button("Tailnet (Standard)") {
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
                            Task { gsaReachable = await GSAClient.shared.checkHealth() }
                        }
                        .fontWeight(.semibold)
                    }
                }
            }
            .presentationDetents([.medium])
        }
    }

    private var connectionBadge: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)
            Text(statusText)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(Color.pwSurface, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.pwBorder))
    }

    private var statusColor: Color {
        switch gsaReachable {
        case true?: return .pwEmerald
        case false?: return .pwAmber
        case nil: return .secondary.opacity(0.5)
        }
    }

    private var statusText: String {
        switch gsaReachable {
        case true?: return "GSA verbunden"
        case false?: return "GSA nicht erreichbar"
        case nil: return "Prüfe GSA …"
        }
    }
}

/// Optional Supabase email-OTP / guest sign-in sheet used from Settings for
/// hybrid real-time cloud shopping-list sync.
struct AuthView: View {
    @StateObject private var viewModel = AuthViewModel()
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var code = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    switch viewModel.stage {
                    case .enterEmail:
                        TextField("E-Mail-Adresse", text: $email)
                            .textContentType(.emailAddress)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        Button {
                            Task { await viewModel.requestCode(email: email) }
                        } label: {
                            HStack {
                                Text("Anmeldecode senden")
                                Spacer()
                                if viewModel.isLoading { ProgressView() }
                            }
                        }
                        .disabled(email.isEmpty || viewModel.isLoading)

                    case .enterCode(let sentTo):
                        Text("Code an \(sentTo) gesendet")
                            .font(.footnote)
                            .foregroundStyle(.secondary)

                        TextField("6-stelliger Code", text: $code)
                            .keyboardType(.numberPad)
                            .textContentType(.oneTimeCode)
                            .font(.title3.monospacedDigit())

                        Button {
                            Task {
                                await viewModel.verifyCode(code, email: sentTo)
                                if viewModel.errorMessage == nil { dismiss() }
                            }
                        } label: {
                            HStack {
                                Text("Mit Supabase verbinden")
                                Spacer()
                                if viewModel.isLoading { ProgressView() }
                            }
                        }
                        .disabled(code.isEmpty || viewModel.isLoading)

                        Button("Andere E-Mail verwenden") {
                            viewModel.reset()
                            code = ""
                        }
                        .disabled(viewModel.isLoading)
                    }
                } header: {
                    Text("Supabase Cloud-Sync")
                } footer: {
                    if let error = viewModel.errorMessage {
                        Text(error).foregroundStyle(Color.pwDeal)
                    } else {
                        Text("Synchronisiert deine Einkaufslisten in Echtzeit über Supabase. Angebots- und Preisdaten kommen unabhängig davon direkt von GSA.")
                    }
                }

                Section {
                    Button("Anonymen Supabase-Gastzugang nutzen") {
                        Task {
                            await viewModel.continueAsGuest()
                            if viewModel.errorMessage == nil { dismiss() }
                        }
                    }
                    .disabled(viewModel.isLoading)
                }
            }
            .navigationTitle("Supabase-Sync")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen") { dismiss() }
                }
            }
        }
    }
}

#Preview {
    UnlockView()
}
