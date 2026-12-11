import Foundation
import SutraConfiguration
import SutraCore
import SutraIPC

enum PreferencesMaintenanceCommands {
    static func handlePauseResume(
        paused: Bool,
        arguments: [String],
        context: CLICommandContext
    ) async -> CLIRunResult {
        let commandName = paused ? "pause" : "resume"
        let wantsJSON = arguments.contains("--json")
        let unsupported = arguments.filter { $0 != "--json" }
        guard unsupported.isEmpty else {
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr:
                    "Unsupported option(s) for '\(commandName)': \(unsupported.joined(separator: ", "))\n"
            )
        }

        return await CLIFormatting.runWithDatabaseErrors(
            command: commandName,
            asJSON: wantsJSON,
            fallbackCode: .configurationFailure,
            fallbackMessage: "Failed to update indexing preference."
        ) {
            let store = SutraPreferencesStore(storagePaths: context.storagePaths)
            let request: IPCRequest = paused ? .pauseProcessing : .resumeProcessing
            _ = try await context.sendWithOptionalHelper(request) {
                var prefs = try store.load(fileManager: context.fileManager)
                prefs.isIndexingPaused = paused
                try store.save(prefs, fileManager: context.fileManager)
                return .acknowledged(contractVersion: IPCContractVersion.current)
            }

            var updated = try store.load(fileManager: context.fileManager)
            if updated.isIndexingPaused != paused {
                updated.isIndexingPaused = paused
                try store.save(updated, fileManager: context.fileManager)
            }

            if wantsJSON {
                return CLIFormatting.encodeJSON(command: commandName, payload: updated)
            }
            return CLIRunResult(
                exitCode: .success,
                stdout: paused ? "Automatic indexing paused.\n" : "Automatic indexing resumed.\n"
            )
        }
    }

    static func handleConfig(
        arguments: [String],
        context: CLICommandContext
    ) async -> CLIRunResult {
        var wantsJSON = false
        var resetShortcut = false

        for arg in arguments {
            switch arg {
            case "--json": wantsJSON = true
            case "--reset-shortcut": resetShortcut = true
            default:
                return CLIRunResult(
                    exitCode: .invalidArguments,
                    stderr: "Unsupported option '\(arg)' for 'config'.\n"
                )
            }
        }

        return await CLIFormatting.runWithDatabaseErrors(
            command: "config",
            asJSON: wantsJSON,
            fallbackCode: .configurationFailure,
            fallbackMessage: "Failed to read or update Sutra configuration."
        ) {
            let store = SutraPreferencesStore(storagePaths: context.storagePaths)
            var prefs = try store.load(fileManager: context.fileManager)
            if resetShortcut {
                prefs.searchShortcut = nil
                prefs.searchShortcutDescription = nil
                try store.save(prefs, fileManager: context.fileManager)
            }

            if wantsJSON {
                return CLIFormatting.encodeJSON(command: "config", payload: prefs)
            }

            let shortcutLabel =
                prefs.searchShortcut?.displayString
                ?? prefs.searchShortcutDescription
                ?? "none"
            let output = """
                Sutra Preferences (\(store.fileURL.path(percentEncoded: false)))
                - Indexing paused: \(prefs.isIndexingPaused ? "yes" : "no")
                - Search shortcut: \(shortcutLabel)
                - On-device AI enabled: \(prefs.isOnDeviceAIEnabled ? "yes" : "no")
                - Background helper enabled: \(prefs.isBackgroundHelperEnabled ? "yes" : "no")
                - App lock enabled: \(prefs.isAppLockEnabled ? "yes" : "no")
                """
            return CLIRunResult(exitCode: .success, stdout: output + "\n")
        }
    }

    static func handleReset(
        arguments: [String],
        context: CLICommandContext
    ) async -> CLIRunResult {
        let wantsJSON = arguments.contains("--json")
        let apply = arguments.contains("--apply")
        let includePreferences = arguments.contains("--include-preferences")
        let unsupported = arguments.filter {
            $0 != "--json" && $0 != "--apply" && $0 != "--include-preferences"
        }
        guard unsupported.isEmpty else {
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr:
                    "Unsupported option(s) for 'reset': \(unsupported.joined(separator: ", "))\n"
            )
        }

        return await CLIFormatting.runWithDatabaseErrors(
            command: "reset",
            asJSON: wantsJSON,
            fallbackCode: .configurationFailure,
            fallbackMessage: "Failed to reset local Sutra index data."
        ) {
            if apply, let helperController = context.helperController {
                let status = await helperController.currentStatus()
                if status.state == .running || status.state == .enabled
                    || status.state == .approved
                {
                    _ = try? await helperController.setEnabled(false)
                }
            }

            let report = try SutraLocalDataMaintenance.resetLocalData(
                storagePaths: context.storagePaths,
                includePreferences: includePreferences,
                apply: apply,
                fileManager: context.fileManager
            )
            if wantsJSON {
                return CLIFormatting.encodeJSON(command: "reset", payload: report)
            }
            if !apply {
                if report.targetPaths.isEmpty {
                    return CLIRunResult(
                        exitCode: .success,
                        stdout: "No local Sutra index or cache data found to remove.\n"
                    )
                }
                let lines =
                    [
                        "Dry run — pass '--apply' to remove Sutra-owned local data (user files untouched):"
                    ]
                    + report.targetPaths.map { "  - \($0)" }
                return CLIRunResult(
                    exitCode: .success,
                    stdout: lines.joined(separator: "\n") + "\n"
                )
            }

            let lines =
                report.removedPaths.isEmpty
                ? ["No local Sutra data existed to remove."]
                : ["Removed Sutra local data (user files untouched):"]
                    + report.removedPaths.map { "  - \($0)" }
            return CLIRunResult(exitCode: .success, stdout: lines.joined(separator: "\n") + "\n")
        }
    }
}
