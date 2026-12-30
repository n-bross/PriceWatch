//
//  StoreReminders.swift
//  PriceWatch
//
//  "Remind me of this list when I arrive at the shop." iOS watches the place itself
//  (UNLocationNotificationTrigger), so "While Using" location access is enough.
//

import CoreLocation
import Foundation
import UserNotifications

struct StoreReminder: Identifiable, Codable, Hashable {
    var id = UUID()
    let listId: UUID
    let name: String
    let address: String?
    let latitude: Double
    let longitude: Double
    var radius: Double = 200
}

@MainActor
final class StoreReminders: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = StoreReminders()
    /// iOS watches at most 20 places per app.
    static let limit = 20

    @Published private(set) var reminders: [StoreReminder] = []
    @Published private(set) var access: CLAuthorizationStatus = .notDetermined
    @Published private(set) var here: CLLocationCoordinate2D?

    private let manager = CLLocationManager()
    private static let key = "pw.store_reminders_v1"
    private static let prefix = "pw.place."

    override private init() {
        super.init()
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let stored = try? JSONDecoder().decode([StoreReminder].self, from: data) { reminders = stored }
        manager.delegate = self
        access = manager.authorizationStatus
    }

    func reminders(for listId: UUID) -> [StoreReminder] { reminders.filter { $0.listId == listId } }

    func requestAccess() {
        if access == .notDetermined { manager.requestWhenInUseAuthorization() } else { locate() }
    }

    func locate() {
        guard access == .authorizedWhenInUse || access == .authorizedAlways else { return }
        manager.requestLocation()
    }

    /// Returns false if the limit of watched places is reached.
    func add(_ reminder: StoreReminder) async -> Bool {
        guard reminders.count < Self.limit else { return false }
        await DealNotificationManager.shared.requestAuthorization()
        reminders.append(reminder)
        store()
        return true
    }

    func remove(_ reminder: StoreReminder) {
        // reschedule() only knows the remaining reminders, so this one's request is cancelled here.
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.prefix + reminder.id.uuidString])
        reminders.removeAll { $0.id == reminder.id }
        store()
    }

    private func store() {
        UserDefaults.standard.set(try? JSONEncoder().encode(reminders), forKey: Self.key)
        reschedule()
    }

    /// Text of the reminder, nil if there is nothing left to buy.
    static func message(for items: [ListItem]) -> String? {
        guard !items.isEmpty else { return nil }
        let names = items.prefix(4).map(\.name).joined(separator: ", ")
        return items.count > 4 ? "\(names) und \(items.count - 4) weitere" : names
    }

    /// Notifications carry a fixed text, so they are renewed whenever a list changes.
    func reschedule() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: reminders.map { Self.prefix + $0.id.uuidString })
        let repo = ShoppingListRepository.shared
        for reminder in reminders {
            guard let list = repo.lists.first(where: { $0.id == reminder.listId }),
                  let text = Self.message(for: repo.openItems(for: list.id)) else { continue }
            let content = UNMutableNotificationContent()
            content.title = "\(reminder.name): \(list.name)"
            content.body = text
            content.sound = .default
            let region = CLCircularRegion(
                center: CLLocationCoordinate2D(latitude: reminder.latitude, longitude: reminder.longitude),
                radius: reminder.radius, identifier: reminder.id.uuidString
            )
            region.notifyOnEntry = true
            region.notifyOnExit = false
            #if !targetEnvironment(macCatalyst)
            let trigger = UNLocationNotificationTrigger(region: region, repeats: true)
            center.add(UNNotificationRequest(identifier: Self.prefix + reminder.id.uuidString, content: content, trigger: trigger))
            #endif
        }
    }

    // MARK: - CLLocationManagerDelegate

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            access = status
            locate()
            reschedule()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let place = locations.last?.coordinate
        Task { @MainActor in here = place }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
