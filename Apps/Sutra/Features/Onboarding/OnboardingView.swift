import SutraConfiguration
import SutraCore
import SwiftUI

/// Guided 4-step first-run onboarding wizard aligned with `PID/UI_UX_DESIGN.md` section 8.
struct OnboardingView: View {
    enum Step: Int, CaseIterable, Identifiable {
        case welcome = 0
        case folders = 1
        case shortcut = 2
        case enhancements = 3

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .welcome: "Welcome & Privacy"
            case .folders: "Choose Folders"
            case .shortcut: "Quick Search Shortcut"
            case .enhancements: "Optional AI, Helper & Lock"
            }
        }
    }

    @Bindable var store: SutraAppStore
    let onSelectShortcut: (SearchShortcut?) -> Void
    @State private var currentStep: Step = .welcome

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center) {
                SutraWordmarkView(style: .compact)
                Spacer()
                SutraBadgePill(
                    text: "Step \(currentStep.rawValue + 1) of \(Step.allCases.count)",
                    symbolName: "lock.shield",
                    tint: SutraTheme.copperAccent
                )
            }

            stepProgressDots

            Divider()

            stepBody
                .frame(minHeight: 210, alignment: .topLeading)

            Divider()

            HStack {
                Button("Skip for Now") {
                    store.skipOnboarding()
                }
                Spacer()
                if let previous = Step(rawValue: currentStep.rawValue - 1) {
                    Button("Back") {
                        currentStep = previous
                    }
                }
                if let next = Step(rawValue: currentStep.rawValue + 1) {
                    Button("Next") {
                        currentStep = next
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Button("Get Started") {
                        store.completeOnboarding()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(24)
        .frame(width: 560)
    }

    private var stepProgressDots: some View {
        HStack(spacing: 10) {
            ForEach(Step.allCases) { step in
                let isCurrent = step == currentStep
                let isCompleted = step.rawValue < currentStep.rawValue
                Button {
                    currentStep = step
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(
                                isCurrent
                                    ? SutraTheme.copperAccent
                                    : (isCompleted
                                        ? SutraTheme.copperAccent.opacity(0.45)
                                        : Color.secondary.opacity(0.28))
                            )
                            .frame(width: 8, height: 8)
                        Text(step.title)
                            .font(.caption.weight(isCurrent ? .semibold : .regular))
                            .foregroundStyle(isCurrent ? .primary : .secondary)
                    }
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
    }

    @ViewBuilder
    private var stepBody: some View {
        switch currentStep {
        case .welcome:
            welcomeStep
        case .folders:
            foldersStep
        case .shortcut:
            shortcutStep
        case .enhancements:
            enhancementsStep
        }
    }

    private var welcomeStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            SutraSurfaceCard(padding: 14) {
                onboardingPoint(
                    symbol: "lock.shield",
                    title: "Local-First & Private",
                    detail:
                        "Sutra builds its searchable index strictly inside your local Application Support folder. Original files never move, and zero data leaves your Mac."
                )
            }

            SutraSurfaceCard(padding: 14) {
                HStack(spacing: 10) {
                    Image(systemName: store.preferences.appearanceMode.symbolName)
                        .foregroundStyle(SutraTheme.copperAccent)
                        .frame(width: 22)
                    Text("Appearance")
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
    }

    private var foldersStep: some View {
        SutraSurfaceCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                onboardingPoint(
                    symbol: "folder.badge.plus",
                    title: "Choose Explicit Folder Locations",
                    detail:
                        "Pick folders such as Documents or Downloads to index filenames, document text, and OCR pages. You can edit exclusions anytime in Locations."
                )
                HStack {
                    Button("Choose Folder…") {
                        Task { await store.chooseAndAddFolder() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.isScanning)
                    Spacer()
                    Text(
                        store.roots.isEmpty
                            ? "No folders added yet"
                            : "\(store.roots.count) folder(s) added"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                if !store.roots.isEmpty {
                    Text(store.roots.map(\.displayName).joined(separator: " • "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                if store.indexingProgress.isVisible {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text(
                            "\(store.indexingProgress.statusLine) You can continue setup while Sutra finishes in the background."
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    .padding(.top, 2)
                }
            }
        }
    }

    private var shortcutStep: some View {
        SutraSurfaceCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                onboardingPoint(
                    symbol: "command",
                    title: "Floating Search Shortcut",
                    detail:
                        store.preferences.searchShortcut.map {
                            "Active global shortcut: \($0.displayString). Press it anywhere to summon Sutra."
                        }
                        ?? "Pick a global shortcut to summon Sutra's floating search overlay from any app, or skip to set one later in Settings."
                )
                HStack(spacing: 8) {
                    ForEach(SearchShortcut.presets, id: \.displayString) { preset in
                        Button(preset.displayString) {
                            onSelectShortcut(preset)
                        }
                        .buttonStyle(.bordered)
                    }
                    if store.preferences.searchShortcut != nil {
                        Button("Clear") {
                            onSelectShortcut(nil)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var enhancementsStep: some View {
        let afmStatus = RuntimeCapabilityChecker.appleFoundationModelsStatus()
        return SutraSurfaceCard(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                onboardingPoint(
                    symbol: "cpu",
                    title: "Optional Enhancements",
                    detail:
                        "Apple Foundation Models: \(afmStatus.displayDescription). Deterministic search, duplicates, and OCR remain complete without them."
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
                .font(.callout)
                .disabled(store.isUpdatingHelper)

                if afmStatus == .available {
                    Toggle(
                        "Enable On-Device AI Category Insights",
                        isOn: Binding(
                            get: { store.preferences.isOnDeviceAIEnabled },
                            set: { store.setOnDeviceAIEnabled($0) }
                        )
                    )
                    .font(.callout)
                }

                Toggle(
                    "Enable App Lock (Touch ID / macOS Password)",
                    isOn: Binding(
                        get: { store.preferences.isAppLockEnabled },
                        set: { store.setAppLockEnabled($0) }
                    )
                )
                .font(.callout)
            }
        }
    }

    @ViewBuilder
    private func onboardingPoint(symbol: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(SutraTheme.copperAccent)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .accessibilityElement(children: .combine)
    }
}
