import Foundation
import Observation
import SutraConfiguration
import SutraCore
import SutraFileSystem
import SutraIPC
import SutraPersistence
import SutraProcessing

/// Snapshot describing active scan/extraction progress for Overview, Activity, and MainWindow strips.
struct IndexingProgressState: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case idle
        case discovering
        case preparing
        case paused
        case attention
    }

    let completedCount: Int
    let totalCount: Int
    let pendingCount: Int
    let isScanning: Bool
    let isPaused: Bool
    let failedCount: Int
    let activeRootName: String?

    init(
        completedCount: Int,
        totalCount: Int,
        pendingCount: Int,
        isScanning: Bool,
        isPaused: Bool,
        failedCount: Int = 0,
        activeRootName: String? = nil
    ) {
        self.completedCount = completedCount
        self.totalCount = totalCount
        self.pendingCount = pendingCount
        self.isScanning = isScanning
        self.isPaused = isPaused
        self.failedCount = failedCount
        self.activeRootName = activeRootName
    }

    var phase: Phase {
        if isPaused { return .paused }
        if pendingCount > 0 { return .preparing }
        if isScanning { return .discovering }
        if failedCount > 0 { return .attention }
        return .idle
    }

    var isVisible: Bool {
        isScanning || pendingCount > 0
    }

    var fractionCompleted: Double {
        guard totalCount > 0 else { return 0 }
        return min(1, max(0, Double(completedCount) / Double(totalCount)))
    }

    var statusLine: String {
        if isPaused {
            return pendingCount > 0
                ? "Indexing paused • \(pendingCount) queued"
                : "Indexing paused"
        }
        if pendingCount > 0, totalCount > 0 {
            return "Preparing \(completedCount) / \(totalCount) files…"
        }
        return isScanning ? "Scanning folders for changes…" : ""
    }

    var detailLine: String {
        switch phase {
        case .discovering:
            if let activeRootName {
                return "Discovering files in \(activeRootName)…"
            }
            return "Scanning chosen folders for new or updated files…"
        case .preparing:
            if let activeRootName {
                return
                    "Extracting text and images in \(activeRootName) — already-prepared files are ready to search."
            }
            return
                "Extracting text and images in the background — already-prepared files are ready to search."
        case .paused:
            return pendingCount > 0
                ? "Automatic preparation is paused with \(pendingCount) file(s) remaining."
                : "Automatic preparation is paused."
        case .attention:
            return
                "\(failedCount) file(s) could not be read automatically. Review details in Activity."
        case .idle:
            return ""
        }
    }
}

/// Coordinates folder locations, manual/drop scans, background helper registration, and job retries.
@MainActor
@Observable
final class LocationsCoordinator {
    var roots: [ScanRoot] = []
    var rootMetricsByID: [UUID: RootMetricsSummary] = [:]
    var recentSessions: [ScanSession] = []
    var failedOrSkippedJobs: [ProcessingJob] = []
    var failedJobFiles: [UUID: IndexedFile] = [:]
    var activeFileCount: Int = 0
    var extractedContentCount: Int = 0
    var queuedJobCount: Int = 0
    var runningJobCount: Int = 0
    var retryScheduledJobCount: Int = 0
    var completedJobCount: Int = 0
    var failedJobCount: Int = 0
    var skippedJobCount: Int = 0
    var isScanning: Bool = false

    var pendingJobCount: Int {
        queuedJobCount + runningJobCount + retryScheduledJobCount
    }

    var hasActiveScanSession: Bool {
        recentSessions.first?.status == .running
    }

    var helperStatus = HelperStatusDetail(
        state: .unavailable,
        requiresSystemSettingsApproval: false,
        statusSummary: "Not enabled (foreground fallback active)"
    )
    var isUpdatingHelper: Bool = false

