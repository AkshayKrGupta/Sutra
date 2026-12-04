import Foundation
import os

/// Logging categories for Sutra components.
public enum SutraLogCategory: String, Sendable {
    case app
    case background
    case cli
    case persistence
    case fileSystem
    case extraction
    case vision
    case processing
    case ipc
    case intelligence
    case security
}

/// Privacy-first logging helper backed by `os.Logger`.
///
/// Sutra must never log extracted document contents or unredacted sensitive file
/// paths by default. Dynamic payloads are logged with `.private` privacy or
/// redacted prior to output.
public struct SutraLogger: Sendable {
    private let logger: Logger

    public init(category: SutraLogCategory) {
        self.logger = Logger(subsystem: SutraIdentity.logSubsystem, category: category.rawValue)
    }

    public func info(_ message: String) {
        logger.info("\(message, privacy: .public)")
    }

    public func notice(_ message: String) {
        logger.notice("\(message, privacy: .public)")
    }

    public func warning(_ message: String) {
        logger.warning("\(message, privacy: .public)")
    }

    public func error(_ error: SutraError) {
        logger.error(
            "Error code=\(error.code.rawValue, privacy: .public) detail=\(error.diagnosticDetail ?? "none", privacy: .private)"
        )
    }

    public func debugPrivate(_ label: String, sensitiveValue: String) {
        logger.debug("\(label, privacy: .public)=\(sensitiveValue, privacy: .private)")
    }

    /// Produces a safe diagnostic summary of a path without exposing user folder
    /// hierarchy or sensitive filenames in default logs.
    public static func redactedPathSummary(for url: URL) -> String {
        let ext = url.pathExtension
        let extLabel = ext.isEmpty ? "none" : ext.lowercased()
        return "<redacted-path ext=\(extLabel)>"
    }
}
