import Foundation
import Testing

@testable import SutraCore

@Suite("SutraCore Foundation Tests")
struct SutraCoreTests {
    @Test("Product identity matches blueprint")
    func productIdentity() {
        #expect(SutraIdentity.productName == "Sutra")
        #expect(SutraIdentity.tagline == "Connect the dots in your files.")
        #expect(SutraIdentity.cliCommand == "sutra")
        #expect(SutraIdentity.backgroundServiceName == "SutraBackground")
        #expect(SutraIdentity.databaseFilename == "sutra.sqlite")
    }

    @Test("Storage paths resolve inside Application Support and Caches")
    func storagePaths() {
        let appSupport = URL(fileURLWithPath: "/tmp/SutraTestAppSupport", isDirectory: true)
        let caches = URL(fileURLWithPath: "/tmp/SutraTestCaches", isDirectory: true)
        let paths = SutraStoragePaths(
            applicationSupportDirectory: appSupport,
            cachesDirectory: caches
        )

        #expect(paths.databaseFileURL.path == "/tmp/SutraTestAppSupport/database/sutra.sqlite")
        #expect(paths.logsDirectory.path == "/tmp/SutraTestAppSupport/logs")
        #expect(paths.cachesDirectory.path == "/tmp/SutraTestCaches")
    }

    @Test("Error codes map deterministically to CLI exit codes")
    func errorExitCodes() {
        #expect(SutraError(code: .invalidInput, userMessage: "bad").exitCode == .invalidArguments)
        #expect(
            SutraError(code: .permissionDenied, userMessage: "denied").exitCode == .permissionDenied
        )
        #expect(
            SutraError(code: .rootOutsideScope, userMessage: "scope").exitCode == .permissionDenied
        )
        #expect(
            SutraError(code: .indexUnavailable, userMessage: "missing").exitCode
                == .indexUnavailable
        )
        #expect(
            SutraError(code: .unsupportedOperation, userMessage: "nope").exitCode
                == .unsupportedOperation
        )
        #expect(SutraError(code: .databaseFailure, userMessage: "db").exitCode == .generalError)
        #expect(
            SutraError(code: .configurationFailure, userMessage: "prefs").exitCode == .generalError
        )
    }

    @Test("Privacy-safe logger redacts path summaries")
    func loggerRedaction() {
        let secretURL = URL(fileURLWithPath: "/Users/example/Documents/tax-return-2026.pdf")
        let summary = SutraLogger.redactedPathSummary(for: secretURL)
        #expect(summary == "<redacted-path ext=pdf>")
        #expect(!summary.contains("tax-return"))
        #expect(!summary.contains("example"))

        let logger = SutraLogger(category: .security)
        logger.info("Foundation test log entry")
        logger.debugPrivate("Path", sensitiveValue: secretURL.path)
    }
}
