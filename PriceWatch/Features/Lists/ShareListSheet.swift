//
//  ShareListSheet.swift
//  PriceWatch
//
//  Inviting others to a list, seeing who is on it, and joining with a code.
//

import SwiftUI

/// Invitations look like pricewatch://liste?code=ABCDEFGH23
enum InviteLink {
    static func url(code: String) -> URL { URL(string: "pricewatch://liste?code=\(code)")! }

    /// Accepts the link, or a code typed with spaces or small letters.
    static func code(in text: String) -> String? {
        var text = text
        if let found = text.firstMatch(of: /code=([A-Za-z0-9]+)/) { text = String(found.1) }
        let code = text.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return code.count == 10 ? code : nil
    }
}

struct ShareListSheet: View {
    let list: ShoppingList

    @ObservedObject var repo = ShoppingListRepository.shared
    @Environment(\.dismiss) private var dismiss
    @State private var code: String?
    @State private var people: [ListPerson] = []
    @State private var problem: String?
    @State private var isSigningIn = false
    @State private var isWorking = false

    /// A list made before signing in exists on this iPhone only.
    private var isInCloud: Bool { repo.isSignedIn && repo.lists.contains { $0.id == list.id } }

    var body: some View {
        NavigationStack {
            Form {
                if !isInCloud {
                    Section {
                        Text("Zum gemeinsamen Bearbeiten brauchst du ein kostenloses Konto. Danach übernimmst du deine Listen mit einem Tipp und teilst sie.")
                            .foregroundStyle(Color.pwMuted)
                        Button("Anmelden") { isSigningIn = true }
                    }
                } else if repo.isOwner(of: list) {
                    Section {
                        if let code {
                            LabeledContent("Code") { Text(code).font(.system(.body, design: .monospaced).weight(.semibold)).textSelection(.enabled) }
                            ShareLink(item: "Komm auf unsere Einkaufsliste „\(list.name)“ in PriceWatch: \(InviteLink.url(code: code).absoluteString)\nOder gib dort diesen Code ein: \(code)") {
                                Label("Einladung senden", systemImage: "square.and.arrow.up")
                            }
                        } else {
                            Button("Jemanden einladen", systemImage: "person.badge.plus") { Task { await invite() } }.disabled(isWorking)
                        }
                    } footer: { Text("Die Einladung gilt 7 Tage. Wer sie hat, kann die Liste sehen und ändern.") }
                }
                if !people.isEmpty {
                    Section("Dabei") {
                        ForEach(people) { person in
                            HStack {
                                Text(person.name)
                                Spacer()
                                if person.role == "owner" { Text("Besitzer").foregroundStyle(Color.pwMuted) }
                                else if repo.isOwner(of: list) {
                                    Button("Entfernen", role: .destructive) { Task { await remove(person) } }.buttonStyle(.borderless)
                                }
                            }
                        }
                    }
                }
                Section {
                    ShareLink(item: plainText) { Label("Als Text senden", systemImage: "text.alignleft") }
                } footer: {
                    if let problem { Text(problem).foregroundStyle(Color.pwUp) }
                    else { Text("Schickt die offenen Artikel als Nachricht, ohne Verbindung zur Liste.") }
                }
            }
            .pwForm()
            .navigationTitle("\(list.name) teilen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
            .task(id: isInCloud) { await loadPeople() }
            .sheet(isPresented: $isSigningIn) { AuthView() }
        }
        .presentationDetents([.medium, .large])
    }

    private var plainText: String {
        ([list.name] + repo.openItems(for: list.id).map { "• " + [$0.amountLabel, $0.name].compactMap { $0 }.joined(separator: " ") }).joined(separator: "\n")
    }

    private func loadPeople() async {
        guard isInCloud else { return }
        do { people = try await repo.people(on: list) } catch { problem = error.localizedDescription }
    }

    private func invite() async {
        isWorking = true
        defer { isWorking = false }
        do { code = try await repo.createInvite(for: list); problem = nil } catch { problem = error.localizedDescription }
    }

    private func remove(_ person: ListPerson) async {
        do { try await repo.removePerson(person, from: list); await loadPeople() } catch { problem = error.localizedDescription }
    }
}

struct JoinListSheet: View {
    @ObservedObject var repo = ShoppingListRepository.shared
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var problem: String?
    @State private var isWorking = false
    @State private var isSigningIn = false

    init(code: String = "") { _text = State(initialValue: code) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Code oder Link", text: $text)
                        .font(.system(.title3, design: .monospaced)).textInputAutocapitalization(.characters).autocorrectionDisabled()
                } footer: {
                    if let problem { Text(problem).foregroundStyle(Color.pwUp) }
                    else { Text("Den Code bekommst du von der Person, die die Liste teilt.") }
                }
                Section {
                    if repo.isSignedIn {
                        Button("Liste öffnen") { Task { await join() } }.disabled(InviteLink.code(in: text) == nil || isWorking)
                    } else {
                        Button("Zuerst anmelden") { isSigningIn = true }
                    }
                }
            }
            .pwForm()
            .navigationTitle("Einladung annehmen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } } }
            .sheet(isPresented: $isSigningIn) { AuthView() }
        }
        .presentationDetents([.medium])
    }

    private func join() async {
        guard let code = InviteLink.code(in: text) else { return }
        isWorking = true
        defer { isWorking = false }
        do { try await repo.joinList(code: code); dismiss() } catch { problem = error.localizedDescription }
    }
}
