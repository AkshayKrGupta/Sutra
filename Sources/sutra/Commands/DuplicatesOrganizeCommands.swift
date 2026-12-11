import Foundation
import SutraConfiguration
import SutraCore
import SutraFileOperations
import SutraIPC
import SutraIntelligence
import SutraPersistence
import SutraSimilarity

enum DuplicatesOrganizeCommands {
    static func handleDuplicates(
        arguments: [String],
        context: CLICommandContext
    ) async -> CLIRunResult {
        var wantsJSON = false
        var exactOnly = false
        var similarOnly = false
        var forceRecompute = false

        for arg in arguments {
            switch arg {
            case "--json": wantsJSON = true
            case "--exact": exactOnly = true
            case "--similar-images": similarOnly = true
            case "--rescan": forceRecompute = true
            default:
                return CLIRunResult(
                    exitCode: .invalidArguments,
                    stderr: "Unknown option '\(arg)' for 'duplicates'.\n"
                )
            }
        }

        return await CLIFormatting.runWithDatabaseErrors(
            command: "duplicates",
            asJSON: wantsJSON,
            fallbackMessage: "Duplicate analysis failed."
        ) {
            guard context.databaseExists else {
                throw SutraError(
                    code: .indexUnavailable,
                    userMessage:
                        "Sutra database has not been initialized yet. Run 'sutra scan <folder>' first."
                )
            }
            let recompute = forceRecompute
            let response = try await context.sendWithOptionalHelper(
                .analyzeDuplicates(rootID: nil, forceRecompute: recompute)
            ) {
                let db = try context.openReadWriteDatabase()
                let report = try await DuplicateDetectionService().analyze(
                    forceRecompute: recompute,
                    in: db
                )
                return .duplicateReport(report)
            }
            guard case .duplicateReport(let fullReport) = response else {
                throw SutraError(
                    code: .internalFailure,
                    userMessage: "Unexpected helper response during duplicate analysis."
                )
            }

            let filtered = DuplicateAnalysisReport(
                exactGroups: (!similarOnly || exactOnly) ? fullReport.exactGroups : [],
                nearDuplicateGroups: (!exactOnly || similarOnly)
                    ? fullReport.nearDuplicateGroups : [],
                visuallySimilarGroups: (!exactOnly || similarOnly)
                    ? fullReport.visuallySimilarGroups : [],
                hashedCandidateCount: fullReport.hashedCandidateCount,
                imageCandidateCount: fullReport.imageCandidateCount
            )

            if wantsJSON {
                return CLIFormatting.encodeJSON(command: "duplicates", payload: filtered)
            }
            return CLIRunResult(
                exitCode: .success,
                stdout: formatDuplicatesText(
                    filtered,
                    includeExact: !similarOnly || exactOnly,
                    includeSimilar: !exactOnly || similarOnly
                )
            )
        }
    }

