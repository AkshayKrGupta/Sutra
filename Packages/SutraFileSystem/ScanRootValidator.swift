import Foundation
import SutraCore

/// Validates user-selected scan roots and enforces ADR-003 (no full-disk scan by default).
public enum ScanRootValidator {
    private static let forbiddenSystemRoots: Set<String> = [
        "/",
        "/System",
        "/dev",
        "/private/var/vm",
        "/Volumes",
    ]

    /// Canonicalizes a candidate URL and validates it is an explicit, permitted directory.
    public static func canonicalizeAndValidate(
        url: URL,
        fileManager: FileManager = .default
    ) throws -> URL {
        let path = SutraStoragePaths.normalizedPath(for: url, resolvingSymlinks: true)
        let canonical = URL(fileURLWithPath: path, isDirectory: true)

        guard !path.isEmpty else {
            throw SutraError(
                code: .invalidInput,
                userMessage: "Folder path cannot be empty."
            )
        }

        if forbiddenSystemRoots.contains(path) {
            throw SutraError(
                code: .rootOutsideScope,
                userMessage:
                    "Full-disk or system root '\(path)' cannot be selected. Choose a specific folder instead."
            )
        }

        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: path, isDirectory: &isDirectory) else {
            throw SutraError(
                code: .indexUnavailable,
                userMessage: "Selected folder does not exist."
            )
        }

        guard isDirectory.boolValue else {
            throw SutraError(
                code: .invalidInput,
                userMessage: "Selected location must be a folder, not a file."
            )
        }

        let accessStatus = assessAccess(at: canonical, fileManager: fileManager)
        if accessStatus == .permissionDenied {
            throw SutraError(
                code: .permissionDenied,
                userMessage: "Sutra does not have permission to read the selected folder."
            )
        }

        return canonical
    }

    /// Evaluates current macOS access status for an existing scan root path.
    public static func assessAccess(
        at url: URL,
        fileManager: FileManager = .default
    ) -> RootAccessStatus {
        let path = url.path(percentEncoded: false)
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: path, isDirectory: &isDirectory) else {
            if path.hasPrefix("/Volumes/") {
                return .unmounted
            }
            return .missing
        }
        guard isDirectory.boolValue else {
            return .missing
        }
        do {
            _ = try fileManager.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )
            return .accessible
        } catch let error as NSError {
            if isPermissionError(error) {
                return .permissionDenied
            }
            return .missing
        }
    }

    /// Creates bookmark data for a user-selected directory when supported by macOS.
    public static func createBookmarkData(for url: URL) -> Data? {
        try? url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
    }

    public static func isPermissionError(_ error: NSError) -> Bool {
        if error.domain == NSCocoaErrorDomain {
            return error.code == NSFileReadNoPermissionError
                || error.code == NSFileReadUnknownError
        }
        if error.domain == NSPOSIXErrorDomain {
            return error.code == Int(EACCES) || error.code == Int(EPERM)
        }
        return false
    }
}
