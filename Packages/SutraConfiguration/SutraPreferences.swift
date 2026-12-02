import Foundation

/// User-facing application preferences with privacy-first, non-blocking defaults.
public struct SutraPreferences: Sendable, Codable, Equatable {
    public var isIndexingPaused: Bool
    public var isBackgroundHelperEnabled: Bool
    public var isOnDeviceAIEnabled: Bool
    public var isAppLockEnabled: Bool
    public var allowBackgroundIndexingWhileLocked: Bool
    public var searchShortcutDescription: String?
    public var searchShortcut: SearchShortcut?

    public init(
        isIndexingPaused: Bool = false,
        isBackgroundHelperEnabled: Bool = false,
        isOnDeviceAIEnabled: Bool = false,
        isAppLockEnabled: Bool = false,
        allowBackgroundIndexingWhileLocked: Bool = true,
        searchShortcutDescription: String? = nil,
        searchShortcut: SearchShortcut? = nil
    ) {
        self.isIndexingPaused = isIndexingPaused
        self.isBackgroundHelperEnabled = isBackgroundHelperEnabled
        self.isOnDeviceAIEnabled = isOnDeviceAIEnabled
        self.isAppLockEnabled = isAppLockEnabled
        self.allowBackgroundIndexingWhileLocked = allowBackgroundIndexingWhileLocked
        self.searchShortcut = searchShortcut
        self.searchShortcutDescription = searchShortcutDescription ?? searchShortcut?.displayString
    }

    public static let `default` = SutraPreferences()
}

/// Non-GUI runtime capability flags reported to UI and CLI diagnostics.
public struct RuntimeCapabilities: Sendable, Codable, Equatable {
    public let supportsLocalIndexing: Bool
    public let supportsVisionOCR: Bool
    public let supportsAppleFoundationModels: Bool

    public init(
        supportsLocalIndexing: Bool,
        supportsVisionOCR: Bool,
        supportsAppleFoundationModels: Bool
    ) {
        self.supportsLocalIndexing = supportsLocalIndexing
        self.supportsVisionOCR = supportsVisionOCR
        self.supportsAppleFoundationModels = supportsAppleFoundationModels
    }

    public static let m0Baseline = RuntimeCapabilities(
        supportsLocalIndexing: false,
        supportsVisionOCR: false,
        supportsAppleFoundationModels: false
    )
}
