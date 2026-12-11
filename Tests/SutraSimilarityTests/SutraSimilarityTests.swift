import CoreGraphics
import Foundation
import ImageIO
import SutraCore
import SutraFileSystem
import SutraPersistence
import Testing
import UniformTypeIdentifiers

@testable import SutraSimilarity

@Suite("SutraSimilarity Hashing, Exact Duplicates & Image Similarity Tests")
struct SutraSimilarityTests {
    @Test("Exact duplicate detection uses size prefilter + SHA-256 and separates similar images")
    func exactDuplicatesAndImageSimilaritySeparation() async throws {
        let base = FileManager.default.temporaryDirectory
            .appending(path: "SutraSimTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        let folder = base.appending(path: "Files", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let storage = SutraStoragePaths(
            applicationSupportDirectory: base.appending(
                path: "AppSupport", directoryHint: .isDirectory),
            cachesDirectory: base.appending(path: "Caches", directoryHint: .isDirectory)
        )

        // Exact duplicate text files
        let payload = Data("identical-contract-content-2026".utf8)
        try payload.write(to: folder.appending(path: "contract-copy1.txt"))
        try payload.write(to: folder.appending(path: "contract-copy2.txt"))
        try Data("completely-unique-document".utf8).write(to: folder.appending(path: "unique.txt"))

        // Near-identical rendered images (different bytes, slight border/dot shift) + distinct image
        try writePNG(makeTestImage(variant: 0), to: folder.appending(path: "img-a.png"))
        try writePNG(makeTestImage(variant: 1), to: folder.appending(path: "img-b.png"))

        let db = try SutraDatabase(databaseURL: storage.databaseFileURL, mode: .readWrite)
        let scanner = FolderScanService(database: db, storagePaths: storage)
        let root = try await scanner.addRoot(at: folder)
        _ = try await scanner.scanRoot(id: root.id, triggerKind: .manual)

        let service = DuplicateDetectionService()
        let report = try await service.analyze(rootID: root.id, in: db)

        #expect(report.exactGroups.count == 1)
        #expect(report.exactGroups.first?.kind == .exactDuplicate)
        #expect(report.exactGroups.first?.items.count == 2)
        #expect(report.exactGroups.first?.items.filter(\.isSuggestedKeep).count == 1)
        #expect(report.exactGroups.first?.potentialSavingsBytes == Int64(payload.count))

        // img-a and img-b must appear under nearDuplicate or visuallySimilar (not exact!)
        let similarityClusters = report.nearDuplicateGroups + report.visuallySimilarGroups
        #expect(!similarityClusters.isEmpty)
        for group in report.visuallySimilarGroups {
            // Invariant: NEVER preselect visually similar images for deletion.
            #expect(group.items.allSatisfy { !$0.isSuggestedKeep })
        }
    }

