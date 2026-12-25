import Foundation
import Observation

struct LogEntry: Identifiable {
    let id: Int
    let date = Date.now
    let text: String
}

@MainActor @Observable
final class Mouse: @MainActor Identifiable {
    /// The unit ID from the mouse, so saved settings follow it between Bluetooth and a receiver.
    private(set) var id: String
    private(set) var name: String
    private(set) var profile: MouseProfile?
    private(set) var isReady = false

    private(set) var controls: [Control] = []
    private(set) var held: Set<UInt16> = []
    private(set) var log: [LogEntry] = []
    /// The direction of each wheel while it turns: 1 is up or right, -1 is down or left.
    private(set) var turning: [Wheel: Int] = [:]

    enum Wheel { case main, thumb }

    private(set) var battery: Int?
    private(set) var isCharging = false
    private(set) var settings = MouseSettings()
    private(set) var dpiValues: [Int] = []
    private(set) var forceRange: ClosedRange<Int>?
    private(set) var waveforms: [Waveform] = []
    /// How many units the thumb wheel reports per turn. Nil means that there is no thumb wheel.
    private(set) var thumbWheelResolution: Int?
    private(set) var computers: [PairedComputer] = []
    private(set) var features: [UInt16] = []

    let isOnReceiver: Bool
    @ObservationIgnored let channel: Channel
    @ObservationIgnored let index: UInt8
    @ObservationIgnored var onButton: (UInt16, Bool) -> Void = { _, _ in }
    /// Parts of a full turn, positive to the right.
    @ObservationIgnored var onThumbWheel: (Double) -> Void = { _ in }
    @ObservationIgnored var savedSettings: (Mouse) -> MouseSettings = { _ in MouseSettings() }

    @ObservationIgnored private var indexes: [HIDPP.Feature: UInt8] = [:]
    @ObservationIgnored private var logCount = 0
    @ObservationIgnored private var isPlayingHaptic = false
    @ObservationIgnored private var wheelStops: [Wheel: Task<Void, Never>] = [:]
    /// Wheels and events are followed only while a page shows them.
    @ObservationIgnored var showsInput = false

    init(channel: Channel, index: UInt8) {
        self.channel = channel
        self.index = index
        isOnReceiver = channel.isReceiver
        id = "\(channel.productID)-\(index)"
        name = channel.productName
    }

    // MARK: Connecting

    /// Reads everything from the mouse. Returns false if there is no mouse at this index.
    func load() async -> Bool {
        // A sleeping mouse can miss the first requests. An empty receiver slot fails at once.
        for _ in 0..<(isOnReceiver ? 2 : 5) where indexes[.deviceName] == nil {
            indexes[.deviceName] = await lookUp(.deviceName)
        }
        // 3 is a mouse, 4 a trackpad and 5 a trackball. Keyboards share the same receiver.
        guard let kind = await call(.deviceName, 2)?[0], (3...5).contains(kind) else { return false }
        for feature in [HIDPP.Feature.controls, .deviceInfo, .wirelessStatus, .battery, .haptic, .force, .dpi, .smartShift,
                        .smartShiftEnhanced, .wheel, .thumbWheel, .changeHost, .hosts, .featureSet] {
            indexes[feature] = await lookUp(feature)
        }

        await identify()
        await loadControls()
        await loadCapabilities()
        await readSettings()
        settings = settings.applying(savedSettings(self))
        if let reply = await call(.battery, 1) { updateBattery(reply) }
        isReady = true
        note("Connected")
        await writeSettings()
        await syncDiversion()
        return true
    }

    /// Slow and only interesting for the settings window, so it runs after the mouse already works.
    func loadDetails() async {
        await loadComputers()
        guard let count = await call(.featureSet, 0)?[0], count > 0 else { return }
        var found: [UInt16] = []
        for index in 1...count {
            if let reply = await call(.featureSet, 1, [index]) { found.append(HIDPP.word(reply, 0)) }
        }
        features = found
    }

