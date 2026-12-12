import Foundation
import SutraConfiguration
import SutraCore
import SutraFileSystem
import SutraIPC
import SutraPersistence
import SutraVision

/// Versioned diagnostic summary returned by `sutra doctor --json`.
public struct DoctorReport: Sendable, Codable, Equatable {
    public let productName: String
    public let buildInfo: SutraBuildInfo
    public let ipcContractVersion: Int
    public let helperState: HelperRegistrationState
    public let databasePath: String
    public let databaseExists: Bool
    public let schemaVersion: Int
    public let databaseIntegrityOK: Bool?
    public let databaseOwnerOnlyPermissions: Bool?
    public let scanRootCount: Int
    public let accessibleRootCount: Int
    public let inaccessibleRootPaths: [String]
    public let activeFileCount: Int
    public let extractedContentCount: Int
    public let queuedJobCount: Int
    public let failedJobCount: Int
    public let skippedJobCount: Int
    public let visionOCRAvailable: Bool
    public let fts5Available: Bool
    public let indexedSearchDocumentCount: Int
    public let appleFoundationModelsStatus: String
    public let logsDirectoryPath: String
    public let status: String

    public init(
        productName: String = SutraIdentity.productName,
        buildInfo: SutraBuildInfo = .current,
        ipcContractVersion: Int = IPCContractVersion.current,
        helperState: HelperRegistrationState,
        databasePath: String,
        databaseExists: Bool,
        schemaVersion: Int,
        databaseIntegrityOK: Bool?,
        databaseOwnerOnlyPermissions: Bool? = nil,
        scanRootCount: Int,
        accessibleRootCount: Int = 0,
        inaccessibleRootPaths: [String] = [],
        activeFileCount: Int,
        extractedContentCount: Int,
        queuedJobCount: Int,
        failedJobCount: Int,
        skippedJobCount: Int,
        visionOCRAvailable: Bool,
        fts5Available: Bool,
        indexedSearchDocumentCount: Int,
        appleFoundationModelsStatus: String,
        logsDirectoryPath: String,
        status: String
    ) {
        self.productName = productName
        self.buildInfo = buildInfo
        self.ipcContractVersion = ipcContractVersion
        self.helperState = helperState
        self.databasePath = databasePath
        self.databaseExists = databaseExists
        self.schemaVersion = schemaVersion
        self.databaseIntegrityOK = databaseIntegrityOK
        self.databaseOwnerOnlyPermissions = databaseOwnerOnlyPermissions
        self.scanRootCount = scanRootCount
        self.accessibleRootCount = accessibleRootCount
        self.inaccessibleRootPaths = inaccessibleRootPaths
        self.activeFileCount = activeFileCount
        self.extractedContentCount = extractedContentCount
        self.queuedJobCount = queuedJobCount
        self.failedJobCount = failedJobCount
        self.skippedJobCount = skippedJobCount
        self.visionOCRAvailable = visionOCRAvailable
        self.fts5Available = fts5Available
        self.indexedSearchDocumentCount = indexedSearchDocumentCount
        self.appleFoundationModelsStatus = appleFoundationModelsStatus
        self.logsDirectoryPath = logsDirectoryPath
        self.status = status
    }
}

enum StatusDoctorCommands {
    static func handleStatus(
        arguments: [String],
        context: CLICommandContext
    ) async -> CLIRunResult {
        let wantsJSON = arguments.contains("--json")
        let unsupported = arguments.filter { $0 != "--json" }
        guard unsupported.isEmpty else {
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr:
                    "Unsupported option(s) for 'status': \(unsupported.joined(separator: ", "))\n"
            )
        }

