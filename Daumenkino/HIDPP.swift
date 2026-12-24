import Foundation

/// HID++ 2.0 packet layout: [report ID, device index, feature index, function << 4 | software ID, 16 parameters].
enum HIDPP {
    static let longReport: UInt8 = 0x11
    static let deviceIndex: UInt8 = 0xFF
    /// Marks our own requests, so replies meant for other programs are ignored.
    static let softwareID: UInt8 = 0x0A

    enum Feature: UInt16 {
        case featureSet = 0x0001
        case battery = 0x1004
        case haptic = 0x19B0
        case controls = 0x1B04
        case wirelessStatus = 0x1D4B
        case wheel = 0x2121
        case dpi = 0x2201
    }

    static func request(feature: UInt8, function: UInt8, parameters: [UInt8]) -> [UInt8] {
        let packet = [longReport, deviceIndex, feature, function << 4 | softwareID] + parameters
        return packet + Array(repeating: 0, count: 20 - packet.count)
    }

    enum Incoming: Equatable {
        case reply(feature: UInt8, function: UInt8, parameters: [UInt8])
        case failure(feature: UInt8, function: UInt8)
        case event(feature: UInt8, number: UInt8, parameters: [UInt8])
    }

    static func parse(_ report: [UInt8]) -> Incoming? {
        guard report.count == 20, report[0] == longReport, report[1] == deviceIndex else { return nil }
        if report[2] == 0xFF {
            guard report[4] & 0x0F == softwareID else { return nil }
            return .failure(feature: report[3], function: report[4] >> 4)
        }
        let number = report[3] >> 4
        let parameters = Array(report[4...])
        return switch report[3] & 0x0F {
        case 0: .event(feature: report[2], number: number, parameters: parameters)
        case softwareID: .reply(feature: report[2], function: number, parameters: parameters)
        default: nil
        }
    }

    /// A diverted-buttons event lists up to four control IDs that are currently held.
    static func heldControls(_ parameters: [UInt8]) -> Set<UInt16> {
        Set(stride(from: 0, to: 8, by: 2).map { word(parameters, $0) }.filter { $0 != 0 })
    }

    static func word(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        UInt16(bytes[offset]) << 8 | UInt16(bytes[offset + 1])
    }
}

struct Control: Identifiable, Equatable {
    static let hapticPanel: UInt16 = 0x01A0
    /// Control IDs of the standard HID buttons 1 to 5, in that order.
    static let standard: [UInt16] = [0x0050, 0x0051, 0x0052, 0x0053, 0x0056]

    let id: UInt16
    let flags: UInt8

    /// Hidden buttons that only report when diverted. Standard buttons are read as normal HID input instead.
    var needsDivert: Bool {
        let divertable = flags & 0x20 != 0, virtual = flags & 0x80 != 0
        return divertable && !virtual && !Self.standard.contains(id)
    }

    var isPhysical: Bool { flags & 0x80 == 0 }

    var name: String {
        switch id {
        case 0x0050: "Left click"
        case 0x0051: "Right click"
        case 0x0052: "Wheel click"
        case 0x0053: "Back"
        case 0x0056: "Forward"
        case 0x00C3: "Gesture button"
        case 0x00C4: "Wheel mode"
        case Self.hapticPanel: "Haptic panel"
        default: "Unknown button"
        }
    }

    var symbol: String {
        switch id {
        case 0x0050: "cursorarrow.click"
        case 0x0051: "contextualmenu.and.cursorarrow"
        case 0x0052: "computermouse"
        case 0x0053: "chevron.backward"
        case 0x0056: "chevron.forward"
        case 0x00C3: "hand.draw"
        case 0x00C4: "arrow.up.and.down.circle"
        case Self.hapticPanel: "hand.tap"
        default: "questionmark.circle"
        }
    }
}
