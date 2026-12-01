import Foundation

/// Brief, skippable onboarding sequence defined in `PID/PRODUCT_SPEC.md`.
public enum OnboardingStep: String, CaseIterable, Sendable, Codable, Equatable {
    case welcome
    case selectFolders
    case startIndexing
    case onDeviceAI
    case backgroundHelper
    case appLock
    case ready
}

/// Tracks optional onboarding progress without blocking deterministic use.
public struct OnboardingState: Sendable, Codable, Equatable {
    public var currentStep: OnboardingStep
    public var hasCompletedOnboarding: Bool
    public var wasSkipped: Bool

    public init(
        currentStep: OnboardingStep = .welcome,
        hasCompletedOnboarding: Bool = false,
        wasSkipped: Bool = false
    ) {
        self.currentStep = currentStep
        self.hasCompletedOnboarding = hasCompletedOnboarding
        self.wasSkipped = wasSkipped
    }
}
