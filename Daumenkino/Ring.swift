import AppKit
import SwiftUI

enum RingGeometry {
    static let size: CGFloat = 340
    static let radius: CGFloat = 120
    static let deadZone: CGFloat = 45

    /// The item in the direction of `offset` from the ring's center (y pointing up), clockwise from the top.
    static func item(at offset: CGPoint, count: Int) -> Int? {
        guard hypot(offset.x, offset.y) >= deadZone else { return nil }
        let turn = atan2(offset.x, offset.y) / (2 * .pi)
        return (Int((turn * Double(count)).rounded()) + count) % count
    }

    /// Centers the ring on the cursor but keeps it fully on screen.
    static func frame(around cursor: CGPoint, in screen: CGRect) -> CGRect {
        CGRect(
            x: min(max(cursor.x - size / 2, screen.minX), screen.maxX - size),
            y: min(max(cursor.y - size / 2, screen.minY), screen.maxY - size),
            width: size, height: size
        )
    }
}

private final class RingPanel: NSPanel {
    var onCancel: () -> Void = {}
    // Lets Escape reach the ring without activating the app.
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel() }
}

@MainActor @Observable
final class Ring {
    private(set) var selection: RingAction?

    @ObservationIgnored var onTick: () -> Void = {}
    @ObservationIgnored private var panel: RingPanel?
    @ObservationIgnored private var monitors: [Any] = []
    @ObservationIgnored private var openedAt = Date.now
    @ObservationIgnored private var origin = CGPoint.zero

    /// Hold, move and release picks an item. A short tap leaves the ring open for a click.
    func panelButton(isDown: Bool) {
        if isDown {
            if panel == nil { open() } else { pick(selection) }
        } else if panel != nil, selection != nil || Date.now.timeIntervalSince(openedAt) > 0.4 {
            pick(selection)
        }
    }

    func open() {
        guard panel == nil else { return }
        origin = NSEvent.mouseLocation
        openedAt = .now
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(origin, $0.frame, false) }) ?? .main else { return }

        let panel = RingPanel(
            contentRect: RingGeometry.frame(around: origin, in: screen.visibleFrame),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.acceptsMouseMovedEvents = true
        // Set explicitly, so clicks between the bubbles do not fall through to the app below.
        panel.ignoresMouseEvents = false
        panel.contentView = NSHostingView(rootView: RingView(ring: self))
        panel.onCancel = { [weak self] in self?.close() }
        panel.makeKeyAndOrderFront(nil)
        self.panel = panel

        let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: moves) { [weak self] _ in self?.track() },
            NSEvent.addLocalMonitorForEvents(matching: moves) { [weak self] in self?.track(); return $0 },
            NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in self?.close() },
            NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
                guard let self, event.window === self.panel else { self?.close(); return event }
                self.pick(self.selection)
                return nil
            },
        ].compactMap { $0 }
        onTick()
    }

    func pick(_ action: RingAction?) {
        close()
        action?.perform()
    }

    private func close() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        panel?.orderOut(nil)
        panel = nil
        selection = nil
    }

    private func track() {
        guard let panel else { return }
        let cursor = NSEvent.mouseLocation
        // Near a screen edge the ring is not centered on the cursor, so wait for a real movement first.
        guard selection != nil || hypot(cursor.x - origin.x, cursor.y - origin.y) > 20 else { return }
        let offset = CGPoint(x: cursor.x - panel.frame.midX, y: cursor.y - panel.frame.midY)
        let actions = RingAction.allCases
        let new = RingGeometry.item(at: offset, count: actions.count).map { actions[$0] }
        guard new != selection else { return }
        selection = new
        if new != nil { onTick() }
    }
}

private struct RingView: View {
    let ring: Ring
    @State private var isShown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let actions = RingAction.allCases
        ZStack {
            ForEach(Array(actions.enumerated()), id: \.element) { index, action in
                let angle = Double(index) / Double(actions.count) * 2 * .pi
                let distance = isShown || reduceMotion ? RingGeometry.radius : 40
                RingBubble(action: action, isSelected: ring.selection == action) { ring.pick(action) }
                    .offset(x: sin(angle) * distance, y: -cos(angle) * distance)
            }
            if let selection = ring.selection {
                Text(selection.rawValue)
                    .font(.callout.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .frame(width: 100, height: 60)
                    .glassEffect(in: .capsule)
            }
        }
        .frame(width: RingGeometry.size, height: RingGeometry.size)
        .opacity(isShown ? 1 : 0)
        .onAppear { withAnimation(.spring(duration: 0.22, bounce: 0.25)) { isShown = true } }
    }
}

private struct RingBubble: View {
    let action: RingAction
    let isSelected: Bool
    let perform: () -> Void

    var body: some View {
        Button(action: perform) {
            Image(systemName: action.symbol)
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .frame(width: 60, height: 60)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(isSelected ? .regular.tint(.accentColor) : .regular, in: .circle)
        .scaleEffect(isSelected ? 1.15 : 1)
        .animation(.spring(duration: 0.15), value: isSelected)
        .accessibilityLabel(action.rawValue)
    }
}
