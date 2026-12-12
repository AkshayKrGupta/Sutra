import Foundation
import Testing

@testable import SutraCore
@testable import SutraPersistence
@testable import sutra

@Suite("Doctor Redacted Export CLI Tests")
struct DoctorExportCLITests {
    private func makeSandbox() throws -> (base: URL, paths: SutraStoragePaths) {
        let base = FileManager.default.temporaryDirectory
            .appending(path: "SutraDoctorExport-\(UUID().uuidString)", directoryHint: .isDirectory)
        let appSupport = base.appending(path: "AppSupport", directoryHint: .isDirectory)
        let caches = base.appending(path: "Caches", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return (
            base,
            SutraStoragePaths(applicationSupportDirectory: appSupport, cachesDirectory: caches)
        )
    }

    @Test("sutra doctor --export writes redacted JSON free of paths, filenames, tags, and content")
    func doctorExportRedactsSensitiveUserData() async throws {
        let (base, paths) = try makeSandbox()
        defer { try? FileManager.default.removeItem(at: base) }

        let secretFolder = base.appending(
            path: "ConfidentialProjectAlpha", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: secretFolder, withIntermediateDirectories: true)
        let secretFile = secretFolder.appending(path: "SecretMergerTermSheet.txt")
        try Data("Confidential acquisition valuation 9842100 USD".utf8).write(to: secretFile)

        let scanResult = await SutraCommandRunner.run(
            arguments: ["sutra", "scan", secretFolder.path(percentEncoded: false)],
            storagePaths: paths
        )
        #expect(scanResult.exitCode == .success)

        let tagResult = await SutraCommandRunner.run(
            arguments: [
                "sutra", "tag", "add", secretFile.path(percentEncoded: false), "BoardSensitiveTag",
            ],
            storagePaths: paths
        )
        #expect(tagResult.exitCode == .success)

        let exportURL = base.appending(path: "exports/doctor-bundle.json")
        let doctorResult = await SutraCommandRunner.run(
            arguments: ["sutra", "doctor", "--export", exportURL.path(percentEncoded: false)],
            storagePaths: paths
        )
        #expect(doctorResult.exitCode == .success)
        #expect(doctorResult.stdout.contains("Redacted Diagnostics Exported"))
        #expect(FileManager.default.fileExists(atPath: exportURL.path(percentEncoded: false)))

        let exportedText = try String(contentsOf: exportURL, encoding: .utf8)
        #expect(!exportedText.contains("ConfidentialProjectAlpha"))
        #expect(!exportedText.contains("SecretMergerTermSheet"))
        #expect(!exportedText.contains("Confidential acquisition valuation"))
        #expect(!exportedText.contains("9842100"))
        #expect(!exportedText.contains("BoardSensitiveTag"))

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(
            RedactedDiagnosticsReport.self,
            from: Data(exportedText.utf8)
        )
        #expect(decoded.app.databaseExists)
        #expect(decoded.roots.totalRoots == 1)
        #expect(decoded.roots.accessibleRoots == 1)
        #expect(decoded.indexCounts.activeFiles == 1)
        #expect(decoded.indexCounts.extractedContents == 1)

        // Verify directory destination resolution with --json --export=<dir>
        let dirExport = base.appending(path: "dir-out", directoryHint: .isDirectory)
        let jsonExportResult = await SutraCommandRunner.run(
            arguments: [
                "sutra", "doctor", "--json", "--export=\(dirExport.path(percentEncoded: false))/",
            ],
            storagePaths: paths
        )
        #expect(jsonExportResult.exitCode == .success)
        let defaultBundle = dirExport.appending(path: "sutra-diagnostics-redacted.json")
        #expect(FileManager.default.fileExists(atPath: defaultBundle.path(percentEncoded: false)))
    }

    @Test("sutra doctor rejects missing --export path argument")
    func doctorMissingExportPathFails() async throws {
        let (base, paths) = try makeSandbox()
        defer { try? FileManager.default.removeItem(at: base) }

        let result = await SutraCommandRunner.run(
            arguments: ["sutra", "doctor", "--export"],
            storagePaths: paths
        )
        #expect(result.exitCode == .invalidArguments)
        #expect(result.stderr.contains("--export"))
    }
}
