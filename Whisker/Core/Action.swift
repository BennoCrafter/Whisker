import AppKit

/// What a mouse button or ring item does.
enum Action: Codable, Hashable {
    /// The button keeps its built-in function.
    case standard
    case nothing
    case ring
    case system(SystemAction)
    case shortcut(KeyCombo)
    case openFile(path: String)
    case openLink(String)
    case appleShortcut(String)
    case text(String)
    case mouse(MouseCommand)
    case plugin(extensionID: String, actionID: String)

    /// Whether turning a wheel further runs the action again. Others run once per turn, as nobody wants to lock the screen five times.
    var repeatsOnWheel: Bool {
        switch self {
        case .shortcut, .mouse(.dpiUp), .mouse(.dpiDown): true
        case .system(let action):
            [.volumeUp, .volumeDown, .brightnessUp, .brightnessDown, .undo, .redo, .previousTab, .nextTab, .zoomIn, .zoomOut].contains(action)
        default: false
        }
    }
}

/// Turns the movement of a wheel into steps.
struct WheelSteps {
    private var rest = 0.0
    private var last = Date.distantPast
    private var isRight = false
    /// True until `finishFirst`, and again after the wheel rested or changed direction.
    private(set) var isFirst = true

    /// Returns whole steps, negative to the left.
    mutating func add(_ turn: Double, perTurn: Double, at date: Date = .now) -> Int {
        if date.timeIntervalSince(last) > 0.3 || isRight != (turn > 0) { self = WheelSteps() }
        last = date
        isRight = turn > 0
        rest += turn * perTurn
        let steps = Int(rest)
        rest -= Double(steps)
        return steps
    }

    mutating func finishFirst() { isFirst = false }
}

enum MouseCommand: String, Codable, CaseIterable, Identifiable {
    case dpiUp, dpiDown, toggleWheelMode, computer1, computer2, computer3

    var id: Self { self }

    var title: String {
        switch self {
        case .dpiUp: "Faster Pointer"
        case .dpiDown: "Slower Pointer"
        case .toggleWheelMode: "Switch Wheel Mode"
        case .computer1: "Switch to Computer 1"
        case .computer2: "Switch to Computer 2"
        case .computer3: "Switch to Computer 3"
        }
    }

    var symbol: String {
        switch self {
        case .dpiUp: "hare.fill"
        case .dpiDown: "tortoise.fill"
        case .toggleWheelMode: "arrow.up.and.down.circle"
        case .computer1: "1.circle"
        case .computer2: "2.circle"
        case .computer3: "3.circle"
        }
    }
}

struct KeyCombo: Codable, Hashable {
    var keyCode: UInt16
    var flags: UInt64
    var label: String

    static let allowedFlags: NSEvent.ModifierFlags = [.command, .option, .control, .shift, .function]

    init(keyCode: UInt16, flags: UInt64, label: String) {
        self.keyCode = keyCode
        self.flags = flags
        self.label = label
    }

    init(event: NSEvent) {
        let modifiers = event.modifierFlags.intersection(Self.allowedFlags)
        keyCode = event.keyCode
        flags = UInt64(modifiers.rawValue)
        let symbols = [(NSEvent.ModifierFlags.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        label = symbols.filter { modifiers.contains($0.0) }.map(\.1).joined() + Self.keyName(event)
    }

    private static func keyName(_ event: NSEvent) -> String {
        let special: [UInt16: String] = [
            36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 53: "⎋", 76: "⌅", 115: "↖", 116: "⇞", 117: "⌦", 119: "↘", 121: "⇟",
            123: "←", 124: "→", 125: "↓", 126: "↑", 122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7",
            100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
        ]
        return special[event.keyCode] ?? event.charactersIgnoringModifiers?.uppercased() ?? "Key \(event.keyCode)"
    }
}
