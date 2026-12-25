import Foundation

/// Describes a mouse model. Mice without a profile still work, but are shown without a 3D model.
/// To add a mouse, put a JSON file and an optional USDZ model in the app's Mice folder or in the user's.
struct MouseProfile: Codable, Equatable {
    let name: String
    /// USB product IDs in hexadecimal, for every way this mouse can connect.
    let products: [String]
    /// Name of the USDZ file without its extension. Clickable parts are named "control_" and their control ID.
    let model: String?

    var productIDs: [Int] { products.compactMap { Int($0, radix: 16) } }

    var modelURL: URL? {
        guard let model else { return nil }
        let own = Self.userFolder.appending(path: "\(model).usdz")
        return FileManager.default.fileExists(atPath: own.path) ? own : Bundle.main.url(forResource: model, withExtension: "usdz")
    }

    static let userFolder = URL.applicationSupportDirectory.appending(path: "Whisker/Mice")

    /// The user's own profiles come first, so they can replace built-in ones.
    static let all: [MouseProfile] = {
        let own = (try? FileManager.default.contentsOfDirectory(at: userFolder, includingPropertiesForKeys: nil)) ?? []
        let builtIn = Bundle.main.urls(forResourcesWithExtension: "json", subdirectory: nil) ?? []
        return (own.filter { $0.pathExtension == "json" } + builtIn).flatMap { url -> [MouseProfile] in
            guard let data = try? Data(contentsOf: url) else { return [] }
            let decoder = JSONDecoder()
            // A file holds one mouse or a list.
            return (try? decoder.decode([MouseProfile].self, from: data)) ?? (try? [decoder.decode(MouseProfile.self, from: data)]) ?? []
        }
    }()
}
