import Foundation
import SutraCore

/// Persists `SutraPreferences` atomically inside `SutraStoragePaths.applicationSupportDirectory`.
public struct SutraPreferencesStore: Sendable {
    public let fileURL: URL

    public init(storagePaths: SutraStoragePaths = .standard()) {
        self.fileURL = storagePaths.applicationSupportDirectory.appending(
            path: "preferences.json",
            directoryHint: .notDirectory
        )
    }

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// Loads saved preferences, returning `.default` when no preferences file exists yet.
    public func load(fileManager: FileManager = .default) throws -> SutraPreferences {
        let path = fileURL.path(percentEncoded: false)
        guard fileManager.fileExists(atPath: path) else {
            return .default
        }
        do {
            let data = try Data(contentsOf: fileURL)
            let decoder = JSONDecoder()
            return try decoder.decode(SutraPreferences.self, from: data)
        } catch {
            throw SutraError(
                code: .databaseFailure,
                userMessage: "Failed to read saved Sutra preferences.",
                diagnosticDetail: String(describing: error)
            )
        }
    }

    /// Atomically writes `preferences` to disk, creating parent directories if required.
    public func save(
        _ preferences: SutraPreferences,
        fileManager: FileManager = .default
    ) throws {
        do {
            let directory = fileURL.deletingLastPathComponent()
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(preferences)
            try data.write(to: fileURL, options: [.atomic])
        } catch {
            throw SutraError(
                code: .databaseFailure,
                userMessage: "Failed to save Sutra preferences.",
                diagnosticDetail: String(describing: error)
            )
        }
    }
}
