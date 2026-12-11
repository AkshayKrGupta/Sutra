import Foundation
import Testing

@testable import SutraCore
@testable import SutraIPC
@testable import sutra

@Suite("Sutra CLI and Architecture Boundary Tests")
struct SutraCLITests {
    private func makeIsolatedSandbox() throws -> (base: URL, storagePaths: SutraStoragePaths) {
        let base = FileManager.default.temporaryDirectory
            .appending(path: "Sutra CLI Sandbox-\(UUID().uuidString)", directoryHint: .isDirectory)
        let appSupport = base.appending(path: "App Support", directoryHint: .isDirectory)
        let caches = base.appending(path: "Caches", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return (
            base,
            SutraStoragePaths(applicationSupportDirectory: appSupport, cachesDirectory: caches)
        )
    }

    @Test("Help command succeeds with usage text")
    func helpCommand() async throws {
        let (base, paths) = try makeIsolatedSandbox()
        defer { try? FileManager.default.removeItem(at: base) }

        let result = await SutraCommandRunner.run(
            arguments: ["sutra", "--help"],
            storagePaths: paths
        )
        #expect(result.exitCode == .success)
        #expect(result.stdout.contains("Sutra --- Connect the dots in your files."))
        #expect(result.stderr.isEmpty)
    }

    @Test("Version command prints version and architecture")
    func versionCommand() async throws {
        let (base, paths) = try makeIsolatedSandbox()
        defer { try? FileManager.default.removeItem(at: base) }

        let result = await SutraCommandRunner.run(
            arguments: ["sutra", "--version"],
            storagePaths: paths
        )
        #expect(result.exitCode == .success)
        #expect(result.stdout.contains("sutra \(SutraBuildInfo.current.version)"))
    }

    @Test("Doctor JSON output reports uninitialized database cleanly without creating it")
    func doctorUninitializedJSON() async throws {
        let (base, paths) = try makeIsolatedSandbox()
        defer { try? FileManager.default.removeItem(at: base) }

        let result = await SutraCommandRunner.run(
            arguments: ["sutra", "doctor", "--json"],
            storagePaths: paths
        )
        #expect(result.exitCode == .success)
        #expect(
            !FileManager.default.fileExists(
                atPath: paths.databaseFileURL.path(percentEncoded: false)))

        let data = Data(result.stdout.utf8)
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        #expect(object?["schemaVersion"] as? Int == 1)
        #expect(object?["command"] as? String == "doctor")

        let payload = object?["data"] as? [String: Any]
        let buildInfo = payload?["buildInfo"] as? [String: Any]
        #expect(buildInfo?["milestone"] as? String == "M6")
        #expect(payload?["ipcContractVersion"] as? Int == IPCContractVersion.current)
        #expect(payload?["databaseExists"] as? Bool == false)
        #expect(payload?["fts5Available"] as? Bool == false)
        #expect(payload?["indexedSearchDocumentCount"] as? Int == 0)
        #expect(payload?["appleFoundationModelsStatus"] as? String != nil)
    }

    @Test("Search command reports uninitialized database and invalid arguments cleanly")
    func searchErrorPaths() async throws {
        let (base, paths) = try makeIsolatedSandbox()
        defer { try? FileManager.default.removeItem(at: base) }

        let missingDBResult = await SutraCommandRunner.run(
            arguments: ["sutra", "search", "invoice", "--json"],
            storagePaths: paths
        )
        #expect(missingDBResult.exitCode == .indexUnavailable)
        let errObj =
            try JSONSerialization.jsonObject(with: Data(missingDBResult.stderr.utf8))
            as? [String: Any]
        #expect(errObj?["schemaVersion"] as? Int == 1)
        #expect(errObj?["command"] as? String == "search")
        let errPayload = errObj?["error"] as? [String: Any]
        #expect(errPayload?["code"] as? String == SutraErrorCode.indexUnavailable.rawValue)

        let badScopeResult = await SutraCommandRunner.run(
            arguments: ["sutra", "search", "invoice", "--in", "bogus"],
            storagePaths: paths
        )
        #expect(badScopeResult.exitCode == .invalidArguments)
    }

