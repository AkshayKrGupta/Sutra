import Foundation
import SutraCore
import SutraPersistence

/// Shared database, error recording, and status-banner host interface for feature coordinators.
@MainActor
protocol AppCoordinatorHost: AnyObject {
    var storagePaths: SutraStoragePaths { get }
    var statusMessage: String? { get set }
    var errorMessage: String? { get set }

    func recordError(_ error: Error, fallbackCode: SutraErrorCode, fallbackMessage: String)
    func refreshFromDatabase(fallbackMessage: String) async
    func refreshAllState(using db: SutraDatabase) async throws
    func clearLoadedState()
}

/// Shared non-actor database opening utilities used across app coordinators.
enum AppDatabaseSupport {
    static func databaseExists(at storagePaths: SutraStoragePaths) -> Bool {
        FileManager.default.fileExists(
            atPath: storagePaths.databaseFileURL.path(percentEncoded: false)
        )
    }

    static func openReadOnlyIfPresent(
        storagePaths: SutraStoragePaths
    ) throws -> SutraDatabase? {
        guard databaseExists(at: storagePaths) else {
            return nil
        }
        return try SutraDatabase(databaseURL: storagePaths.databaseFileURL, mode: .readOnly)
    }

    static func withWriterDatabase<T>(
        storagePaths: SutraStoragePaths,
        _ body: @Sendable (SutraDatabase) async throws -> T
    ) async throws -> T {
        let db = try SutraDatabase(databaseURL: storagePaths.databaseFileURL, mode: .readWrite)
        return try await body(db)
    }
}
