import Foundation
import Testing
@testable import Whisker

private func report(_ bytes: [UInt8], length: Int = 20) -> [UInt8] { bytes + Array(repeating: 0, count: length - bytes.count) }

@Test func requestIsPaddedTo20Bytes() {
    let packet = HIDPP.request(device: 0xFF, feature: 0x09, function: 3, parameters: [0x01, 0xA0, 0x03])
    #expect(packet == report([0x11, 0xFF, 0x09, 0x3A, 0x01, 0xA0, 0x03]))
}

@Test func parsesMessages() {
    let empty = [UInt8](repeating: 0, count: 14)
    #expect(HIDPP.parse(report([0x11, 2, 9, 0x3A, 1, 2])) == .reply(device: 2, feature: 9, function: 3, parameters: [1, 2] + empty))
    #expect(HIDPP.parse(report([0x11, 0xFF, 9, 0x00, 1, 2])) == .event(device: 0xFF, feature: 9, number: 0, parameters: [1, 2] + empty))
    #expect(HIDPP.parse(report([0x11, 0xFF, 0xFF, 9, 0x3A, 5])) == .failure(device: 0xFF, feature: 9, function: 3))
    // A reply to another program, and a truncated report.
    #expect(HIDPP.parse(report([0x11, 0xFF, 9, 0x3B])) == nil)
    #expect(HIDPP.parse([0x11, 0xFF]) == nil)
}

@Test func parsesReceiverMessages() {
    #expect(HIDPP.parse(report([0x10, 3, 0x8F, 0, 0x0A, 9], length: 7)) == .failure(device: 3, feature: 0, function: 0))
    #expect(HIDPP.parse(report([0x10, 2, 0x41, 0x10, 0x02], length: 7)) == .link(device: 2, isUp: true))
    #expect(HIDPP.parse(report([0x10, 2, 0x41, 0x10, 0x42], length: 7)) == .link(device: 2, isUp: false))
}

@Test func readsHeldControls() {
    #expect(HIDPP.heldControls([0x01, 0xA0, 0x00, 0xC3, 0, 0, 0, 0, 0xFF, 0xFF]) == [0x01A0, 0x00C3])
}

@Test func readsDPIValues() {
    // What an MX Master 4 sends: 200 to 8000 in steps of 50.
    let range = HIDPP.dpiValues([0x00C8, 0xE032, 0x1F40, 0, 0])
    #expect(range.first == 200 && range.last == 8000 && range.count == 157)
    #expect(HIDPP.dpiValues([400, 800, 1600, 0, 9]) == [400, 800, 1600])
    #expect(HIDPP.dpiValues([0xE000, 100]) == [100])
}

@Test func savedSettingsOnlyApplyToWhatTheMouseHas() {
    let mouse = MouseSettings(dpi: 1000, isRatchet: true)
    let result = mouse.applying(MouseSettings(dpi: 1600, hapticLevel: 50))
    #expect(result == MouseSettings(dpi: 1600, isRatchet: true))
}

@Test func appProfilesOverrideOnlyWhatTheyChange() {
    var config = Config()
    config.buttons[0x53] = .system(.copy)
    config.profiles = [AppProfile(bundleID: "a", name: "A", buttons: [0x53: .standard])]
    #expect(config.action(for: 0x53, in: nil) == .system(.copy))
    #expect(config.action(for: 0x53, in: "a") == .standard)
    #expect(config.action(for: Control.hapticPanel, in: "a") == .ring)
    #expect(config.action(for: 0xC3, in: "a") == .standard)
    #expect(config.ring(in: "a") == config.ring)
}

@Test func configSurvivesSavingAndKeepsUnreadableFiles() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = ConfigStore(url: folder.appending(path: "config.json"))
    var config = Config()
    config.ring[0].children = [RingItem(.text("hi")), RingItem(.plugin(extensionID: "e", actionID: "a"))]
    config.mice["AB"] = MouseSettings(dpi: 1600)
    config.ringOpenWave = nil
    try store.save(config)
    #expect(store.load() == config)

    try Data("broken".utf8).write(to: store.url)
    #expect(store.load().ring.count == 8)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).contains { $0.contains("unreadable") })
}

