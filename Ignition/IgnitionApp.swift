import SwiftUI
import AppKit

@main
struct IgnitionApp: App {
    @NSApplicationDelegateAdaptor(IgnitionApplicationDelegate.self) private var appDelegate
    @StateObject private var agentManager = LaunchAgentManager()
    @StateObject private var historyService = ActivityHistoryService()
    @StateObject private var healthMonitor = HealthMonitorService()
    @StateObject private var notificationService = NotificationService()

    var body: some Scene {
        Window("Ignition", id: "main") {
            ContentView()
                .environmentObject(agentManager)
                .environmentObject(historyService)
                .environmentObject(healthMonitor)
                .environmentObject(notificationService)
                .frame(minWidth: 1050, minHeight: 600)
                .onAppear {
                    agentManager.historyService = historyService
                    agentManager.notificationService = notificationService
                    agentManager.healthMonitor = healthMonitor
                }
        }
        .windowStyle(.automatic)
        .defaultSize(width: 1280, height: 750)

        MenuBarExtra {
            MenuBarView()
                .environmentObject(agentManager)
        } label: {
            Image(systemName: "flame")
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class IgnitionApplicationDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        let defaults = UserDefaults.standard
        let showDockIcon = defaults.object(forKey: "showDockIcon") as? Bool ?? true
        if !showDockIcon && !NSApp.setActivationPolicy(.accessory) {
            // Keep the setting consistent with the actual activation policy.
            defaults.set(true, forKey: "showDockIcon")
        }
    }
}
