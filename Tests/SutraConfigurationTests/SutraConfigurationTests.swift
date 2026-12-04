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
}
