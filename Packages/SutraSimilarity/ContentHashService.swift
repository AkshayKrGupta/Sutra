import CryptoKit
import Foundation
import SutraCore

/// Streaming SHA-256 file hashing service avoiding full-file memory loads.
public struct ContentHashService: Sendable {
    private static let chunkSize = 65_536

    public init() {}

    /// Computes lowercase hexadecimal SHA-256 digest of a file on disk using bounded 64 KB reads.
    public func sha256Hex(at url: URL) throws -> String {
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            throw SutraError(
                code: .indexUnavailable,
                userMessage: "File '\(url.lastPathComponent)' no longer exists on disk.",
                diagnosticDetail: SutraLogger.redactedPathSummary(for: url)
            )
        }

        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: url)
        } catch let error as NSError
            where error.domain == NSCocoaErrorDomain
            && (error.code == NSFileReadNoPermissionError || error.code == NSFileNoSuchFileError)
        {
            let code: SutraErrorCode =
                error.code == NSFileReadNoPermissionError ? .permissionDenied : .indexUnavailable
            throw SutraError(
                code: code,
                userMessage: code == .permissionDenied
                    ? "Permission denied reading '\(url.lastPathComponent)'."
                    : "File '\(url.lastPathComponent)' could not be opened.",
                diagnosticDetail: error.localizedDescription
            )
        } catch {
            throw SutraError(
                code: .internalFailure,
                userMessage:
                    "Failed to hash '\(url.lastPathComponent)': \(error.localizedDescription)",
                diagnosticDetail: String(describing: error)
            )
        }

        defer { try? handle.close() }

        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: Self.chunkSize) ?? Data()
            if chunk.isEmpty {
                break
            }
            hasher.update(data: chunk)
        }

        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
