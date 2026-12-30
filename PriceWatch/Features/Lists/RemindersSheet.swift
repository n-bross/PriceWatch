//
//  RemindersSheet.swift
//  PriceWatch
//
//  Picks shops that bring up the list when the user arrives there.
//

import CoreLocation
import MapKit
import SwiftUI

struct RemindersSheet: View {
    let list: ShoppingList

    private struct Place: Identifiable, Hashable {
        let name: String
        let address: String?
        let latitude: Double
        let longitude: Double

        var id: String { "\(name)|\(latitude)|\(longitude)" }
    }

    @ObservedObject var reminders = StoreReminders.shared
    @ObservedObject var settings = GSASettingsStore.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var search = ""
    @State private var nearby: [Place] = []
    @State private var found: [Place] = []
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                if reminders.access == .denied || reminders.access == .restricted {
                    Section {
                        Text("PriceWatch darf deinen Standort nicht benutzen. Ohne ihn merkt das iPhone nicht, wann du am Markt bist.")
                        Button("Einstellungen öffnen") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
                    }
                }
                let mine = reminders.reminders(for: list.id)
                if !mine.isEmpty {
                    Section {
                        ForEach(mine) { reminder in
                            HStack {
                                label(reminder.name, reminder.address)
                                Spacer()
                                Button("Entfernen", role: .destructive) { reminders.remove(reminder) }.buttonStyle(.borderless)
                            }
                        }
                    } header: { Text("Erinnerung bei Ankunft") } footer: { Text("Du bekommst eine Mitteilung mit den offenen Artikeln, solange etwas auf der Liste steht.") }
                }
                Section {
                    TextField("Markt oder Adresse suchen", text: $search).autocorrectionDisabled()
                    ForEach(search.isEmpty ? nearby : found) { place in
                        Button { Task { await add(place) } } label: {
                            HStack {
                                label(place.name, place.address)
                                Spacer()
                                Image(systemName: "plus.circle").foregroundStyle(.tint)
                            }
                        }
                        .disabled(mine.contains { $0.latitude == place.latitude && $0.longitude == place.longitude })
                    }
                } header: { Text("Markt hinzufügen") } footer: {
                    if let problem { Text(problem).foregroundStyle(Color.pwUp) }
                    else if search.isEmpty && nearby.isEmpty { Text("Mit deiner Postleitzahl zeigt die App hier Märkte in der Nähe.") }
                }
            }
            .pwForm()
            .navigationTitle("An Markt erinnern")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
            .task(id: settings.zipCode) { await loadNearby() }
            .task(id: search) { await find() }
        }
    }

    private func label(_ name: String, _ address: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.pw(16, .medium)).foregroundStyle(Color.pwInk)
            if let address { Text(address).font(.pw(14)).foregroundStyle(Color.pwMuted) }
        }
    }

    private func loadNearby() async {
        guard let zip = settings.normalizedZip, let info = try? await GSAClient.shared.fetchPostcode(zip, radiusKm: settings.radiusKm) else { return }
        nearby = info.chains.compactMap { chain in
            guard let store = chain.store, let lat = store.lat, let lon = store.lon else { return nil }
            return Place(name: chain.name, address: store.shortAddress, latitude: lat, longitude: lon)
        }
    }

    private func find() async {
        guard search.count > 2 else { found = []; return }
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = search
        if let center = reminders.here ?? nearby.first.map({ CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }) {
            request.region = MKCoordinateRegion(center: center, latitudinalMeters: 30_000, longitudinalMeters: 30_000)
        }
        let answer = try? await MKLocalSearch(request: request).start()
        guard !Task.isCancelled else { return }
        found = (answer?.mapItems ?? []).prefix(15).map { item in
            let place = item.placemark
            let street = [place.thoroughfare, place.subThoroughfare].compactMap { $0 }.joined(separator: " ")
            return Place(name: item.name ?? search, address: [street, place.locality ?? ""].filter { !$0.isEmpty }.joined(separator: ", "),
                         latitude: place.coordinate.latitude, longitude: place.coordinate.longitude)
        }
    }

    private func add(_ place: Place) async {
        reminders.requestAccess()
        let added = await reminders.add(StoreReminder(listId: list.id, name: place.name, address: place.address, latitude: place.latitude, longitude: place.longitude))
        problem = added ? nil : "iOS beobachtet höchstens \(StoreReminders.limit) Orte. Entferne zuerst einen anderen."
        if added { search = "" }
    }
}
