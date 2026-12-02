import SutraConfiguration
import SutraCore
import SwiftUI

/// Lightweight, skippable first-run guide aligned with `PID/UI_UX_DESIGN.md` section 8.
struct OnboardingView: View {
    @Bindable var store: SutraAppStore
    let onSelectShortcut: (SearchShortcut?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "link.circle.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Welcome to \(SutraIdentity.productName)")
                        .font(.title2.weight(.semibold))
                    Text(SutraIdentity.tagline)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 12) {
                onboardingPoint(
                    symbol: "lock.shield",
                    title: "Private & Explicit Scope",
                    detail:
                        "Sutra only prepares folders you explicitly add. Original files remain in place, and nothing is uploaded."
                )

                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "folder.badge.plus")
                        .foregroundStyle(.tint)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("1. Choose Your First Folder")
                            .font(.headline)
                        Text(
                            store.roots.isEmpty
                                ? "Pick a folder such as Downloads or Documents to index filenames, document text, and OCR pages."
                                : "\(store.roots.count) folder location(s) added."
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)

                        Button("Choose Folder…") {
                            Task { await store.chooseAndAddFolder() }
                        }
                        .disabled(store.isScanning)
                    }
                }

                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "command")
                        .foregroundStyle(.tint)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("2. Optional Floating Search Shortcut")
                            .font(.headline)
                        Text(
                            store.preferences.searchShortcut.map {
                                "Active shortcut: \($0.displayString)"
                            }
                                ?? "Optionally pick a global shortcut now or configure one anytime in Settings."
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)

                        HStack(spacing: 8) {
                            ForEach(SearchShortcut.presets, id: \.displayString) { preset in
                                Button(preset.displayString) {
                                    onSelectShortcut(preset)
                                }
                                .controlSize(.small)
                            }
                        }
                    }
                }

                let afmStatus = RuntimeCapabilityChecker.appleFoundationModelsStatus()
                onboardingPoint(
                    symbol: "cpu",
                    title: "On-Device Intelligence (Optional)",
                    detail:
                        "Apple Foundation Models: \(afmStatus.displayDescription). Core search and OCR work fully without it."
                )
            }

            Divider()

            HStack {
                Button("Skip for Now") {
                    store.skipOnboarding()
                }
                Spacer()
                Button("Get Started") {
                    store.completeOnboarding()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(22)
        .frame(width: 520)
    }

    @ViewBuilder
    private func onboardingPoint(symbol: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(.tint)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
