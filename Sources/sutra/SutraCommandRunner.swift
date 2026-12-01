import Foundation
import SutraCore
import SutraIPC

/// Versioned CLI JSON envelope per `PID/TECHNICAL_DESIGN.md` section 11.
public struct CLIJSONEnvelope<Payload: Encodable & Sendable>: Encodable, Sendable {
    public let schemaVersion: Int
    public let command: String
    public let data: Payload

    public init(schemaVersion: Int = 1, command: String, data: Payload) {
        self.schemaVersion = schemaVersion
        self.command = command
        self.data = data
    }
}

/// Versioned diagnostic summary returned by `sutra doctor --json`.
public struct DoctorReport: Sendable, Codable, Equatable {
    public let productName: String
    public let buildInfo: SutraBuildInfo
    public let ipcContractVersion: Int
    public let helperState: HelperRegistrationState
    public let databasePath: String
    public let databaseExists: Bool
    public let logsDirectoryPath: String
    public let status: String

    public init(
        productName: String = SutraIdentity.productName,
        buildInfo: SutraBuildInfo = .current,
        ipcContractVersion: Int = IPCContractVersion.current,
        helperState: HelperRegistrationState,
        databasePath: String,
        databaseExists: Bool,
        logsDirectoryPath: String,
        status: String
    ) {
        self.productName = productName
        self.buildInfo = buildInfo
        self.ipcContractVersion = ipcContractVersion
        self.helperState = helperState
        self.databasePath = databasePath
        self.databaseExists = databaseExists
        self.logsDirectoryPath = logsDirectoryPath
        self.status = status
    }
}

/// Captures CLI command output and exit code for testable execution.
public struct CLIRunResult: Sendable, Equatable {
    public let exitCode: SutraExitCode
    public let stdout: String
    public let stderr: String

    public init(exitCode: SutraExitCode, stdout: String = "", stderr: String = "") {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

/// Deterministic command dispatcher for the `sutra` CLI (M0 foundation).
public enum SutraCommandRunner {
    public static func run(
        arguments: [String],
        storagePaths: SutraStoragePaths = .standard(),
        fileManager: FileManager = .default
    ) -> CLIRunResult {
        let args = Array(arguments.dropFirst())
        guard let command = args.first else {
            return CLIRunResult(exitCode: .success, stdout: helpText())
        }

        let rest = Array(args.dropFirst())
        switch command {
        case "-h", "--help", "help":
            return CLIRunResult(exitCode: .success, stdout: helpText())
        case "-v", "--version", "version":
            let info = SutraBuildInfo.current
            return CLIRunResult(
                exitCode: .success,
                stdout:
                    "\(SutraIdentity.cliCommand) \(info.version) (\(info.milestone), \(info.architecture))\n"
            )
        case "status":
            return handleStatus(arguments: rest, storagePaths: storagePaths)
        case "doctor":
            return handleDoctor(
                arguments: rest,
                storagePaths: storagePaths,
                fileManager: fileManager
            )
        default:
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr:
                    "Unknown or unimplemented command '\(command)'. Run 'sutra --help' for available commands.\n"
            )
        }
    }

    private static func handleStatus(
        arguments: [String],
        storagePaths: SutraStoragePaths
    ) -> CLIRunResult {
        let wantsJSON = arguments.contains("--json")
        let unsupported = arguments.filter { $0 != "--json" }
        guard unsupported.isEmpty else {
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr:
                    "Unsupported option(s) for 'status': \(unsupported.joined(separator: ", "))\n"
            )
        }

        let snapshot = RuntimeStatusSnapshot(
            helperState: .unavailable,
            databasePath: storagePaths.databaseFileURL.path(percentEncoded: false)
        )

        if wantsJSON {
            return encodeJSON(command: "status", payload: snapshot)
        }

        let output = """
            \(SutraIdentity.productName) \(snapshot.buildInfo.version) [\(snapshot.buildInfo.milestone)]
            Helper: \(snapshot.helperState.rawValue)
            Scan roots: \(snapshot.scanRootCount)
            Indexed files: \(snapshot.indexedFileCount)
            """
        return CLIRunResult(exitCode: .success, stdout: output + "\n")
    }

    private static func handleDoctor(
        arguments: [String],
        storagePaths: SutraStoragePaths,
        fileManager: FileManager
    ) -> CLIRunResult {
        let wantsJSON = arguments.contains("--json")
        let unsupported = arguments.filter { $0 != "--json" }
        guard unsupported.isEmpty else {
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr:
                    "Unsupported option(s) for 'doctor': \(unsupported.joined(separator: ", "))\n"
            )
        }

        let dbPath = storagePaths.databaseFileURL.path(percentEncoded: false)
        let dbExists = fileManager.fileExists(atPath: dbPath)
        let report = DoctorReport(
            helperState: .unavailable,
            databasePath: dbPath,
            databaseExists: dbExists,
            logsDirectoryPath: storagePaths.logsDirectory.path(percentEncoded: false),
            status: "foundation-ready"
        )

        if wantsJSON {
            return encodeJSON(command: "doctor", payload: report)
        }

        let output = """
            Sutra Doctor (\(report.buildInfo.milestone))
            - Version: \(report.buildInfo.version) (\(report.buildInfo.architecture))
            - IPC Schema: v\(report.ipcContractVersion)
            - Helper State: \(report.helperState.rawValue) (M5 integration pending)
            - Database Path: \(report.databasePath) (exists: \(report.databaseExists ? "yes" : "no"))
            - Logs Directory: \(report.logsDirectoryPath)
            - Status: \(report.status)
            """
        return CLIRunResult(exitCode: .success, stdout: output + "\n")
    }

    private static func encodeJSON<Payload: Encodable & Sendable>(
        command: String,
        payload: Payload
    ) -> CLIRunResult {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            let envelope = CLIJSONEnvelope(command: command, data: payload)
            let data = try encoder.encode(envelope)
            let json = String(decoding: data, as: UTF8.self) + "\n"
            return CLIRunResult(exitCode: .success, stdout: json)
        } catch {
            let sutraError = SutraError(
                code: .internalFailure,
                userMessage: "Failed to encode JSON output.",
                diagnosticDetail: String(describing: error)
            )
            return CLIRunResult(
                exitCode: sutraError.exitCode,
                stderr: sutraError.description + "\n"
            )
        }
    }

    private static func helpText() -> String {
        return """
            \(SutraIdentity.productName) --- \(SutraIdentity.tagline)

            Usage:
              \(SutraIdentity.cliCommand) <command> [options]

            Commands:
              status [--json]    Show Sutra runtime and helper status
              doctor [--json]    Run local diagnostic checks
              version            Print version information
              help               Show this help message
            """ + "\n"
    }
}
