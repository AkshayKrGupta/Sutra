import Foundation
import SutraConfiguration
import SutraCore
import SutraFileSystem
import SutraPersistence
import Testing

@testable import SutraIntelligence

@Suite("SutraIntelligence Deterministic & Folder Organizer Proposal Tests")
struct SutraIntelligenceTests {
    @Test("FolderOrganizerService analyzes folder without moving files on disk")
    func organizerProducesProposalWithoutMovingFiles() async throws {
        let base = FileManager.default.temporaryDirectory
            .appending(path: "SutraIntelTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        let folder = base.appending(path: "Inbox", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let invoiceURL = folder.appending(path: "january-invoice.pdf")
        let dataURL = folder.appending(path: "budget.csv")
        let shotURL = folder.appending(path: "Screenshot 2026.png")
        try Data("invoice total due $500".utf8).write(to: invoiceURL)
        try Data("a,b,c\n1,2,3".utf8).write(to: dataURL)
        try Data("fake png bytes".utf8).write(to: shotURL)

        let storage = SutraStoragePaths(
            applicationSupportDirectory: base.appending(
                path: "AppSupport", directoryHint: .isDirectory),
            cachesDirectory: base.appending(path: "Caches", directoryHint: .isDirectory)
        )
        let db = try SutraDatabase(databaseURL: storage.databaseFileURL, mode: .readWrite)
        let scanner = FolderScanService(database: db, storagePaths: storage)
        let root = try await scanner.addRoot(at: folder)
        _ = try await scanner.scanRoot(id: root.id, triggerKind: .manual)

        let service = FolderOrganizerService()
        let prefs = SutraPreferences(isOnDeviceAIEnabled: false)
        let proposal = try await service.analyzeFolder(rootID: root.id, preferences: prefs, in: db)

        #expect(proposal.totalFiles == 3)
        #expect(proposal.typeDistribution.count == 3)
        #expect(proposal.suggestedCategories.contains { $0.category == "Finance & Receipts" })
        #expect(proposal.suggestedCategories.contains { $0.category == "Spreadsheets & Data" })
        #expect(proposal.suggestedCategories.contains { $0.category == "Screenshots" })
        #expect(proposal.proposedMoves.count == 3)

        // Proposal must NEVER relocate original files on disk.
        #expect(FileManager.default.fileExists(atPath: invoiceURL.path(percentEncoded: false)))
        #expect(FileManager.default.fileExists(atPath: dataURL.path(percentEncoded: false)))
        #expect(FileManager.default.fileExists(atPath: shotURL.path(percentEncoded: false)))
    }

    @Test("SearchQueryInterpreter translates natural-language queries into validated SearchQuery")
    func naturalLanguageQueryInterpretation() async throws {
        let interpreter = SearchQueryInterpreter()
        let fixedNow = Date(timeIntervalSince1970: 1_772_323_200)  // 2026-03-01T00:00:00Z
        let result = try await interpreter.interpret(
            "Find invoice PDFs from Downloads larger than 5 MB last month",
            preferences: SutraPreferences(isOnDeviceAIEnabled: false),
            knownRoots: ["Downloads", "Documents"],
            now: fixedNow
        )

        #expect(!result.usedAppleFoundationModels)
        #expect(result.parsedQuery.typeFilter == "pdf")
        #expect(result.parsedQuery.folderFilter == "Downloads")
        #expect(result.parsedQuery.sizeFilter?.bytes == 5_000_000)
        #expect(result.parsedQuery.afterDate != nil)
        #expect(result.parsedQuery.terms == ["invoice"])
        #expect(result.translatedQueryString.contains("type:pdf"))
        #expect(result.translatedQueryString.contains("in:Downloads"))
    }

    @Test(
        "FolderOrganizerService respects already-organized category subdirectories unless flatten requested"
    )
    func organizerHierarchyAwareness() async throws {
        let base = FileManager.default.temporaryDirectory
            .appending(path: "SutraHierarchy-\(UUID().uuidString)", directoryHint: .isDirectory)
        let folder = base.appending(path: "Vault", directoryHint: .isDirectory)
        let alreadyDir = folder.appending(
            path: "Finance & Receipts/2026", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: alreadyDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        try Data("nested invoice".utf8).write(to: alreadyDir.appending(path: "march-invoice.pdf"))
        try Data("loose invoice".utf8).write(to: folder.appending(path: "april-invoice.pdf"))

        let storage = SutraStoragePaths(
            applicationSupportDirectory: base.appending(
                path: "AppSupport", directoryHint: .isDirectory),
            cachesDirectory: base.appending(path: "Caches", directoryHint: .isDirectory)
        )
        let db = try SutraDatabase(databaseURL: storage.databaseFileURL, mode: .readWrite)
        let scanner = FolderScanService(database: db, storagePaths: storage)
        let root = try await scanner.addRoot(at: folder)
        _ = try await scanner.scanRoot(id: root.id, triggerKind: .manual)

        let service = FolderOrganizerService()
        let prefs = SutraPreferences(isOnDeviceAIEnabled: false)

        let standardProposal = try await service.analyzeFolder(
            rootID: root.id,
            preferences: prefs,
            flattenAlreadyOrganized: false,
            in: db
        )
        #expect(standardProposal.proposedMoves.map(\.filename) == ["april-invoice.pdf"])
        #expect(standardProposal.proposedMoves.first?.insightSummary != nil)

        let flattenedProposal = try await service.analyzeFolder(
            rootID: root.id,
            preferences: prefs,
            flattenAlreadyOrganized: true,
            in: db
        )
        #expect(flattenedProposal.proposedMoves.count == 2)
    }
}
