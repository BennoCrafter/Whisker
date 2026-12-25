import AppKit
import Observation
import ServiceManagement
import SwiftUI

@MainActor @Observable
final class AppModel {
    let hub = MouseHub()
    let ring = RingController()
    let extensions = ExtensionStore()

    var config: Config {
        didSet {
            guard config != oldValue else { return }
            scheduleSave()
            updateButtons()
        }
    }
    private(set) var saveError: String?
    private(set) var frontApp: String?
    /// Names from Apple's Shortcuts app, loaded when the settings open.
    private(set) var appleShortcuts: [String] = []
    /// The app whose setup is being edited in settings. Nil is the default setup.
    var editedApp: String?

    /// Open pages that only show button presses. A count, because the next page can appear before the last one is gone.
    var testPages = 0 {
        didSet { updateButtons() }
    }
    /// Every button is taken over and only shown. In other apps the buttons keep working, even if settings stay open.
    private var isTesting: Bool { testPages > 0 && frontApp == Bundle.main.bundleIdentifier }
    var runsActionsInTest = false

    @ObservationIgnored private let store: ConfigStore
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    /// The button that opened the ring, so that only its release picks an item.
    @ObservationIgnored private var ringButton: UInt16?
    @ObservationIgnored private var wheelSteps = WheelSteps()

    init(store: ConfigStore = .standard) {
        self.store = store
        config = store.load()
    }

    func start() {
        extensions.reload()
        ring.onOpen = { [unowned self] in play(config.ringOpenWave) }
        ring.onMove = { [unowned self] in play(config.ringMoveWave) }
        ring.onPick = { [unowned self] in perform($0) }
        hub.onChange = { [unowned self] in updateButtons() }
        hub.configure = { [unowned self] mouse in
            mouse.savedSettings = { [unowned self] in config.mice[$0.id] ?? MouseSettings() }
            mouse.onThumbWheel = { [unowned self, unowned mouse] in thumbWheel($0, on: mouse) }
            mouse.onButton = { [unowned self, unowned mouse] in button($0, isDown: $1, on: mouse) }
        }
        frontApp = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        Task {
            for await note in NSWorkspace.shared.notificationCenter.notifications(named: NSWorkspace.didActivateApplicationNotification)
                .map({ ($0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier }) {
                frontApp = note
                updateButtons()
            }
        }
        Task {
            for await _ in NSWorkspace.shared.notificationCenter.notifications(named: NSWorkspace.didWakeNotification).map({ _ in () }) {
                hub.renewTakeover()
            }
        }
        Task {
            await quitOtherCopies()
            hub.start()
        }
    }

    /// Two copies would keep undoing each other's button takeover. The newest one stays.
    private func quitOtherCopies() async {
        guard let id = Bundle.main.bundleIdentifier else { return }
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: id).filter { $0 != .current }
        for other in others { other.terminate() }
        for _ in 0..<50 where others.contains(where: { !$0.isTerminated }) { try? await Task.sleep(for: .milliseconds(100)) }
    }

    func stop() async {
        saveNow()
        await hub.stop()
    }

    // MARK: Buttons

    /// Takes over only the buttons that do something else in the current app.
    private func updateButtons() {
        for mouse in hub.mice {
            mouse.showsInput = isTesting
            if testPages == 0 { mouse.clearLog() }
            let changeable = mouse.controls.filter(\.isChangeable).map(\.id)
            let wheelActions = [Control.thumbWheelLeft, Control.thumbWheelRight].map { config.action(for: $0, in: frontApp) }
            mouse.takeOver(
                Set(changeable.filter { isTesting || config.action(for: $0, in: frontApp) != .standard }),
                thumbWheel: !isTesting && wheelActions.contains { $0 != .standard }
            )
        }
    }

    private func button(_ id: UInt16, isDown: Bool, on mouse: Mouse) {
        if !isDown {
            if ringButton == id {
                ringButton = nil
                ring.release()
            }
            return
        }
        guard !isTesting || runsActionsInTest, mouse.controls.contains(where: { $0.id == id && $0.isChangeable }) else { return }
        let action = config.action(for: id, in: frontApp)
        if action == .ring { ringButton = id }
        perform(action, on: mouse)
    }

    private func thumbWheel(_ turn: Double, on mouse: Mouse) {
        let action = config.action(for: turn > 0 ? Control.thumbWheelRight : Control.thumbWheelLeft, in: frontApp)
        // The mouse stops scrolling in both directions, even if only one has an action.
        let steps = wheelSteps.add(turn, perTurn: action == .standard ? 20 : 12)
        guard steps != 0 else { return }
        if action == .standard {
            Synthetic.scrollSideways(steps)
        } else if action.repeatsOnWheel {
            for _ in 0..<abs(steps) { perform(action, on: mouse) }
        } else if wheelSteps.isFirst {
            wheelSteps.finishFirst()
            perform(action, on: mouse)
        }
    }

    // MARK: Actions

    func perform(_ action: Action, on mouse: Mouse? = nil) {
        let mouse = mouse ?? hub.current
        switch action {
        case .standard, .nothing: break
        case .ring: ring.press(items: config.ring(in: frontApp), layout: config.layout, model: self)
        case .system(let action): action.perform()
        case .shortcut(let combo): Synthetic.press(combo.keyCode, CGEventFlags(rawValue: combo.flags))
        case .openFile(let path): NSWorkspace.shared.open(URL(filePath: path))
        case .openLink(let link): if let url = Self.url(from: link) { NSWorkspace.shared.open(url) }
        case .appleShortcut(let name): Task { _ = try? await Command.run(URL(filePath: "/usr/bin/shortcuts"), ["run", name]) }
        case .text(let text): Synthetic.type(text)
        case .mouse(let command): if let mouse { perform(command, on: mouse) }
        case .plugin(let extensionID, let actionID):
            guard config.enabledExtensions.contains(extensionID) else { return }
            Task { await extensions.run(extensionID, actionID, frontApp: frontApp) }
        }
    }