    func progressState(isPaused: Bool) -> IndexingProgressState {
        let pending = pendingJobCount
        let total = completedJobCount + pending
        let activeRootName = roots.first(where: {
            (rootMetricsByID[$0.id]?.pendingJobCount ?? 0) > 0
        })?.displayName
        return IndexingProgressState(
            completedCount: completedJobCount,
            totalCount: total,
            pendingCount: pending,
            isScanning: isScanning || hasActiveScanSession,
            isPaused: isPaused,
            failedCount: failedJobCount,
            activeRootName: activeRootName
        )
    }

    let helperController: any BackgroundHelperControlling
    private let folderPicker: any FolderPickerServicing
    private weak var host: (any AppCoordinatorHost)?

    init(
        helperController: any BackgroundHelperControlling,
        folderPicker: any FolderPickerServicing
    ) {
        self.helperController = helperController
        self.folderPicker = folderPicker
    }

    func attach(host: any AppCoordinatorHost) {
        self.host = host
    }

    func refreshHelperStatus() async {
        helperStatus = await helperController.currentStatus()
    }

    func setBackgroundHelperEnabled(
        _ enabled: Bool,
        preferences: SutraPreferences,
        onSavePreferences: (SutraPreferences) -> Void
    ) async {
        isUpdatingHelper = true
        host?.errorMessage = nil
        host?.statusMessage = nil
        defer { isUpdatingHelper = false }

        do {
            helperStatus = try await helperController.setEnabled(enabled)
            var updated = preferences
            updated.isBackgroundHelperEnabled = enabled
            onSavePreferences(updated)
            host?.statusMessage =
                enabled
                ? "Background helper enabled (\(helperStatus.statusSummary))."
                : "Background helper disabled; local scans run in-process."
        } catch {
            host?.recordError(
                error,
                fallbackCode: .ipcUnavailable,
                fallbackMessage: "Failed to update Background Helper registration."
            )
            helperStatus = await helperController.currentStatus()
        }
    }

    func openLoginItemsSettings() {
        helperController.openLoginItemsSettings()
    }

    func chooseAndAddFolder(isIndexingPaused: Bool) async {
        guard
            let url = folderPicker.chooseDirectory(
                prompt: "Choose Folder",
                message:
                    "Sutra only prepares folders you explicitly choose. Originals stay in place.",
                directoryURL: nil
            )
        else {
            return
        }
        await addAndScanFolder(at: url, isIndexingPaused: isIndexingPaused)
    }

    func reauthorizeRoot(_ root: ScanRoot, isIndexingPaused: Bool) async {
        let initialURL = URL(fileURLWithPath: root.path, isDirectory: true)
        let startDirectory =
            FileManager.default.fileExists(atPath: initialURL.path(percentEncoded: false))
            ? initialURL
            : initialURL.deletingLastPathComponent()
        guard
            let url = folderPicker.chooseDirectory(
                prompt: "Grant Access",
                message: "Select '\(root.displayName)' to restore access and refresh its index.",
                directoryURL: startDirectory
            )
        else {
            return
        }

        await addAndScanFolder(at: url, isIndexingPaused: isIndexingPaused)
        if host?.errorMessage == nil {
            host?.statusMessage = "Updated access and scanned '\(url.lastPathComponent)'."
        }
    }

    func handleDroppedFolderURLs(_ urls: [URL], isIndexingPaused: Bool) async {
        let directories = urls.filter { url in
            guard url.isFileURL else { return false }
            let isDir = try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory
            return isDir == true
        }
        guard !directories.isEmpty else {
            host?.errorMessage = "Only folders can be dropped into Locations."
            return
        }
        for directory in directories {
            await addAndScanFolder(at: directory, isIndexingPaused: isIndexingPaused)
        }
        if host?.errorMessage == nil {
            host?.statusMessage =
                directories.count == 1
                ? "Added and scanned '\(directories[0].lastPathComponent)'."
                : "Added and scanned \(directories.count) dropped folders."
        }
    }

