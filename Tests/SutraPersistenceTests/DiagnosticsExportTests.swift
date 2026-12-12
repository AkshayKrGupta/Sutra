import Foundation
import Testing

@testable import SutraCore
@testable import SutraPersistence

@Suite("DiagnosticsExportService Redaction Tests")
struct DiagnosticsExportTests {
    @Test(
        "Redacted report preserves counts and sanitized error codes while stripping paths and details"
    )
    func buildAndExportRedactsSensitiveDetails() async throws {
        let base = FileManager.default.temporaryDirectory
            .appending(
                path: "DiagnosticsExportTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        let appSupport = base.appending(path: "AppSupport", directoryHint: .isDirectory)
        let caches = base.appending(path: "Caches", directoryHint: .isDirectory)
        let rootDir = base.appending(path: "PrivateTaxes2026", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: rootDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let storagePaths = SutraStoragePaths(
            applicationSupportDirectory: appSupport,
            cachesDirectory: caches
        )
        let db = try SutraDatabase(databaseURL: storagePaths.databaseFileURL, mode: .readWrite)

        let root = ScanRoot(
            path: rootDir.path(percentEncoded: false),
            displayName: "PrivateTaxes2026"
        )
        let file = IndexedFile(
            rootID: root.id,
            identity: FileIdentity(revisionToken: "42:1"),
            path: rootDir.appending(path: "MySecretReturn.pdf").path(percentEncoded: false),
            filename: "MySecretReturn.pdf",
            fileExtension: "pdf",
            uti: "com.adobe.pdf",
            sizeBytes: 4096,
            createdAt: nil,
            modifiedAt: nil
        )
        let failedJob = ProcessingJob(
            fileID: file.id,
            jobType: .ocr,
            status: .failed,
            attemptCount: 2,
            lastErrorCode: "ocr_failed /Users/secret/MySecretReturn.pdf",
            lastErrorDetail: "Failed reading /Users/secret/MySecretReturn.pdf salary 123456",
            fileRevisionToken: "42:1"
        )

        try await db.write { conn in
            try ScanRootRepository.upsert(root, on: conn)
            try IndexedFileRepository.upsert(file, metadata: nil, on: conn)
            try ProcessingJobRepository.enqueueOrRefresh(failedJob, on: conn)
        }

        let report = await DiagnosticsExportService.buildRedactedReport(
            storagePaths: storagePaths,
            helperState: "enabled",
            visionOCRAvailable: true,
            appleFoundationModelsStatus: "Unavailable on macOS 15",
            preferences: RedactedDiagnosticsReport.PreferencesSummary(
                onDeviceAIEnabled: true,
                appLockEnabled: false,
                indexingPaused: false,
                menuBarExtraEnabled: true
            )
        )

        #expect(report.app.databaseExists)
        #expect(report.app.databaseIntegrityOK == true)
        #expect(report.roots.totalRoots == 1)
        #expect(report.roots.accessibleRoots == 1)
        #expect(report.indexCounts.activeFiles == 1)
        #expect(report.indexCounts.failedJobs == 1)
        #expect(report.recentJobErrorCodes.count == 1)
        #expect(report.recentJobErrorCodes.first?.errorCode == "ocr_failed")
        #expect(report.preferences.onDeviceAIEnabled == true)

        let exportURL = base.appending(path: "out/bundle.json")
        let writtenURL = try DiagnosticsExportService.export(report: report, to: exportURL)
        let jsonText = try String(contentsOf: writtenURL, encoding: .utf8)

        #expect(!jsonText.contains("PrivateTaxes2026"))
        #expect(!jsonText.contains("MySecretReturn"))
        #expect(!jsonText.contains("Failed reading"))
        #expect(!jsonText.contains("123456"))
        #expect(!jsonText.contains(rootDir.path(percentEncoded: false)))
        #expect(SQLiteConnection.hasOwnerOnlyPermissions(forDatabaseURL: writtenURL))
    }
}