    private func perform(_ command: MouseCommand, on mouse: Mouse) {
        switch command {
        case .dpiUp, .dpiDown:
            guard let dpi = mouse.settings.dpi else { return }
            let target = dpi + (command == .dpiUp ? 200 : -200)
            guard let nearest = mouse.dpiValues.min(by: { abs($0 - target) < abs($1 - target) }) else { return }
            change(\.dpi, to: nearest, on: mouse)
        case .toggleWheelMode:
            Task {
                await mouse.refreshSettings()
                if let isRatchet = mouse.settings.isRatchet { mouse.change(\.isRatchet, to: !isRatchet) }
            }
        case .computer1: mouse.switchComputer(to: 0)
        case .computer2: mouse.switchComputer(to: 1)
        case .computer3: mouse.switchComputer(to: 2)
        }
    }

    /// Adds "https://" when it is missing, so that "apple.com" works.
    static func url(from link: String) -> URL? {
        let link = link.trimmingCharacters(in: .whitespaces)
        guard !link.isEmpty else { return nil }
        if let url = URL(string: link), url.scheme != nil { return url }
        return URL(string: "https://" + link)
    }

    private func play(_ waveform: Int?) {
        if let waveform { hub.current?.play(waveform) }
    }

    /// Changes the mouse and remembers the value, because the mouse forgets it when it is turned off.
    func change<Value>(_ key: WritableKeyPath<MouseSettings, Value?>, to value: Value, on mouse: Mouse) {
        mouse.change(key, to: value)
        config.mice[mouse.id, default: MouseSettings()][keyPath: key] = value
    }

    func loadAppleShortcuts() async {
        guard let result = try? await Command.run(URL(filePath: "/usr/bin/shortcuts"), ["list"]) else { return }
        appleShortcuts = result.output.split(separator: "\n").map(String.init).sorted()
    }

    // MARK: Editing

    /// Nil means that an app uses the default setup, or that a button keeps its built-in function.
    func editedAction(for control: UInt16) -> Action? {
        guard let editedApp else { return config.buttons[Int(control)] }
        return config.profile(for: editedApp)?.buttons[Int(control)]
    }

    func setEditedAction(_ action: Action?, for control: UInt16) {
        if let index = config.profiles.firstIndex(where: { $0.bundleID == editedApp }) {
            config.profiles[index].buttons[Int(control)] = action
        } else {
            config.buttons[Int(control)] = action == .standard ? nil : action
        }
    }

    var editedRing: [RingItem] {
        get { config.ring(in: editedApp) }
        set {
            if let index = config.profiles.firstIndex(where: { $0.bundleID == editedApp }) {
                config.profiles[index].ring = newValue
            } else {
                config.ring = newValue
            }
        }
    }

    // MARK: Names

    func title(of action: Action) -> String {
        switch action {
        case .standard: "Built-in function"
        case .nothing: "Nothing"
        case .ring: "Open Ring"
        case .system(let action): action.title
        case .shortcut(let combo): combo.label
        case .openFile(let path): FileManager.default.displayName(atPath: path)
        case .openLink(let link): link.isEmpty ? "Open Link" : link
        case .appleShortcut(let name): name
        case .text(let text): text.isEmpty ? "Type Text" : "“\(text.prefix(24))”"
        case .mouse(let command): command.title
        case .plugin(let extensionID, let actionID): extensions.item(extensionID, actionID)?.title ?? "Missing extension"
        }
    }

    func symbol(of action: Action) -> String {
        switch action {
        case .standard: "computermouse"
        case .nothing: "circle.slash"
        case .ring: "circle.hexagongrid.fill"
        case .system(let action): action.symbol
        case .shortcut: "command"
        case .openFile: ""  // shows the file's own icon
        case .openLink: "link"
        case .appleShortcut: "square.2.layers.3d"
        case .text: "text.cursor"
        case .mouse(let command): command.symbol
        case .plugin(let extensionID, let actionID): extensions.item(extensionID, actionID)?.symbol ?? "puzzlepiece.extension"
        }
    }

    func title(of item: RingItem) -> String {
        if !item.title.isEmpty { return item.title }
        return item.isFolder ? "Submenu" : title(of: item.action)
    }

    func symbol(of item: RingItem) -> String {
        if !item.symbol.isEmpty { return item.symbol }
        return item.isFolder ? "folder" : symbol(of: item.action)
    }

    // MARK: Saving

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { saveNow() }
        }
    }

    private func saveNow() {
        do {
            try store.save(config)
            saveError = nil
        } catch {
            saveError = error.localizedDescription
        }
    }
}

private struct ShowsPressesOnly: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.onAppear { model.testPages += 1 }.onDisappear { model.testPages -= 1 }
    }
}

extension View {
    /// Turns button actions off while this view is open and Whisker is in front.
    func showsPressesOnly() -> some View { modifier(ShowsPressesOnly()) }
}

/// Needed for the actions that press keys or click.
enum Accessibility {
    static var isGranted: Bool { AXIsProcessTrusted() }

    static func request() {
        // The value of kAXTrustedCheckOptionPrompt, which Swift 6 rejects as a mutable global.
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }
}