    func addAndScanFolder(at url: URL, isIndexingPaused: Bool) async {
        guard let host else { return }
        let storagePaths = host.storagePaths
        await performScanningOperation(
            fallbackMessage: "Failed to add or scan the selected folder."
        ) {
            let folderPath = url.path(percentEncoded: false)
            let addResponse = try await helperController.client.sendWithFallback(
                .addScanRoot(path: folderPath)
            ) { @Sendable in
                let root = try await AppDatabaseSupport.withWriterDatabase(
                    storagePaths: storagePaths
                ) { db in
                    let service = FolderScanService(database: db, storagePaths: storagePaths)
                    let bookmark = ScanRootValidator.createBookmarkData(for: url)
                    return try await service.addRoot(at: url, bookmarkData: bookmark)
                }
                return .scanRoots([root])
            }

            guard case .scanRoots(let addedRoots) = addResponse, let root = addedRoots.first else {
                throw SutraError(
                    code: .internalFailure,
                    userMessage: "Unexpected helper response while adding folder location."
                )
            }

            let rootID = root.id
            _ = try await helperController.client.sendWithFallback(.startScan(rootID: rootID)) {
                @Sendable in
                try await Self.performLocalScan(
                    storagePaths: storagePaths,
                    isIndexingPaused: isIndexingPaused,
                    rootID: rootID
                )
            }
        }
    }

    func scanRoot(id: UUID, isIndexingPaused: Bool) async {
        guard let host else { return }
        let storagePaths = host.storagePaths
        await performScanningOperation(fallbackMessage: "Folder scan failed.") {
            _ = try await helperController.client.sendWithFallback(.startScan(rootID: id)) {
                @Sendable in
                try await Self.performLocalScan(
                    storagePaths: storagePaths,
                    isIndexingPaused: isIndexingPaused,
                    rootID: id
                )
            }
        }
    }

    func scanAllRoots(isIndexingPaused: Bool) async {
        guard let host else { return }
        let storagePaths = host.storagePaths
        await performScanningOperation(fallbackMessage: "Scan failed.") {
            _ = try await helperController.client.sendWithFallback(.startScan(rootID: nil)) {
                @Sendable in
                try await Self.performLocalScan(
                    storagePaths: storagePaths,
                    isIndexingPaused: isIndexingPaused,
                    rootID: nil
                )
            }
        }
    }

    func retryFailedJobs(isIndexingPaused: Bool) async {
        guard let host else { return }
        let storagePaths = host.storagePaths
        await performScanningOperation(fallbackMessage: "Retry failed.") {
            _ = try await helperController.client.sendWithFallback(.retryFailedJobs) {
                @Sendable in
                try await AppDatabaseSupport.withWriterDatabase(storagePaths: storagePaths) { db in
                    _ = try await db.write { conn in
                        try ProcessingJobRepository.resetFailedJobs(on: conn)
                    }
                    if !isIndexingPaused {
                        let worker = ExtractionJobWorker(database: db)
                        _ = try await worker.processPendingJobs()
                    }
                }
                return .acknowledged(contractVersion: IPCContractVersion.current)
            }
            host.statusMessage = "Retried queued and failed extraction jobs."
        }
    }

    func removeRoot(id: UUID, onRemovedSelectedRoot: (UUID) -> Void) async {
        guard let host else { return }
        let storagePaths = host.storagePaths
        host.errorMessage = nil
        do {
            _ = try await helperController.client.sendWithFallback(.removeScanRoot(rootID: id)) {
                @Sendable in
                try await AppDatabaseSupport.withWriterDatabase(storagePaths: storagePaths) { db in
                    let service = FolderScanService(database: db, storagePaths: storagePaths)
                    try await service.removeRoot(id: id)
                }
                return .acknowledged(contractVersion: IPCContractVersion.current)
            }
            onRemovedSelectedRoot(id)
            if let db = try AppDatabaseSupport.openReadOnlyIfPresent(storagePaths: storagePaths) {
                try await host.refreshAllState(using: db)
            } else {
                host.clearLoadedState()
            }
        } catch {
            host.recordError(
                error,
                fallbackCode: .databaseFailure,
                fallbackMessage: "Failed to remove folder location."
            )
        }
    }

