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
                .background(WindowFramePersistence())
                .onAppear {
                    agentManager.historyService = historyService
                    agentManager.notificationService = notificationService
                    agentManager.healthMonitor = healthMonitor
                }
        }
        .windowStyle(.automatic)
        .defaultSize(width: 1480, height: 800)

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

// Use AppKit's native frame autosave to remember both position and size.
private struct WindowFramePersistence: NSViewRepresentable {
    func makeNSView(context: Context) -> FrameView {
        FrameView(frame: .zero)
    }

    func updateNSView(_ nsView: FrameView, context: Context) {}

    @MainActor
    final class FrameView: NSView {
        private weak var configuredWindow: NSWindow?
        private let frameName = NSWindow.FrameAutosaveName("IgnitionMainWindow")

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, window !== configuredWindow else { return }
            // Defer until SwiftUI has attached its initial window geometry.
            Task { @MainActor [weak self] in
                guard let self, let window = self.window,
                      window !== self.configuredWindow else { return }
                self.configuredWindow = window
                _ = window.setFrameUsingName(self.frameName)
                _ = window.setFrameAutosaveName(self.frameName)
            }
        }
    }
}
