import Foundation

/// One button of a mouse, as the mouse describes it.
struct Control: Identifiable, Hashable {
    static let hapticPanel: UInt16 = 0x01A0
    /// Control IDs of the standard HID buttons 1 to 5, in that order.
    static let standard: [UInt16] = [0x0050, 0x0051, 0x0052, 0x0053, 0x0056]

    let id: UInt16
    let flags: UInt8

    /// Only these buttons can be taken over and given another action.
    var isChangeable: Bool { flags & 0x20 != 0 && isPhysical }
    var isPhysical: Bool { flags & 0x80 == 0 }

    var name: String { Self.names[id]?.name ?? String(format: "Button %04X", Int(id)) }
    var symbol: String { Self.names[id]?.symbol ?? "circle.dashed" }

    private static let names: [UInt16: (name: String, symbol: String)] = [
        0x0050: ("Left button", "cursorarrow.click"),
        0x0051: ("Right button", "contextualmenu.and.cursorarrow"),
        0x0052: ("Wheel click", "computermouse"),
        0x0053: ("Back", "chevron.backward"),
        0x0056: ("Forward", "chevron.forward"),
        0x00C3: ("Gesture button", "hand.draw"),
        0x00C4: ("Wheel mode button", "arrow.up.and.down.circle"),
        0x00ED: ("DPI button", "scope"),
        0x00FD: ("DPI button", "scope"),
        hapticPanel: ("Haptic panel", "hand.tap"),
    ]
}
