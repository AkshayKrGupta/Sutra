import SutraCore
import SwiftUI

struct ActivityView: View {
    let store: SutraAppStore

    var body: some View {
        List {
            Section("Text & Image Preparation") {
                HStack(spacing: 16) {
                    statLabel("Completed", value: store.completedJobCount)
                    statLabel("Pending", value: store.queuedJobCount)
                    statLabel("Skipped", value: store.skippedJobCount)
                    statLabel("Needs Attention", value: store.failedJobCount)
                    Spacer()
                    if store.failedJobCount > 0 {
                        Button("Retry Failed") {
                            Task {
                                await store.retryFailedJobs()
                            }
                        }
                        .disabled(store.isScanning)
                    }
                }
                .padding(.vertical, 4)

                ForEach(store.failedOrSkippedJobs) { job in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Label(
                                job.status == .failed ? "Failed" : "Skipped",
                                systemImage: job.status == .failed
                                    ? "exclamationmark.triangle" : "minus.circle"
                            )
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(
                                job.status == .failed ? Color.orange : Color.secondary
                            )
                            Spacer()
                            Text("Attempts \(job.attemptCount)/\(job.maxAttempts)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let detail = job.lastErrorDetail {
                            Text(detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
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
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Label(
                                    session.status.rawValue.capitalized,
                                    systemImage: symbol(for: session.status)
                                )
                                .font(.headline)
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
                                "Discovered \(session.discoveredCount) — Added \(session.addedCount), Updated \(session.updatedCount), Moved \(session.movedCount), Missing \(session.deletedCount), Inaccessible \(session.inaccessibleCount)"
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

    @ViewBuilder
    private func statLabel(_ title: String, value: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(value)")
                .font(.headline)
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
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
}
