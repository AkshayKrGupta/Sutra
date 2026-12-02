import Foundation
import SutraCore

/// Persists `SutraPreferences` atomically inside `SutraStoragePaths.applicationSupportDirectory`.
public struct SutraPreferencesStore: Sendable {
    public let fileURL: URL
    private let storage: JSONFileStore<SutraPreferences>

    public init(storagePaths: SutraStoragePaths = .standard()) {
        let url = storagePaths.applicationSupportDirectory.appending(
            path: "preferences.json",
            directoryHint: .notDirectory
        )
        self.init(fileURL: url)
    }

    public init(fileURL: URL) {
        self.fileURL = fileURL
        self.storage = JSONFileStore(fileURL: fileURL, resourceLabel: "Sutra preferences")
    }

    /// Loads saved preferences, returning `.default` when no preferences file exists yet.
    public func load(fileManager: FileManager = .default) throws -> SutraPreferences {
        try storage.load(defaultValue: .default, fileManager: fileManager)
    }

    /// Atomically writes `preferences` to disk, creating parent directories if required.
    public func save(
        _ preferences: SutraPreferences,
        fileManager: FileManager = .default
    ) throws {
        try storage.save(preferences, fileManager: fileManager)
    }
}
