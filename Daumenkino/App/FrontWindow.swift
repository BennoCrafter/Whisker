import AppKit
import SwiftUI

/// Menu bar apps have no Dock icon, and macOS often opens their windows behind other apps.
/// While a window is open, Daumenkino acts as a regular app, so it comes to the front and can be found with Command-Tab.
@MainActor
enum FrontWindow {
    private static var open: Set<String> = []

    static func show(_ id: String, _ openWindow: OpenWindowAction) {
        openWindow(id: id)
        bringToFront(id)
    }

    static func bringToFront(_ id: String) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        Task {
            // A new window exists only after the current update.
            try? await Task.sleep(for: .milliseconds(50))
            NSApp.windows.first { $0.identifier?.rawValue.hasPrefix(id) == true }?.makeKeyAndOrderFront(nil)
        }
    }

    fileprivate static func opened(_ id: String) {
        open.insert(id)
        bringToFront(id)
    }

    fileprivate static func closed(_ id: String) {
        open.remove(id)
        if open.isEmpty { NSApp.setActivationPolicy(.accessory) }
    }
}

extension View {
    func opensInFront(_ id: String) -> some View {
        onAppear { FrontWindow.opened(id) }.onDisappear { FrontWindow.closed(id) }
    }
}