    private func identify() async {
        var productIDs = [channel.productID]
        if let info = await call(.deviceInfo, 0) {
            id = info[1...4].map { String(format: "%02X", Int($0)) }.joined()
            productIDs += stride(from: 7, to: 13, by: 2).map { Int(HIDPP.word(info, $0)) }
        }
        profile = MouseProfile.all.first { !Set($0.productIDs).isDisjoint(with: productIDs) }
        if let profile {
            name = profile.name
        } else if let length = await call(.deviceName, 0)?[0] {
            var bytes: [UInt8] = []
            while bytes.count < length, let part = await call(.deviceName, 1, [UInt8(bytes.count)]) { bytes += part }
            if let text = String(bytes: bytes.prefix(Int(length)), encoding: .utf8), !text.isEmpty { name = text }
        }
    }

    private func loadControls() async {
        var found: [Control] = []
        for index in 0..<(await call(.controls, 0)?[0] ?? 0) {
            guard let info = await call(.controls, 1, [index]) else { continue }
            found.append(Control(id: HIDPP.word(info, 0), flags: info[4]))
        }
        controls = found.filter(\.isPhysical)
    }

    private func loadCapabilities() async {
        var words: [UInt16] = []
        for page in 0..<UInt8(8) where indexes[.dpi] != nil {
            guard let reply = await call(.dpi, 1, [0, 0, page]) else { break }
            words += stride(from: 1, to: 15, by: 2).map { HIDPP.word(reply, $0) }
            if words.contains(0) { break }
        }
        dpiValues = HIDPP.dpiValues(words)

        if let reply = await call(.haptic, 0) {
            let mask = UInt32(HIDPP.word(reply, 4)) << 16 | UInt32(HIDPP.word(reply, 6))
            waveforms = Waveform.all.filter { mask & (1 << $0.id) != 0 }
        }
        if let info = await call(.thumbWheel, 0), HIDPP.word(info, 2) > 0 {
            thumbWheelResolution = Int(HIDPP.word(info, 2))
            thumbWheelSign = info[4] == 0 ? -1 : 1
        }
        if let info = await call(.force, 1, [0]), info[1] & 1 != 0 {
            let high = Int(HIDPP.word(info, 4)), low = Int(HIDPP.word(info, 6))
            if low < high { forceRange = low...high }
        }
    }

    private func loadComputers() async {
        guard let state = await call(.changeHost, 0) else { return }
        var found: [PairedComputer] = []
        for host in 0..<state[0] {
            var name = "", isPaired = true
            if let info = await call(.hosts, 1, [host]) {
                isPaired = info[1] != 0
                var bytes: [UInt8] = []
                while bytes.count < info[4], let part = await call(.hosts, 3, [host, UInt8(bytes.count)]) { bytes += part[2...] }
                name = String(bytes: bytes.prefix(Int(info[4])), encoding: .utf8) ?? ""
            }
            found.append(PairedComputer(
                id: Int(host), name: name.isEmpty ? "Computer \(host + 1)" : name, isPaired: isPaired, isCurrent: host == state[1]
            ))
        }
        computers = found
    }

    // MARK: Settings

    @ObservationIgnored private var written = MouseSettings()
    @ObservationIgnored private var isWriting = false

    func change<Value>(_ key: WritableKeyPath<MouseSettings, Value?>, to value: Value) {
        settings[keyPath: key] = value
        Task { await writeSettings() }
    }

    /// Picks up changes made on the mouse itself, such as the wheel mode button.
    func refreshSettings() async {
        guard !isWriting else { return }
        await readSettings()
    }

    private var smartShift: (feature: HIDPP.Feature, read: UInt8) {
        indexes[.smartShiftEnhanced] != nil ? (.smartShiftEnhanced, 1) : (.smartShift, 0)
    }

    private func readSettings() async {
        var read = MouseSettings()
        if let reply = await call(.dpi, 2, [0]) {
            let current = Int(HIDPP.word(reply, 1))
            read.dpi = current == 0 ? Int(HIDPP.word(reply, 3)) : current
        }
        if let reply = await call(smartShift.feature, smartShift.read) {
            read.isRatchet = reply[0] != 1
            read.smartShift = Int(reply[1])
            if indexes[.smartShiftEnhanced] != nil, let caps = await call(.smartShiftEnhanced, 0), caps[0] & 1 != 0 {
                read.torque = Int(reply[2])
            }
        }
        if let mode = await call(.wheel, 1)?[0] {
            read.isWheelHighResolution = mode & 0x02 != 0
            read.isWheelInverted = mode & 0x04 != 0
            // Options+ redirects the wheel to itself. Once Options+ is gone, the wheel would stay dead.
            if mode & 0x01 != 0, !OptionsPlus.isRunning {
                _ = await call(.wheel, 2, [mode & ~0x01])
                note("Gave the scroll wheel back to macOS")
            }
        }
        if let reply = await call(.thumbWheel, 1) { read.isThumbWheelInverted = reply[1] & 1 != 0 }
        if let reply = await call(.haptic, 1) { read.hapticLevel = reply[0] & 1 != 0 ? Int(reply[1]) : 0 }
        if forceRange != nil, let reply = await call(.force, 2, [0]) { read.panelForce = Int(HIDPP.word(reply, 0)) }
        written = read
        settings = read
    }

