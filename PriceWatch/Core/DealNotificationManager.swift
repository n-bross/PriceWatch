//
//  DealNotificationManager.swift
//  PriceWatch
//
//  On-device deal alert engine using BGAppRefreshTask + UNUserNotificationCenter.
//  Works with free/AppHub provisioning without requiring Apple APNs entitlements.
//

import BackgroundTasks
import Foundation
import UserNotifications

final class NotificationDisplayDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationDisplayDelegate()

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }
}

struct DealAlertRecord: Identifiable, Codable, Hashable {
    let id: UUID
    let itemName: String
    let retailer: String
    let priceCents: Int
    let discountPercent: Int?
    let reason: String
    let fingerprint: String
    let createdAt: Date
}

@MainActor
final class DealNotificationManager: ObservableObject {
    static let shared = DealNotificationManager()
    static let backgroundTaskIdentifier = "de.nbross.pricewatch.dealcheck"

    private enum Keys {
        static let notifiedFingerprints = "pw.notified_deal_fingerprints_v1"
        static let alertHistory = "pw.deal_alert_history_v1"
        static let lastCheckTimestamp = "pw.last_deal_check_ts"
    }

    @Published private(set) var authorizationStatus: UNAuthorizationStatus = .notDetermined
    @Published private(set) var recentAlerts: [DealAlertRecord] = []
    @Published private(set) var lastCheckedAt: Date?

    private var didRegisterBackgroundTask = false

    private init() {
        if let data = UserDefaults.standard.data(forKey: Keys.alertHistory),
           let decoded = try? JSONDecoder().decode([DealAlertRecord].self, from: data) {
            recentAlerts = decoded
        }
        let ts = UserDefaults.standard.double(forKey: Keys.lastCheckTimestamp)
        if ts > 0 {
            lastCheckedAt = Date(timeIntervalSince1970: ts)
        }
    }

    // MARK: - Permissions

