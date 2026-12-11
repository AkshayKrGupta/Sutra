import AppKit
import Foundation
import Observation
import SutraAuthentication
import SutraConfiguration
import SutraCore
import SutraIPC

/// Coordinates persisted preferences, appearance mode, onboarding state, and LocalAuthentication App Lock.
@MainActor
@Observable
final class SecurityPreferencesCoordinator {
    var preferences: SutraPreferences = .default
    var onboardingState = OnboardingState()
    var isOnboardingPresented: Bool = false
    var isAppLocked: Bool = false
    var appLockError: String?

    private let lockService: AppLockService
    private let preferencesStore: SutraPreferencesStore
    private let onboardingStore: SutraOnboardingStore
    private let helperController: any BackgroundHelperControlling
    private var isUnlockingApp: Bool = false
    private weak var host: (any AppCoordinatorHost)?

    init(
        storagePaths: SutraStoragePaths,
        helperController: any BackgroundHelperControlling,
        lockService: AppLockService
    ) {
        self.lockService = lockService
        self.helperController = helperController
        self.preferencesStore = SutraPreferencesStore(storagePaths: storagePaths)
        self.onboardingStore = SutraOnboardingStore(storagePaths: storagePaths)

        if let saved = try? preferencesStore.load() {
            self.preferences = saved
            self.isAppLocked = saved.isAppLockEnabled
        }
        if let savedOnboarding = try? onboardingStore.load() {
            self.onboardingState = savedOnboarding
        }
        applyAppAppearance(preferences.appearanceMode)
    }

    func attach(host: any AppCoordinatorHost) {
        self.host = host
    }

    func bootstrapState() {
        reloadPreferences()
        reloadOnboardingState()
        if !onboardingState.hasCompletedOnboarding && !onboardingState.wasSkipped {
            isOnboardingPresented = true
        }
    }

    func reloadPreferences() {
        do {
            preferences = try preferencesStore.load()
            applyAppAppearance(preferences.appearanceMode)
        } catch {
            host?.recordError(
                error,
                fallbackCode: .configurationFailure,
                fallbackMessage: "Failed to load saved preferences."
            )
        }
    }

    func updateAppearanceMode(_ mode: AppAppearanceMode) {
        var next = preferences
        next.appearanceMode = mode
        updatePreferences(next)
        applyAppAppearance(mode)
    }

    func cycleAppearanceMode() {
        updateAppearanceMode(preferences.appearanceMode.nextMode)
    }

    func applyAppAppearance(_ mode: AppAppearanceMode) {
        NSApp?.appearance = mode.nsAppearance
    }

    func updateSearchShortcut(_ shortcut: SearchShortcut?) {
        var next = preferences
        next.searchShortcut = shortcut
        next.searchShortcutDescription = shortcut?.displayString
        updatePreferences(next)
    }

    func setIndexingPaused(_ paused: Bool) async {
        guard let host else { return }
        let storagePaths = host.storagePaths
        var nextPrefs = preferences
        nextPrefs.isIndexingPaused = paused
        let updatedSnapshot = nextPrefs
        host.errorMessage = nil
        do {
            let request: IPCRequest = paused ? .pauseProcessing : .resumeProcessing
            _ = try await helperController.client.sendWithFallback(request) { @Sendable in
                try SutraPreferencesStore(storagePaths: storagePaths).save(updatedSnapshot)
                return .acknowledged(contractVersion: IPCContractVersion.current)
            }
            preferences = updatedSnapshot
            try preferencesStore.save(updatedSnapshot)
            await host.refreshFromDatabase(
                fallbackMessage: "Failed to refresh after updating indexing state."
            )
        } catch {
            host.recordError(
                error,
                fallbackCode: .configurationFailure,
                fallbackMessage: "Failed to update indexing state."
            )
        }
    }

    func updatePreferences(_ updated: SutraPreferences) {
        preferences = updated
        do {
            try preferencesStore.save(updated)
            host?.errorMessage = nil
        } catch {
            host?.recordError(
                error,
                fallbackCode: .configurationFailure,
                fallbackMessage: "Failed to save preferences."
            )
        }
    }

    func reloadOnboardingState() {
        do {
            onboardingState = try onboardingStore.load()
        } catch {
            host?.recordError(
                error,
                fallbackCode: .configurationFailure,
                fallbackMessage: "Failed to load onboarding state."
            )
        }
    }

    func completeOnboarding() {
        onboardingState.hasCompletedOnboarding = true
        onboardingState.wasSkipped = false
        onboardingState.currentStep = .ready
        isOnboardingPresented = false
        saveOnboardingState()
    }

    func skipOnboarding() {
        onboardingState.wasSkipped = true
        isOnboardingPresented = false
        saveOnboardingState()
    }

    func reopenOnboarding() {
        onboardingState.currentStep = .welcome
        isOnboardingPresented = true
    }

    func setOnDeviceAIEnabled(_ enabled: Bool) {
        var next = preferences
        next.isOnDeviceAIEnabled = enabled
        updatePreferences(next)
    }

    func setAppLockEnabled(_ enabled: Bool) {
        var next = preferences
        next.isAppLockEnabled = enabled
        updatePreferences(next)
        if !enabled {
            isAppLocked = false
            appLockError = nil
        }
    }

    func setAutoLockTrigger(_ trigger: AppAutoLockTrigger) {
        var next = preferences
        next.autoLockTrigger = trigger
        updatePreferences(next)
    }

    func setShowMenuBarExtra(_ enabled: Bool) {
        var next = preferences
        next.showMenuBarExtra = enabled
        updatePreferences(next)
    }

    func lockApp() {
        guard preferences.isAppLockEnabled else { return }
        appLockError = nil
        isAppLocked = true
    }

    func handleAppDidResignActive() {
        guard preferences.isAppLockEnabled,
            preferences.autoLockTrigger == .onResignActive,
            !isUnlockingApp
        else {
            return
        }
        lockApp()
    }

    func handleSystemWillSleep() {
        guard preferences.isAppLockEnabled,
            preferences.autoLockTrigger == .onSystemSleep,
            !isUnlockingApp
        else {
            return
        }
        lockApp()
    }

    func unlockApp() async {
        appLockError = nil
        isUnlockingApp = true
        defer { isUnlockingApp = false }
        let result = await lockService.unlock()
        switch result {
        case .success:
            isAppLocked = false
            appLockError = nil
        case .failure(let error):
            appLockError = error.userMessage
        }
    }

    func resetToDefaults() {
        preferences = .default
        onboardingState = OnboardingState()
        isAppLocked = false
        appLockError = nil
        applyAppAppearance(preferences.appearanceMode)
    }

    private func saveOnboardingState() {
        do {
            try onboardingStore.save(onboardingState)
        } catch {
            host?.recordError(
                error,
                fallbackCode: .configurationFailure,
                fallbackMessage: "Failed to save onboarding state."
            )
        }
    }
}
