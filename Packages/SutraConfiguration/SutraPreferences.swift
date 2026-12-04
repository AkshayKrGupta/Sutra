import Foundation

/// Preferred appearance mode for the Sutra macOS GUI and floating search overlay.
public enum AppAppearanceMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    public var id: String {
        return rawValue
    }

    public var displayName: String {
        switch self {
        case .system:
            return "System"
        case .light:
            return "Light"
        case .dark:
            return "Dark"
        }
    }

    public var nextMode: AppAppearanceMode {
        switch self {
        case .system:
            return .light
        case .light:
            return .dark
        case .dark:
            return .system
        }
    }
}

/// Optional automatic lock timing for the Sutra macOS GUI window.
public enum AppAutoLockTrigger: String, Codable, CaseIterable, Identifiable, Sendable {
    case never
    case onResignActive
    case onSystemSleep

    public var id: String {
        return rawValue
    }

    public var displayName: String {
        switch self {
        case .never:
            return "Manual & Launch Only"
        case .onResignActive:
            return "When Leaving Sutra"
        case .onSystemSleep:
            return "When Mac Sleeps"
        }
    }
}

/// User-facing application preferences with privacy-first, non-blocking defaults.
public struct SutraPreferences: Sendable, Codable, Equatable {
    public var isIndexingPaused: Bool
    public var isBackgroundHelperEnabled: Bool
    public var isOnDeviceAIEnabled: Bool
    public var isAppLockEnabled: Bool
    public var allowBackgroundIndexingWhileLocked: Bool
    public var autoLockTrigger: AppAutoLockTrigger
    public var showMenuBarExtra: Bool
    public var appearanceMode: AppAppearanceMode
    public var searchShortcutDescription: String?
    public var searchShortcut: SearchShortcut?

    public init(
        isIndexingPaused: Bool = false,
        isBackgroundHelperEnabled: Bool = false,
        isOnDeviceAIEnabled: Bool = false,
        isAppLockEnabled: Bool = false,
        allowBackgroundIndexingWhileLocked: Bool = true,
        autoLockTrigger: AppAutoLockTrigger = .never,
        showMenuBarExtra: Bool = true,
        appearanceMode: AppAppearanceMode = .system,
        searchShortcutDescription: String? = nil,
        searchShortcut: SearchShortcut? = nil
    ) {
        self.isIndexingPaused = isIndexingPaused
        self.isBackgroundHelperEnabled = isBackgroundHelperEnabled
        self.isOnDeviceAIEnabled = isOnDeviceAIEnabled
        self.isAppLockEnabled = isAppLockEnabled
        self.allowBackgroundIndexingWhileLocked = allowBackgroundIndexingWhileLocked
        self.autoLockTrigger = autoLockTrigger
        self.showMenuBarExtra = showMenuBarExtra
        self.appearanceMode = appearanceMode
        self.searchShortcut = searchShortcut
        self.searchShortcutDescription = searchShortcutDescription ?? searchShortcut?.displayString
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.isIndexingPaused =
            try container.decodeIfPresent(Bool.self, forKey: .isIndexingPaused) ?? false
        self.isBackgroundHelperEnabled =
            try container.decodeIfPresent(Bool.self, forKey: .isBackgroundHelperEnabled) ?? false
        self.isOnDeviceAIEnabled =
            try container.decodeIfPresent(Bool.self, forKey: .isOnDeviceAIEnabled) ?? false
        self.isAppLockEnabled =
            try container.decodeIfPresent(Bool.self, forKey: .isAppLockEnabled) ?? false
        self.allowBackgroundIndexingWhileLocked =
            try container.decodeIfPresent(Bool.self, forKey: .allowBackgroundIndexingWhileLocked)
            ?? true
        self.autoLockTrigger =
            try container.decodeIfPresent(AppAutoLockTrigger.self, forKey: .autoLockTrigger)
            ?? .never
        self.showMenuBarExtra =
            try container.decodeIfPresent(Bool.self, forKey: .showMenuBarExtra) ?? true
        self.appearanceMode =
            try container.decodeIfPresent(AppAppearanceMode.self, forKey: .appearanceMode)
            ?? .system
        self.searchShortcut = try container.decodeIfPresent(
            SearchShortcut.self, forKey: .searchShortcut)
        self.searchShortcutDescription =
            try container.decodeIfPresent(String.self, forKey: .searchShortcutDescription)
            ?? searchShortcut?.displayString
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
