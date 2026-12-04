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
}
