import Foundation
import SutraCore
import Testing

@testable import SutraConfiguration

@Suite("SutraConfiguration Foundation Tests")
struct SutraConfigurationTests {
    @Test("Default preferences preserve privacy and non-blocking defaults")
    func defaultPreferences() {
        let prefs = SutraPreferences.default
        #expect(!prefs.isIndexingPaused)
        #expect(!prefs.isBackgroundHelperEnabled)
        #expect(!prefs.isOnDeviceAIEnabled)
        #expect(!prefs.isAppLockEnabled)
        #expect(prefs.allowBackgroundIndexingWhileLocked)
        #expect(prefs.autoLockTrigger == .never)
        #expect(prefs.showMenuBarExtra)
        #expect(prefs.appearanceMode == .system)
        #expect(prefs.searchShortcutDescription == nil)
        #expect(prefs.searchShortcut == nil)
    }

    @Test("Legacy preferences JSON without appearanceMode defaults cleanly to system")
    func legacyPreferencesDecoding() throws {
        let legacyJSON = """
            {
              "isIndexingPaused": true,
              "isBackgroundHelperEnabled": false,
              "isOnDeviceAIEnabled": false,
              "isAppLockEnabled": false,
              "allowBackgroundIndexingWhileLocked": true
            }
            """
        let decoded = try JSONDecoder().decode(
            SutraPreferences.self,
            from: Data(legacyJSON.utf8)
        )
        #expect(decoded.isIndexingPaused)
        #expect(decoded.appearanceMode == .system)
        #expect(decoded.autoLockTrigger == .never)
        #expect(decoded.showMenuBarExtra)
    }

    @Test("Initial onboarding state starts at welcome and is not forced")
    func onboardingInitialState() {
        let onboarding = OnboardingState()
        #expect(!onboarding.hasCompletedOnboarding)
        #expect(!onboarding.wasSkipped)
        #expect(onboarding.currentStep == .welcome)
        #expect(OnboardingStep.allCases.count == 7)
    }

    @Test("SearchShortcut formats presets and SutraPreferencesStore persists atomically")
    func searchShortcutAndPreferencesStore() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(
                path: "SutraConfigTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let storage = SutraStoragePaths(
            applicationSupportDirectory: tempDir.appending(path: "AppSupport"),
            cachesDirectory: tempDir.appending(path: "Caches")
        )
        let store = SutraPreferencesStore(storagePaths: storage)

        let initial = try store.load()
        #expect(initial == .default)

        let shortcut = SearchShortcut.optionSpace
        #expect(shortcut.displayString == "⌥ Space")
        #expect(shortcut.carbonModifierFlags == SearchShortcut.carbonOptionKey)

        var updated = initial
        updated.searchShortcut = shortcut
        updated.searchShortcutDescription = shortcut.displayString
        updated.isIndexingPaused = true
        updated.appearanceMode = .dark
        updated.autoLockTrigger = .onResignActive
        updated.showMenuBarExtra = false
        try store.save(updated)

        let reloaded = try store.load()
        #expect(reloaded == updated)
        #expect(reloaded.appearanceMode == .dark)
        #expect(reloaded.autoLockTrigger == .onResignActive)
        #expect(!reloaded.showMenuBarExtra)
        #expect(reloaded.searchShortcut?.keyCode == SearchShortcut.spaceKeyCode)

        // Onboarding persistence and corrupted JSON error reporting.
        let onboardingStore = SutraOnboardingStore(storagePaths: storage)
        var onboarding = try onboardingStore.load()
        onboarding.hasCompletedOnboarding = true
        onboarding.currentStep = .ready
        try onboardingStore.save(onboarding)
        #expect(try onboardingStore.load() == onboarding)

        try Data("not valid json".utf8).write(to: store.fileURL)
        do {
            _ = try store.load()
            Issue.record("Expected corrupt preferences JSON to throw SutraError")
        } catch let error as SutraError {
            #expect(error.code == .configurationFailure)
            #expect(error.userMessage.contains("preferences.json"))
        }
    }

    @Test("SutraLocalDataMaintenance dry-run and apply clean only Sutra-owned artifacts")
    func localDataMaintenanceReset() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(
                path: "SutraResetTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let userFolder = tempDir.appending(path: "UserDocuments", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: userFolder, withIntermediateDirectories: true)
        let userFile = userFolder.appending(path: "keep-me.txt")
        try Data("user file".utf8).write(to: userFile)

        let storage = SutraStoragePaths(
            applicationSupportDirectory: tempDir.appending(path: "AppSupport"),
            cachesDirectory: tempDir.appending(path: "Caches")
        )
        try FileManager.default.createDirectory(
            at: storage.databaseDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: storage.cachesDirectory, withIntermediateDirectories: true)
        try Data("db".utf8).write(to: storage.databaseFileURL)
        try SutraPreferencesStore(storagePaths: storage).save(.default)

        // Dry run keeps everything in place.
        let dryReport = try SutraLocalDataMaintenance.resetLocalData(
            storagePaths: storage,
            includePreferences: false,
            apply: false
        )
        #expect(!dryReport.applied)
        #expect(dryReport.targetPaths.count == 2)
        #expect(dryReport.removedPaths.isEmpty)
        #expect(
            FileManager.default.fileExists(
                atPath: storage.databaseFileURL.path(percentEncoded: false)))

        // Apply without preferences deletes database/caches while keeping preferences.json & user files.
        let indexOnlyReset = try SutraLocalDataMaintenance.resetLocalData(
            storagePaths: storage,
            includePreferences: false,
            apply: true
        )
        #expect(indexOnlyReset.applied)
        #expect(indexOnlyReset.removedPaths.count == 2)
        #expect(
            !FileManager.default.fileExists(
                atPath: storage.databaseFileURL.path(percentEncoded: false)))
        #expect(
            FileManager.default.fileExists(
                atPath: SutraPreferencesStore(storagePaths: storage).fileURL.path(
                    percentEncoded: false)))
        #expect(FileManager.default.fileExists(atPath: userFile.path(percentEncoded: false)))

        // Apply with includePreferences removes preferences.json too, still never touching user files.
        let fullReset = try SutraLocalDataMaintenance.resetLocalData(
            storagePaths: storage,
            includePreferences: true,
            apply: true
        )
        #expect(fullReset.removedPaths.count == 1)
        #expect(
            !FileManager.default.fileExists(
                atPath: SutraPreferencesStore(storagePaths: storage).fileURL.path(
                    percentEncoded: false)))
        #expect(FileManager.default.fileExists(atPath: userFile.path(percentEncoded: false)))
    }
}