    /// Sends what changed. Values set while sending, for example by a slider, go out in the next round.
    private func writeSettings() async {
        guard !isWriting else { return }
        isWriting = true
        defer { isWriting = false }
        while settings != written {
            let new = settings
            if await write(new) {
                written = new
            } else {
                note("The mouse rejected a setting")
                await readSettings()
            }
        }
    }

    private func write(_ new: MouseSettings) async -> Bool {
        var succeeded = true
        func send(_ feature: HIDPP.Feature, _ function: UInt8, _ parameters: [UInt8]) async {
            if await call(feature, function, parameters) == nil { succeeded = false }
        }
        if let dpi = new.dpi, dpi != written.dpi {
            await send(.dpi, 3, [0] + HIDPP.bytes(dpi))
        }
        if let isRatchet = new.isRatchet, let threshold = new.smartShift,
           (new.isRatchet, new.smartShift, new.torque) != (written.isRatchet, written.smartShift, written.torque) {
            await send(smartShift.feature, smartShift.read + 1, [isRatchet ? 2 : 1, UInt8(clamping: threshold), UInt8(clamping: new.torque ?? 0)])
        }
        if let inverted = new.isWheelInverted, let fine = new.isWheelHighResolution,
           (new.isWheelInverted, new.isWheelHighResolution) != (written.isWheelInverted, written.isWheelHighResolution) {
            await send(.wheel, 2, [(fine ? 0x02 : 0) | (inverted ? 0x04 : 0)])
        }
        if let inverted = new.isThumbWheelInverted, inverted != written.isThumbWheelInverted {
            await send(.thumbWheel, 2, [divertedThumbWheel == true ? 1 : 0, inverted ? 1 : 0])
        }
        if let level = new.hapticLevel, level != written.hapticLevel {
            await send(.haptic, 2, level == 0 ? [0, 50] : [1, UInt8(clamping: level)])
        }
        if let force = new.panelForce, force != written.panelForce {
            await send(.force, 3, [0] + HIDPP.bytes(force))
        }
        return succeeded
    }

    // MARK: Commands

    /// Effects that arrive while one is still being sent are dropped, so they never lag behind.
    func play(_ waveform: Int) {
        guard !isPlayingHaptic else { return }
        isPlayingHaptic = true
        Task {
            _ = await call(.haptic, 4, [UInt8(clamping: waveform)])
            isPlayingHaptic = false
        }
    }

    /// The mouse leaves for the other computer without an answer.
    func switchComputer(to host: Int) {
        Task { _ = await call(.changeHost, 1, [UInt8(clamping: host)]) }
    }

    // MARK: Taking over buttons

    @ObservationIgnored private var wanted: Set<UInt16> = []
    /// What the mouse was last told. A missing entry is unknown, as another app or a crash may have left buttons taken over.
    @ObservationIgnored private var diverted: [UInt16: Bool] = [:]
    @ObservationIgnored private var isDiverting = false
    @ObservationIgnored private var wantsThumbWheel = false
    @ObservationIgnored private var divertedThumbWheel: Bool?
    @ObservationIgnored private var thumbWheelSign = 1

    /// Taken-over buttons and wheels report to Whisker and lose their own function.
    func takeOver(_ ids: Set<UInt16>, thumbWheel: Bool) {
        guard wanted != ids || wantsThumbWheel != thumbWheel else { return }
        wanted = ids
        wantsThumbWheel = thumbWheel
        Task { await syncDiversion() }
    }

    /// Sends every takeover again, in case the mouse forgot it or another app changed it.
    func renewTakeover() async {
        diverted = [:]
        divertedThumbWheel = nil
        await syncDiversion()
    }

    /// Takeover would otherwise outlive the app.
    func giveBackButtons() async {
        wanted = []
        wantsThumbWheel = false
        while isDiverting { try? await Task.sleep(for: .milliseconds(20)) }
        await syncDiversion()
    }

