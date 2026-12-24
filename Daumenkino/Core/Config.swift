import Foundation

struct RingItem: Codable, Hashable, Identifiable {
    var id = UUID()
    /// Empty means that the title or symbol of the action is used.
    var title = ""
    var symbol = ""
    var action = Action.nothing
    /// Items of a submenu. When there are any, the item opens them instead of running its action.
    var children: [RingItem] = []

    var isFolder: Bool { !children.isEmpty }

    init(_ action: Action = .nothing) { self.action = action }
}

struct RingLayout: Codable, Hashable {
    static let itemCounts = 4...8
    static let maxChildren = 6

    var itemSize = 60.0
    /// From the cursor to the middle of an item. Grows by itself when the items would not fit.
    var distance = 120.0
    var gap = 14.0
    /// How far the cursor has to move before an item is selected.
    var deadZone = 45.0
}

/// Changes for one app. Everything that is missing here comes from the default setup.
struct AppProfile: Codable, Hashable, Identifiable {
    var bundleID: String
    var name: String
    var buttons: [Int: Action] = [:]
    var ring: [RingItem]?

    var id: String { bundleID }
}

struct Config: Codable, Equatable {
    // shortcut: buttons are shared by all mice; store them per mouse once someone uses two different ones.
    var buttons: [Int: Action] = [Int(Control.hapticPanel): .ring]
    var ring: [RingItem] = [.missionControl, .apps, .nextTrack, .playPause, .mute, .lockScreen, .screenshotArea, .showDesktop]
        .map { RingItem(.system($0)) }
    var layout = RingLayout()
    var ringOpenWave: Int? = 4
    var ringMoveWave: Int? = 4
    var profiles: [AppProfile] = []
    var enabledExtensions: Set<String> = []
    /// Values the user changed, by unit ID of the mouse.
    var mice: [String: MouseSettings] = [:]

    func action(for control: UInt16, in app: String?) -> Action {
        let id = Int(control)
        return profile(for: app)?.buttons[id] ?? buttons[id] ?? .standard
    }

    func ring(in app: String?) -> [RingItem] { profile(for: app)?.ring ?? ring }

    func profile(for app: String?) -> AppProfile? { profiles.first { $0.bundleID == app } }
}

struct ConfigStore {
    let url: URL

    static let standard = ConfigStore(url: .applicationSupportDirectory.appending(path: "Daumenkino/config.json"))

    func load() -> Config {
        guard let data = try? Data(contentsOf: url) else { return Config() }
        do {
            return try JSONDecoder().decode(Config.self, from: data)
        } catch {
            // Keep the unreadable file, because the next save would overwrite it.
            let backup = url.deletingPathExtension().appendingPathExtension("unreadable-\(Int(Date.now.timeIntervalSince1970)).json")
            try? FileManager.default.copyItem(at: url, to: backup)
            return Config()
        }
    }

    func save(_ config: Config) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(config).write(to: url, options: .atomic)
    }
}
