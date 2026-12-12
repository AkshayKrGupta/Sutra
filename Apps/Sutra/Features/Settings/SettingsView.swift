import AppKit
import SutraConfiguration
import SutraCore
import SutraPersistence
import SwiftUI

/// Native Settings view covering appearance, global shortcut selection, index scope controls, and AI status (`ADR-008`, `ADR-009`).
struct SettingsView: View {
    @Bindable var store: SutraAppStore
    let hotKeyError: String?
    let onUpdateShortcut: (SearchShortcut?) -> Void

    @State private var isRecordingShortcut = false
    @State private var eventMonitor: Any?
    @State private var isResetConfirmationPresented = false
    @State private var diagnosticsReport: RedactedDiagnosticsReport?
    @State private var isLoadingDiagnostics = false
    @State private var isAdvancedExpanded = false

    var body: some View {
        Form {
            Section("Appearance") {
                Picker(
                    "Theme",
                    selection: Binding(
                        get: { store.preferences.appearanceMode },
                        set: { store.updateAppearanceMode($0) }
                    )
                ) {
                    ForEach(AppAppearanceMode.allCases) { mode in
                        Label(mode.displayName, systemImage: mode.symbolName)
                            .tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Text(
                    "Applies across both the management window and the floating search overlay. System follows your macOS appearance setting."
                )
                .font(.caption)
                .foregroundStyle(.secondary)

                Toggle(
                    "Show Sutra in Menu Bar",
                    isOn: Binding(
                        get: { store.preferences.showMenuBarExtra },
                        set: { store.setShowMenuBarExtra($0) }
                    )
                )
            }

            Section("Floating Search Shortcut") {
                HStack {
                    Text("Current Global Shortcut")
                    Spacer()
                    Text(store.preferences.searchShortcut?.displayString ?? "None configured")
                        .fontWeight(.medium)
                        .foregroundStyle(
                            store.preferences.searchShortcut == nil ? .secondary : .primary
                        )
                }

                HStack(spacing: 8) {
                    Button(
                        isRecordingShortcut
                            ? "Press New Shortcut… (Esc to Cancel)" : "Record Shortcut…"
                    ) {
                        toggleShortcutRecorder()
                    }
                    .buttonStyle(.borderedProminent)

                    if store.preferences.searchShortcut != nil {
                        Button("Clear") {
                            stopRecorder()
                            onUpdateShortcut(nil)
                        }
                    }
                }

                HStack(spacing: 8) {
                    Text("Presets:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(SearchShortcut.presets, id: \.displayString) { preset in
                        Button(preset.displayString) {
                            stopRecorder()
                            onUpdateShortcut(preset)
                        }
                        .controlSize(.small)
                    }
                }

                if let hotKeyError {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(hotKeyError, systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        Text(
                            "Tip: Shortcuts claimed by macOS (such as Spotlight) cannot be overridden without first changing them in System Settings → Keyboard Shortcuts."
                        )
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }
                } else {
                    Text(
                        "You can always toggle the overlay from Window/Toolbar (⇧ ⌘ K) even when no global shortcut is registered."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }

            Section("Background Helper") {
                Toggle(
                    "Keep Sutra Ready in Background",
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
                .disabled(store.isUpdatingHelper)

                LabeledContent("Helper Status") {
                    Text(store.helperStatus.statusSummary)
                        .foregroundStyle(
                            store.helperStatus.state == .running
                                ? Color.green
                                : (store.helperStatus.requiresSystemSettingsApproval
                                    ? Color.orange : Color.secondary)
                        )
                }

                HStack(spacing: 10) {
                    if store.helperStatus.requiresSystemSettingsApproval {
                        Button("Open Login Items Settings…") {
                            store.openLoginItemsSettings()
                        }
                        .buttonStyle(.borderedProminent)
                    }

                    Button("Refresh Helper Status") {
                        Task { await store.refreshHelperStatus() }
                    }
                    .controlSize(.small)
                }

                Text(
                    "Runs SutraBackground as a per-user LaunchAgent to watch chosen folders via FSEvents and coordinate local writes. When disabled, Sutra runs scans directly in-process."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Section("Indexing & Privacy") {
                Toggle(
                    "Pause Automatic Indexing",
                    isOn: Binding(
                        get: { store.preferences.isIndexingPaused },
                        set: { newValue in
                            Task { await store.setIndexingPaused(newValue) }
                        }
                    )
                )

                Text(
                    "Sutra stores metadata and extracted search data locally on your Mac. Original files remain untouched in your chosen folders."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Section("On-Device Intelligence (Optional)") {
                let afmStatus = RuntimeCapabilityChecker.appleFoundationModelsStatus()
                LabeledContent("Apple Foundation Models") {
                    Text(afmStatus.displayDescription)
                        .foregroundStyle(.secondary)
                }

                Toggle(
                    "Enable Optional On-Device Category Insights",
                    isOn: Binding(
                        get: { store.preferences.isOnDeviceAIEnabled },
                        set: { store.setOnDeviceAIEnabled($0) }
                    )
                )
                .disabled(afmStatus != .available)

                Text(
                    "All search, extraction, duplicate detection, and Organizer features work deterministically even with Apple Foundation Models off or unavailable."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Section("App Lock (Optional)") {
                Toggle(
                    "Require macOS Authentication on Launch",
                    isOn: Binding(
                        get: { store.preferences.isAppLockEnabled },
                        set: { store.setAppLockEnabled($0) }
                    )
                )

                if store.preferences.isAppLockEnabled {
                    Picker(
                        "Auto-Lock",
                        selection: Binding(
                            get: { store.preferences.autoLockTrigger },
                            set: { store.setAutoLockTrigger($0) }
                        )
                    ) {
                        ForEach(AppAutoLockTrigger.allCases) { trigger in
                            Text(trigger.displayName).tag(trigger)
                        }
                    }

                    Toggle(
                        "Continue Background Indexing While Locked",
                        isOn: Binding(
                            get: { store.preferences.allowBackgroundIndexingWhileLocked },
                            set: { newValue in
                                var next = store.preferences
                                next.allowBackgroundIndexingWhileLocked = newValue
                                store.updatePreferences(next)
                            }
                        )
                    )

                    Button("Lock Sutra Now") {
                        store.lockApp()
                    }
                    .controlSize(.small)
                }

                Text(
                    "Uses macOS authentication (Touch ID or login password) to guard the Sutra GUI window. Sutra hardens local SQLite files to 0600 owner-only permissions and relies on macOS FileVault for full-disk encryption at rest; App Lock does not encrypt the database separately or restrict the `sutra` CLI."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Section("Welcome & Setup") {
                Button("Show Welcome Guide…") {
                    store.reopenOnboarding()
                }
            }

            Section {
                DisclosureGroup("Advanced & Diagnostics", isExpanded: $isAdvancedExpanded) {
                    LabeledContent("Database Path") {
                        Text(store.storagePaths.databaseFileURL.path(percentEncoded: false))
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                    }

                    HStack {
                        Button(
                            isLoadingDiagnostics
                                ? "Preparing Diagnostics…" : "Export Redacted Diagnostics…"
                        ) {
                            Task { await loadDiagnosticsPreview() }
                        }
                        .disabled(isLoadingDiagnostics)
                        Spacer()
                    }
                    .accessibilityHint(
                        "Previews and exports anonymous system and index counts without paths or file content"
                    )

                    Text(
                        "Generates a JSON diagnostics snapshot containing counts, version, and error codes—never paths, filenames, queries, or file content."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    Button("Reset Local Index & Caches…", role: .destructive) {
                        isResetConfirmationPresented = true
                    }
                    .disabled(store.isScanning || store.isPerformingFileOperation)
                    .accessibilityHint(
                        "Clears Sutra's local SQLite index and caches without touching original files"
                    )

                    Text(
                        "Clears Sutra's local SQLite database and caches so you can start fresh. Original user files and folders on disk are never touched."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }

            Section("About Sutra") {
                HStack(spacing: 12) {
                    SutraWordmarkView(style: .compact)
                    Spacer()
                    Text("v\(SutraIdentity.version)")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)

                Text(
                    "Offline-first local file intelligence for Apple Silicon Macs. Zero cloud uploads, accounts, or telemetry."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
        .alert(
            "Reset Local Index & Caches?",
            isPresented: $isResetConfirmationPresented
        ) {
            Button("Reset Index & Caches", role: .destructive) {
                Task { await store.resetLocalIndex(includePreferences: false) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "This removes Sutra's local SQLite index and caches and disables the background helper if active. Your original files and folders are never modified or deleted."
            )
        }
        .onDisappear {
            stopRecorder()
        }
        .sheet(item: diagnosticsSheetBinding) { payload in
            SettingsDiagnosticsSheet(
                report: payload.report,
                onSaved: { url in
                    store.statusMessage =
                        "Exported redacted diagnostics to \(url.lastPathComponent)."
                },
                onDismiss: {
                    diagnosticsReport = nil
                }
            )
        }
    }

    private struct DiagnosticsSheetPayload: Identifiable {
        let id = UUID()
        let report: RedactedDiagnosticsReport
    }

    private var diagnosticsSheetBinding: Binding<DiagnosticsSheetPayload?> {
        Binding(
            get: { diagnosticsReport.map { DiagnosticsSheetPayload(report: $0) } },
            set: { newValue in
                if newValue == nil {
                    diagnosticsReport = nil
                }
            }
        )
    }

    private func loadDiagnosticsPreview() async {
        isLoadingDiagnostics = true
        defer { isLoadingDiagnostics = false }
        diagnosticsReport = await store.buildRedactedDiagnosticsReport()
    }

    private func toggleShortcutRecorder() {
        if isRecordingShortcut {
            stopRecorder()
            return
        }

        isRecordingShortcut = true
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Escape cancels shortcut capture.
            if event.keyCode == 53 {
                stopRecorder()
                return nil
            }

            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard !flags.isEmpty else {
                NSSound.beep()
                return nil
            }

            let keyLabel = formattedKeyLabel(for: event)
            let shortcut = SearchShortcut(
                keyCode: UInt32(event.keyCode),
                keyLabel: keyLabel,
                command: flags.contains(.command),
                option: flags.contains(.option),
                control: flags.contains(.control),
                shift: flags.contains(.shift)
            )
            stopRecorder()
            onUpdateShortcut(shortcut)
            return nil
        }
    }

    private func stopRecorder() {
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
        isRecordingShortcut = false
    }

    private func formattedKeyLabel(for event: NSEvent) -> String {
        if event.keyCode == SearchShortcut.spaceKeyCode {
            return "Space"
        }
        let raw = event.charactersIgnoringModifiers?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let raw, !raw.isEmpty {
            return raw.uppercased()
        }
        return "Key \(event.keyCode)"
    }
}
