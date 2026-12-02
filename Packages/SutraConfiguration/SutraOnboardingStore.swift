import Foundation
import SutraCore

/// Persists `OnboardingState` atomically inside `SutraStoragePaths.applicationSupportDirectory`.
public struct SutraOnboardingStore: Sendable {
    public let fileURL: URL
    private let storage: JSONFileStore<OnboardingState>

    public init(storagePaths: SutraStoragePaths = .standard()) {
        let url = storagePaths.applicationSupportDirectory.appending(
            path: "onboarding.json",
            directoryHint: .notDirectory
        )
        self.init(fileURL: url)
    }

    public init(fileURL: URL) {
        self.fileURL = fileURL
        self.storage = JSONFileStore(fileURL: fileURL, resourceLabel: "onboarding progress")
    }

    /// Loads saved onboarding state, returning initial `.welcome` state if none exists.
    public func load(fileManager: FileManager = .default) throws -> OnboardingState {
        try storage.load(defaultValue: OnboardingState(), fileManager: fileManager)
    }

    /// Atomically writes `state` to disk.
    public func save(
        _ state: OnboardingState,
        fileManager: FileManager = .default
    ) throws {
        try storage.save(state, fileManager: fileManager)
    }
}
