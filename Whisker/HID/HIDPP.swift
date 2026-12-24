import Foundation

/// HID++ 2.0 packet layout: [report ID, device index, feature index, function << 4 | software ID, parameters].
enum HIDPP {
    static let shortReport: UInt8 = 0x10
    static let longReport: UInt8 = 0x11
    /// The device index of a mouse that is connected directly. Receivers use 1 to 6.
    static let directIndex: UInt8 = 0xFF
    /// Marks our own requests, so replies meant for other programs are ignored.
    static let softwareID: UInt8 = 0x0A

    enum Feature: UInt16 {
        case featureSet = 0x0001
        case deviceInfo = 0x0003
        case deviceName = 0x0005
        case battery = 0x1004
        case changeHost = 0x1814
        case hosts = 0x1815
        case haptic = 0x19B0
        case force = 0x19C0
        case controls = 0x1B04
        case wirelessStatus = 0x1D4B
        case smartShift = 0x2110
        case smartShiftEnhanced = 0x2111
        case wheel = 0x2121
        case thumbWheel = 0x2150
        case dpi = 0x2201
    }

    static func request(device: UInt8, feature: UInt8, function: UInt8, parameters: [UInt8]) -> [UInt8] {
        let packet = [longReport, device, feature, function << 4 | softwareID] + parameters
        return packet + Array(repeating: 0, count: max(0, 20 - packet.count))
    }

    enum Incoming: Equatable {
        case reply(device: UInt8, feature: UInt8, function: UInt8, parameters: [UInt8])
        case failure(device: UInt8, feature: UInt8, function: UInt8)
        case event(device: UInt8, feature: UInt8, number: UInt8, parameters: [UInt8])
        /// A receiver reports that one of its devices connected or went away.
        case link(device: UInt8, isUp: Bool)
    }

    static func parse(_ report: [UInt8]) -> Incoming? {
        guard report.count >= 7, let id = report.first else { return nil }
        let device = report[1]
        if id == shortReport {
            // Receivers answer in the older HID++ 1.0 format.
            switch report[2] {
            case 0x41: return .link(device: device, isUp: report[4] & 0x40 == 0)
            case 0x8F where report[4] & 0x0F == softwareID:
                return .failure(device: device, feature: report[3], function: report[4] >> 4)
            default: return nil
            }
        }
        guard id == longReport, report.count == 20 else { return nil }
        if report[2] == 0xFF {
            guard report[4] & 0x0F == softwareID else { return nil }
            return .failure(device: device, feature: report[3], function: report[4] >> 4)
        }
        let number = report[3] >> 4
        let parameters = Array(report[4...])
        return switch report[3] & 0x0F {
        case 0: .event(device: device, feature: report[2], number: number, parameters: parameters)
        case softwareID: .reply(device: device, feature: report[2], function: number, parameters: parameters)
        default: nil
        }
    }

    /// A diverted-buttons event lists up to four control IDs that are currently held.
    static func heldControls(_ parameters: [UInt8]) -> Set<UInt16> {
        Set(stride(from: 0, to: 8, by: 2).map { word(parameters, $0) }.filter { $0 != 0 })
    }

    /// Resolutions come as single values, or as "low, 0xE000 + step, high" for a range. Zero ends the list.
    static func dpiValues(_ words: [UInt16]) -> [Int] {
        var values: [Int] = []
        var step: Int?
        for word in words.map(Int.init) {
            if word == 0 { break }
            if word >> 13 == 0b111 {
                step = word & 0x1FFF
            } else if let range = step, range > 0, let last = values.last, word > last {
                values += stride(from: last + range, through: word, by: range)
                step = nil
            } else {
                values.append(word)
            }
        }
        return values
    }

    static func word(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        UInt16(bytes[offset]) << 8 | UInt16(bytes[offset + 1])
    }

    static func bytes(_ word: Int) -> [UInt8] {
        [UInt8(word >> 8 & 0xFF), UInt8(word & 0xFF)]
    }
}
