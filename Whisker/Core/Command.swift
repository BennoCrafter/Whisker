import Foundation

struct CommandResult {
    let status: Int32
    let output: String
    let errors: String
}

/// Runs a program without blocking the app.
enum Command {
    static func run(_ program: URL, _ arguments: [String], folder: URL? = nil, environment: [String: String] = [:]) async throws -> CommandResult {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = program
                process.arguments = arguments
                process.currentDirectoryURL = folder
                process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
                let output = Pipe()
                // Files instead of a second pipe, because reading two pipes in turn can lock up.
                let errorFile = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
                FileManager.default.createFile(atPath: errorFile.path, contents: nil)
                defer { try? FileManager.default.removeItem(at: errorFile) }
                process.standardOutput = output
                process.standardError = try? FileHandle(forWritingTo: errorFile)
                process.standardInput = FileHandle.nullDevice
                do {
                    try process.run()
                    let data = output.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    continuation.resume(returning: CommandResult(
                        status: process.terminationStatus,
                        output: String(decoding: data, as: UTF8.self),
                        errors: (try? String(contentsOf: errorFile, encoding: .utf8)) ?? ""
                    ))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
