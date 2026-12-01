import Foundation
import SutraConfiguration
import SutraCore
import SutraIPC

/// Entry point for the per-user login background helper (`SutraBackground`).
///
/// Full `SMAppService` registration, XPC listener, FSEvents, and durable indexing queue
/// are scheduled for M5 per `PID/ROADMAP_AND_RELEASE.md`.
@main
struct SutraBackgroundMain {
    static func main() {
        let logger = SutraLogger(category: .background)
        let args = Array(CommandLine.arguments.dropFirst())

        if args.contains("--version") {
            let info = SutraBuildInfo.current
            print("\(SutraIdentity.backgroundServiceName) \(info.version) (\(info.milestone))")
            return
        }

        let paths = SutraStoragePaths.standard()
        let prefs = SutraPreferences.default
        let buildInfo = SutraBuildInfo.current
        logger.info(
            "SutraBackground initialized (milestone=\(buildInfo.milestone), ipc=v\(IPCContractVersion.current), paused=\(prefs.isIndexingPaused))"
        )
        logger.debugPrivate(
            "DatabasePath",
            sensitiveValue: paths.databaseFileURL.path(percentEncoded: false)
        )
    }
}
