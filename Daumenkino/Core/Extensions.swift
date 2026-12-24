import AppKit
import Observation

/// An extension is a folder with a manifest.json and one script per action.
struct Extension: Identifiable, Equatable {
    struct Manifest: Codable, Equatable {
        struct Item: Codable, Equatable, Identifiable {
            let id: String
            let title: String
            var symbol: String?
            /// Path inside the folder. Files without execute permission run in zsh.
            let script: String
            var arguments: [String]?
        }

        let name: String
        var description: String?
        var symbol: String?
        let actions: [Item]
    }

    let folder: URL
    let manifest: Manifest

    var id: String { folder.lastPathComponent }

    init(folder: URL) throws {
        self.folder = folder
        manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: folder.appending(path: "manifest.json")))
    }

    /// Nil if the script is missing or outside the extension's folder.
    func script(for item: Manifest.Item) -> URL? {
        let root = folder.resolvingSymlinksInPath().path + "/"
        let script = folder.appending(path: item.script).resolvingSymlinksInPath()
        guard script.path.hasPrefix(root), FileManager.default.fileExists(atPath: script.path) else { return nil }
        return script
    }
}

@MainActor @Observable
final class ExtensionStore {
    static let folder = URL.applicationSupportDirectory.appending(path: "Daumenkino/Extensions")

    private(set) var extensions: [Extension] = []
    /// Folders with a manifest that cannot be read, and why.
    private(set) var problems: [String: String] = [:]
    private(set) var lastErrors: [String: String] = [:]

    func reload() {
        var found: [Extension] = [], problems: [String: String] = [:]
        let folders = (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        for folder in folders where (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            do {
                found.append(try Extension(folder: folder))
            } catch {
                problems[folder.lastPathComponent] = Self.explain(error)
            }
        }
        extensions = found.sorted { $0.manifest.name.localizedCompare($1.manifest.name) == .orderedAscending }
        self.problems = problems
    }

    func item(_ extensionID: String, _ actionID: String) -> Extension.Manifest.Item? {
        extensions.first { $0.id == extensionID }?.manifest.actions.first { $0.id == actionID }
    }

    func run(_ extensionID: String, _ actionID: String, frontApp: String?) async {
        guard let owner = extensions.first(where: { $0.id == extensionID }), let item = item(extensionID, actionID) else { return }
        guard let script = owner.script(for: item) else {
            lastErrors[extensionID] = "\(item.title): \(item.script) is missing."
            return
        }
        let isExecutable = FileManager.default.isExecutableFile(atPath: script.path)
        let program = isExecutable ? script : URL(filePath: "/bin/zsh")
        let arguments = (isExecutable ? [] : [script.path]) + (item.arguments ?? [])
        do {
            let result = try await Command.run(
                program, arguments, folder: owner.folder, environment: ["DAUMENKINO_FRONT_APP": frontApp ?? ""]
            )
            lastErrors[extensionID] = result.status == 0 ? nil
                : "\(item.title) stopped with code \(result.status). \(result.errors.prefix(500))"
        } catch {
            lastErrors[extensionID] = "\(item.title): \(error.localizedDescription)"
        }
    }

    /// Writes a small working extension to start from.
    func createExample() throws {
        let folder = Self.folder.appending(path: "example")
        guard !FileManager.default.fileExists(atPath: folder.path) else {
            NSWorkspace.shared.activateFileViewerSelecting([folder])
            return
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("""
        {
          "name": "Example",
          "description": "Shows which app is in front.",
          "symbol": "sparkles",
          "actions": [
            { "id": "front-app", "title": "Name Front App", "symbol": "app.badge", "script": "front-app.sh" }
          ]
        }
        """.utf8).write(to: folder.appending(path: "manifest.json"))
        try Data("""
        #!/bin/zsh
        # DAUMENKINO_FRONT_APP holds the bundle ID of the app in front.
        osascript -e 'on run argv' -e 'display notification (item 1 of argv) with title "Front app"' -e 'end run' "$DAUMENKINO_FRONT_APP"
        """.utf8).write(to: folder.appending(path: "front-app.sh"))
        reload()
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }

    private static func explain(_ error: Error) -> String {
        switch error {
        case DecodingError.keyNotFound(let key, _): "manifest.json has no \"\(key.stringValue)\"."
        case is DecodingError: "manifest.json is not valid."
        default: "manifest.json is missing."
        }
    }
}
