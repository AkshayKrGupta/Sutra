import Foundation
import SutraCore

/// Privacy-redacted diagnostic snapshot suitable for support/troubleshooting export (`TECHNICAL_DESIGN.md` §14).
///
/// Strictly excludes file paths, filenames, folder names, search queries, tag names, and extracted document text.
public struct RedactedDiagnosticsReport: Sendable, Codable, Equatable {
    public struct SystemInfo: Sendable, Codable, Equatable {
        public let macOSVersion: String
        public let architecture: String
        public let physicalMemoryGB: Int
        public let processorCount: Int

        public init(
            macOSVersion: String,
            architecture: String,
            physicalMemoryGB: Int,
            processorCount: Int
        ) {
            self.macOSVersion = macOSVersion
            self.architecture = architecture
            self.physicalMemoryGB = physicalMemoryGB
            self.processorCount = processorCount
        }
    }

    public struct AppStateSummary: Sendable, Codable, Equatable {
        public let productName: String
        public let version: String
        public let milestone: String
        public let databaseExists: Bool
        public let schemaVersion: Int
        public let databaseIntegrityOK: Bool?
        public let databaseOwnerOnlyPermissions: Bool?
        public let helperState: String

        public init(
            productName: String = SutraIdentity.productName,
            version: String,
            milestone: String,
            databaseExists: Bool,
            schemaVersion: Int,
            databaseIntegrityOK: Bool?,
            databaseOwnerOnlyPermissions: Bool?,
            helperState: String
        ) {
            self.productName = productName
            self.version = version
            self.milestone = milestone
            self.databaseExists = databaseExists
            self.schemaVersion = schemaVersion
            self.databaseIntegrityOK = databaseIntegrityOK
            self.databaseOwnerOnlyPermissions = databaseOwnerOnlyPermissions
            self.helperState = helperState
        }
    }

    public struct RootSummary: Sendable, Codable, Equatable {
        public let totalRoots: Int
        public let accessibleRoots: Int
        public let inaccessibleRoots: Int

        public init(totalRoots: Int, accessibleRoots: Int, inaccessibleRoots: Int) {
            self.totalRoots = totalRoots
            self.accessibleRoots = accessibleRoots
            self.inaccessibleRoots = inaccessibleRoots
        }
    }

    public struct IndexCounts: Sendable, Codable, Equatable {
        public let activeFiles: Int
        public let extractedContents: Int
        public let queuedJobs: Int
        public let runningJobs: Int
        public let completedJobs: Int
        public let retryScheduledJobs: Int
        public let failedJobs: Int
        public let skippedJobs: Int
        public let fts5Available: Bool
        public let indexedSearchDocuments: Int

        public init(
            activeFiles: Int,
            extractedContents: Int,
            queuedJobs: Int,
            runningJobs: Int,
            completedJobs: Int,
            retryScheduledJobs: Int,
            failedJobs: Int,
            skippedJobs: Int,
            fts5Available: Bool,
            indexedSearchDocuments: Int
        ) {
            self.activeFiles = activeFiles
            self.extractedContents = extractedContents
            self.queuedJobs = queuedJobs
            self.runningJobs = runningJobs
            self.completedJobs = completedJobs
            self.retryScheduledJobs = retryScheduledJobs
            self.failedJobs = failedJobs
            self.skippedJobs = skippedJobs
            self.fts5Available = fts5Available
            self.indexedSearchDocuments = indexedSearchDocuments
        }
    }

    public struct CapabilitiesSummary: Sendable, Codable, Equatable {
        public let visionOCRAvailable: Bool?
        public let appleFoundationModelsStatus: String

        public init(visionOCRAvailable: Bool?, appleFoundationModelsStatus: String) {
            self.visionOCRAvailable = visionOCRAvailable
            self.appleFoundationModelsStatus = appleFoundationModelsStatus
        }
    }

    public struct PreferencesSummary: Sendable, Codable, Equatable {
        public let onDeviceAIEnabled: Bool
        public let appLockEnabled: Bool
        public let indexingPaused: Bool
        public let menuBarExtraEnabled: Bool