    @Test("CLI pause, resume, and config persist preferences cleanly")
    func pauseResumeAndConfigCommands() async throws {
        let (base, paths) = try makeIsolatedSandbox()
        defer { try? FileManager.default.removeItem(at: base) }

        let pauseResult = await SutraCommandRunner.run(
            arguments: ["sutra", "pause", "--json"],
            storagePaths: paths
        )
        #expect(pauseResult.exitCode == .success)

        let configResult = await SutraCommandRunner.run(
            arguments: ["sutra", "config", "--json"],
            storagePaths: paths
        )
        #expect(configResult.exitCode == .success)
        let configObj =
            try JSONSerialization.jsonObject(with: Data(configResult.stdout.utf8)) as? [String: Any]
        let configData = configObj?["data"] as? [String: Any]
        #expect(configData?["isIndexingPaused"] as? Bool == true)

        let resumeResult = await SutraCommandRunner.run(
            arguments: ["sutra", "resume", "--json"],
            storagePaths: paths
        )
        #expect(resumeResult.exitCode == .success)
        let resumeObj =
            try JSONSerialization.jsonObject(with: Data(resumeResult.stdout.utf8)) as? [String: Any]
        let resumeData = resumeObj?["data"] as? [String: Any]
        #expect(resumeData?["isIndexingPaused"] as? Bool == false)
    }