    func refreshAuthorizationStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        authorizationStatus = settings.authorizationStatus
    }

    @discardableResult
    func requestAuthorization() async -> Bool {
        do {
            let granted = try await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound, .badge])
            await refreshAuthorizationStatus()
            if granted {
                scheduleNextBackgroundRefresh()
            }
            return granted
        } catch {
            return false
        }
    }

    // MARK: - Background App Refresh

    func registerBackgroundTask() {
        guard !didRegisterBackgroundTask else { return }
        didRegisterBackgroundTask = true

        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Self.backgroundTaskIdentifier,
            using: nil
        ) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            Task { @MainActor in
                await Self.shared.handleBackgroundRefresh(refreshTask)
            }
        }
    }

    func scheduleNextBackgroundRefresh() {
        guard GSASettingsStore.shared.alertsEnabled else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.backgroundTaskIdentifier)
            return
        }
        let request = BGAppRefreshTaskRequest(identifier: Self.backgroundTaskIdentifier)
        // Ask iOS to wake up roughly every 2 hours (iOS optimizes around user habits & GSA scrapes).
        request.earliestBeginDate = Date(timeIntervalSinceNow: 2 * 3600)
        try? BGTaskScheduler.shared.submit(request)
    }

    private func handleBackgroundRefresh(_ task: BGAppRefreshTask) async {
        scheduleNextBackgroundRefresh()

        let work = Task { @MainActor in
            await runBackgroundCheck()
        }
        task.expirationHandler = {
            work.cancel()
        }
        let success = await work.value
        task.setTaskCompleted(success: success)
    }

    /// Runs a standalone GSA match against cached open shopping-list items.
    @discardableResult
    func runBackgroundCheck() async -> Bool {
        let settings = GSASettingsStore.shared
        guard settings.alertsEnabled else { return true }

        let openItems = ShoppingListRepository.cachedOpenItemsForBackground()
        guard !openItems.isEmpty else { return true }

        do {
            let response = try await GSAClient.shared.matchShoppingItems(
                openItems,
                zip: settings.normalizedZip,
                radiusKm: settings.radiusKm,
                chains: settings.preferredChains
            )
            _ = await evaluateAndNotify(
                items: openItems,
                matches: response.matches,
                minDiscountPercent: settings.alertMinDiscount
            )
            return true
        } catch {
            return false
        }
    }

    // MARK: - Foreground Check (Throttled)

    func checkIfDueOnForeground() async {
        guard GSASettingsStore.shared.alertsEnabled else { return }
        // Avoid redundant checks more often than every 20 minutes on foreground switches.
        if let last = lastCheckedAt, Date().timeIntervalSince(last) < 20 * 60 {
            return
        }
        await ShoppingListRepository.shared.refreshAllDeals(notifyNewDeals: true)
    }

    // MARK: - Evaluation & Local Notification Delivery

    /// Evaluates GSA matches, deduplicates against previously notified fingerprints,
    /// records history, and posts local iOS notifications for new deals or price drops.
    func evaluateAndNotify(
        items: [ListItem],
        matches: [GSAShoppingItemMatch],
        minDiscountPercent: Int
    ) async -> [DealAlertRecord] {
        let now = Date()
        lastCheckedAt = now
        UserDefaults.standard.set(now.timeIntervalSince1970, forKey: Keys.lastCheckTimestamp)

        let itemLookup = Dictionary(uniqueKeysWithValues: items.map { ($0.id.uuidString, $0) })
        var seen = loadNotifiedFingerprints(pruningBefore: now.addingTimeInterval(-14 * 86400))
        var newAlerts: [DealAlertRecord] = []

        for match in matches {
            guard let fingerprint = match.dealFingerprint, seen[fingerprint] == nil else { continue }
            guard let item = itemLookup[match.itemId], !item.isChecked else { continue }

            if let offer = match.bestOffer, let price = offer.bestPriceCents {
                let discountInt = offer.discountPercent.map { Int($0.rounded()) }
                let meetsDiscount = minDiscountPercent <= 0
                    || (discountInt ?? 0) >= minDiscountPercent
                    || match.isCheaperThanTarget
                guard meetsDiscount else { continue }

                var reasonParts: [String] = []
                if let d = discountInt, d > 0 { reasonParts.append("−\(d)%") }
                if let km = offer.location?.badgeText { reasonParts.append(km) }
                if match.isCheaperThanTarget, let saved = item.priceCents, saved > price {
                    reasonParts.append("unter deinem Preis (\(euroString(cents: saved)))")
                }
                let reason = reasonParts.isEmpty ? "Aktuelles Angebot" : reasonParts.joined(separator: " · ")

                newAlerts.append(DealAlertRecord(
                    id: UUID(),
                    itemName: item.name,
                    retailer: offer.chainName,
                    priceCents: price,
                    discountPercent: discountInt,
                    reason: reason,
                    fingerprint: fingerprint,
                    createdAt: now
                ))
                seen[fingerprint] = now.timeIntervalSince1970
            } else if match.isCheaperThanTarget,
                      let listing = match.cheapestListing,
                      let price = listing.price?.priceCents {
                let reason: String
                if let saved = item.priceCents {
                    reason = "Günstiger als \(euroString(cents: saved))"
                } else {
                    reason = "Preis gesunken"
                }
                newAlerts.append(DealAlertRecord(
                    id: UUID(),
                    itemName: item.name,
                    retailer: listing.chainName,
                    priceCents: price,
                    discountPercent: nil,
                    reason: reason,
                    fingerprint: fingerprint,
                    createdAt: now
                ))
                seen[fingerprint] = now.timeIntervalSince1970
            }
        }

        guard !newAlerts.isEmpty else { return [] }

        saveNotifiedFingerprints(seen)
        appendHistory(newAlerts)
        await postLocalNotification(for: newAlerts)
        return newAlerts
    }

    func sendTestNotification() async {
        await refreshAuthorizationStatus()
        if authorizationStatus == .notDetermined {
            _ = await requestAuthorization()
        }
        let sample = DealAlertRecord(
            id: UUID(),
            itemName: "Paulaner Spezi",
            retailer: "REWE",
            priceCents: 1199,
            discountPercent: 25,
            reason: "−25% · Test-Benachrichtigung",
            fingerprint: "test:\(UUID().uuidString)",
            createdAt: Date()
        )
        await postLocalNotification(for: [sample], delaySeconds: 1)
    }

    func resetNotifiedHistory() {
        UserDefaults.standard.removeObject(forKey: Keys.notifiedFingerprints)
        recentAlerts = []
        UserDefaults.standard.removeObject(forKey: Keys.alertHistory)
    }

    // MARK: - Private Helpers

    private func postLocalNotification(for alerts: [DealAlertRecord], delaySeconds: TimeInterval? = nil) async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            return
        }

        let content = UNMutableNotificationContent()
        content.sound = .default

        if alerts.count == 1, let alert = alerts.first {
            content.title = "\(alert.itemName) günstiger bei \(alert.retailer)"
            content.body = "\(euroString(cents: alert.priceCents)) — \(alert.reason)"
        } else {
            content.title = "\(alerts.count) Angebote auf deiner Einkaufsliste"
            let lines = alerts.prefix(3).map {
                "• \($0.itemName): \(euroString(cents: $0.priceCents)) bei \($0.retailer)"
            }
            let suffix = alerts.count > 3 ? "\n… und \(alerts.count - 3) weitere" : ""
            content.body = lines.joined(separator: "\n") + suffix
        }

        let trigger: UNNotificationTrigger? = delaySeconds.map {
            UNTimeIntervalNotificationTrigger(timeInterval: max(1, $0), repeats: false)
        }
        let request = UNNotificationRequest(
            identifier: "pw.deal.\(UUID().uuidString)",
            content: content,
            trigger: trigger
        )
        try? await UNUserNotificationCenter.current().add(request)
    }

    private func loadNotifiedFingerprints(pruningBefore cutoff: Date) -> [String: TimeInterval] {
        guard let stored = UserDefaults.standard.dictionary(forKey: Keys.notifiedFingerprints) as? [String: TimeInterval] else {
            return [:]
        }
        let minTS = cutoff.timeIntervalSince1970
        return stored.filter { $0.value >= minTS }
    }

    private func saveNotifiedFingerprints(_ map: [String: TimeInterval]) {
        UserDefaults.standard.set(map, forKey: Keys.notifiedFingerprints)
    }

    private func appendHistory(_ newAlerts: [DealAlertRecord]) {
        recentAlerts = Array((newAlerts + recentAlerts).prefix(25))
        if let data = try? JSONEncoder().encode(recentAlerts) {
            UserDefaults.standard.set(data, forKey: Keys.alertHistory)
        }
    }
}