    func updateExclusionPatterns(rootID: UUID, patterns: [String]) async {
        guard let host else { return }
        let storagePaths = host.storagePaths
        let normalized = ScanRootExclusionMatcher.normalizePatterns(patterns)
        host.errorMessage = nil
        do {
            _ = try await helperController.client.sendWithFallback(
                .updateRootExclusions(rootID: rootID, patterns: normalized)
            ) { @Sendable in
                let result = try await AppDatabaseSupport.withWriterDatabase(
                    storagePaths: storagePaths
                ) { db in
                    try await FolderScanService(database: db, storagePaths: storagePaths)
                        .updateExclusionPatterns(rootID: rootID, patterns: normalized)
                }
                return .scanRoots([result.root])
            }
            host.statusMessage = "Updated exclusion rules (\(normalized.count) patterns)."
            await host.refreshFromDatabase(
                fallbackMessage: "Failed to refresh locations after updating exclusions."
            )
        } catch {
            host.recordError(
                error,
                fallbackCode: .databaseFailure,
                fallbackMessage: "Failed to update folder exclusion rules."
            )
        }
    }

    func applySnapshot(
        health: IndexHealthSnapshot,
        roots: [ScanRoot],
        rootMetricsByID: [UUID: RootMetricsSummary],
        issues: [ProcessingJob],
        issueFiles: [UUID: IndexedFile],
        sessions: [ScanSession]
    ) {
        self.activeFileCount = health.activeFileCount
        self.extractedContentCount = health.extractedContentCount
        self.queuedJobCount = health.queuedJobCount
        self.runningJobCount = health.runningJobCount
        self.retryScheduledJobCount = health.retryScheduledJobCount
        self.completedJobCount = health.completedJobCount
        self.failedJobCount = health.failedJobCount
        self.skippedJobCount = health.skippedJobCount
        self.roots = roots
        self.rootMetricsByID = rootMetricsByID
        self.failedOrSkippedJobs = issues
        self.failedJobFiles = issueFiles
        self.recentSessions = sessions
    }

    func clear() {
        activeFileCount = 0
        extractedContentCount = 0
        queuedJobCount = 0
        runningJobCount = 0
        retryScheduledJobCount = 0
        completedJobCount = 0
        failedJobCount = 0
        skippedJobCount = 0
        roots = []
        rootMetricsByID = [:]
        failedOrSkippedJobs = []
        failedJobFiles = [:]
        recentSessions = []
    }

    private func performScanningOperation(
        fallbackMessage: String,
        operation: () async throws -> Void
    ) async {
        guard let host else { return }
        host.errorMessage = nil
        isScanning = true
        defer { isScanning = false }

        do {
            try await operation()
            if let db = try AppDatabaseSupport.openReadOnlyIfPresent(
                storagePaths: host.storagePaths)
            {
                try await host.refreshAllState(using: db)
            } else {
                host.clearLoadedState()
            }
        } catch {
            host.recordError(
                error,
                fallbackCode: .databaseFailure,
                fallbackMessage: fallbackMessage
            )
        }
    }

    nonisolated private static func performLocalScan(
        storagePaths: SutraStoragePaths,
        isIndexingPaused: Bool,
        rootID: UUID?
    ) async throws -> IPCResponse {
        let sessions = try await AppDatabaseSupport.withWriterDatabase(storagePaths: storagePaths) {
            db in
            let service = FolderScanService(database: db, storagePaths: storagePaths)
            let scanSessions: [ScanSession] =
                if let rootID {
                    [try await service.scanRoot(id: rootID, triggerKind: .manual)]
                } else {
                    try await service.scanAllActiveRoots(triggerKind: .manual)
                }
            if !isIndexingPaused {
                let worker = ExtractionJobWorker(database: db)
                _ = try await worker.processPendingJobs()
            }
            return scanSessions
        }
        return .activity(sessions)
    }
}
