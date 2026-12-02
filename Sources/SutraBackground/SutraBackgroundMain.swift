import Foundation
import SutraConfiguration
import SutraCore
import SutraFileSystem
import SutraIPC
import SutraPersistence
import SutraProcessing

/// Entry point for the per-user login background helper (`SutraBackground`).
///
/// Full `SMAppService` registration, XPC listener, and FSEvents monitoring
/// are scheduled for M5 per `PID/ROADMAP_AND_RELEASE.md`.
@main
struct SutraBackgroundMain {
    static func main() async {
        let logger = SutraLogger(category: .background)
        let args = Array(CommandLine.arguments.dropFirst())

        if args.contains("--version") {
            let info = SutraBuildInfo.current
            print("\(SutraIdentity.backgroundServiceName) \(info.version) (\(info.milestone))")
            return
        }

        let paths = SutraStoragePaths.standard()
        let prefsStore = SutraPreferencesStore(storagePaths: paths)
        let prefs: SutraPreferences
        do {
            prefs = try prefsStore.load()
        } catch let error as SutraError {
            logger.error(error)
            prefs = .default
        } catch {
            logger.warning("Unable to read preferences; falling back to defaults.")
            prefs = .default
        }
        let buildInfo = SutraBuildInfo.current
        logger.info(
            "SutraBackground initialized (milestone=\(buildInfo.milestone), ipc=v\(IPCContractVersion.current), paused=\(prefs.isIndexingPaused))"
        )
        logger.debugPrivate(
            "DatabasePath",
            sensitiveValue: paths.databaseFileURL.path(percentEncoded: false)
        )

        if args.contains("--recover") || args.contains("--process") {
            do {
                let db = try SutraDatabase(databaseURL: paths.databaseFileURL, mode: .readWrite)
                let recovered = try await db.write { conn in
                    let sessions = try ScanSessionRepository.markInterruptedSessions(on: conn)
                    let jobs = try ProcessingJobRepository.recoverRunningJobs(on: conn)
                    return (sessions, jobs)
                }
                logger.info(
                    "Recovery complete sessions=\(recovered.0) jobs=\(recovered.1)"
                )

                if args.contains("--process") && !prefs.isIndexingPaused {
                    let worker = ExtractionJobWorker(database: db)
                    let summary = try await worker.processPendingJobs()
                    logger.info(
                        "Background extraction pass processed=\(summary.processedCount) extracted=\(summary.extractedCount) skipped=\(summary.skippedCount) failed=\(summary.failedCount)"
                    )
                }
            } catch let error as SutraError {
                logger.error(error)
            } catch {
                logger.warning("Background work failed with unexpected error")
            }
        }
    }
}
