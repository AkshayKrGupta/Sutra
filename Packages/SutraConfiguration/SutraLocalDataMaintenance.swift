import Foundation
import SutraCore

/// Summary returned by local index/cache reset operations.
public struct SutraLocalResetReport: Sendable, Codable, Equatable {
    public let applied: Bool
    public let includePreferences: Bool
    public let targetPaths: [String]
    public let removedPaths: [String]

    public init(
        applied: Bool,
        includePreferences: Bool,
        targetPaths: [String],
        removedPaths: [String]
    ) {
        self.applied = applied
        self.includePreferences = includePreferences
        self.targetPaths = targetPaths
        self.removedPaths = removedPaths
    }
}

/// Safe local cleanup utility strictly scoped to Sutra-owned Application Support and Cache directories.
///
/// Never modifies or deletes user files in indexed folders.
public enum SutraLocalDataMaintenance {
    public static func candidateTargets(
        storagePaths: SutraStoragePaths,
        includePreferences: Bool
    ) -> [URL] {
        var targets: [URL] = [
            storagePaths.databaseDirectory,
            storagePaths.cachesDirectory,
        ]
        if includePreferences {
            targets.append(SutraPreferencesStore(storagePaths: storagePaths).fileURL)
            targets.append(SutraOnboardingStore(storagePaths: storagePaths).fileURL)
            targets.append(storagePaths.logsDirectory)
        }
        return targets
    }

    public static func resetLocalData(
        storagePaths: SutraStoragePaths,
        includePreferences: Bool = false,
        apply: Bool = false,
        fileManager: FileManager = .default
    ) throws -> SutraLocalResetReport {
        let targets = candidateTargets(
            storagePaths: storagePaths,
            includePreferences: includePreferences
        )
        let existingTargets = targets.filter { url in
            fileManager.fileExists(atPath: url.path(percentEncoded: false))
        }
        let targetPaths = existingTargets.map { $0.path(percentEncoded: false) }

        guard apply else {
            return SutraLocalResetReport(
                applied: false,
                includePreferences: includePreferences,
                targetPaths: targetPaths,
                removedPaths: []
            )
        }

        var removedPaths: [String] = []
        for url in existingTargets {
            let path = url.path(percentEncoded: false)
            do {
                try fileManager.removeItem(at: url)
                removedPaths.append(path)
            } catch {
                throw SutraError(
                    code: .configurationFailure,
                    userMessage: "Failed to remove Sutra local data at '\(url.lastPathComponent)'.",
                    diagnosticDetail: error.localizedDescription
                )
            }
        }

        return SutraLocalResetReport(
            applied: true,
            includePreferences: includePreferences,
            targetPaths: targetPaths,
            removedPaths: removedPaths
        )
    }
}
