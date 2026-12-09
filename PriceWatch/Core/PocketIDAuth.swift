//
//  PocketIDAuth.swift
//  PriceWatch
//
//  Unlocks PriceWatch via Pocket ID (OIDC Passkey SSO routed through GSA's
//  /auth/app/login -> /auth/callback -> /auth/app/exchange flow) with optional
//  Face ID / Touch ID quick unlock for returning sessions.
//

import AuthenticationServices
import Foundation
import LocalAuthentication
import UIKit

struct PocketIDSession: Codable, Equatable {
    let token: String
    let user: String
    let email: String?
    let scopes: [String]
    let signedInAt: Date
}

@MainActor
final class PocketIDAuth: NSObject, ObservableObject {
    static let shared = PocketIDAuth()
    static let callbackScheme = "pricewatch"
    private static let keychainAccount = "pocket_id_session"

    @Published private(set) var session: PocketIDSession?
    @Published var isUnlocked = false
    @Published private(set) var isReadOnlyGuest = false
    @Published var isAuthenticating = false
    @Published var errorMessage: String?

    private var activeWebSession: ASWebAuthenticationSession?

    override private init() {
        super.init()
        if let data = KeychainStore.load(account: Self.keychainAccount),
           let stored = try? JSONDecoder().decode(PocketIDSession.self, from: data) {
            self.session = stored
            // Unlock automatically on launch unless the user requires re-locking each time.
            self.isUnlocked = !GSASettingsStore.shared.lockOnLaunch
        }
    }

    var hasStoredSession: Bool { session != nil }

    var displayName: String {
        if let session { return session.user }
        if isReadOnlyGuest { return "Nur-Lesen-Modus" }
        return "Nicht angemeldet"
    }

    /// Starts the Pocket ID OIDC Passkey flow via ASWebAuthenticationSession.
    func signInWithPocketID() async {
        guard !isAuthenticating else { return }
        guard let baseURL = GSASettingsStore.shared.resolvedBaseURL else {
            errorMessage = GSAClientError.invalidBaseURL.localizedDescription
            return
        }

        isAuthenticating = true
        errorMessage = nil
        defer {
            isAuthenticating = false
            activeWebSession = nil
        }

        guard var components = URLComponents(
            url: baseURL.appendingPathComponent("auth/app/login"),
            resolvingAgainstBaseURL: false
        ) else {
            errorMessage = GSAClientError.invalidBaseURL.localizedDescription
            return
        }
        components.queryItems = [URLQueryItem(name: "redirect_scheme", value: Self.callbackScheme)]
        guard let authURL = components.url else {
            errorMessage = GSAClientError.invalidBaseURL.localizedDescription
            return
        }

        do {
            let callbackURL = try await startWebAuthSession(url: authURL, scheme: Self.callbackScheme)
            guard let code = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)?
                .queryItems?
                .first(where: { $0.name == "code" })?
                .value,
                !code.isEmpty
            else {
                errorMessage = "Pocket ID hat keinen Anmeldecode zurückgegeben."
                return
            }

            let exchanged = try await GSAClient.shared.exchangeAppCode(code, baseURL: baseURL)
            let newSession = PocketIDSession(
                token: exchanged.token,
                user: exchanged.user,
                email: exchanged.email,
                scopes: exchanged.scopes,
                signedInAt: Date()
            )
            persist(newSession)
            isReadOnlyGuest = false
            isUnlocked = true
        } catch let authError as ASWebAuthenticationSessionError where authError.code == .canceledLogin {
            // User dismissed the sheet intentionally — keep the screen calm.
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Fast local unlock via Face ID / Touch ID / Passcode when a Pocket ID session is already stored.
    func unlockWithBiometrics() async {
        guard hasStoredSession else {
            await signInWithPocketID()
            return
        }
        isAuthenticating = true
        errorMessage = nil
        defer { isAuthenticating = false }

        let context = LAContext()
        context.localizedCancelTitle = "Abbrechen"
        var authError: NSError?
        let policy: LAPolicy = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &authError)
            ? .deviceOwnerAuthenticationWithBiometrics
            : .deviceOwnerAuthentication

        do {
            let ok = try await context.evaluatePolicy(
                policy,
                localizedReason: "PriceWatch entsperren"
            )
            if ok {
                isUnlocked = true
                Task { await verifyStoredSession() }
            }
        } catch {
            // Fall back calmly; user can tap Pocket ID directly.
            errorMessage = "Biometrische Entsperrung abgebrochen. Du kannst jederzeit mit Pocket ID entsperren."
        }
    }

    /// Allows browsing GSA offers and local lists without Pocket ID when GSA PUBLIC_READ is enabled.
    func continueReadOnly() {
        errorMessage = nil
        isReadOnlyGuest = true
        isUnlocked = true
    }

    /// Verifies in the background that a stored Pocket ID token hasn't been revoked on GSA.
    func verifyStoredSession() async {
        guard let stored = session else { return }
        do {
            let me = try await GSAClient.shared.fetchAuthMe(token: stored.token)
            if me.loginEnabled && me.user == nil {
                // Token expired or revoked in GSA — require fresh Pocket ID unlock.
                clearSession()
                isUnlocked = false
                errorMessage = "Deine Pocket-ID-Sitzung ist abgelaufen. Bitte erneut entsperren."
            }
        } catch {
            // Ignore transient offline/Tailscale errors so the app stays usable offline.
        }
    }

    func lock() {
        isUnlocked = false
        isReadOnlyGuest = false
    }

    func signOut() {
        clearSession()
        isReadOnlyGuest = false
        isUnlocked = false
    }

    private func persist(_ newSession: PocketIDSession) {
        session = newSession
        if let encoded = try? JSONEncoder().encode(newSession) {
            KeychainStore.save(encoded, account: Self.keychainAccount)
        }
    }

    private func clearSession() {
        session = nil
        KeychainStore.delete(account: Self.keychainAccount)
    }

    private func startWebAuthSession(url: URL, scheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let webSession = ASWebAuthenticationSession(
                url: url,
                callbackURLScheme: scheme
            ) { callbackURL, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let callbackURL {
                    continuation.resume(returning: callbackURL)
                } else {
                    continuation.resume(throwing: URLError(.badServerResponse))
                }
            }
            webSession.presentationContextProvider = self
            // Allow shared Safari/Passkey session so Pocket ID passkeys work seamlessly.
            webSession.prefersEphemeralWebBrowserSession = false
            self.activeWebSession = webSession
            if !webSession.start() {
                continuation.resume(throwing: URLError(.cannotOpenFile))
            }
        }
    }
}

extension PocketIDAuth: ASWebAuthenticationPresentationContextProviding {
    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            if let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) {
                return window
            }
            if let scene = scenes.first {
                return ASPresentationAnchor(windowScene: scene)
            }
            return ASPresentationAnchor()
        }
    }
}
