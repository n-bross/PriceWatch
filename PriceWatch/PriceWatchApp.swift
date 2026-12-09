//
//  PriceWatchApp.swift
//  PriceWatch
//
//  Created by Nico Bro on 22.02.24.
//

import SwiftUI
import UserNotifications

@main
struct PriceWatchApp: App {
    @Environment(\.scenePhase) private var scenePhase

    init() {
        UNUserNotificationCenter.current().delegate = NotificationDisplayDelegate.shared
        DealNotificationManager.shared.registerBackgroundTask()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                Task {
                    await DealNotificationManager.shared.checkIfDueOnForeground()
                }
            case .background:
                DealNotificationManager.shared.scheduleNextBackgroundRefresh()
            default:
                break
            }
        }
    }
}