    private func syncDiversion() async {
        guard isReady, !isDiverting else { return }
        isDiverting = true
        defer { isDiverting = false }
        var failures = 0
        while true {
            let name: String, succeeded: Bool
            if let control = controls.first(where: { $0.isChangeable && wanted.contains($0.id) != diverted[$0.id] }) {
                let divert = wanted.contains(control.id)
                name = control.name
                // Bit 0 is the diversion, bit 1 says that bit 0 should be changed.
                succeeded = await call(.controls, 3, HIDPP.bytes(Int(control.id)) + [divert ? 0x03 : 0x02]) != nil
                if succeeded {
                    diverted[control.id] = divert
                    if !divert { set(control.id, down: false) }
                }
            } else if thumbWheelResolution != nil, wantsThumbWheel != divertedThumbWheel {
                let divert = wantsThumbWheel
                name = "Thumb wheel"
                succeeded = await call(.thumbWheel, 2, [divert ? 1 : 0, settings.isThumbWheelInverted == true ? 1 : 0]) != nil
                if succeeded { divertedThumbWheel = divert }
            } else {
                return
            }
            if !succeeded {
                // A mouse that is asleep misses requests, so try again for a while. Waking up starts over.
                failures += 1
                guard failures < 10 else { return note("Could not take over \(name)") }
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
    }

    // MARK: Input

    func handle(feature: UInt8, number: UInt8, parameters: [UInt8]) {
        guard number == 0 else { return }
        if feature == indexes[.controls] {
            let now = HIDPP.heldControls(parameters)
            for (id, isDiverted) in diverted where isDiverted { set(id, down: now.contains(id)) }
        } else if feature == indexes[.thumbWheel], let thumbWheelResolution {
            let units = Int(Int16(bitPattern: HIDPP.word(parameters, 0))) * thumbWheelSign
            turned(.thumb, by: units)
            if units != 0 { onThumbWheel(Double(units) / Double(thumbWheelResolution)) }
        } else if feature == indexes[.battery] {
            updateBattery(parameters)
        } else if feature == indexes[.wirelessStatus] {
            // The mouse forgets everything after sleeping or switching computers.
            note("Mouse woke up")
            Task {
                await renewTakeover()
                await refreshSettings()
                settings = settings.applying(savedSettings(self))
                await writeSettings()
            }
        }
    }

    func standardButton(_ number: Int, isDown: Bool) {
        guard Control.standard.indices.contains(number - 1) else { return }
        set(Control.standard[number - 1], down: isDown)
    }

    func turned(_ wheel: Wheel, by amount: Int) {
        guard showsInput, amount != 0 else { return }
        if turning[wheel] != amount.signum() { turning[wheel] = amount.signum() }
        // Every further step restarts the wait, as the mouse does not say when a wheel stops.
        wheelStops[wheel]?.cancel()
        wheelStops[wheel] = Task {
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { turning[wheel] = nil }
        }
    }

    private func set(_ id: UInt16, down: Bool) {
        guard held.contains(id) != down else { return }
        if down { held.insert(id) } else { held.remove(id) }
        let name = controls.first { $0.id == id }?.name ?? "Button"
        note("\(name) \(down ? "pressed" : "released")")
        onButton(id, down)
    }

    private func updateBattery(_ reply: [UInt8]) {
        battery = Int(reply[0])
        isCharging = (1...3).contains(reply[2])
    }

    func clearLog() { log = [] }

    private func note(_ text: String) {
        guard showsInput else { return }
        logCount += 1
        log.insert(LogEntry(id: logCount, text: text), at: 0)
        if log.count > 200 { log.removeLast() }
    }

    // MARK: Requests

    private func lookUp(_ feature: HIDPP.Feature) async -> UInt8? {
        let reply = await channel.request(device: index, feature: 0, function: 0, parameters: HIDPP.bytes(Int(feature.rawValue)))
        return reply.flatMap { $0[0] == 0 ? nil : $0[0] }
    }

    private func call(_ feature: HIDPP.Feature, _ function: UInt8, _ parameters: [UInt8] = []) async -> [UInt8]? {
        guard let feature = indexes[feature] else { return nil }
        return await channel.request(device: index, feature: feature, function: function, parameters: parameters)
    }
}
