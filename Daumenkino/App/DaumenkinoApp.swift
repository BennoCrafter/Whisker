import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The unit tests run inside the app and must not touch the real mouse.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        model.start()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            await model.stop()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

@main
struct DaumenkinoApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @AppStorage("isOnboarded") private var isOnboarded = false

    var body: some Scene {
        MenuBarExtra("Daumenkino", systemImage: "circle.hexagongrid.fill") {
            MenuContent().environment(delegate.model)
        }

        Window("Daumenkino Settings", id: "settings") {
            SettingsView().environment(delegate.model).opensInFront("settings")
        }
        .defaultSize(width: 980, height: 680)
        // "-openSettings YES" opens the window at launch, for screenshots and debugging.
        .defaultLaunchBehavior(UserDefaults.standard.bool(forKey: "openSettings") ? .presented : .suppressed)

        Window("Welcome to Daumenkino", id: "onboarding") {
            OnboardingView().environment(delegate.model).opensInFront("onboarding")
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(isOnboarded ? .suppressed : .presented)
    }
}

private struct MenuContent: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @AppStorage("isOnboarded") private var isOnboarded = false

    var body: some View {
        if model.hub.mice.isEmpty {
            Text(model.hub.isOpen ? "No mouse connected" : "Needs permission to read the mouse")
        }
        ForEach(model.hub.mice) { mouse in
            if let battery = mouse.battery {
                Text("\(mouse.name): \(battery) %\(mouse.isCharging ? ", charging" : "")")
            } else {
                Text(mouse.name)
            }
        }
        if OptionsPlus.isRunning {
            Text("Quit Logi Options+, it uses the same buttons")
        }
        Divider()
        Button(isOnboarded ? "Settings…" : "Finish Setup…") {
            FrontWindow.show(isOnboarded ? "settings" : "onboarding", openWindow)
        }
        .keyboardShortcut(",")
        Button("Quit Daumenkino") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
