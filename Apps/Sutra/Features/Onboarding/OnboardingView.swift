import SutraConfiguration
import SutraCore
import SwiftUI

/// Lightweight, skippable first-run guide aligned with `PID/UI_UX_DESIGN.md` section 8.
struct OnboardingView: View {
    @Bindable var store: SutraAppStore
    let onSelectShortcut: (SearchShortcut?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center) {
                SutraWordmarkView(style: .compact)
                Spacer()
                SutraBadgePill(
                    text: "Local Only",
                    symbolName: "lock.shield",
                    tint: SutraTheme.copperAccent
                )
            }

            Divider()

            VStack(alignment: .leading, spacing: 12) {
                SutraSurfaceCard(padding: 12) {
                    onboardingPoint(
                        symbol: "lock.shield",
                        title: "Private & Explicit Scope",
                        detail:
                            "Sutra only prepares folders you explicitly add. Original files remain in place, and nothing is uploaded."
                    )
                }

                SutraSurfaceCard(padding: 12) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "folder.badge.plus")
                            .foregroundStyle(SutraTheme.copperAccent)
                            .frame(width: 22)
                            .accessibilityHidden(true)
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
                        Spacer()
                    }
                }

                SutraSurfaceCard(padding: 12) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "command")
                            .foregroundStyle(SutraTheme.copperAccent)
                            .frame(width: 22)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 6) {
                            Text("2. Floating Search Shortcut (Optional)")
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
                        Spacer()
                    }
                }

                SutraSurfaceCard(padding: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            Image(systemName: store.preferences.appearanceMode.symbolName)
                                .foregroundStyle(SutraTheme.copperAccent)
                                .frame(width: 22)
                                .accessibilityHidden(true)
                            Text("3. Appearance")
                                .font(.headline)
                            Spacer()
                            Picker(
                                "Appearance",
                                selection: Binding(
                                    get: { store.preferences.appearanceMode },
                                    set: { store.updateAppearanceMode($0) }
                                )
                            ) {
                                ForEach(AppAppearanceMode.allCases) { mode in
                                    Text(mode.displayName).tag(mode)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .frame(width: 210)
                        }
                    }
                }

                let afmStatus = RuntimeCapabilityChecker.appleFoundationModelsStatus()
                SutraSurfaceCard(padding: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        onboardingPoint(
                            symbol: "cpu",
                            title: "4. Optional Enhancements",
                            detail:
                                "Apple Foundation Models: \(afmStatus.displayDescription). Search, duplicates, and OCR remain complete without them."
                        )

                        Toggle(
                            "Keep Sutra Ready in Background (LaunchAgent)",
                            isOn: Binding(
                                get: {
                                    store.helperStatus.state != .unavailable
                                        && store.helperStatus.state != .error
                                },
                                set: { newValue in
                                    Task { await store.setBackgroundHelperEnabled(newValue) }
                                }
                            )
                        )
                        .font(.caption)
                        .disabled(store.isUpdatingHelper)

                        if afmStatus == .available {
                            Toggle(
                                "Enable On-Device AI Category Insights",
                                isOn: Binding(
                                    get: { store.preferences.isOnDeviceAIEnabled },
                                    set: { store.setOnDeviceAIEnabled($0) }
                                )
                            )
                            .font(.caption)
                        }

                        Toggle(
                            "Enable App Lock (Touch ID / macOS Password)",
                            isOn: Binding(
                                get: { store.preferences.isAppLockEnabled },
                                set: { store.setAppLockEnabled($0) }
                            )
                        )
                        .font(.caption)
                    }
                }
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
        .frame(width: 560)
    }

    @ViewBuilder
    private func onboardingPoint(symbol: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(SutraTheme.copperAccent)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .accessibilityElement(children: .combine)
    }
}
