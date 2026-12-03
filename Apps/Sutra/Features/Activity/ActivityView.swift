import SutraCore
import SwiftUI

struct ActivityView: View {
    let store: SutraAppStore

    var body: some View {
        List {
            Section("Text & Image Preparation") {
                HStack(spacing: 12) {
                    statTile("Completed", value: store.completedJobCount, tint: .green)
                    statTile("Pending", value: store.queuedJobCount, tint: SutraTheme.copperAccent)
                    statTile("Skipped", value: store.skippedJobCount, tint: .secondary)
                    statTile("Needs Attention", value: store.failedJobCount, tint: .orange)
                    Spacer()
                    if store.failedJobCount > 0 {
                        Button("Retry Failed") {
                            Task {
                                await store.retryFailedJobs()
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(store.isScanning)
                    }
                }
                .padding(.vertical, 6)

                ForEach(store.failedOrSkippedJobs) { job in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            SutraBadgePill(
                                text: job.status == .failed ? "Failed" : "Skipped",
                                symbolName: job.status == .failed
                                    ? "exclamationmark.triangle" : "minus.circle",
                                tint: job.status == .failed ? .orange : .secondary
                            )
                            Spacer()
                            Text("Attempts \(job.attemptCount)/\(job.maxAttempts)")
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        if let detail = job.lastErrorDetail {
                            Text(detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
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
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                SutraBadgePill(
                                    text: session.status.rawValue.capitalized,
                                    symbolName: symbol(for: session.status),
                                    tint: tint(for: session.status)
                                )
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
    private func statTile(_ title: String, value: Int, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(value)")
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(value > 0 ? tint : .primary)
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(SutraTheme.cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(SutraTheme.hairlineBorder, lineWidth: 1)
        )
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
