import AppKit
import IOKit.hid
import Observation

/// Finds Logitech mice on Bluetooth and on Bolt receivers.
@MainActor @Observable
final class MouseHub {
    private static let boltReceiver = 0xC548

    private(set) var mice: [Mouse] = []
    private(set) var isOpen = false
    private(set) var isConnecting = false
    var selectedID: String?

    /// The mouse shown in settings, and the one that vibrates.
    var current: Mouse? { mice.first { $0.id == selectedID } ?? mice.first }

    @ObservationIgnored var onChange: () -> Void = {}
    @ObservationIgnored var configure: (Mouse) -> Void = { _ in }

    @ObservationIgnored private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    @ObservationIgnored private var channels: [Channel] = []
    @ObservationIgnored private var hasRequestedAccess = false

    // MARK: Permission

    static var hasAccess: Bool { IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted }

    /// Shows the macOS prompt. It appears only once, so afterwards System Settings has to be opened instead.
    func requestAccess() {
        if IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeUnknown {
            hasRequestedAccess = true
            IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        } else {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!)
        }
    }

    // MARK: Lifecycle

    func start() {
        IOHIDManagerSetDeviceMatchingMultiple(manager, [
            [kIOHIDVendorIDKey: 0x046D, kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop, kIOHIDDeviceUsageKey: kHIDUsage_GD_Mouse],
            [kIOHIDVendorIDKey: 0x046D, kIOHIDProductIDKey: Self.boltReceiver, kIOHIDDeviceUsagePageKey: 0xFF00],
        ] as CFArray)

        // The manager is scheduled on the main run loop, so every callback arrives on the main actor.
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, device in
            let hub = Unmanaged<MouseHub>.fromOpaque(context!).takeUnretainedValue()
            nonisolated(unsafe) let device = device
            MainActor.assumeIsolated { hub.attach(device) }
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            let hub = Unmanaged<MouseHub>.fromOpaque(context!).takeUnretainedValue()
            nonisolated(unsafe) let device = device
            MainActor.assumeIsolated { hub.detach(device) }
        }, context)
        IOHIDManagerRegisterInputReportCallback(manager, { context, _, sender, _, _, report, length in
            guard let sender, length > 0, report[0] == HIDPP.longReport || report[0] == HIDPP.shortReport else { return }
            let bytes = Array(UnsafeBufferPointer(start: report, count: length))
            let hub = Unmanaged<MouseHub>.fromOpaque(context!).takeUnretainedValue()
            nonisolated(unsafe) let device = Unmanaged<IOHIDDevice>.fromOpaque(sender).takeUnretainedValue()
            MainActor.assumeIsolated { hub.channels.first { $0.device === device }?.receive(bytes) }
        }, context)
        IOHIDManagerRegisterInputValueCallback(manager, { context, _, _, value in
            let element = IOHIDValueGetElement(value)
            let page = Int(IOHIDElementGetUsagePage(element)), usage = Int(IOHIDElementGetUsage(element))
            // Pointer movement is dropped here, before its values are read.
            guard page == kHIDPage_Button || (page == kHIDPage_GenericDesktop && usage == kHIDUsage_GD_Wheel)
                || (page == kHIDPage_Consumer && usage == kHIDUsage_Csmr_ACPan) else { return }
            let number = IOHIDValueGetIntegerValue(value)
            let hub = Unmanaged<MouseHub>.fromOpaque(context!).takeUnretainedValue()
            nonisolated(unsafe) let device = IOHIDElementGetDevice(element)
            MainActor.assumeIsolated { hub.standardInput(from: device, page: page, usage: usage, value: number) }
        }, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)

        Task {
            while !isOpen {
                // Opening shows the macOS prompt, so without access it has to wait until the user asked for it.
                if Self.hasAccess || hasRequestedAccess {
                    isOpen = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess
                    if !isOpen { IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone)) }
                }
                if !isOpen { try? await Task.sleep(for: .seconds(1)) }
            }
            for device in IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? [] { attach(device) }
        }
    }

    func stop() async {
        for mouse in mice { await mouse.giveBackButtons() }
    }

    func renewTakeover() {
        for mouse in mice { Task { await mouse.renewTakeover() } }
    }

    /// Looks again for mice that did not answer before.
    func retry() {
        Task { for channel in channels { await findMice(on: channel) } }
    }

    // MARK: Devices

    private func attach(_ device: IOHIDDevice) {
        guard isOpen, !channels.contains(where: { $0.device === device }) else { return }
        // Interfaces without long reports only send movement and clicks.
        let outputSize = IOHIDDeviceGetProperty(device, kIOHIDMaxOutputReportSizeKey as CFString) as? Int ?? 0
        guard outputSize >= 20 else { return }
        let product = IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? Int
        let channel = Channel(device: device, isReceiver: product == Self.boltReceiver)
        channel.onMessage = { [weak self, weak channel] message in
            guard let self, let channel else { return }
            self.handle(message, from: channel)
        }
        channels.append(channel)
        Task { await findMice(on: channel) }
    }

    private func detach(_ device: IOHIDDevice) {
        guard let channel = channels.first(where: { $0.device === device }) else { return }
        channel.close()
        channels.removeAll { $0 === channel }
        mice.removeAll { $0.channel === channel }
        onChange()
    }

    private func findMice(on channel: Channel) async {
        isConnecting = true
        defer { isConnecting = false }
        for index in channel.isReceiver ? Array(1...6) : [HIDPP.directIndex] {
            await findMouse(on: channel, index: index)
        }
    }

    private func findMouse(on channel: Channel, index: UInt8) async {
        func isKnown() -> Bool { mice.contains { $0.channel === channel && $0.index == index } }
        guard !isKnown() else { return }
        let mouse = Mouse(channel: channel, index: index)
        configure(mouse)
        guard await mouse.load(), !isKnown(), channels.contains(where: { $0 === channel }) else { return }
        // The same mouse can still be listed on the connection it just left.
        mice.removeAll { $0.id == mouse.id }
        mice.append(mouse)
        onChange()
        await mouse.loadDetails()
    }

    private func handle(_ message: HIDPP.Incoming, from channel: Channel) {
        switch message {
        case .event(let device, let feature, let number, let parameters):
            mice.first { $0.channel === channel && $0.index == device }?
                .handle(feature: feature, number: number, parameters: parameters)
        case .link(let device, let isUp):
            if isUp {
                Task { await findMouse(on: channel, index: device) }
            } else {
                mice.removeAll { $0.channel === channel && $0.index == device }
                onChange()
            }
        case .reply, .failure:
            break
        }
    }

    private func standardInput(from device: IOHIDDevice, page: Int, usage: Int, value: Int) {
        // A receiver sends clicks through a second interface that does not say which mouse they came from.
        // shortcut: with two mice on receivers, clicks count for the first one; only the Test page shows them.
        guard let mouse = mice.first(where: { $0.channel.device === device }) ?? mice.first(where: \.isOnReceiver) else { return }
        switch page {
        case kHIDPage_Button: mouse.standardButton(usage, isDown: value != 0)
        case kHIDPage_GenericDesktop: if value != 0 { mouse.scrolled(value) }
        default: if value != 0 { mouse.thumbScrolled(value) }
        }
    }
}

enum OptionsPlus {
    static var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "com.logi.cp-dev-mgr").isEmpty
    }
}