    static func handleOrganize(
        arguments: [String],
        context: CLICommandContext
    ) async -> CLIRunResult {
        guard let subcommand = arguments.first else {
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr:
                    "Usage: sutra organize <analyse|apply> [<folder-path-or-root-id>] [options]\n"
            )
        }
        let rest = Array(arguments.dropFirst())
        switch subcommand {
        case "analyse", "analyze":
            return await handleOrganizeAnalyse(arguments: rest, context: context)
        case "apply":
            return await handleOrganizeApply(arguments: rest, context: context)
        default:
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr:
                    "Usage: sutra organize <analyse|apply> [<folder-path-or-root-id>] [options]\n"
            )
        }
    }

    private static func handleOrganizeAnalyse(
        arguments: [String],
        context: CLICommandContext
    ) async -> CLIRunResult {
        let wantsJSON = arguments.contains("--json")
        let flatten = arguments.contains("--flatten")
        let positional = arguments.filter { $0 != "--json" && $0 != "--flatten" }
        guard positional.count <= 1 else {
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr:
                    "Usage: sutra organize analyse [<folder-path-or-root-id>] [--flatten] [--json]\n"
            )
        }

        return await CLIFormatting.runWithDatabaseErrors(
            command: "organize.analyse",
            asJSON: wantsJSON,
            fallbackMessage: "Folder organization analysis failed."
        ) {
            let rootID = try await resolveOptionalRootID(
                identifier: positional.first,
                context: context
            )
            let prefs = loadPreferences(context: context)
            let proposal: FolderOrganizationProposal
            if flatten {
                let rwDB = try context.openReadWriteDatabase()
                proposal = try await FolderOrganizerService().analyzeFolder(
                    rootID: rootID,
                    preferences: prefs,
                    flattenAlreadyOrganized: true,
                    in: rwDB
                )
            } else {
                let response = try await context.sendWithOptionalHelper(
                    .analyzeOrganizer(rootID: rootID)
                ) {
                    let rwDB = try context.openReadWriteDatabase()
                    return .organizerProposal(
                        try await FolderOrganizerService().analyzeFolder(
                            rootID: rootID,
                            preferences: prefs,
                            in: rwDB
                        )
                    )
                }
                guard case .organizerProposal(let unwrapped) = response else {
                    throw SutraError(
                        code: .internalFailure,
                        userMessage: "Unexpected helper response during Organizer analysis."
                    )
                }
                proposal = unwrapped
            }

            if wantsJSON {
                return CLIFormatting.encodeJSON(command: "organize.analyse", payload: proposal)
            }
            return CLIRunResult(exitCode: .success, stdout: formatOrganizeText(proposal))
        }
    }

    private static func handleOrganizeApply(
        arguments: [String],
        context: CLICommandContext
    ) async -> CLIRunResult {
        guard let parsed = parseOrganizeApplyFlags(arguments) else {
            return CLIRunResult(
                exitCode: .invalidArguments,
                stderr:
                    "Usage: sutra organize apply [<folder-or-root-id>] [--category <name>] [--collision skip|rename] [--flatten] [--apply] [--json]\n"
            )
        }

        return await CLIFormatting.runWithDatabaseErrors(
            command: "organize.apply",
            asJSON: parsed.wantsJSON,
            fallbackMessage: "Folder organization apply failed."
        ) {
            let rootID = try await resolveOptionalRootID(
                identifier: parsed.rootIdentifier,
                context: context
            )
            let rwDB = try context.openReadWriteDatabase()
            let proposal = try await FolderOrganizerService().analyzeFolder(
                rootID: rootID,
                preferences: loadPreferences(context: context),
                flattenAlreadyOrganized: parsed.flatten,
                in: rwDB
            )
            let moves = proposal.proposedMoves.filter { move in
                guard let category = parsed.category else { return true }
                return move.proposedCategory.caseInsensitiveCompare(category) == .orderedSame
            }
            if !parsed.shouldApply {
                if parsed.wantsJSON {
                    return CLIFormatting.encodeJSON(
                        command: "organize.apply.preview", payload: moves)
                }
                if moves.isEmpty {
                    return CLIRunResult(exitCode: .success, stdout: "No proposed moves to apply.\n")
                }
                let lines =
                    ["Dry-run preview (\(moves.count) proposed move(s)) — pass --apply to execute:"]
                    + moves.map { "  • \($0.sourcePath) -> \($0.proposedDestinationPath)" }
                return CLIRunResult(
                    exitCode: .success, stdout: lines.joined(separator: "\n") + "\n")
            }

            let requests = moves.map {
                FileMoveRequest(fileID: $0.fileID, destinationPath: $0.proposedDestinationPath)
            }
            let response = try await context.sendWithOptionalHelper(
                .applyOrganizerMoves(requests: requests, collisionPolicy: parsed.collisionPolicy)
            ) {
                .fileOperations(
                    try await SafeFileOperationService().applyMoves(
                        requests: requests,
                        collisionPolicy: parsed.collisionPolicy,
                        in: rwDB
                    )
                )
            }
            guard case .fileOperations(let entries) = response else {
                throw SutraError(
                    code: .internalFailure,
                    userMessage: "Unexpected helper response while applying Organizer moves."
                )
            }
            if parsed.wantsJSON {
                return CLIFormatting.encodeJSON(command: "organize.apply", payload: entries)
            }
            let completed = entries.filter { $0.status == .completed }.count
            let batchLabel = entries.first?.batchID.uuidString ?? "none"
            return CLIRunResult(
                exitCode: .success,
                stdout: "Applied \(completed) of \(entries.count) move(s) (batch \(batchLabel)).\n"
            )
        }
    }

    private static func parseOrganizeApplyFlags(
        _ arguments: [String]
    ) -> (
        wantsJSON: Bool,
        shouldApply: Bool,
        flatten: Bool,
        category: String?,
        collisionPolicy: MoveCollisionPolicy,
        rootIdentifier: String?
    )? {
        var wantsJSON = false
        var shouldApply = false
        var flatten = false
        var category: String?
        var collisionPolicy: MoveCollisionPolicy = .renameWithSuffix
        var rootIdentifier: String?
        var index = 0
        while index < arguments.count {
            let arg = arguments[index]
            switch arg {
            case "--json":
                wantsJSON = true
                index += 1
            case "--apply":
                shouldApply = true
                index += 1
            case "--flatten":
                flatten = true
                index += 1
            case "--category":
                guard index + 1 < arguments.count else { return nil }
                category = arguments[index + 1]
                index += 2
            case "--collision":
                guard index + 1 < arguments.count else { return nil }
                switch arguments[index + 1].lowercased() {
                case "skip": collisionPolicy = .skip
                case "rename", "renamewithsuffix": collisionPolicy = .renameWithSuffix
                default: return nil
                }
                index += 2
            default:
                guard !arg.hasPrefix("-"), rootIdentifier == nil else { return nil }
                rootIdentifier = arg
                index += 1
            }
        }
        return (wantsJSON, shouldApply, flatten, category, collisionPolicy, rootIdentifier)
    }

    private static func resolveOptionalRootID(
        identifier: String?,
        context: CLICommandContext
    ) async throws -> UUID? {
        guard let identifier else { return nil }
        let readOnlyDB = try context.openExistingReadOnlyDatabase()
        guard let root = try await context.resolveRoot(identifier: identifier, in: readOnlyDB)
        else {
            throw SutraError(
                code: .invalidInput,
                userMessage:
                    "No registered root matched '\(identifier)'. Register it with 'sutra roots add' first."
            )
        }
        return root.id
    }

    private static func loadPreferences(context: CLICommandContext) -> SutraPreferences {
        (try? SutraPreferencesStore(storagePaths: context.storagePaths)
            .load(fileManager: context.fileManager))
            ?? .default
    }

    private static func formatDuplicatesText(
        _ report: DuplicateAnalysisReport,
        includeExact: Bool,
        includeSimilar: Bool
    ) -> String {
        var lines: [String] = []
        if includeExact {
            lines.append("Exact Duplicate Groups: \(report.exactGroups.count)")
            for (idx, group) in report.exactGroups.enumerated() {
                let savings = ByteCountFormatter.string(
                    fromByteCount: group.potentialSavingsBytes,
                    countStyle: .file
                )
                lines.append(
                    "  [\(idx + 1)] \(group.items.count) identical files (reclaimable \(savings)):"
                )
                for item in group.items {
                    let tag = item.isSuggestedKeep ? "KEEP" : "DUP "
                    lines.append("      \(tag) \(item.file.path)")
                }
            }
        }
        if includeSimilar {
            lines.append("Near-Duplicate Image Groups: \(report.nearDuplicateGroups.count)")
            for (idx, group) in report.nearDuplicateGroups.enumerated() {
                lines.append("  [\(idx + 1)] \(group.items.count) near-duplicate images:")
                for item in group.items {
                    lines.append("      \(item.file.path)")
                }
            }
            lines.append(
                "Visually Similar Image Groups (review manually, never preselected): \(report.visuallySimilarGroups.count)"
            )
            for (idx, group) in report.visuallySimilarGroups.enumerated() {
                lines.append("  [\(idx + 1)] \(group.items.count) visually similar images:")
                for item in group.items {
                    lines.append("      \(item.file.path)")
                }
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func formatOrganizeText(_ proposal: FolderOrganizationProposal) -> String {
        let totalSize = ByteCountFormatter.string(
            fromByteCount: proposal.totalBytes,
            countStyle: .file
        )
        let dupSavings = ByteCountFormatter.string(
            fromByteCount: proposal.duplicateReclaimableBytes,
            countStyle: .file
        )
        var lines = [
            "Organizer Proposal (Read-only analysis — no files moved): \(proposal.rootPath)",
            "- Total files: \(proposal.totalFiles) (\(totalSize))",
            "- Duplicates: \(proposal.duplicateFileCount) exact duplicate file(s) (\(dupSavings) reclaimable)",
            "- Classification provider: \(proposal.providerDescription)",
            "- Suggested categories:",
        ]
        for bucket in proposal.suggestedCategories {
            lines.append("  • \(bucket.category): \(bucket.fileCount) file(s)")
        }
        lines.append("- Proposed moves: \(proposal.proposedMoves.count)")
        for move in proposal.proposedMoves.prefix(20) {
            lines.append("  • \(move.filename) -> \(move.proposedCategory)/")
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
