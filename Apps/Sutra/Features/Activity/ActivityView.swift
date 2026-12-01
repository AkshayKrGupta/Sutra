import SutraCore
import SwiftUI

struct ActivityView: View {
    let store: SutraAppStore

    var body: some View {
        Group {
            if store.recentSessions.isEmpty {
                ContentUnavailableView(
                    "No Background Activity Yet",
                    systemImage: "clock.arrow.circlepath",
                    description: Text(
                        "Scan sessions appear here after you add and scan a folder location."
                    )
                )
            } else {
                List(store.recentSessions) { session in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Label(
                                session.status.rawValue.capitalized,
                                systemImage: symbol(for: session.status)
                            )
                            .font(.headline)
                            Spacer()
                            Text(
                                session.startedAt.formatted(date: .abbreviated, time: .shortened)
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
        .navigationTitle("Activity")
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
