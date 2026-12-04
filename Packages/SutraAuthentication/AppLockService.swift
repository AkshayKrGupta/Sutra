import Foundation
import LocalAuthentication
import SutraCore

/// Abstraction enabling deterministic unit tests around macOS `LAContext` authentication flows.
public protocol LocalAuthenticationEvaluating: Sendable {
    func evaluateDeviceOwnerAuthentication(localizedReason: String) async throws
}

/// Live macOS `LocalAuthentication` evaluator (`PID/TECHNICAL_DESIGN.md` section 12).
public struct SystemLocalAuthenticationEvaluator: LocalAuthenticationEvaluating {
    public init() {}

    public func evaluateDeviceOwnerAuthentication(localizedReason: String) async throws {
        let context = LAContext()
        var policyError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &policyError) else {
            if let policyError {
                throw policyError
            }
            throw SutraError(
                code: .authenticationFailed,
                userMessage: "macOS device authentication is unavailable on this Mac."
            )
        }

        let succeeded = try await context.evaluatePolicy(
            .deviceOwnerAuthentication,
            localizedReason: localizedReason
        )
        guard succeeded else {
            throw SutraError(
                code: .authenticationFailed,
                userMessage: "Authentication was not granted."
            )
        }
    }
}

/// Manages optional GUI App Lock prompts without storing passwords or claiming DB encryption (`ADR-008`).
public struct AppLockService: Sendable {
    private let evaluator: any LocalAuthenticationEvaluating
    private let logger = SutraLogger(category: .security)

    public init(evaluator: any LocalAuthenticationEvaluating = SystemLocalAuthenticationEvaluator())
    {
        self.evaluator = evaluator
    }

    public func unlock(reason: String = "Unlock Sutra") async -> Result<Void, SutraError> {
        do {
            try await evaluator.evaluateDeviceOwnerAuthentication(localizedReason: reason)
            return .success(())
        } catch let error as SutraError {
            logger.info("App lock authentication failed: \(error.code.rawValue)")
            return .failure(error)
        } catch let error as LAError {
            let mapped = mapLAError(error)
            logger.info("App lock LAError: \(mapped.code.rawValue)")
            return .failure(mapped)
        } catch {
            let mapped = SutraError(
                code: .authenticationFailed,
                userMessage: "Unable to authenticate: \(error.localizedDescription)",
                diagnosticDetail: String(describing: error)
            )
            logger.error(mapped)
            return .failure(mapped)
        }
    }

    private func mapLAError(_ error: LAError) -> SutraError {
        let message: String =
            switch error.code {
            case .userCancel, .appCancel, .systemCancel:
                "Authentication was canceled. Sutra remains locked."
            case .authenticationFailed:
                "Authentication failed. Verify your Touch ID or macOS password and try again."
            case .biometryLockout:
                "Biometric unlock is temporarily locked after repeated attempts. Use your macOS password."
            case .biometryNotAvailable, .biometryNotEnrolled:
                "Touch ID is unavailable; use your macOS account password or check System Settings."
            case .passcodeNotSet:
                "No macOS login password or passcode is configured on this Mac."
            default:
                "macOS authentication could not be completed (\(error.localizedDescription))."
            }

        return SutraError(
            code: .authenticationFailed,
            userMessage: message,
            diagnosticDetail: "LAError(\(error.code.rawValue))"
        )
    }
}
