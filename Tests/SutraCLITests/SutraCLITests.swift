import Foundation
import Testing

@testable import SutraCore
@testable import SutraIPC
@testable import sutra

@Suite("Sutra CLI and Architecture Boundary Tests")
struct SutraCLITests {
    private static let testStoragePaths = SutraStoragePaths(
        applicationSupportDirectory: URL(
            fileURLWithPath: "/tmp/Sutra CLI AppSupport", isDirectory: true),
        cachesDirectory: URL(fileURLWithPath: "/tmp/Sutra CLI Caches", isDirectory: true)
    )

    @Test("Help command succeeds with usage text")
    func helpCommand() {
        let result = SutraCommandRunner.run(
            arguments: ["sutra", "--help"],
            storagePaths: Self.testStoragePaths
        )
        #expect(result.exitCode == .success)
        #expect(result.stdout.contains("Sutra --- Connect the dots in your files."))
        #expect(result.stderr.isEmpty)
    }

    @Test("Version command prints version and architecture")
    func versionCommand() {
        let result = SutraCommandRunner.run(
            arguments: ["sutra", "--version"],
            storagePaths: Self.testStoragePaths
        )
        #expect(result.exitCode == .success)
        #expect(result.stdout.contains("sutra \(SutraBuildInfo.current.version)"))
    }

    @Test("Status JSON output is versioned and valid")
    func statusJSONCommand() throws {
        let result = SutraCommandRunner.run(
            arguments: ["sutra", "status", "--json"],
            storagePaths: Self.testStoragePaths
        )
        #expect(result.exitCode == .success)

        let data = Data(result.stdout.utf8)
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        #expect(object?["schemaVersion"] as? Int == 1)
        #expect(object?["command"] as? String == "status")
    }

    @Test("Doctor JSON output reports contract and storage paths")
    func doctorJSONCommand() throws {
        let result = SutraCommandRunner.run(
            arguments: ["sutra", "doctor", "--json"],
            storagePaths: Self.testStoragePaths
        )
        #expect(result.exitCode == .success)

        let data = Data(result.stdout.utf8)
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        #expect(object?["schemaVersion"] as? Int == 1)
        #expect(object?["command"] as? String == "doctor")

        let payload = object?["data"] as? [String: Any]
        let buildInfo = payload?["buildInfo"] as? [String: Any]
        #expect(buildInfo?["milestone"] as? String == "M0")
        #expect(payload?["ipcContractVersion"] as? Int == IPCContractVersion.current)
        #expect(
            payload?["databasePath"] as? String
                == "/tmp/Sutra CLI AppSupport/database/sutra.sqlite"
        )
    }

    @Test("Unknown command exits with invalidArguments")
    func unknownCommand() {
        let result = SutraCommandRunner.run(
            arguments: ["sutra", "nonexistent"],
            storagePaths: Self.testStoragePaths
        )
        #expect(result.exitCode == .invalidArguments)
        #expect(result.stderr.contains("Unknown or unimplemented command"))
    }

    @Test("Shared packages, helper, and CLI never import AppKit or SwiftUI")
    func enforceNoGUICodeInNonAppTargets() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        let guardedDirectories = [
            repoRoot.appendingPathComponent("Packages", isDirectory: true),
            repoRoot.appendingPathComponent("Sources/sutra", isDirectory: true),
            repoRoot.appendingPathComponent("Sources/SutraBackground", isDirectory: true),
        ]

        let forbiddenImports = ["import AppKit", "import SwiftUI"]
        let fileManager = FileManager.default

        for directory in guardedDirectories {
            guard
                let enumerator = fileManager.enumerator(
                    at: directory,
                    includingPropertiesForKeys: nil
                )
            else {
                Issue.record("Missing expected directory: \(directory.path)")
                continue
            }

            for case let fileURL as URL in enumerator where fileURL.pathExtension == "swift" {
                let source = try String(contentsOf: fileURL, encoding: .utf8)
                for line in source.components(separatedBy: .newlines) {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    for forbidden in forbiddenImports {
                        #expect(
                            !trimmed.hasPrefix(forbidden),
                            "Forbidden GUI import '\(forbidden)' in \(fileURL.path)"
                        )
                    }
                }
            }
        }
    }
}
