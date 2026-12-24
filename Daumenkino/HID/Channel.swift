import Foundation
import IOKit.hid

/// One HID++ connection: a mouse on Bluetooth, or a receiver that carries up to six devices.
@MainActor
final class Channel {
    let device: IOHIDDevice
    let isReceiver: Bool
    let productID: Int
    let productName: String
    var onMessage: (HIDPP.Incoming) -> Void = { _ in }

    private struct Pending {
        let token: Int
        let device, feature, function: UInt8
        let continuation: CheckedContinuation<[UInt8]?, Never>
    }

    private var pending: Pending?
    private var requestCount = 0
    private var lastRequest: Task<[UInt8]?, Never>?
    private var isClosed = false
    /// Sending over Bluetooth blocks, so it stays off the main thread.
    private let sendQueue = DispatchQueue(label: "com.benno.Daumenkino.send", qos: .userInteractive)

    init(device: IOHIDDevice, isReceiver: Bool) {
        self.device = device
        self.isReceiver = isReceiver
        productID = IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? Int ?? 0
        productName = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? "Logitech mouse"
    }

    func close() {
        isClosed = true
        finish(with: nil)
    }

    /// Requests run one at a time, because the device handles only one.
    func request(device: UInt8, feature: UInt8, function: UInt8, parameters: [UInt8] = []) async -> [UInt8]? {
        let previous = lastRequest
        let task = Task {
            _ = await previous?.value
            return await send(device, feature, function, parameters)
        }
        lastRequest = task
        return await task.value
    }

    func receive(_ report: [UInt8]) {
        guard let message = HIDPP.parse(report) else { return }
        switch message {
        case .reply(let device, let feature, let function, let parameters):
            if isPending(device, feature, function) { finish(with: parameters) }
        case .failure(let device, let feature, let function):
            if isPending(device, feature, function) { finish(with: nil) }
        case .event, .link:
            onMessage(message)
        }
    }

    private func isPending(_ device: UInt8, _ feature: UInt8, _ function: UInt8) -> Bool {
        pending?.device == device && pending?.feature == feature && pending?.function == function
    }

    private func send(_ index: UInt8, _ feature: UInt8, _ function: UInt8, _ parameters: [UInt8]) async -> [UInt8]? {
        guard !isClosed else { return nil }
        nonisolated(unsafe) let target = device
        let packet = HIDPP.request(device: index, feature: feature, function: function, parameters: parameters)
        requestCount += 1
        let token = requestCount
        return await withCheckedContinuation { continuation in
            pending = Pending(token: token, device: index, feature: feature, function: function, continuation: continuation)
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
