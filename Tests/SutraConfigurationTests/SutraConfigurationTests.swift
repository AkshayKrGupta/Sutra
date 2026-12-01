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
        #expect(prefs.searchShortcutDescription == nil)
    }

    @Test("Initial onboarding state starts at welcome and is not forced")
    func onboardingInitialState() {
        let onboarding = OnboardingState()
        #expect(!onboarding.hasCompletedOnboarding)
        #expect(!onboarding.wasSkipped)
        #expect(onboarding.currentStep == .welcome)
        #expect(OnboardingStep.allCases.count == 7)
    }
}
