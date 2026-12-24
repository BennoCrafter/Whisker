import AppKit
import ApplicationServices
import Carbon.HIToolbox
import IOKit.hidsystem

enum RingAction: String, CaseIterable, Identifiable {
    // Clockwise, starting at the top.
    case missionControl = "Mission Control"
    case apps = "Apps"
    case nextTrack = "Next Track"
    case playPause = "Play/Pause"
    case mute = "Mute"
    case lockScreen = "Lock Screen"
    case screenshot = "Screenshot"
    case showDesktop = "Show Desktop"

    var id: Self { self }

    var symbol: String {
        switch self {
        case .missionControl: "rectangle.3.group"
        case .apps: "square.grid.3x3"
        case .nextTrack: "forward.end.fill"
        case .playPause: "playpause.fill"
        case .mute: "speaker.slash.fill"
        case .lockScreen: "lock.fill"
        case .screenshot: "camera.viewfinder"
        case .showDesktop: "menubar.dock.rectangle"
        }
    }

    @MainActor func perform() {
        switch self {
        case .missionControl: open("/System/Applications/Mission Control.app")
        case .apps: open("/System/Applications/Apps.app")
        case .nextTrack: pressMediaKey(NX_KEYTYPE_NEXT)
        case .playPause: pressMediaKey(NX_KEYTYPE_PLAY)
        case .mute: pressMediaKey(NX_KEYTYPE_MUTE)
        case .lockScreen: pressKey(kVK_ANSI_Q, [.maskControl, .maskCommand])
        case .screenshot: pressKey(kVK_ANSI_4, [.maskShift, .maskCommand])
        case .showDesktop: toggleDesktop()
        }
    }

    private func open(_ path: String) {
        NSWorkspace.shared.openApplication(at: URL(filePath: path), configuration: .init())
    }

    private func pressKey(_ key: Int, _ flags: CGEventFlags) {
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: down)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
        }
    }

    private func pressMediaKey(_ key: Int32) {
        for state in [0xA, 0xB] {  // key down, key up
            NSEvent.otherEvent(
                with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: UInt(state) << 8),
                timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                data1: Int(key) << 16 | state << 8, data2: -1
            )?.cgEvent?.post(tap: .cghidEventTap)
        }
    }

    /// shortcut: private Dock call, as macOS has no public one; replace it if a macOS update breaks it.
    private func toggleDesktop() {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CoreDockSendNotification") else { return }
        typealias Send = @convention(c) (CFString, Int32) -> Void
        unsafeBitCast(symbol, to: Send.self)("com.apple.showdesktop.awake" as CFString, 0)
    }
}
