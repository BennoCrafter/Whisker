import Foundation

/// Values stored in the mouse. Nil means that the mouse does not have the setting, or that the user never changed it.
struct MouseSettings: Codable, Equatable {
    /// SmartShift threshold that keeps the wheel clicking at any speed.
    static let neverFree = 255

    var dpi: Int?
    var isRatchet: Bool?
    /// Wheel speed at which clicking changes to free spinning, 1 to 50 or `neverFree`.
    var smartShift: Int?
    var torque: Int?
    var isWheelInverted: Bool?
    var isWheelHighResolution: Bool?
    var isThumbWheelInverted: Bool?
    /// 0 is off.
    var hapticLevel: Int?
    var panelForce: Int?

    /// Takes the saved values for every setting this mouse has.
    func applying(_ saved: MouseSettings) -> MouseSettings {
        func pick<T>(_ key: KeyPath<MouseSettings, T?>) -> T? { self[keyPath: key] == nil ? nil : saved[keyPath: key] ?? self[keyPath: key] }
        return MouseSettings(
            dpi: pick(\.dpi), isRatchet: pick(\.isRatchet), smartShift: pick(\.smartShift), torque: pick(\.torque),
            isWheelInverted: pick(\.isWheelInverted), isWheelHighResolution: pick(\.isWheelHighResolution),
            isThumbWheelInverted: pick(\.isThumbWheelInverted), hapticLevel: pick(\.hapticLevel), panelForce: pick(\.panelForce)
        )
    }
}

struct Waveform: Identifiable, Hashable {
    let id: Int
    let name: String

    static let all = [
        "Sharp change", "Soft change", "Sharp bump", "Soft bump", "Subtle bump", "Happy alert", "Angry alert", "Completed",
        "Square", "Wave", "Firework", "Mad", "Knock", "Jingle", "Ringing",
    ].enumerated().map { Waveform(id: $0, name: $1) } + [Waveform(id: 0x1B, name: "Whisper")]
}

/// One of the computers the mouse is paired with.
struct PairedComputer: Identifiable, Equatable {
    let id: Int
    let name: String
    let isPaired: Bool
    let isCurrent: Bool
}
