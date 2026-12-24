import AppKit
import SwiftUI

private final class RingPanel: NSPanel {
    var onCancel: () -> Void = {}
    // Lets Escape reach the ring without activating the app.
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel() }
}

@MainActor @Observable
final class RingController {
    private(set) var selection: RingSelection?
    private(set) var items: [RingItem] = []

    @ObservationIgnored var onOpen: () -> Void = {}
    @ObservationIgnored var onMove: () -> Void = {}
    @ObservationIgnored var onPick: (Action) -> Void = { _ in }

    @ObservationIgnored private(set) var geometry = RingGeometry(layout: RingLayout(), children: [])
    @ObservationIgnored private var panel: RingPanel?
    @ObservationIgnored private var monitors: [Any] = []
    @ObservationIgnored private var openedAt = Date.now
    @ObservationIgnored private var origin = CGPoint.zero

    /// Hold, move and release picks an item. A short tap leaves the ring open for a click.
    func press(items: [RingItem], layout: RingLayout, model: AppModel) {
        if panel == nil { open(items: items, layout: layout, model: model) } else { pick() }
    }

    func release() {
        if panel != nil, selection != nil || Date.now.timeIntervalSince(openedAt) > 0.4 { pick() }
    }

    func open(items: [RingItem], layout: RingLayout, model: AppModel) {
        guard panel == nil, !items.isEmpty else { return }
        origin = NSEvent.mouseLocation
        openedAt = .now
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(origin, $0.frame, false) }) ?? .main else { return }
        self.items = items
        geometry = RingGeometry(layout: layout, items: items)

        let panel = RingPanel(
            contentRect: geometry.frame(around: origin, in: screen.visibleFrame),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.acceptsMouseMovedEvents = true
        // Set explicitly, so clicks between the items do not fall through to the app below.
        panel.ignoresMouseEvents = false
        panel.contentView = NSHostingView(rootView: RingOverlay(ring: self).environment(model))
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
                self.pick()
                return nil
            },
        ].compactMap { $0 }
        onOpen()
    }

    /// Runs the selected item and closes the ring. A submenu stays open, so an item in it can still be clicked.
    func pick() {
        guard let selection else { return close() }
        let item = items[selection.item]
        if item.isFolder, selection.child == nil { return }
        let action = selection.child.map { item.children[$0].action } ?? item.action
        close()
        onPick(action)
    }

    func select(_ selection: RingSelection) { self.selection = selection }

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
        let new = geometry.selection(at: offset, current: selection)
        guard new != selection else { return }
        selection = new
        if new != nil { onMove() }
    }
}