        public init(
            onDeviceAIEnabled: Bool = false,
            appLockEnabled: Bool = false,
            indexingPaused: Bool = false,
            menuBarExtraEnabled: Bool = true
        ) {
            self.onDeviceAIEnabled = onDeviceAIEnabled
            self.appLockEnabled = appLockEnabled
            self.indexingPaused = indexingPaused
            self.menuBarExtraEnabled = menuBarExtraEnabled
        }
    }

    public struct RedactedJobIssue: Sendable, Codable, Equatable {
        public let jobType: String
        public let status: String
        public let attemptCount: Int
        public let errorCode: String
        public let updatedAt: Date

        public init(
            jobType: String,
            status: String,
            attemptCount: Int,
            errorCode: String,
            updatedAt: Date
        ) {
            self.jobType = jobType
            self.status = status
            self.attemptCount = attemptCount
            self.errorCode = errorCode
            self.updatedAt = updatedAt
        }
    }

    public let generatedAt: Date
    public let redactionPolicy: String
    public let system: SystemInfo
    public let app: AppStateSummary
    public let roots: RootSummary
    public let indexCounts: IndexCounts
    public let capabilities: CapabilitiesSummary
    public let preferences: PreferencesSummary
    public let recentJobErrorCodes: [RedactedJobIssue]

    public init(
        generatedAt: Date,
        redactionPolicy: String = "strict-no-paths-filenames-queries-or-content",
        system: SystemInfo,
        app: AppStateSummary,
        roots: RootSummary,
        indexCounts: IndexCounts,
        capabilities: CapabilitiesSummary,
        preferences: PreferencesSummary,
        recentJobErrorCodes: [RedactedJobIssue]
    ) {
        self.generatedAt = generatedAt
        self.redactionPolicy = redactionPolicy
        self.system = system
        self.app = app
        self.roots = roots
        self.indexCounts = indexCounts
        self.capabilities = capabilities
        self.preferences = preferences
        self.recentJobErrorCodes = recentJobErrorCodes
    }
}

/// Builds and serializes redacted diagnostic bundles for CLI and GUI troubleshooting exports.
public enum DiagnosticsExportService {
    public static func buildRedactedReport(
        storagePaths: SutraStoragePaths,
        helperState: String,
        accessibleRootCount: Int? = nil,
        visionOCRAvailable: Bool? = nil,
        appleFoundationModelsStatus: String = "unknown",
        preferences: RedactedDiagnosticsReport.PreferencesSummary = .init(),
        now: Date = Date()
    ) async -> RedactedDiagnosticsReport {
        let buildInfo = SutraBuildInfo.current
        let processInfo = ProcessInfo.processInfo
        let systemInfo = RedactedDiagnosticsReport.SystemInfo(
            macOSVersion: processInfo.operatingSystemVersionString,
            architecture: buildInfo.architecture,
            physicalMemoryGB: Int(processInfo.physicalMemory / (1024 * 1024 * 1024)),
            processorCount: processInfo.processorCount
        )

        let dbURL = storagePaths.databaseFileURL
        let dbExists = FileManager.default.fileExists(atPath: dbURL.path(percentEncoded: false))

        var schemaVersion = 0
        var integrityOK: Bool?
        var ownerOnlyPerms: Bool?
        var snapshot: IndexHealthSnapshot?
        var measuredAccessibleRoots = 0
        var issues: [RedactedDiagnosticsReport.RedactedJobIssue] = []

        if dbExists, let db = try? SutraDatabase(databaseURL: dbURL, mode: .readOnly) {
            schemaVersion = (try? await db.currentSchemaVersion()) ?? 0
            integrityOK = try? await db.verifyIntegrity()
            ownerOnlyPerms = SQLiteConnection.hasOwnerOnlyPermissions(forDatabaseURL: dbURL)

            if let loaded = try? await db.read({ conn in
                let health = try IndexDiagnosticsRepository.fetchSnapshot(on: conn)
                let roots = try ScanRootRepository.listAll(on: conn)
                let jobs = try ProcessingJobRepository.listJobs(
                    statuses: [.failed, .retryScheduled, .skipped],
                    limit: 25,
                    on: conn
                )
                return (health, roots, jobs)
            }) {
                snapshot = loaded.0
                if let accessibleRootCount {
                    measuredAccessibleRoots = max(0, min(accessibleRootCount, loaded.1.count))
                } else {
                    measuredAccessibleRoots =
                        loaded.1.filter { root in
                            FileManager.default.isReadableFile(atPath: root.path)
                        }.count
                }
                issues = loaded.2.map { job in
                    RedactedDiagnosticsReport.RedactedJobIssue(
                        jobType: job.jobType.rawValue,
                        status: job.status.rawValue,
                        attemptCount: job.attemptCount,
                        errorCode: sanitizeErrorCode(job.lastErrorCode),
                        updatedAt: job.updatedAt
                    )
                }
            }
        }

        let totalRoots = snapshot?.scanRootCount ?? 0
        let finalAccessible = min(measuredAccessibleRoots, totalRoots)
        let rootSummary = RedactedDiagnosticsReport.RootSummary(
            totalRoots: totalRoots,
            accessibleRoots: finalAccessible,
            inaccessibleRoots: max(0, totalRoots - finalAccessible)
        )

        let counts = RedactedDiagnosticsReport.IndexCounts(
            activeFiles: snapshot?.activeFileCount ?? 0,
            extractedContents: snapshot?.extractedContentCount ?? 0,
            queuedJobs: snapshot?.queuedJobCount ?? 0,
            runningJobs: snapshot?.runningJobCount ?? 0,
            completedJobs: snapshot?.completedJobCount ?? 0,
            retryScheduledJobs: snapshot?.retryScheduledJobCount ?? 0,
            failedJobs: snapshot?.failedJobCount ?? 0,
            skippedJobs: snapshot?.skippedJobCount ?? 0,
            fts5Available: snapshot?.fts5Available ?? false,
            indexedSearchDocuments: snapshot?.indexedSearchDocumentCount ?? 0
        )

        return RedactedDiagnosticsReport(
            generatedAt: now,
            system: systemInfo,
            app: RedactedDiagnosticsReport.AppStateSummary(
                version: buildInfo.version,
                milestone: buildInfo.milestone,
                databaseExists: dbExists,
                schemaVersion: schemaVersion,
                databaseIntegrityOK: integrityOK,
                databaseOwnerOnlyPermissions: ownerOnlyPerms,
                helperState: helperState
            ),
            roots: rootSummary,
            indexCounts: counts,
            capabilities: RedactedDiagnosticsReport.CapabilitiesSummary(
                visionOCRAvailable: visionOCRAvailable,
                appleFoundationModelsStatus: appleFoundationModelsStatus
            ),
            preferences: preferences,
            recentJobErrorCodes: issues
        )
    }