    @Test("CLI rejects full-disk root '/' and supports roots, scan, files, status, and doctor")
    func endToEndCLIFlow() async throws {
        let (base, paths) = try makeIsolatedSandbox()
        defer { try? FileManager.default.removeItem(at: base) }

        let folder = base.appending(path: "SampleDocs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("note".utf8).write(to: folder.appending(path: "notes.txt"))
        try Data("Quarterly invoice payment confirmation".utf8).write(
            to: folder.appending(path: "invoice.md"))

        // Reject full-disk scan root.
        let rejected = await SutraCommandRunner.run(
            arguments: ["sutra", "roots", "add", "/"],
            storagePaths: paths
        )
        #expect(rejected.exitCode == .permissionDenied)

        // Scan explicit folder.
        let scanResult = await SutraCommandRunner.run(
            arguments: ["sutra", "scan", folder.path(percentEncoded: false), "--json"],
            storagePaths: paths
        )
        #expect(scanResult.exitCode == .success)

        // Inspect stored files.
        let filesResult = await SutraCommandRunner.run(
            arguments: ["sutra", "files", "--json"],
            storagePaths: paths
        )
        #expect(filesResult.exitCode == .success)
        #expect(filesResult.stdout.contains("notes.txt"))

        // Inspect extracted content & provenance.
        let notePath = folder.appending(path: "notes.txt").path(percentEncoded: false)
        let inspectResult = await SutraCommandRunner.run(
            arguments: ["sutra", "inspect", notePath, "--json"],
            storagePaths: paths
        )
        #expect(inspectResult.exitCode == .success)
        let inspectObj =
            try JSONSerialization.jsonObject(with: Data(inspectResult.stdout.utf8))
            as? [String: Any]
        let inspectData = inspectObj?["data"] as? [String: Any]
        let contentObj = inspectData?["content"] as? [String: Any]
        #expect(contentObj?["status"] as? String == "extracted")
        #expect(contentObj?["fullText"] as? String == "note")

        // Inspect queue status.
        let queueResult = await SutraCommandRunner.run(
            arguments: ["sutra", "queue", "--json"],
            storagePaths: paths
        )
        #expect(queueResult.exitCode == .success)
        let queueObj =
            try JSONSerialization.jsonObject(with: Data(queueResult.stdout.utf8)) as? [String: Any]
        let queueData = queueObj?["data"] as? [String: Any]
        #expect(queueData?["completedCount"] as? Int == 2)
        #expect(queueData?["queuedCount"] as? Int == 0)

        // Search indexed files via FTS5 + --type filter.
        let searchResult = await SutraCommandRunner.run(
            arguments: ["sutra", "search", "Quarterly", "--type", "md", "--json"],
            storagePaths: paths
        )
        #expect(searchResult.exitCode == .success)
        let searchObj =
            try JSONSerialization.jsonObject(with: Data(searchResult.stdout.utf8))
            as? [String: Any]
        #expect(searchObj?["command"] as? String == "search")
        let searchData = searchObj?["data"] as? [String: Any]
        #expect(searchData?["totalMatchedCount"] as? Int == 1)

        let ocrSearchResult = await SutraCommandRunner.run(
            arguments: ["sutra", "search", "Quarterly", "--in", "ocr", "--json"],
            storagePaths: paths
        )
        #expect(ocrSearchResult.exitCode == .success)
        let ocrObj =
            try JSONSerialization.jsonObject(with: Data(ocrSearchResult.stdout.utf8))
            as? [String: Any]
        let ocrData = ocrObj?["data"] as? [String: Any]
        #expect(ocrData?["totalMatchedCount"] as? Int == 0)

        // Doctor reports FTS5 availability and indexed search count.
        let doctorResult = await SutraCommandRunner.run(
            arguments: ["sutra", "doctor", "--json"],
            storagePaths: paths
        )
        #expect(doctorResult.exitCode == .success)
        let doctorObj =
            try JSONSerialization.jsonObject(with: Data(doctorResult.stdout.utf8))
            as? [String: Any]
        let doctorData = doctorObj?["data"] as? [String: Any]
        #expect(doctorData?["fts5Available"] as? Bool == true)
        #expect(doctorData?["indexedSearchDocumentCount"] as? Int == 2)
        #expect(doctorData?["accessibleRootCount"] as? Int == 1)
        #expect((doctorData?["inaccessibleRootPaths"] as? [String])?.isEmpty == true)

        // Status reflects persisted counts.
        let statusResult = await SutraCommandRunner.run(
            arguments: ["sutra", "status", "--json"],
            storagePaths: paths
        )
        #expect(statusResult.exitCode == .success)
        let statusObj =
            try JSONSerialization.jsonObject(with: Data(statusResult.stdout.utf8)) as? [String: Any]
        let statusData = statusObj?["data"] as? [String: Any]
        #expect(statusData?["scanRootCount"] as? Int == 1)
        #expect(statusData?["indexedFileCount"] as? Int == 2)

        // Remove root cleanly.
        let removeResult = await SutraCommandRunner.run(
            arguments: ["sutra", "roots", "remove", folder.path(percentEncoded: false)],
            storagePaths: paths
        )
        #expect(removeResult.exitCode == .success)

        let listAfterRemove = await SutraCommandRunner.run(
            arguments: ["sutra", "roots", "list", "--json"],
            storagePaths: paths
        )
        #expect(listAfterRemove.exitCode == .success)
        let listObj =
            try JSONSerialization.jsonObject(with: Data(listAfterRemove.stdout.utf8))
            as? [String: Any]
        let listData = listObj?["data"] as? [Any]
        #expect(listData?.isEmpty == true)
    }

    @Test("Unknown command exits with invalidArguments")
    func unknownCommand() async throws {
        let (base, paths) = try makeIsolatedSandbox()
        defer { try? FileManager.default.removeItem(at: base) }

        let result = await SutraCommandRunner.run(
            arguments: ["sutra", "nonexistent"],
            storagePaths: paths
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

    @Test("CLI routes status, doctor, scan, and pause/resume via XPC when helper is reachable")
    func cliRoutesThroughXPCHelper() async throws {
        actor RecordingCLIHelper: IPCRequestHandling {
            private(set) var recordedRequests: [IPCRequest] = []
            var paused = false
            let storagePaths: SutraStoragePaths

            init(storagePaths: SutraStoragePaths) {
                self.storagePaths = storagePaths
            }

            func handle(_ request: IPCRequest) async -> IPCResponse {
                recordedRequests.append(request)
                switch request {
                case .getStatus:
                    return .status(
                        RuntimeStatusSnapshot(
                            helperState: .running,
                            databasePath: storagePaths.databaseFileURL.path(percentEncoded: false),
                            isIndexingPaused: paused,
                            scanRootCount: 1,
                            indexedFileCount: 4
                        )
                    )
                case .pauseProcessing:
                    paused = true
                    return .acknowledged(contractVersion: IPCContractVersion.current)
                case .resumeProcessing:
                    paused = false
                    return .acknowledged(contractVersion: IPCContractVersion.current)
                default:
                    return .failure(code: .unsupportedOperation, message: "Stub test handler")
                }
            }
        }

        let (base, paths) = try makeIsolatedSandbox()
        defer { try? FileManager.default.removeItem(at: base) }

        let helper = RecordingCLIHelper(storagePaths: paths)
        let server = SutraXPCServer(anonymousWithHandler: helper)
        server.resume()
        defer { server.invalidate() }

        let controller = BackgroundHelperController(
            client: SutraXPCClient(endpoint: server.endpoint)
        )

        let statusResult = await SutraCommandRunner.run(
            arguments: ["sutra", "status", "--json"],
            storagePaths: paths,
            helperController: controller
        )
        #expect(statusResult.exitCode == .success)
        let statusEnvelope =
            try JSONSerialization.jsonObject(with: Data(statusResult.stdout.utf8)) as? [String: Any]
        let statusData = statusEnvelope?["data"] as? [String: Any]
        #expect(statusData?["helperState"] as? String == "running")
        #expect(statusData?["indexedFileCount"] as? Int == 4)

        let doctorResult = await SutraCommandRunner.run(
            arguments: ["sutra", "doctor"],
            storagePaths: paths,
            helperController: controller
        )
        #expect(doctorResult.exitCode == .success)
        #expect(doctorResult.stdout.contains("- Helper State: running (Running in background)"))

        let pauseResult = await SutraCommandRunner.run(
            arguments: ["sutra", "pause"],
            storagePaths: paths,
            helperController: controller
        )
        #expect(pauseResult.exitCode == .success)

        let resumeResult = await SutraCommandRunner.run(
            arguments: ["sutra", "resume"],
            storagePaths: paths,
            helperController: controller
        )
        #expect(resumeResult.exitCode == .success)

        let recorded = await helper.recordedRequests
        #expect(recorded.contains(.getStatus))
        #expect(recorded.contains(.pauseProcessing))
        #expect(recorded.contains(.resumeProcessing))
    }

    @Test("CLI M6 supports duplicates, organize analyse, dry-run/apply trash, history, and restore")
    func cliM6DuplicatesOrganizeAndTrashRestore() async throws {
        let (base, paths) = try makeIsolatedSandbox()
        let folder = base.appending(path: "Workspace", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let dupA = folder.appending(path: "invoice-a.txt")
        let dupB = folder.appending(path: "invoice-b.txt")
        try Data("exact invoice payload".utf8).write(to: dupA)
        try Data("exact invoice payload".utf8).write(to: dupB)

        let scan = await SutraCommandRunner.run(
            arguments: ["sutra", "scan", folder.path(percentEncoded: false)],
            storagePaths: paths
        )
        #expect(scan.exitCode == .success)

        let dupResult = await SutraCommandRunner.run(
            arguments: ["sutra", "duplicates", "--exact", "--json"],
            storagePaths: paths
        )
        #expect(dupResult.exitCode == .success)
        #expect(dupResult.stdout.contains("\"exactGroups\""))
        #expect(dupResult.stdout.contains("invoice-a.txt"))

        let orgResult = await SutraCommandRunner.run(
            arguments: [
                "sutra", "organize", "analyse", folder.path(percentEncoded: false), "--json",
            ],
            storagePaths: paths
        )
        #expect(orgResult.exitCode == .success)
        #expect(orgResult.stdout.contains("Finance & Receipts"))

        // Dry-run trash never removes files without --apply.
        let dryTrash = await SutraCommandRunner.run(
            arguments: ["sutra", "trash", dupB.path(percentEncoded: false)],
            storagePaths: paths
        )
        #expect(dryTrash.exitCode == .success)
        #expect(dryTrash.stdout.contains("--apply"))
        #expect(FileManager.default.fileExists(atPath: dupB.path(percentEncoded: false)))

        // Applied trash moves file to Trash and journals operation ID.
        let applyTrash = await SutraCommandRunner.run(
            arguments: ["sutra", "trash", dupB.path(percentEncoded: false), "--apply", "--json"],
            storagePaths: paths
        )
        #expect(applyTrash.exitCode == .success)
        #expect(!FileManager.default.fileExists(atPath: dupB.path(percentEncoded: false)))

        let history = await SutraCommandRunner.run(
            arguments: ["sutra", "history", "--json"],
            storagePaths: paths
        )
        #expect(history.exitCode == .success)

        let envelope =
            try JSONSerialization.jsonObject(with: Data(history.stdout.utf8)) as? [String: Any]
        let ops = envelope?["data"] as? [[String: Any]]
        let opID = ops?.first?["id"] as? String
        let trashURLStr = ops?.first?["trashURLString"] as? String
        defer {
            if let trashURLStr, let url = URL(string: trashURLStr) {
                try? FileManager.default.removeItem(at: url)
            }
        }
        #expect(opID != nil)

        if let opID {
            let restore = await SutraCommandRunner.run(
                arguments: ["sutra", "restore", opID, "--json"],
                storagePaths: paths
            )
            #expect(restore.exitCode == .success)
            #expect(FileManager.default.fileExists(atPath: dupB.path(percentEncoded: false)))
        }

        // Dry-run and apply for Organizer moves, followed by undo restore
        let dryOrganizeApply = await SutraCommandRunner.run(
            arguments: ["sutra", "organize", "apply", folder.path(percentEncoded: false)],
            storagePaths: paths
        )
        #expect(dryOrganizeApply.exitCode == .success)
        #expect(dryOrganizeApply.stdout.contains("--apply"))
        #expect(FileManager.default.fileExists(atPath: dupA.path(percentEncoded: false)))

        let applyOrganize = await SutraCommandRunner.run(
            arguments: [
                "sutra", "organize", "apply", folder.path(percentEncoded: false), "--apply",
                "--json",
            ],
            storagePaths: paths
        )
        #expect(applyOrganize.exitCode == .success)
        #expect(!FileManager.default.fileExists(atPath: dupA.path(percentEncoded: false)))
        #expect(
            FileManager.default.fileExists(
                atPath: folder.appending(path: "Finance & Receipts/invoice-a.txt").path(
                    percentEncoded: false)))
    }

    @Test(
        "CLI reset previews dry-run and clears local database on --apply without touching user files"
    )
    func cliResetDryRunAndApply() async throws {
        let (base, paths) = try makeIsolatedSandbox()
        defer { try? FileManager.default.removeItem(at: base) }

        let docs = base.appending(path: "Docs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        let original = docs.appending(path: "important.txt")
        try Data("original user document".utf8).write(to: original)

        let scan = await SutraCommandRunner.run(
            arguments: ["sutra", "scan", docs.path(percentEncoded: false)],
            storagePaths: paths
        )
        #expect(scan.exitCode == .success)
        #expect(
            FileManager.default.fileExists(
                atPath: paths.databaseFileURL.path(percentEncoded: false)))

        let dryReset = await SutraCommandRunner.run(
            arguments: ["sutra", "reset", "--json"],
            storagePaths: paths
        )
        #expect(dryReset.exitCode == .success)
        #expect(
            FileManager.default.fileExists(
                atPath: paths.databaseFileURL.path(percentEncoded: false)))

        let applyReset = await SutraCommandRunner.run(
            arguments: ["sutra", "reset", "--apply", "--json"],
            storagePaths: paths
        )
        #expect(applyReset.exitCode == .success)
        #expect(
            !FileManager.default.fileExists(
                atPath: paths.databaseFileURL.path(percentEncoded: false)))
        #expect(FileManager.default.fileExists(atPath: original.path(percentEncoded: false)))
    }

    @Test("CLI supports tag add/list/remove, collections create/list/run/delete, and search --sort")
    func cliTagCollectionsAndSort() async throws {
        let (base, paths) = try makeIsolatedSandbox()
        defer { try? FileManager.default.removeItem(at: base) }

        let docs = base.appending(path: "Docs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        let small = docs.appending(path: "alpha.txt")
        let large = docs.appending(path: "beta.txt")
        try Data("invoice small".utf8).write(to: small)
        try Data((["invoice"] + Array(repeating: "payload", count: 40)).joined(separator: " ").utf8)
            .write(to: large)

        let scan = await SutraCommandRunner.run(
            arguments: ["sutra", "scan", docs.path(percentEncoded: false)],
            storagePaths: paths
        )
        #expect(scan.exitCode == .success)

        // Search --sort size puts larger file first
        let sortedSearch = await SutraCommandRunner.run(
            arguments: ["sutra", "search", "invoice", "--sort", "size", "--json"],
            storagePaths: paths
        )
        #expect(sortedSearch.exitCode == .success)
        let sortedJSON =
            try JSONSerialization.jsonObject(with: Data(sortedSearch.stdout.utf8))
            as? [String: Any]
        let sortedData = sortedJSON?["data"] as? [String: Any]
        let sortedResults = sortedData?["results"] as? [[String: Any]]
        let firstFile = sortedResults?.first?["file"] as? [String: Any]
        #expect(firstFile?["filename"] as? String == "beta.txt")

        // Tag add, list, search by tag, and remove
        let addTag = await SutraCommandRunner.run(
            arguments: [
                "sutra", "tag", "add", small.path(percentEncoded: false), "tax", "urgent", "--json",
            ],
            storagePaths: paths
        )
        #expect(addTag.exitCode == .success)
        #expect(addTag.stdout.contains("urgent"))

        let listTags = await SutraCommandRunner.run(
            arguments: ["sutra", "tag", "list"],
            storagePaths: paths
        )
        #expect(listTags.exitCode == .success)
        #expect(listTags.stdout.contains("tax"))

        let tagSearch = await SutraCommandRunner.run(
            arguments: ["sutra", "search", "tag:tax", "--json"],
            storagePaths: paths
        )
        #expect(tagSearch.exitCode == .success)
        #expect(tagSearch.stdout.contains("alpha.txt"))

        let removeTag = await SutraCommandRunner.run(
            arguments: ["sutra", "tag", "remove", small.path(percentEncoded: false), "tax"],
            storagePaths: paths
        )
        #expect(removeTag.exitCode == .success)
        #expect(!removeTag.stdout.contains("tax"))

        // Collections create, list, run, delete
        let createCol = await SutraCommandRunner.run(
            arguments: ["sutra", "collections", "create", "Urgent Files", "tag:urgent", "--json"],
            storagePaths: paths
        )
        #expect(createCol.exitCode == .success)

        let listCol = await SutraCommandRunner.run(
            arguments: ["sutra", "collections", "list"],
            storagePaths: paths
        )
        #expect(listCol.exitCode == .success)
        #expect(listCol.stdout.contains("Urgent Files"))

        let runCol = await SutraCommandRunner.run(
            arguments: ["sutra", "collections", "run", "Urgent Files", "--json"],
            storagePaths: paths
        )
        #expect(runCol.exitCode == .success)
        #expect(runCol.stdout.contains("alpha.txt"))

        let deleteCol = await SutraCommandRunner.run(
            arguments: ["sutra", "collections", "delete", "Urgent Files"],
            storagePaths: paths
        )
        #expect(deleteCol.exitCode == .success)

        // Roots exclusion patterns list, add, remove, clear
        let excludeAdd = await SutraCommandRunner.run(
            arguments: [
                "sutra", "roots", "exclude", docs.path(percentEncoded: false), "--add", "*.draft",
                "--json",
            ],
            storagePaths: paths
        )
        #expect(excludeAdd.exitCode == .success)
        #expect(excludeAdd.stdout.contains("*.draft"))

        let excludeRemove = await SutraCommandRunner.run(
            arguments: [
                "sutra", "roots", "exclude", docs.path(percentEncoded: false), "--remove",
                "*.draft",
            ],
            storagePaths: paths
        )
        #expect(excludeRemove.exitCode == .success)
        #expect(!excludeRemove.stdout.contains("*.draft"))
    }

    @Test("Shell completions emit zsh, bash, and fish scripts to stdout without modifying dotfiles")
    func shellCompletionsGeneration() async throws {
        let (base, paths) = try makeIsolatedSandbox()
        defer { try? FileManager.default.removeItem(at: base) }

        let zshResult = await SutraCommandRunner.run(
            arguments: ["sutra", "completions", "zsh"],
            storagePaths: paths
        )
        #expect(zshResult.exitCode == .success)
        #expect(zshResult.stdout.contains("#compdef sutra"))
        #expect(zshResult.stdout.contains("compdef _sutra sutra"))

        let bashResult = await SutraCommandRunner.run(
            arguments: ["sutra", "completions", "bash"],
            storagePaths: paths
        )
        #expect(bashResult.exitCode == .success)
        #expect(bashResult.stdout.contains("_sutra_completions()"))
        #expect(bashResult.stdout.contains("complete -F _sutra_completions sutra"))

        let fishResult = await SutraCommandRunner.run(
            arguments: ["sutra", "completions", "fish"],
            storagePaths: paths
        )
        #expect(fishResult.exitCode == .success)
        #expect(fishResult.stdout.contains("complete -c sutra"))

        let badShell = await SutraCommandRunner.run(
            arguments: ["sutra", "completions", "powershell"],
            storagePaths: paths
        )
        #expect(badShell.exitCode == .invalidArguments)
    }

    @Test("CLI ask returns grounded answer JSON and offline citations without AFM")
    func cliAskCommand() async throws {
        let (base, paths) = try makeIsolatedSandbox()
        defer { try? FileManager.default.removeItem(at: base) }

        let folder = base.appending(path: "Policies", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("Travel expense receipts over $75 require manager sign-off.".utf8).write(
            to: folder.appending(path: "expense-policy.txt")
        )

        let scanResult = await SutraCommandRunner.run(
            arguments: ["sutra", "scan", folder.path(percentEncoded: false)],
            storagePaths: paths
        )
        #expect(scanResult.exitCode == .success)

        let askJSON = await SutraCommandRunner.run(
            arguments: [
                "sutra", "ask", "Which expense receipts require manager sign-off?",
                "--folder", "Policies", "--json",
            ],
            storagePaths: paths
        )
        #expect(askJSON.exitCode == .success)
        #expect(askJSON.stdout.contains("expense-policy.txt"))

        let askText = await SutraCommandRunner.run(
            arguments: ["sutra", "ask", "expense receipts sign-off"],
            storagePaths: paths
        )
        #expect(askText.exitCode == .success)
        #expect(askText.stdout.contains("Citations:"))
        #expect(askText.stdout.contains("expense-policy.txt"))

        let emptyAsk = await SutraCommandRunner.run(
            arguments: ["sutra", "ask"],
            storagePaths: paths
        )
        #expect(emptyAsk.exitCode == .invalidArguments)
    }
}
