import Foundation
import Testing
@testable import Daumenkino

@Test func requestIsPaddedTo20Bytes() {
    let packet = HIDPP.request(feature: 0x09, function: 3, parameters: [0x01, 0xA0, 0x03])
    #expect(packet.count == 20)
    #expect(Array(packet.prefix(8)) == [0x11, 0xFF, 0x09, 0x3A, 0x01, 0xA0, 0x03, 0x00])
}

@Test func parsesRepliesEventsAndErrors() {
    func report(_ bytes: [UInt8]) -> [UInt8] { bytes + Array(repeating: 0, count: 20 - bytes.count) }
    let empty = [UInt8](repeating: 0, count: 14)

    #expect(HIDPP.parse(report([0x11, 0xFF, 0x09, 0x3A, 1, 2])) == .reply(feature: 9, function: 3, parameters: [1, 2] + empty))
    #expect(HIDPP.parse(report([0x11, 0xFF, 0x09, 0x00, 1, 2])) == .event(feature: 9, number: 0, parameters: [1, 2] + empty))
    #expect(HIDPP.parse(report([0x11, 0xFF, 0xFF, 0x09, 0x3A, 5])) == .failure(feature: 9, function: 3))
    // A reply to another program, and a truncated report.
    #expect(HIDPP.parse(report([0x11, 0xFF, 0x09, 0x3B])) == nil)
    #expect(HIDPP.parse([0x11, 0xFF]) == nil)
}

@Test func readsHeldControls() {
    #expect(HIDPP.heldControls([0x01, 0xA0, 0x00, 0xC3, 0, 0, 0, 0, 0xFF, 0xFF]) == [0x01A0, 0x00C3])
    #expect(HIDPP.heldControls([UInt8](repeating: 0, count: 16)).isEmpty)
}

@Test func onlyHiddenButtonsAreDiverted() {
    #expect(Control(id: Control.hapticPanel, flags: 0x20).needsDivert)
    #expect(!Control(id: 0x0053, flags: 0x20).needsDivert)
    #expect(!Control(id: 0x00D7, flags: 0xA0).needsDivert)
    #expect(!Control(id: 0x00C4, flags: 0x00).needsDivert)
}

@Test func ringPicksByDirection() {
    func item(_ x: Double, _ y: Double) -> Int? { RingGeometry.item(at: CGPoint(x: x, y: y), count: 8) }
    #expect(item(0, 10) == nil)
    #expect(item(0, 100) == 0)
    #expect(item(100, 0) == 2)
    #expect(item(0, -100) == 4)
    #expect(item(-100, 0) == 6)
    #expect(item(-5, 100) == 0)
    #expect(item(-80, 80) == 7)
}

@Test func ringStaysOnScreen() {
    let screen = CGRect(x: -1000, y: 0, width: 1000, height: 800)
    #expect(screen.contains(RingGeometry.frame(around: CGPoint(x: -1, y: 799), in: screen)))
    #expect(RingGeometry.frame(around: CGPoint(x: -500, y: 400), in: screen).midX == -500)
}
