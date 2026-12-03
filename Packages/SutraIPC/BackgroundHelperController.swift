import Foundation
import ServiceManagement
import SutraCore

/// Packaging identifiers for Sutra's per-user LaunchAgent helper (`ADR-011`).
public enum SutraBackgroundAgent {
    public static let launchAgentPlistName = "dev.sutra.Sutra.Background.plist"
    public static let bundleProgramPath = "Contents/MacOS/SutraBackground"
}

/// Detailed registration and runtime reachability snapshot for `SutraBackground`.
public struct HelperStatusDetail: Sendable, Codable, Equatable {
    public let state: HelperRegistrationState
    public let requiresSystemSettingsApproval: Bool
    public let statusSummary: String

    public init(
        state: HelperRegistrationState,
        requiresSystemSettingsApproval: Bool,
        statusSummary: String
    ) {
        self.state = state
        self.requiresSystemSettingsApproval = requiresSystemSettingsApproval
        self.statusSummary = statusSummary
    }
}

/// Manages `SMAppService.agent` registration and combines it with live XPC reachability.
public struct BackgroundHelperController: Sendable {
    public let plistName: String
    public let client: SutraXPCClient

    public init(
        plistName: String = SutraBackgroundAgent.launchAgentPlistName,
        client: SutraXPCClient = SutraXPCClient()
    ) {
        self.plistName = plistName
        self.client = client
    }

    /// Evaluates current `SMAppService` status combined with a live XPC status probe.
    public func currentStatus() async -> HelperStatusDetail {
        let service = SMAppService.agent(plistName: plistName)
        let smStatus = service.status
        let xpcSnapshot = await client.probeStatus()

        if xpcSnapshot != nil {
            return HelperStatusDetail(
                state: .running,
                requiresSystemSettingsApproval: false,
                statusSummary: "Running in background"
            )
        }

        switch smStatus {
        case .enabled:
            return HelperStatusDetail(
                state: .enabled,
                requiresSystemSettingsApproval: false,
                statusSummary: "Enabled at login (wakes on XPC or schedule)"
            )
        case .requiresApproval:
            return HelperStatusDetail(
                state: .registered,
                requiresSystemSettingsApproval: true,
                statusSummary:
                    "Approval needed in System Settings → General → Login Items"
            )
        case .notRegistered, .notFound:
            return HelperStatusDetail(
                state: .unavailable,
                requiresSystemSettingsApproval: false,
                statusSummary: "Not enabled (foreground fallback active)"
            )
        @unknown default:
            return HelperStatusDetail(
                state: .unavailable,
                requiresSystemSettingsApproval: false,
                statusSummary: "Unavailable (status \(smStatus.rawValue))"
            )
        }
    }

    /// Registers or unregisters the LaunchAgent via `SMAppService` and returns the updated state.
    public func setEnabled(_ enabled: Bool) async throws -> HelperStatusDetail {
        let service = SMAppService.agent(plistName: plistName)
        do {
            if enabled {
                try service.register()
            } else {
                try await service.unregister()
            }
        } catch {
            throw SutraError(
                code: .unsupportedOperation,
                userMessage: enabled
                    ? "Could not enable SutraBackground at login (\(error.localizedDescription)). Ensure Sutra is running as a signed macOS app bundle."
                    : "Could not disable SutraBackground at login (\(error.localizedDescription)).",
                diagnosticDetail: String(describing: error)
            )
        }
        return await currentStatus()
    }

    /// Opens System Settings directly to the Login Items pane when macOS approval is needed.
    @MainActor
    public static func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