@Test func extensionsCannotRunScriptsOutsideTheirFolder() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let own = folder.appending(path: "own")
    try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
    try Data().write(to: folder.appending(path: "outside.sh"))
    try Data().write(to: own.appending(path: "inside.sh"))
    try Data(#"{"name":"N","actions":[{"id":"1","title":"In","script":"inside.sh"},{"id":"2","title":"Out","script":"../outside.sh"}]}"#.utf8)
        .write(to: own.appending(path: "manifest.json"))
    let item = try Extension(folder: own)
    #expect(item.script(for: item.manifest.actions[0]) != nil)
    #expect(item.script(for: item.manifest.actions[1]) == nil)
}

@Test func commandReturnsOutputAndStatus() async throws {
    let result = try await Command.run(URL(filePath: "/bin/zsh"), ["-c", "echo out; echo err >&2; exit 3"])
    #expect(result.status == 3 && result.output == "out\n" && result.errors == "err\n")
}

@Test func linksGetAScheme() async {
    await #expect(AppModel.url(from: "apple.com")?.absoluteString == "https://apple.com")
    await #expect(AppModel.url(from: "mailto:a@b.c")?.scheme == "mailto")
    await #expect(AppModel.url(from: "  ") == nil)
}

@Test func builtInMouseProfileLoads() {
    #expect(MouseProfile.all.contains { $0.productIDs.contains(0xB042) })
    #expect(MouseProfile.all.first { $0.productIDs.contains(0xB034) }?.name == "MX Master 3S")
    let ids = MouseProfile.all.flatMap(\.productIDs)
    #expect(Set(ids).count == ids.count)
}

@Test func wheelMovementBecomesSteps() {
    var wheel = WheelSteps()
    let start = Date.now
    #expect(wheel.add(0.05, perTurn: 12, at: start) == 0)
    #expect(wheel.add(0.05, perTurn: 12, at: start + 0.1) == 1)
    wheel.finishFirst()
    #expect(wheel.add(0.25, perTurn: 12, at: start + 0.2) == 3)
    #expect(!wheel.isFirst)
    #expect(wheel.add(-0.05, perTurn: 12, at: start + 0.3) == 0)
    #expect(wheel.isFirst)
    // Resting drops what was left.
    #expect(wheel.add(-0.05, perTurn: 12, at: start + 1) == 0)
    #expect(wheel.add(-0.2, perTurn: 5, at: start + 2) == -1)
    wheel.finishFirst()
    _ = wheel.add(0.01, perTurn: 5, at: start + 2.1)
    #expect(wheel.isFirst)
}

@Test func ringPicksByDirection() {
    let ring = RingGeometry(layout: RingLayout(), children: Array(repeating: 0, count: 8))
    func item(_ x: Double, _ y: Double) -> Int? { ring.selection(at: CGPoint(x: x, y: y), current: nil)?.item }
    #expect(item(0, 10) == nil)
    #expect(item(0, 100) == 0)
    #expect(item(100, 0) == 2)
    #expect(item(-100, 0) == 6)
    #expect(item(-5, 100) == 0)
    #expect(item(-80, 80) == 7)
}

@Test func submenuOpensOutsideAndKeepsTheCursor() {
    let ring = RingGeometry(layout: RingLayout(), children: [3, 0, 0, 0, 0, 0, 0, 0])
    func select(_ angle: Double, _ distance: Double, _ current: RingSelection?) -> RingSelection? {
        ring.selection(at: CGPoint(x: sin(angle) * distance, y: cos(angle) * distance), current: current)
    }
    let folder = RingSelection(item: 0)
    #expect(select(0, ring.radius, nil) == folder)
    #expect(select(0, ring.childRadius, folder) == RingSelection(item: 0, child: 1))
    for child in 0..<3 {
        #expect(select(ring.angle(of: child, in: 0), ring.childRadius, folder) == RingSelection(item: 0, child: child))
    }
    #expect(select(.pi, ring.childRadius, folder) == RingSelection(item: 4))
}

@Test func ringGrowsUntilItemsFitAndStaysOnScreen() {
    var layout = RingLayout()
    layout.itemSize = 90
    layout.gap = 50
    let ring = RingGeometry(layout: layout, children: Array(repeating: 0, count: 8))
    #expect(2 * ring.radius * sin(.pi / 8) >= 139.9)
    let screen = CGRect(x: -1500, y: 0, width: 1500, height: 900)
    #expect(screen.contains(ring.frame(around: CGPoint(x: -1, y: 899), in: screen)))
}
