import Foundation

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