    public static func encodePrettyJSON(_ report: RedactedDiagnosticsReport) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(report)
    }

    @discardableResult
    public static func export(
        report: RedactedDiagnosticsReport,
        to destinationURL: URL,
        fileManager: FileManager = .default
    ) throws -> URL {
        let data = try encodePrettyJSON(report)
        var isDirectory: ObjCBool = false
        let resolvedURL: URL
        if fileManager.fileExists(
            atPath: destinationURL.path(percentEncoded: false), isDirectory: &isDirectory
        ),
            isDirectory.boolValue
        {
            resolvedURL = destinationURL.appending(path: "sutra-diagnostics-redacted.json")
        } else if destinationURL.hasDirectoryPath {
            try fileManager.createDirectory(
                at: destinationURL, withIntermediateDirectories: true)
            resolvedURL = destinationURL.appending(path: "sutra-diagnostics-redacted.json")
        } else {
            let parent = destinationURL.deletingLastPathComponent()
            if !fileManager.fileExists(atPath: parent.path(percentEncoded: false)) {
                try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
            }
            resolvedURL = destinationURL
        }

        try data.write(to: resolvedURL, options: [.atomic])
        try? fileManager.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: resolvedURL.path(percentEncoded: false)
        )
        return resolvedURL
    }

    private static func sanitizeErrorCode(_ raw: String?) -> String {
        guard let raw else { return "none" }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "none" }
        guard let firstToken = trimmed.split(whereSeparator: \.isWhitespace).first else {
            return "none"
        }
        let tokenString = String(firstToken)
        if tokenString.contains("/") || tokenString.contains("\\") || tokenString.contains(":") {
            return "redacted_error"
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        let cleaned = String(tokenString.unicodeScalars.filter { allowed.contains($0) })
        return cleaned.isEmpty ? "redacted_error" : cleaned
    }
}
