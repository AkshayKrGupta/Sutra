import Foundation
import SutraCore
import SutraIPC

/// Deterministic command dispatcher for the `sutra` CLI.
public enum SutraCommandRunner {
    public static func run(
        arguments: [String],
        storagePaths: SutraStoragePaths = .standard(),
        fileManager: FileManager = .default,
        helperController: BackgroundHelperController? = nil
    ) async -> CLIRunResult {
        let context = CLICommandContext(
            storagePaths: storagePaths,
            fileManager: fileManager,
            helperController: helperController
        )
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
            return await StatusDoctorCommands.handleStatus(arguments: rest, context: context)
        case "doctor":
            return await StatusDoctorCommands.handleDoctor(arguments: rest, context: context)
        case "completions":
            return CompletionsCommand.handleCompletions(arguments: rest)
        case "roots":
            return await RootsScanCommands.handleRoots(arguments: rest, context: context)
        case "scan":
            return await RootsScanCommands.handleScan(arguments: rest, context: context)
        case "files":
            return await FilesInspectQueueCommands.handleFiles(arguments: rest, context: context)
        case "inspect":
            return await FilesInspectQueueCommands.handleInspect(arguments: rest, context: context)
        case "queue":
            return await FilesInspectQueueCommands.handleQueue(arguments: rest, context: context)
        case "search":
            return await SearchCommand.handleSearch(arguments: rest, context: context)
        case "ask":
            return await AskCommand.handleAsk(arguments: rest, context: context)
        case "tag":
            return await TagCollectionsCommands.handleTag(arguments: rest, context: context)
        case "collections":
            return await CollectionsCommands.handleCollections(
                arguments: rest,
                context: context
            )
        case "duplicates":
            return await DuplicatesOrganizeCommands.handleDuplicates(
                arguments: rest,
                context: context
            )
        case "organize":
            return await DuplicatesOrganizeCommands.handleOrganize(
                arguments: rest,
                context: context
            )
        case "trash":
            return await TrashRestoreHistoryCommands.handleTrash(arguments: rest, context: context)
        case "restore":
            return await TrashRestoreHistoryCommands.handleRestore(
                arguments: rest,
                context: context
            )
        case "history":
            return await TrashRestoreHistoryCommands.handleHistory(
                arguments: rest,
                context: context
            )
        case "pause":
            return await PreferencesMaintenanceCommands.handlePauseResume(
                paused: true,
                arguments: rest,
                context: context
            )
        case "resume":
            return await PreferencesMaintenanceCommands.handlePauseResume(
                paused: false,
                arguments: rest,
                context: context
            )
        case "config":
            return await PreferencesMaintenanceCommands.handleConfig(
                arguments: rest,
                context: context
            )
        case "reset":
            return await PreferencesMaintenanceCommands.handleReset(
                arguments: rest,
                context: context
            )
        default:
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr:
                    "Unknown or unimplemented command '\(command)'. Run 'sutra --help' for available commands.\n"
            )
        }
    }

    private static func helpText() -> String {
        return """
            \(SutraIdentity.productName) --- \(SutraIdentity.tagline)

            Usage:
              \(SutraIdentity.cliCommand) <command> [options]

            Commands:
              status [--json]                   Show Sutra runtime and index counts
              roots list [--json]               List user-selected folder locations
              roots add <path> [--json]         Register a folder location for indexing
              roots remove <id|path> [--json]   Remove a folder location and its index rows
              roots exclude <id|path> [--add <glob>] [--remove <glob>] [--clear] [--json]
                                                Inspect or edit per-root exclusion patterns
              scan [<path|id>] [--no-extract] [--json]
                                                Discover, reconcile, and extract selected folder(s)
              search <query> [--type <t>] [--in all|filename|content|ocr] [--folder <name>] [--after YYYY-MM-DD] [--before YYYY-MM-DD] [--sort relevance|modified|size|name] [--limit <n>] [--json]
                                                Search indexed filenames, extracted text, OCR text, and tags
              ask "<question>" [--folder <name>] [--type <t>] [--tag <tag>] [--limit <n>] [--json]
                                                Ask grounded questions with page citations from local files
              tag <list|add|remove> ... [--json]
                                                List, add, or remove file tags and sync search index
              collections <list|create|delete|run> ... [--json]
                                                Manage and run saved Smart Collections
              duplicates [--exact] [--similar-images] [--rescan] [--json]
                                                Detect exact SHA-256 duplicates and visually similar images
              organize analyse [<path|id>] [--flatten] [--json]
                                                Analyze folder composition and propose non-autonomous organization
              organize apply [<path|id>] [--category <name>] [--collision skip|rename] [--apply] [--json]
                                                Preview (--apply to execute) recoverable Organizer file moves
              trash <file|id>... --apply [--json]
                                                Preview (--apply to execute) recoverable moves to macOS Trash
              restore <operation-id> [--rename-on-conflict] [--json]
                                                Restore a journaled Trash operation cleanly
              history [--limit <n>] [--json]    List journaled Trash and Restore operations
              files [--root <id|path>] [--status <state>] [--limit <n>] [--json]
                                                Inspect stored file metadata
              inspect <file-id|path> [--json]   Inspect extracted content and page/OCR provenance
              queue [--failed] [--retry] [--limit <n>] [--json]
                                                Inspect or retry extraction/OCR jobs
              pause [--json]                    Pause automatic indexing in saved preferences
              resume [--json]                   Resume automatic indexing in saved preferences
              config [--reset-shortcut] [--json]
                                                Inspect or update local configuration preferences
              reset [--include-preferences] [--apply] [--json]
                                                Preview (--apply to remove) local Sutra index and caches
              doctor [--json] [--export <path>]
                                                Run local diagnostics or export a redacted bundle
              completions <zsh|bash|fish>       Print shell completion script to stdout
              version                           Print version information
              help                              Show this help message
            """ + "\n"
    }
}
