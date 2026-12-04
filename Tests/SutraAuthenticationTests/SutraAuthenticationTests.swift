import Foundation
import LocalAuthentication
import SutraCore
import Testing

@testable import SutraAuthentication

@Suite("SutraAuthentication App Lock Tests")
struct SutraAuthenticationTests {
    private struct MockEvaluator: LocalAuthenticationEvaluating {
        let errorToThrow: Error?

        func evaluateDeviceOwnerAuthentication(localizedReason: String) async throws {
            if let errorToThrow {
                throw errorToThrow
            }
        }
    }

    @Test("AppLockService succeeds cleanly and maps LAError cancellation cleanly")
    func appLockSuccessAndCancel() async {
        let successService = AppLockService(evaluator: MockEvaluator(errorToThrow: nil))
        let ok = await successService.unlock()
        if case .failure(let err) = ok {
            Issue.record("Unexpected unlock failure: \(err)")
        }

        let cancelService = AppLockService(
            evaluator: MockEvaluator(errorToThrow: LAError(.userCancel))
        )
        let canceled = await cancelService.unlock()
        if case .failure(let error) = canceled {
            #expect(error.code == .authenticationFailed)
            #expect(error.userMessage.contains("canceled"))
        } else {
            Issue.record("Expected .failure for LAError.userCancel")
        }

        let lockoutService = AppLockService(
            evaluator: MockEvaluator(errorToThrow: LAError(.biometryLockout))
        )
        let locked = await lockoutService.unlock()
        if case .failure(let error) = locked {
            #expect(error.code == .authenticationFailed)
            #expect(error.userMessage.contains("macOS password"))
        } else {
            Issue.record("Expected .failure for LAError.biometryLockout")
        }
    }
}
