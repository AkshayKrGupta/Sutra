import SutraCore
import SwiftUI

struct ActivityView: View {
    let store: SutraAppStore

    var body: some View {
        List {
            Section("Preparing Files for Search") {
                let progress = store.indexingProgress
                if progress.isVisible || progress.isPaused {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            Text(progress.statusLine)
                                .font(.callout.weight(.medium))
                            Spacer()
                            Button(progress.isPaused ? "Resume Indexing" : "Pause Indexing") {
                                Task {
                                    await store.setIndexingPaused(!progress.isPaused)
                                }
                            }
                            .controlSize(.small)
                        }
                        if progress.totalCount > 0 {
                            ProgressView(value: progress.fractionCompleted)
                                .tint(SutraTheme.copperAccent)
                        } else {
                            ProgressView()
                                .controlSize(.small)
                        }
                    }
                    .padding(.vertical, 4)
                }

                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 125), spacing: 10)],
                    spacing: 10
                ) {
                    SutraMetricCard(
                        title: "Completed",
                        value: "\(store.completedJobCount)",
                        tint: .green
                    )
                    SutraMetricCard(
                        title: "Pending",
                        value: "\(store.pendingJobCount)",
                        tint: SutraTheme.copperAccent
                    )
                    SutraMetricCard(
                        title: "Skipped",
                        value: "\(store.skippedJobCount)",
                        tint: .secondary
                    )
                    SutraMetricCard(
                        title: "Needs Attention",
                        value: "\(store.failedJobCount)",
                        tint: store.failedJobCount > 0 ? .orange : .secondary
                    )
                }
                .padding(.vertical, 6)

                if store.failedJobCount > 0 {
                    HStack {
                        Text(
                            "\(store.failedJobCount) file(s) could not be extracted automatically."
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        Spacer()
                        Button("Retry Failed") {
                            Task {
                                await store.retryFailedJobs()
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(store.isScanning)
                    }
                    .padding(.vertical, 4)
                }

                ForEach(store.failedOrSkippedJobs) { job in
                    let file = store.failedJobFiles[job.fileID]
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            SutraBadgePill(
                                text: job.status == .failed ? "Failed" : "Skipped",
                                symbolName: job.status == .failed
                                    ? "exclamationmark.triangle" : "minus.circle",
                                tint: job.status == .failed ? .orange : .secondary
                            )
                            if let file {
                                Text(file.filename)
                                    .fontWeight(.medium)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if job.attemptCount > 1 {
                                Text("\(job.attemptCount) tries")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                    .help("Attempts \(job.attemptCount) of \(job.maxAttempts)")
                            }
                        }
                        if let file {
                            HStack(spacing: 8) {
                                Text(file.path)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                Button("Inspect") {
                                    Task {
                                        await store.inspectFileInSearch(id: file.id)
                                    }
                                }
                                .controlSize(.mini)
                                Button("Finder") {
                                    _ = store.revealInFinder(path: file.path)
                                }
                                .controlSize(.mini)
                            }
                        }
                        if let friendly = friendlyJobDetail(for: job) {
                            Text(friendly)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .help(job.lastErrorDetail ?? friendly)
                        }
                    }
                    .padding(.vertical, 3)
                }
            }

            Section("Folder Scans") {
                if store.recentSessions.isEmpty {
                    Text(
                        "Scan sessions appear here after you add and scan a folder location."
                    )
                    .foregroundStyle(.secondary)
                } else {
                    ForEach(store.recentSessions) { session in
                        let locationName =
                            session.rootID.flatMap { rootID in
                                store.roots.first(where: { $0.id == rootID })?.displayName
                            } ?? "All Locations"
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                SutraBadgePill(
                                    text: session.status == .running
                                        ? "In Progress" : session.status.rawValue.capitalized,
                                    symbolName: symbol(for: session.status),
                                    tint: tint(for: session.status)
                                )
                                Text(locationName)
                                    .font(.callout.weight(.medium))
                                Spacer()
                                Text(
                                    session.startedAt.formatted(
                                        date: .abbreviated,
                                        time: .shortened
                                    )
                                )
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                            Text(
                                session.status == .running
                                    ? "Scanning folder contents…"
                                    : "Discovered \(session.discoveredCount) — Added \(session.addedCount), Updated \(session.updatedCount), Moved \(session.movedCount), Missing \(session.deletedCount), Inaccessible \(session.inaccessibleCount)"
                            )
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            if let error = session.errorSummary {
                                Text(error)
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .navigationTitle("Activity")
    }

    private func friendlyJobDetail(for job: ProcessingJob) -> String? {
        guard let raw = job.lastErrorDetail?.trimmingCharacters(in: .whitespacesAndNewlines),
            !raw.isEmpty
        else {
            return nil
        }
        let lower = raw.lowercased()
        if lower.contains("encrypt") || lower.contains("password") {
            return "Password-protected file — only filename and metadata are searchable."
        }
        if lower.contains("permission") || lower.contains("denied")
            || lower.contains("not readable")
        {
            return "Read access was blocked — re-grant folder access in Locations."
        }
        if lower.contains("changed or removed") || lower.contains("missing")
            || lower.contains("does not exist")
        {
            return "File moved or changed before reading finished."
        }
        if lower.contains("unsupported") || lower.contains("no extractor") {
            return "File format isn't supported for text reading (searchable by filename)."
        }
        if lower.contains("size") || lower.contains("limit") || lower.contains("too large") {
            return "Skipped because the file exceeds the safe text-extraction size limit."
        }
        return raw
    }

    private func symbol(for status: ScanSessionStatus) -> String {
        switch status {
        case .running:
            return "arrow.trianglehead.2.clockwise"
        case .completed:
            return "checkmark.circle"
        case .failed:
            return "exclamationmark.triangle"
        case .interrupted:
            return "pause.circle"
        case .cancelled:
            return "xmark.circle"
        }
    }

    private func tint(for status: ScanSessionStatus) -> Color {
        switch status {
        case .running:
            return SutraTheme.copperAccent
        case .completed:
            return .green
        case .failed:
            return .orange
        case .interrupted, .cancelled:
            return .secondary
        }
    }
}
