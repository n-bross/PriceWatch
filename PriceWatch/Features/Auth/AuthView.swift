//
//  AuthView.swift
//  PriceWatch
//
//  Pocket ID unlock screen, and the account sheet for shared lists.
//

import SwiftUI

struct UnlockView: View {
    @ObservedObject var pocketID = PocketIDAuth.shared
    @State private var isEditingServer = false

    var body: some View {
        ZStack {
            AmbientBackground(ambient: .list("green"), center: UnitPoint(x: 0.75, y: 0.2)).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Spacer()
                    Button { isEditingServer = true } label: { Image(systemName: "server.rack").frame(width: 44, height: 44).background(.white.opacity(0.16), in: Circle()) }
                        .accessibilityLabel("GSA-Server ändern")
                }
                Spacer()
                Image(systemName: "basket.fill").font(.system(size: 54, weight: .medium)).accessibilityHidden(true)
                Text("PriceWatch").font(.pw(48, .bold, relativeTo: .largeTitle)).tracking(-2.2).lineLimit(1).minimumScaleFactor(0.6)
                Text("Einkaufen, kochen und wissen, wo es am günstigsten ist.").font(.pw(19)).opacity(0.88).padding(.bottom, 18)

                if let stored = pocketID.session {
                    action("Entsperren", symbol: "faceid") { await pocketID.unlockWithBiometrics() }
                    secondary("Neu mit Pocket ID anmelden") { Task { await pocketID.signInWithPocketID() } }
                    Text("Angemeldet als \(stored.user)").font(.pw(15)).opacity(0.8).frame(maxWidth: .infinity)
                } else {
                    action("Mit Pocket ID anmelden", symbol: "person.badge.key.fill") { await pocketID.signInWithPocketID() }
                    secondary("Ohne Anmeldung weiter") { pocketID.continueReadOnly() }
                }
                if let error = pocketID.errorMessage { Text(error).font(.pw(15)).frame(maxWidth: .infinity).multilineTextAlignment(.center) }
            }
            .foregroundStyle(.white)
            .padding(24)
            .frame(maxWidth: 520)
        }
        .disabled(pocketID.isAuthenticating)
        .sheet(isPresented: $isEditingServer) { ServerSheet {} }
    }

    private func action(_ title: String, symbol: String, run: @escaping () async -> Void) -> some View {
        Button { Task { await run() } } label: {
            HStack(spacing: 10) {
                if pocketID.isAuthenticating { ProgressView().tint(.black) } else { Image(systemName: symbol) }
                Text(title)
            }
            .font(.pw(17, .semibold)).foregroundStyle(.black).frame(maxWidth: .infinity, minHeight: 54).background(.white, in: Capsule())
        }
    }

    private func secondary(_ title: String, run: @escaping () -> Void) -> some View {
        Button(action: run) { Text(title).font(.pw(17, .medium)).frame(maxWidth: .infinity, minHeight: 50).background(.white.opacity(0.16), in: Capsule()) }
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
                                Text("Anmelden")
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
                    Text("Konto für gemeinsame Listen")
                } footer: {
                    if let error = viewModel.errorMessage {
                        Text(error).foregroundStyle(Color.pwUp)
                    } else {
                        Text("Du bekommst einen Code per E-Mail, ein Passwort brauchst du nicht.")
                    }
                }

                Section {
                    Button("Als Gast weiter") {
                        Task {
                            await viewModel.continueAsGuest()
                            if viewModel.errorMessage == nil { dismiss() }
                        }
                    }
                    .disabled(viewModel.isLoading)
                }
            }
            .pwForm()
            .navigationTitle("Anmelden")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
            }
        }
    }
}

#Preview {
    UnlockView()
}
