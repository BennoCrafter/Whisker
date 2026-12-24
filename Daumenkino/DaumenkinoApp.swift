import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let mouse = Mouse()
    let ring = Ring()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The unit tests run inside the app and must not touch the real mouse.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        mouse.onHapticPanel = { [ring] in ring.panelButton(isDown: $0) }
        ring.onTick = { [mouse] in mouse.tick() }
        mouse.start()
        Accessibility.request()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            await mouse.stop()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

/// Needed for the ring actions that press keys.
enum Accessibility {
    static var isGranted: Bool { AXIsProcessTrusted() }

    static func request() {
        // The value of kAXTrustedCheckOptionPrompt, which Swift 6 rejects as a mutable global.
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }
}

@main
struct DaumenkinoApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra("Daumenkino", systemImage: "circle.hexagongrid.fill") {
            MenuView(mouse: delegate.mouse)
        }
        .menuBarExtraStyle(.window)

        Window("Button Detection", id: DetectionView.windowID) {
            DetectionView(mouse: delegate.mouse)
        }
        .windowResizability(.contentMinSize)
        .defaultLaunchBehavior(.suppressed)
    }
}