    private func makeTestImage(variant: Int) -> CGImage {
        let width = 180
        let height = 180
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(CGColor(red: 0.95, green: 0.95, blue: 0.95, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(CGColor(red: 0.12, green: 0.25, blue: 0.55, alpha: 1))
        ctx.fill(CGRect(x: 24, y: 24, width: 132, height: 132))
        if variant == 1 {
            ctx.setFillColor(CGColor(red: 0.85, green: 0.4, blue: 0.1, alpha: 1))
            ctx.fill(CGRect(x: 24, y: 24, width: 4, height: 4))
        }
        return ctx.makeImage()!
    }

    private func writePNG(_ image: CGImage, to url: URL) throws {
        let dest = CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
        )!
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }

    @Test("50,000-image LSH clustering recovers near and visually similar clusters cleanly")
    func scale50kImageSimilarityClustering() {
        let rootID = UUID()
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        var imageFiles: [IndexedFile] = []
        var recordsByID: [UUID: FileHashRecord] = [:]
        imageFiles.reserveCapacity(50_006)
        recordsByID.reserveCapacity(50_006)

        // Spread 50,000 hashes across 64-bit space using SplitMix64 mixing so unrelated images remain >20 bits apart.
        for index in 0..<50_000 {
            let fileID = UUID()
            var z = UInt64(index + 1) &* 0x9E37_79B9_7F4A_7C15
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            let mixed = z ^ (z >> 31)

            let file = IndexedFile(
                id: fileID,
                rootID: rootID,
                identity: FileIdentity(revisionToken: "1:\(index)"),
                path: "/tmp/photos/batch_\(index / 1000)/img_\(index).jpg",
                filename: "img_\(index).jpg",
                fileExtension: "jpg",
                uti: "public.jpeg",
                sizeBytes: 120_000,
                createdAt: baseDate,
                modifiedAt: baseDate
            )
            imageFiles.append(file)
            recordsByID[fileID] = FileHashRecord(
                fileID: fileID,
                fileRevisionToken: file.identity.revisionToken,
                sizeBytes: file.sizeBytes,
                sha256Hex: String(format: "%016x", index),
                dHashHex: String(format: "%016llx", mixed)
            )
        }

        // Inject 1 near-duplicate pair (Hamming = 3 across 3 bands) and 1 visually-similar pair (Hamming = 6).
        let nearAnchor: UInt64 = 0x1111_2222_3333_4444
        // 3 differing bits spread across 3 distinct 16-bit bands
        let nearMatch: UInt64 = nearAnchor ^ 0x0001_0002_0004_0000
        let simAnchor: UInt64 = 0xAAAA_BBBB_CCCC_DDDD
        // 6 differing bits total, with <=1 differing bit in two 16-bit bands
        let simMatch: UInt64 = simAnchor ^ 0x0000_0001_0007_0013

        let injected: [(String, UInt64)] = [
            ("near-a.jpg", nearAnchor),
            ("near-b.jpg", nearMatch),
            ("sim-a.jpg", simAnchor),
            ("sim-b.jpg", simMatch),
        ]
        for (name, hash) in injected {
            let fileID = UUID()
            let file = IndexedFile(
                id: fileID,
                rootID: rootID,
                identity: FileIdentity(revisionToken: "injected:\(name)"),
                path: "/tmp/photos/seeded/\(name)",
                filename: name,
                fileExtension: "jpg",
                uti: "public.jpeg",
                sizeBytes: 250_000,
                createdAt: baseDate,
                modifiedAt: baseDate
            )
            imageFiles.append(file)
            recordsByID[fileID] = FileHashRecord(
                fileID: fileID,
                fileRevisionToken: file.identity.revisionToken,
                sizeBytes: file.sizeBytes,
                sha256Hex: "seeded-\(name)",
                dHashHex: String(format: "%016llx", hash)
            )
        }

        let start = ContinuousClock.now
        let (nearGroups, similarGroups) = DuplicateDetectionService().buildImageSimilarityGroups(
            imageFiles: imageFiles,
            recordsByID: recordsByID
        )
        let elapsed = ContinuousClock.now - start
        let elapsedSeconds =
            Double(elapsed.components.seconds)
            + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000_000.0

        #expect(elapsedSeconds < 3.0)
        #expect(
            nearGroups.contains {
                Set($0.items.map(\.file.filename)) == ["near-a.jpg", "near-b.jpg"]
            }
        )
        #expect(
            similarGroups.contains {
                Set($0.items.map(\.file.filename)) == ["sim-a.jpg", "sim-b.jpg"]
            }
        )
        for group in similarGroups {
            #expect(group.items.allSatisfy { !$0.isSuggestedKeep })
        }
    }

    @Test(
        "DuplicateKeepRule supports oldest, newest, highestResolution, shortestPath and skips visuallySimilar"
    )
    func duplicateKeepRulesSelection() {
        let rootID = UUID()
        let oldDate = Date(timeIntervalSince1970: 1_700_000_000)
        let midDate = Date(timeIntervalSince1970: 1_700_050_000)
        let newDate = Date(timeIntervalSince1970: 1_700_100_000)

        let fOldLongLow = DuplicateFileItem(
            file: IndexedFile(
                rootID: rootID,
                identity: FileIdentity(revisionToken: "1"),
                path: "/tmp/archive/very/deep/folder/photo_old.png",
                filename: "photo_old.png",
                fileExtension: "png",
                uti: "public.png",
                sizeBytes: 1000,
                createdAt: oldDate,
                modifiedAt: oldDate
            ),
            pixelWidth: 800,
            pixelHeight: 600
        )
        let fMidShortHigh = DuplicateFileItem(
            file: IndexedFile(
                rootID: rootID,
                identity: FileIdentity(revisionToken: "2"),
                path: "/tmp/p.png",
                filename: "p.png",
                fileExtension: "png",
                uti: "public.png",
                sizeBytes: 2500,
                createdAt: midDate,
                modifiedAt: midDate
            ),
            pixelWidth: 4000,
            pixelHeight: 3000
        )
        let fNewMedium = DuplicateFileItem(
            file: IndexedFile(
                rootID: rootID,
                identity: FileIdentity(revisionToken: "3"),
                path: "/tmp/shots/photo_new.png",
                filename: "photo_new.png",
                fileExtension: "png",
                uti: "public.png",
                sizeBytes: 1800,
                createdAt: newDate,
                modifiedAt: newDate
            ),
            pixelWidth: 1920,
            pixelHeight: 1080
        )

        let group = DuplicateGroup(
            kind: .nearDuplicate,
            totalBytes: 5300,
            potentialSavingsBytes: 2800,
            items: [fOldLongLow, fMidShortHigh, fNewMedium]
        )

        #expect(DuplicateKeepRule.oldest.recommendedKeepFileID(in: group) == fOldLongLow.file.id)
        #expect(DuplicateKeepRule.newest.recommendedKeepFileID(in: group) == fNewMedium.file.id)
        #expect(
            DuplicateKeepRule.highestResolution.recommendedKeepFileID(in: group)
                == fMidShortHigh.file.id)
        #expect(
            DuplicateKeepRule.shortestPath.recommendedKeepFileID(in: group)
                == fMidShortHigh.file.id)

        let visualGroup = DuplicateGroup(
            kind: .visuallySimilar,
            totalBytes: 5300,
            potentialSavingsBytes: 0,
            items: [fOldLongLow, fMidShortHigh, fNewMedium]
        )
        for rule in DuplicateKeepRule.allCases {
            #expect(rule.recommendedKeepFileID(in: visualGroup) == nil)
        }
    }
}
