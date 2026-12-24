import AppKit
import IOKit.hid
import Observation

struct LogEntry: Identifiable {
    let id: Int
    let date = Date.now
    let text: String
}

@MainActor @Observable
final class Mouse {
    enum Status: Equatable {
        case needsInputMonitoring, searching, connecting, ready
        case failed(String)
    }

    private(set) var status = Status.searching
    private(set) var name = "MX Master 4"
    private(set) var controls: [Control] = []
    private(set) var held: Set<UInt16> = []
    private(set) var thumbWheel = 0
    private(set) var log: [LogEntry] = []
    private(set) var battery: Int?
    private(set) var isCharging = false
    private(set) var dpi: Int?
    private(set) var features: [UInt16] = []

    /// While true, every hidden button is diverted; otherwise only the haptic panel is.
    var isDetecting = false {
        didSet { if isDetecting != oldValue { Task { await applyDiversion() } } }
    }

    @ObservationIgnored var onHapticPanel: (Bool) -> Void = { _ in }

    @ObservationIgnored private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    @ObservationIgnored private var device: IOHIDDevice?
    @ObservationIgnored private var indexes: [HIDPP.Feature: UInt8] = [:]
    @ObservationIgnored private var isOpen = false
    @ObservationIgnored private var isStopping = false
    @ObservationIgnored private var isPlayingHaptic = false
    @ObservationIgnored private var logCount = 0

    // MARK: Lifecycle

