import Foundation
import SutraCore

/// Reusable atomic JSON file persistence helper shared by preferences and onboarding stores.
struct JSONFileStore<Value: Codable & Sendable>: Sendable {
    let fileURL: URL
    let resourceLabel: String

    func load(
        defaultValue: @autoclosure () -> Value,
        fileManager: FileManager = .default
    ) throws -> Value {
        let path = fileURL.path(percentEncoded: false)
        guard fileManager.fileExists(atPath: path) else {
            return defaultValue()
        }
        do {
            let data = try Data(contentsOf: fileURL)
            let decoder = JSONDecoder()
            return try decoder.decode(Value.self, from: data)
        } catch {
            throw SutraError(
                code: .configurationFailure,
                userMessage:
                    "Could not read saved \(resourceLabel) (\(fileURL.lastPathComponent)). Remove the file or re-save in Settings to reset.",
                diagnosticDetail: error.localizedDescription
            )
        }
    }

    func save(
        _ value: Value,
        fileManager: FileManager = .default
    ) throws {
        do {
            let directory = fileURL.deletingLastPathComponent()
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(value)
            try data.write(to: fileURL, options: [.atomic])
        } catch {
            throw SutraError(
                code: .configurationFailure,
                userMessage:
                    "Could not save \(resourceLabel) (\(fileURL.lastPathComponent)). Check write permissions on Application Support.",
                diagnosticDetail: error.localizedDescription
            )
        }
    }
}
