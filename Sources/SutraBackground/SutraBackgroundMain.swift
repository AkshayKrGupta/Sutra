import Dispatch
import Foundation
import SutraConfiguration
import SutraCore
import SutraIPC

/// Entry point for the per-user LaunchAgent background helper (`SutraBackground`, `ADR-011`, `ADR-012`).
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
        let buildInfo = SutraBuildInfo.current
        logger.info(
            "SutraBackground starting (milestone=\(buildInfo.milestone), ipc=v\(IPCContractVersion.current))"
        )
        logger.debugPrivate(
            "DatabasePath",
            sensitiveValue: paths.databaseFileURL.path(percentEncoded: false)
        )

        let runtime = BackgroundHelperRuntime(storagePaths: paths)

        if args.contains("--recover") || args.contains("--process") {
            do {
                try await runtime.runOneShot(processPending: args.contains("--process"))
            } catch let error as SutraError {
                logger.error(error)
            } catch {
                logger.warning("Background one-shot run failed: \(error.localizedDescription)")
            }
            return
        }

        // LaunchAgent daemon mode: start runtime + XPC listener and keep alive until SIGTERM/SIGINT.
        do {
            try await runtime.start()
        } catch let error as SutraError {
            logger.error(error)
        } catch {
            logger.warning("Failed to initialize background runtime: \(error.localizedDescription)")
        }

        let server = SutraXPCServer(
            machServiceName: SutraIdentity.xpcMachServiceName,
            handler: runtime
        )
        server.resume()
        logger.info("Listening on Mach service \(SutraIdentity.xpcMachServiceName)")

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let queue = DispatchQueue(label: "dev.sutra.background.lifecycle")
            let termSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: queue)
            let intSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: queue)
            signal(SIGTERM, SIG_IGN)
            signal(SIGINT, SIG_IGN)

            let finishOnce: @Sendable () -> Void = {
                termSource.cancel()
                intSource.cancel()
                server.invalidate()
                Task {
                    await runtime.stop()
                    continuation.resume()
                }
            }
            termSource.setEventHandler(handler: finishOnce)
            intSource.setEventHandler(handler: finishOnce)
            termSource.resume()
            intSource.resume()
        }
    }
}