    func start() {
        let match = [kIOHIDVendorIDKey: 0x046D, kIOHIDProductIDKey: 0xB042]
        IOHIDManagerSetDeviceMatching(manager, match as CFDictionary)

        // The manager is scheduled on the main run loop, so every callback arrives on the main actor.
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, device in
            let mouse = Unmanaged<Mouse>.fromOpaque(context!).takeUnretainedValue()
            nonisolated(unsafe) let device = device
            MainActor.assumeIsolated { mouse.attach(device) }
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, _ in
            let mouse = Unmanaged<Mouse>.fromOpaque(context!).takeUnretainedValue()
            MainActor.assumeIsolated { mouse.detach() }
        }, context)
        IOHIDManagerRegisterInputReportCallback(manager, { context, _, _, _, _, report, length in
            guard length > 0, report[0] == HIDPP.longReport else { return }
            let bytes = Array(UnsafeBufferPointer(start: report, count: length))
            let mouse = Unmanaged<Mouse>.fromOpaque(context!).takeUnretainedValue()
            MainActor.assumeIsolated { mouse.receive(bytes) }
        }, context)
        IOHIDManagerRegisterInputValueCallback(manager, { context, _, _, value in
            let element = IOHIDValueGetElement(value)
            let page = Int(IOHIDElementGetUsagePage(element)), usage = Int(IOHIDElementGetUsage(element))
            // Skip pointer movement and vendor data before touching the value.
            guard page == kHIDPage_Button || page == kHIDPage_Consumer else { return }
            let number = IOHIDValueGetIntegerValue(value)
            let mouse = Unmanaged<Mouse>.fromOpaque(context!).takeUnretainedValue()
            MainActor.assumeIsolated { mouse.standardInput(page: page, usage: usage, value: number) }
        }, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)

        IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        Task {
            // Opening fails until the user grants Input Monitoring in System Settings.
            while IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone)) != kIOReturnSuccess {
                IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
                status = .needsInputMonitoring
                try? await Task.sleep(for: .seconds(2))
            }
            isOpen = true
            status = .searching
            reconnect()
        }
    }

    /// Gives all buttons back to the mouse. Diversion would otherwise outlive the app.
    func stop() async {
        isStopping = true
        await applyDiversion()
    }

    private func attach(_ found: IOHIDDevice) {
        device = found
        name = IOHIDDeviceGetProperty(found, kIOHIDProductKey as CFString) as? String ?? name
        // Before the manager is open, `start` connects once access is granted.
        if isOpen { reconnect() }
    }

    private func detach() {
        device = nil
        indexes = [:]
        controls = []
        features = []
        battery = nil
        dpi = nil
        held = []
        status = .searching
        note("Mouse disconnected")
    }

    func reconnect() {
        guard let device else { return }
        Task { await connect(device) }
    }

    private func connect(_ target: IOHIDDevice) async {
        status = .connecting
        // A sleeping mouse can miss the first requests.
        for _ in 0..<5 {
            if let index = await lookUp(.controls) {
                indexes[.controls] = index
                break
            }
        }
        guard device === target else { return }
        guard indexes[.controls] != nil else {
            status = .failed("The mouse does not answer. Move it and try again.")
            return
        }
        for feature in [HIDPP.Feature.wirelessStatus, .haptic, .battery, .dpi, .wheel, .featureSet] {
            indexes[feature] = await lookUp(feature)
        }

        var found: [Control] = []
        let count = await call(.controls, 0)?[0] ?? 0
        for index in 0..<count {
            guard let info = await call(.controls, 1, [index]) else { continue }
            found.append(Control(id: HIDPP.word(info, 0), flags: info[4]))
        }
        guard device === target else { return }
        controls = found.filter(\.isPhysical)
        guard await applyDiversion() else {
            status = .failed("The mouse refused to hand over its buttons.")
            return
        }
        status = .ready
        note("Connected to \(name)")
        await releaseOrphanedWheel()
        await refreshInfo()
    }

    // MARK: Device features

    @discardableResult
    private func applyDiversion() async -> Bool {
        var succeeded = true
        for control in controls where control.needsDivert {
            let divert = !isStopping && (isDetecting || control.id == Control.hapticPanel)
            // Bit 0 is the diversion, bit 1 says that bit 0 should be changed.
            let parameters = [UInt8(control.id >> 8), UInt8(control.id & 0xFF), divert ? 0x03 : 0x02]
            if await call(.controls, 3, parameters) == nil { succeeded = false }
            if !divert { set(control.id, down: false) }
        }
        return succeeded
    }

    /// Options+ redirects the scroll wheel to itself. Without Options+ the wheel would stay dead.
    private func releaseOrphanedWheel() async {
        guard !OptionsPlus.isRunning, let mode = await call(.wheel, 1)?[0], mode & 0x01 != 0 else { return }
        _ = await call(.wheel, 2, [mode & ~0x01])
        note("Gave the scroll wheel back to macOS")
    }

    private func refreshInfo() async {
        if let reply = await call(.battery, 1) { updateBattery(reply) }
        if let reply = await call(.dpi, 2, [0]) { dpi = Int(HIDPP.word(reply, 1)) }
        guard let count = await call(.featureSet, 0)?[0], count > 0 else { return }
        var found: [UInt16] = []
        for index in 1...count {
            if let reply = await call(.featureSet, 1, [index]) { found.append(HIDPP.word(reply, 0)) }
        }
        features = found
    }

    private func updateBattery(_ reply: [UInt8]) {
        battery = Int(reply[0])
        isCharging = (1...3).contains(reply[2])
    }

    /// Plays the "subtle collision" waveform. Ticks that arrive while one is still being sent are dropped.
    func tick() {
        guard !isPlayingHaptic else { return }
        isPlayingHaptic = true
        Task {
            _ = await call(.haptic, 4, [0x04])
            isPlayingHaptic = false
        }
    }

    // MARK: Input

    private func receive(_ report: [UInt8]) {
        switch HIDPP.parse(report) {
        case .reply(let feature, let function, let parameters):
            if pending?.feature == feature, pending?.function == function { finish(with: parameters) }
        case .failure(let feature, let function):
            if pending?.feature == feature, pending?.function == function { finish(with: nil) }
        case .event(let feature, 0, let parameters):
            if feature == indexes[.controls] {
                let now = HIDPP.heldControls(parameters)
                for control in controls where control.needsDivert { set(control.id, down: now.contains(control.id)) }
            } else if feature == indexes[.battery] {
                updateBattery(parameters)
            } else if feature == indexes[.wirelessStatus] {
                // The mouse forgets diversion after sleeping or switching computers.
                Task { await applyDiversion() }
            }
        case .event, nil:
            break
        }
    }

    private func standardInput(page: Int, usage: Int, value: Int) {
        if page == kHIDPage_Button, Control.standard.indices.contains(usage - 1) {
            set(Control.standard[usage - 1], down: value != 0)
        } else if page == kHIDPage_Consumer, usage == kHIDUsage_Csmr_ACPan, value != 0 {
            thumbWheel += value
        }
    }

    private func set(_ id: UInt16, down: Bool) {
        guard held.contains(id) != down else { return }
        if down { held.insert(id) } else { held.remove(id) }
        let name = controls.first { $0.id == id }?.name ?? "Button"
        note("\(name) \(down ? "pressed" : "released")")
        if id == Control.hapticPanel { onHapticPanel(down) }
    }

    private func note(_ text: String) {
        logCount += 1
        log.insert(LogEntry(id: logCount, text: text), at: 0)
        if log.count > 100 { log.removeLast() }
    }

    // MARK: Requests

    private struct Pending {
        let token: Int
        let feature: UInt8
        let function: UInt8
        let continuation: CheckedContinuation<[UInt8]?, Never>
    }

    @ObservationIgnored private var pending: Pending?
    @ObservationIgnored private var requestCount = 0
    @ObservationIgnored private var lastRequest: Task<[UInt8]?, Never>?
    /// Sending over Bluetooth blocks, so it stays off the main thread.
    @ObservationIgnored private let sendQueue = DispatchQueue(label: "com.benno.Daumenkino.send", qos: .userInteractive)

    private func lookUp(_ feature: HIDPP.Feature) async -> UInt8? {
        let id = feature.rawValue
        let reply = await request(0, 0, [UInt8(id >> 8), UInt8(id & 0xFF)])
        return reply.flatMap { $0[0] == 0 ? nil : $0[0] }
    }

    private func call(_ feature: HIDPP.Feature, _ function: UInt8, _ parameters: [UInt8] = []) async -> [UInt8]? {
        guard let index = indexes[feature] else { return nil }
        return await request(index, function, parameters)
    }

    /// Requests run one at a time, because the mouse handles only one.
    private func request(_ feature: UInt8, _ function: UInt8, _ parameters: [UInt8]) async -> [UInt8]? {
        let previous = lastRequest
        let task = Task {
            _ = await previous?.value
            return await send(feature, function, parameters)
        }
        lastRequest = task
        return await task.value
    }

    private func send(_ feature: UInt8, _ function: UInt8, _ parameters: [UInt8]) async -> [UInt8]? {
        guard let device else { return nil }
        nonisolated(unsafe) let target = device
        let packet = HIDPP.request(feature: feature, function: function, parameters: parameters)
        requestCount += 1
        let token = requestCount
        return await withCheckedContinuation { continuation in
            pending = Pending(token: token, feature: feature, function: function, continuation: continuation)
            sendQueue.async {
                _ = IOHIDDeviceSetReport(target, kIOHIDReportTypeOutput, CFIndex(HIDPP.longReport), packet, packet.count)
            }
            Task {
                try? await Task.sleep(for: .seconds(1))
                if pending?.token == token { finish(with: nil) }
            }
        }
    }

    private func finish(with reply: [UInt8]?) {
        let continuation = pending?.continuation
        pending = nil
        continuation?.resume(returning: reply)
    }
}

enum OptionsPlus {
    static var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "com.logi.cp-dev-mgr").isEmpty
    }
}
