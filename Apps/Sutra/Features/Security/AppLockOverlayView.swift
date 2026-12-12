import SwiftUI

/// Optional macOS `LocalAuthentication` lock gate (`PID/UI_UX_DESIGN.md` section 9).
///
/// Clearly discloses that App Lock guards the GUI window and does not encrypt the local SQLite database.
struct AppLockOverlayView: View {
    @Bindable var store: SutraAppStore

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .ignoresSafeArea()

            ScrollView {
                SutraSurfaceCard(padding: 24) {
                    VStack(spacing: 14) {
                        SutraWordmarkView(style: .compact)

                        Image(systemName: "lock.shield")
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(SutraTheme.copperAccent)
                            .accessibilityHidden(true)

                        Text("Sutra is Locked")
                            .font(.title2.weight(.semibold))

                        Text(
                            "Unlock with Touch ID or your macOS password to access the Sutra window. Background indexing continues while locked if enabled."
                        )
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 380)

                        if let error = store.appLockError {
                            Label(error, systemImage: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .multilineTextAlignment(.center)
                        }

                        Button {
                            Task { await store.unlockApp() }
                        } label: {
                            Label("Unlock Sutra", systemImage: "touchid")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .accessibilityHint("Authenticates with Touch ID or your macOS password")

                        Text(
                            "Security note: App Lock protects the macOS GUI view only. It does not encrypt the SQLite index or lock the `sutra` CLI."
                        )
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 380)
                    }
                }
                .frame(maxWidth: 460)
                .padding(24)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