        let helperDetail = await context.helperController?.currentStatus()
        if helperDetail?.state == .running,
            let liveSnapshot = await context.helperController?.client.probeStatus()
        {
            let snapshot = RuntimeStatusSnapshot(
                buildInfo: .current,
                helperState: .running,
                databasePath: liveSnapshot.databasePath,
                isIndexingPaused: liveSnapshot.isIndexingPaused,
                scanRootCount: liveSnapshot.scanRootCount,
                indexedFileCount: liveSnapshot.indexedFileCount
            )
            if wantsJSON {
                return CLIFormatting.encodeJSON(command: "status", payload: snapshot)
            }
            let output = """
                \(SutraIdentity.productName) \(snapshot.buildInfo.version) [\(snapshot.buildInfo.milestone)]
                Helper: \(snapshot.helperState.rawValue)
                Database: \(snapshot.databasePath)
                Indexing paused: \(snapshot.isIndexingPaused ? "yes" : "no")
                Scan roots: \(snapshot.scanRootCount)
                Indexed files: \(snapshot.indexedFileCount)
                """
            return CLIRunResult(exitCode: .success, stdout: output + "\n")
        }

        var rootCount = 0
        var fileCount = 0
        let prefs =
            (try? SutraPreferencesStore(storagePaths: context.storagePaths)
                .load(fileManager: context.fileManager))
            ?? .default

        if context.databaseExists {
            let outcome = await CLIFormatting.withErrorHandling(
                command: "status",
                asJSON: wantsJSON,
                fallbackMessage: "Failed to read runtime status."
            ) {
                let db = try SutraDatabase(
                    databaseURL: context.storagePaths.databaseFileURL,
                    mode: .readOnly
                )
                let counts = try await db.read { conn in
                    (
                        try ScanRootRepository.count(on: conn),
                        try IndexedFileRepository.count(status: .active, on: conn)
                    )
                }
                rootCount = counts.0
                fileCount = counts.1
                return nil
            }
            if let outcome {
                return outcome
            }
        }

        let snapshot = RuntimeStatusSnapshot(
            buildInfo: .current,
            helperState: helperDetail?.state ?? .unavailable,
            databasePath: context.databasePath,
            isIndexingPaused: prefs.isIndexingPaused,
            scanRootCount: rootCount,
            indexedFileCount: fileCount
        )

        if wantsJSON {
            return CLIFormatting.encodeJSON(command: "status", payload: snapshot)
        }

