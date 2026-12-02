import Foundation

#if canImport(FoundationModels)
    import FoundationModels
#endif

/// Runtime availability state for optional Apple Foundation Models (`ADR-007`, `ADR-008`).
public enum AFMAvailabilityStatus: Sendable, Codable, Equatable {
    case available
    case appleIntelligenceNotEnabled
    case modelNotReady
    case deviceNotEligible
    case unavailable(reason: String)

    public var displayDescription: String {
        switch self {
        case .available:
            return "Available"
        case .appleIntelligenceNotEnabled:
            return "Apple Intelligence not enabled (System Settings → Apple Intelligence & Siri)"
        case .modelNotReady:
            return "On-device model preparing or downloading"
        case .deviceNotEligible:
            return "Device not eligible for Apple Intelligence"
        case .unavailable(let reason):
            return "Unavailable (\(reason))"
        }
    }
}

/// Checks runtime optional capabilities without enabling system features on the user's behalf.
public enum RuntimeCapabilityChecker {
    public static func appleFoundationModelsStatus() -> AFMAvailabilityStatus {
        #if canImport(FoundationModels)
            switch SystemLanguageModel.default.availability {
            case .available:
                return .available
            case .unavailable(let reason):
                switch reason {
                case .deviceNotEligible:
                    return .deviceNotEligible
                case .appleIntelligenceNotEnabled:
                    return .appleIntelligenceNotEnabled
                case .modelNotReady:
                    return .modelNotReady
                @unknown default:
                    return .unavailable(reason: String(describing: reason))
                }
            }
        #else
            return .unavailable(reason: "FoundationModels framework not present")
        #endif
    }
}
