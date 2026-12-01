import Foundation

/// Resolves local filesystem directories used by Sutra for its rebuildable index,
/// caches, and local diagnostics.
///
/// Original user files are never moved into or duplicated inside these locations.
public struct SutraStoragePaths: Sendable, Equatable {
    public let applicationSupportDirectory: URL
    public let cachesDirectory: URL

    public init(
        applicationSupportDirectory: URL,
        cachesDirectory: URL
    ) {
        self.applicationSupportDirectory = applicationSupportDirectory
        self.cachesDirectory = cachesDirectory
    }

    /// Standard per-user macOS storage locations under `~/Library`.
    public static func standard(fileManager: FileManager = .default) -> SutraStoragePaths {
        let appSupportRoot =
            fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support", directoryHint: .isDirectory)

        let cachesRoot =
            fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser
            .appending(path: "Library/Caches", directoryHint: .isDirectory)

        return SutraStoragePaths(
            applicationSupportDirectory: appSupportRoot.appending(
                path: SutraIdentity.productName,
                directoryHint: .isDirectory
            ),
            cachesDirectory: cachesRoot.appending(
                path: SutraIdentity.productName,
                directoryHint: .isDirectory
            )
        )
    }

    public var databaseDirectory: URL {
        applicationSupportDirectory.appending(path: "database", directoryHint: .isDirectory)
    }

    public var databaseFileURL: URL {
        databaseDirectory.appending(
            path: SutraIdentity.databaseFilename, directoryHint: .notDirectory)
    }

    public var logsDirectory: URL {
        applicationSupportDirectory.appending(path: "logs", directoryHint: .isDirectory)
    }

    /// Returns an unencoded filesystem path with any redundant trailing slash removed
    /// (preserving `"/"` for the root directory).
    public static func normalizedPath(for url: URL, resolvingSymlinks: Bool = true) -> String {
        let target =
            resolvingSymlinks
            ? url.standardizedFileURL.resolvingSymlinksInPath() : url.standardizedFileURL
        var path = target.path(percentEncoded: false)
        while path.count > 1, path.hasSuffix("/") {
            path.removeLast()
        }
        return path
    }
}