        let output = """
            \(SutraIdentity.productName) \(snapshot.buildInfo.version) [\(snapshot.buildInfo.milestone)]
            Helper: \(snapshot.helperState.rawValue)
            Scan roots: \(snapshot.scanRootCount)
            Indexed files: \(snapshot.indexedFileCount)
            """
        return CLIRunResult(exitCode: .success, stdout: output + "\n")
    }

    static func handleDoctor(
        arguments: [String],
        context: CLICommandContext
    ) async -> CLIRunResult {
        var wantsJSON = false
        var exportPath: String?
        var index = 0
        while index < arguments.count {
            let arg = arguments[index]
            if arg == "--json" {
                wantsJSON = true
                index += 1
            } else if arg == "--export" {
                let nextIndex = index + 1
                guard nextIndex < arguments.count, !arguments[nextIndex].hasPrefix("--") else {
                    return CLIRunResult(
                        exitCode: .invalidArguments,
                        stderr: "Missing destination path for '--export'.\n"
                    )
                }
                exportPath = arguments[nextIndex]
                index += 2
            } else if arg.hasPrefix("--export=") {
                let value = String(arg.dropFirst("--export=".count))
                guard !value.isEmpty else {
                    return CLIRunResult(
                        exitCode: .invalidArguments,
                        stderr: "Missing destination path for '--export='.\n"
                    )
                }
                exportPath = value
                index += 1
            } else {
                return CLIRunResult(
                    exitCode: .invalidArguments,
                    stderr: "Unsupported option(s) for 'doctor': \(arg)\n"
                )
            }
        }

        let helperDetail = await context.helperController?.currentStatus()
        let dbExists = context.databaseExists
        var schemaVersion = 0
        var integrityOK: Bool?
        var ownerOnlyPerms: Bool?
        var snapshot: IndexHealthSnapshot?
        var accessibleRootCount = 0
        var inaccessibleRootPaths: [String] = []
        let visionAvailable = VisionOCRService.isAvailable()
        let afmStatus = RuntimeCapabilityChecker.appleFoundationModelsStatus()

        if dbExists {
            let outcome = await CLIFormatting.withErrorHandling(
                command: "doctor",
                asJSON: wantsJSON,
                fallbackMessage: "Failed to run database diagnostics."
            ) {
                let db = try SutraDatabase(
                    databaseURL: context.storagePaths.databaseFileURL,
                    mode: .readOnly
                )
                schemaVersion = try await db.currentSchemaVersion()
                integrityOK = try await db.verifyIntegrity()
                ownerOnlyPerms = SQLiteConnection.hasOwnerOnlyPermissions(
                    forDatabaseURL: context.storagePaths.databaseFileURL
                )
                let diagnostics = try await db.read { conn in
                    (
                        try IndexDiagnosticsRepository.fetchSnapshot(on: conn),
                        try ScanRootRepository.listAll(on: conn)
                    )
                }
                snapshot = diagnostics.0
                for root in diagnostics.1 {
                    let rootURL = URL(fileURLWithPath: root.path, isDirectory: true)
                    let access = ScanRootValidator.assessAccess(
                        at: rootURL,
                        fileManager: context.fileManager
                    )
                    if access == .accessible {
                        accessibleRootCount += 1
                    } else {
                        inaccessibleRootPaths.append("\(root.path) (\(access.rawValue))")
                    }
                }
                return nil
            }
            if let outcome {
                return outcome
            }
        }

        let statusText =
            if !dbExists {
                "ready-uninitialized"
            } else if integrityOK != true {
                "integrity-warning"
            } else if !inaccessibleRootPaths.isEmpty {
                "root-permissions-warning"
            } else {
                "healthy"
            }

        let report = DoctorReport(
            helperState: helperDetail?.state ?? .unavailable,
            databasePath: context.databasePath,
            databaseExists: dbExists,
            schemaVersion: schemaVersion,
            databaseIntegrityOK: integrityOK,
            databaseOwnerOnlyPermissions: ownerOnlyPerms,
            scanRootCount: snapshot?.scanRootCount ?? 0,
            accessibleRootCount: accessibleRootCount,
            inaccessibleRootPaths: inaccessibleRootPaths,
            activeFileCount: snapshot?.activeFileCount ?? 0,
            extractedContentCount: snapshot?.extractedContentCount ?? 0,
            queuedJobCount: snapshot?.queuedJobCount ?? 0,
            failedJobCount: snapshot?.failedJobCount ?? 0,
            skippedJobCount: snapshot?.skippedJobCount ?? 0,
            visionOCRAvailable: visionAvailable,
            fts5Available: snapshot?.fts5Available ?? false,
            indexedSearchDocumentCount: snapshot?.indexedSearchDocumentCount ?? 0,
            appleFoundationModelsStatus: afmStatus.displayDescription,
            logsDirectoryPath: context.storagePaths.logsDirectory.path(percentEncoded: false),
            status: statusText
        )

        if let exportPath {
            let wantsDirectory = exportPath.hasSuffix("/")
            let expanded = (exportPath as NSString).expandingTildeInPath
            let destinationURL = URL(
                fileURLWithPath: expanded,
                isDirectory: wantsDirectory || expanded.hasSuffix("/")
            )
            let prefs =
                (try? SutraPreferencesStore(storagePaths: context.storagePaths)
                    .load(fileManager: context.fileManager))
                ?? .default
            let redacted = await DiagnosticsExportService.buildRedactedReport(
                storagePaths: context.storagePaths,
                helperState: report.helperState.rawValue,
                accessibleRootCount: accessibleRootCount,
                visionOCRAvailable: visionAvailable,
                appleFoundationModelsStatus: afmStatus.displayDescription,
                preferences: RedactedDiagnosticsReport.PreferencesSummary(
                    onDeviceAIEnabled: prefs.isOnDeviceAIEnabled,
                    appLockEnabled: prefs.isAppLockEnabled,
                    indexingPaused: prefs.isIndexingPaused,
                    menuBarExtraEnabled: prefs.showMenuBarExtra
                )
            )
            do {
                let writtenURL = try DiagnosticsExportService.export(
                    report: redacted,
                    to: destinationURL,
                    fileManager: context.fileManager
                )
                if wantsJSON {
                    return CLIFormatting.encodeJSON(command: "doctor", payload: report)
                }
                let text =
                    formatDoctorText(
                        report: report,
                        helperDetail: helperDetail,
                        afmDescription: afmStatus.displayDescription
                    )
                    + "- Redacted Diagnostics Exported: \(writtenURL.path(percentEncoded: false))\n"
                return CLIRunResult(exitCode: .success, stdout: text)
            } catch {
                return CLIRunResult(
                    exitCode: .generalError,
                    stderr: "Failed to write redacted diagnostics: \(error.localizedDescription)\n"
                )
            }
        }

        if wantsJSON {
            return CLIFormatting.encodeJSON(command: "doctor", payload: report)
        }

        return CLIRunResult(
            exitCode: .success,
            stdout: formatDoctorText(
                report: report,
                helperDetail: helperDetail,
                afmDescription: afmStatus.displayDescription
            )
        )
    }

    private static func formatDoctorText(
        report: DoctorReport,
        helperDetail: HelperStatusDetail?,
        afmDescription: String
    ) -> String {
        let integrityLabel =
            switch report.databaseIntegrityOK {
            case .some(true): "ok"
            case .some(false): "failed"
            case .none: "not-created"
            }
        let fts5Label =
            if !report.databaseExists {
                "not-created"
            } else if report.fts5Available {
                "available (indexed documents: \(report.indexedSearchDocumentCount))"
            } else {
                "missing"
            }
        let rootSummary =
            "\(report.scanRootCount) (accessible: \(report.accessibleRootCount), inaccessible: \(report.inaccessibleRootPaths.count))"
        let helperSuffix = helperDetail.map { " (\($0.statusSummary))" } ?? ""

        let permLabel =
            switch report.databaseOwnerOnlyPermissions {
            case .some(true): "0600 (owner-only)"
            case .some(false): "permissive"
            case .none: "not-created"
            }

        var output = """
            Sutra Doctor (\(report.buildInfo.milestone))
            - Version: \(report.buildInfo.version) (\(report.buildInfo.architecture))
            - IPC Schema: v\(report.ipcContractVersion)
            - Helper State: \(report.helperState.rawValue)\(helperSuffix)
            - Vision OCR: \(report.visionOCRAvailable ? "available" : "unavailable")
            - FTS5 Search: \(fts5Label)
            - Apple Foundation Models: \(afmDescription)
            - Database Path: \(report.databasePath) (exists: \(report.databaseExists ? "yes" : "no"))
            - Schema Version: v\(report.schemaVersion) (integrity: \(integrityLabel), permissions: \(permLabel))
            - Scan Roots: \(rootSummary)
            - Active Files: \(report.activeFileCount) (extracted records: \(report.extractedContentCount))
            - Jobs: queued=\(report.queuedJobCount), failed=\(report.failedJobCount), skipped=\(report.skippedJobCount)
            - Logs Directory: \(report.logsDirectoryPath)
            - Status: \(report.status)
            """
        if !report.inaccessibleRootPaths.isEmpty {
            output +=
                "\n- Inaccessible Roots:\n  "
                + report.inaccessibleRootPaths.joined(separator: "\n  ")
        }
        return output + "\n"
    }
}
