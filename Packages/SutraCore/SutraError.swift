import Foundation

/// Deterministic CLI exit codes defined in `PID/TECHNICAL_DESIGN.md`.
public enum SutraExitCode: Int32, Sendable, Codable, Equatable {
    case success = 0
    case generalError = 1
    case invalidArguments = 2
    case permissionDenied = 3
    case indexUnavailable = 4
    case unsupportedOperation = 5
}

/// Stable, structured error codes for diagnostics and user-facing error mapping.
public enum SutraErrorCode: String, Sendable, Codable, Equatable {
    case invalidInput = "SUTRA-1001"
    case configurationFailure = "SUTRA-1101"
    case permissionDenied = "SUTRA-2001"
    case rootOutsideScope = "SUTRA-2002"
    case indexUnavailable = "SUTRA-3001"
    case databaseFailure = "SUTRA-3002"
    case writerLockUnavailable = "SUTRA-3003"
    case extractionFailed = "SUTRA-3101"
    case archiveLimitExceeded = "SUTRA-3102"
    case ocrFailed = "SUTRA-3103"
    case ipcUnavailable = "SUTRA-4001"
    case ipcVersionMismatch = "SUTRA-4002"
    case unsupportedOperation = "SUTRA-5001"
    case operationConflict = "SUTRA-5002"
    case authenticationFailed = "SUTRA-6001"
    case internalFailure = "SUTRA-9001"
}

/// Canonical structured error type across Sutra targets.
public struct SutraError: Error, Sendable, Equatable, CustomStringConvertible {
    public let code: SutraErrorCode
    public let userMessage: String
    public let diagnosticDetail: String?

    public init(
        code: SutraErrorCode,
        userMessage: String,
        diagnosticDetail: String? = nil
    ) {
        self.code = code
        self.userMessage = userMessage
        self.diagnosticDetail = diagnosticDetail
    }

    public var exitCode: SutraExitCode {
        switch code {
        case .invalidInput:
            return .invalidArguments
        case .permissionDenied, .rootOutsideScope, .authenticationFailed:
            return .permissionDenied
        case .indexUnavailable:
            return .indexUnavailable
        case .unsupportedOperation:
            return .unsupportedOperation
        case .configurationFailure, .databaseFailure, .writerLockUnavailable, .extractionFailed,
            .archiveLimitExceeded, .ocrFailed, .ipcUnavailable, .ipcVersionMismatch,
            .operationConflict, .internalFailure:
            return .generalError
        }
    }

    public var description: String {
        "[\(code.rawValue)] \(userMessage)"
    }
}

/// Build and platform summary exposed by diagnostics.
public struct SutraBuildInfo: Sendable, Codable, Equatable {
    public let version: String
    public let milestone: String
    public let architecture: String

    public init(version: String, milestone: String, architecture: String) {
        self.version = version
        self.milestone = milestone
        self.architecture = architecture
    }

    public static var current: SutraBuildInfo {
        #if arch(arm64)
            let arch = "arm64"
        #elseif arch(x86_64)
            let arch = "x86_64"
        #else
            let arch = "unknown"
        #endif

        return SutraBuildInfo(
            version: SutraIdentity.version,
            milestone: SutraIdentity.milestone,
            architecture: arch
        )
    }
}
