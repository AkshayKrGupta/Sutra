import Foundation
import SutraConfiguration
import SutraCore
import SutraIPC
import SutraPersistence

/// Versioned CLI JSON envelope per TECHNICAL_DESIGN.md section 11.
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

/// Versioned CLI JSON error payload emitted on `stderr` when `--json` fails.
public struct CLIErrorPayload: Codable, Equatable, Sendable {
    public let code: String
    public let exitCode: Int32
    public let userMessage: String
    public let diagnosticDetail: String?

    public init(error: SutraError) {
        self.code = error.code.rawValue
        self.exitCode = error.exitCode.rawValue
        self.userMessage = error.userMessage
        self.diagnosticDetail = error.diagnosticDetail
    }
}

/// Versioned CLI JSON error envelope matching `CLIJSONEnvelope` (`schemaVersion = 1`).
public struct CLIJSONErrorEnvelope: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let command: String
    public let error: CLIErrorPayload

    public init(schemaVersion: Int = 1, command: String, error: SutraError) {
        self.schemaVersion = schemaVersion
        self.command = command
        self.error = CLIErrorPayload(error: error)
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

/// Shared execution environment and helper utilities injected into CLI command handlers.
struct CLICommandContext {
    let storagePaths: SutraStoragePaths
    let fileManager: FileManager
    let helperController: BackgroundHelperController?

    init(
        storagePaths: SutraStoragePaths,
        fileManager: FileManager,
        helperController: BackgroundHelperController?
    ) {
        self.storagePaths = storagePaths
        self.fileManager = fileManager
        if let helperController {
            self.helperController = helperController
        } else if storagePaths.databaseFileURL == SutraStoragePaths.standard().databaseFileURL {
            self.helperController = BackgroundHelperController()
        } else {
            self.helperController = nil
        }
    }

    var databasePath: String {
        storagePaths.databaseFileURL.path(percentEncoded: false)
    }

    var databaseExists: Bool {
        fileManager.fileExists(atPath: databasePath)
    }

    func openExistingReadOnlyDatabase() throws -> SutraDatabase {
        guard databaseExists else {
            throw SutraError(
                code: .indexUnavailable,
                userMessage:
                    "Sutra database has not been initialized yet. Run 'sutra scan <folder>' first."
            )
        }
        return try SutraDatabase(databaseURL: storagePaths.databaseFileURL, mode: .readOnly)
    }

    func openReadWriteDatabase() throws -> SutraDatabase {
        try SutraDatabase(databaseURL: storagePaths.databaseFileURL, mode: .readWrite)
    }

    func sendWithOptionalHelper(
        _ request: IPCRequest,
        localFallback: () async throws -> IPCResponse
    ) async throws -> IPCResponse {
        if let helperController {
            return try await helperController.client.sendWithFallback(
                request,
                localFallback: localFallback
            )
        }
        let response = try await localFallback()
        if case .failure(let code, let message) = response {
            throw SutraError(code: code, userMessage: message)
        }
        return response
    }

    func resolveRoot(identifier: String, in database: SutraDatabase) async throws -> ScanRoot? {
        try await resolveByIDOrPath(
            identifier: identifier,
            isDirectory: true,
            in: database,
            byID: { id, conn in try ScanRootRepository.find(byID: id, on: conn) },
            byPath: { path, conn in try ScanRootRepository.find(byPath: path, on: conn) }
        )
    }

    func resolveIndexedFile(
        identifier: String,
        in database: SutraDatabase
    ) async throws -> IndexedFile? {
        try await resolveByIDOrPath(
            identifier: identifier,
            isDirectory: false,
            in: database,
            byID: { id, conn in try IndexedFileRepository.find(byID: id, on: conn) },
            byPath: { path, conn in try IndexedFileRepository.find(byPath: path, on: conn) }
        )
    }

    private func resolveByIDOrPath<Record: Sendable>(
        identifier: String,
        isDirectory: Bool,
        in database: SutraDatabase,
        byID: @Sendable (UUID, SQLiteConnection) throws -> Record?,
        byPath: @Sendable (String, SQLiteConnection) throws -> Record?
    ) async throws -> Record? {
        if let uuid = UUID(uuidString: identifier) {
            return try await database.read { conn in
                try byID(uuid, conn)
            }
        }
        let expanded = NSString(string: identifier).expandingTildeInPath
        let canonical = SutraStoragePaths.normalizedPath(
            for: URL(fileURLWithPath: expanded, isDirectory: isDirectory),
            resolvingSymlinks: true
        )
        return try await database.read { conn in
            if let exact = try byPath(canonical, conn) {
                return exact
            }
            return try byPath(expanded, conn)
        }
    }
}

/// Shared CLI parsing, JSON serialization, and error-envelope helpers.
enum CLIFormatting {
    static func parsePositiveInt(at valueIndex: Int, in arguments: [String]) -> Int? {
        guard valueIndex < arguments.count, let parsed = Int(arguments[valueIndex]), parsed > 0
        else {
            return nil
        }
        return parsed
    }

    static func withErrorHandling(
        command: String? = nil,
        asJSON: Bool = false,
        fallbackCode: SutraErrorCode = .databaseFailure,
        fallbackMessage: String,
        operation: () async throws -> CLIRunResult?
    ) async -> CLIRunResult? {
        do {
            return try await operation()
        } catch let error as SutraError {
            return failureResult(for: error, command: command, asJSON: asJSON)
        } catch {
            return failureResult(
                for: SutraError(
                    code: fallbackCode,
                    userMessage: fallbackMessage,
                    diagnosticDetail: error.localizedDescription
                ),
                command: command,
                asJSON: asJSON
            )
        }
    }

    static func runWithDatabaseErrors(
        command: String? = nil,
        asJSON: Bool = false,
        fallbackCode: SutraErrorCode = .databaseFailure,
        fallbackMessage: String,
        operation: () async throws -> CLIRunResult
    ) async -> CLIRunResult {
        await withErrorHandling(
            command: command,
            asJSON: asJSON,
            fallbackCode: fallbackCode,
            fallbackMessage: fallbackMessage
        ) {
            try await operation()
        }
            ?? failureResult(
                for: SutraError(code: fallbackCode, userMessage: fallbackMessage),
                command: command,
                asJSON: asJSON
            )
    }

    static func failureResult(
        for error: SutraError,
        command: String? = nil,
        asJSON: Bool = false
    ) -> CLIRunResult {
        if asJSON, let command {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let envelope = CLIJSONErrorEnvelope(command: command, error: error)
            if let data = try? encoder.encode(envelope) {
                return CLIRunResult(
                    exitCode: error.exitCode,
                    stderr: String(decoding: data, as: UTF8.self) + "\n"
                )
            }
        }
        return CLIRunResult(exitCode: error.exitCode, stderr: error.description + "\n")
    }

    static func encodeJSON<Payload: Encodable & Sendable>(
        command: String,
        payload: Payload
    ) -> CLIRunResult {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        do {
            let envelope = CLIJSONEnvelope(command: command, data: payload)
            let data = try encoder.encode(envelope)
            return CLIRunResult(
                exitCode: .success,
                stdout: String(decoding: data, as: UTF8.self) + "\n"
            )
        } catch {
            let sutraError = SutraError(
                code: .internalFailure,
                userMessage: "Failed to encode JSON output.",
                diagnosticDetail: String(describing: error)
            )
            return CLIRunResult(
                exitCode: sutraError.exitCode,
                stderr: sutraError.userMessage + "\n"
            )
        }
    }
}
