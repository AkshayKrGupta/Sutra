import Foundation

/// User-selectable strategy for choosing the copy to keep inside Exact or Near-Duplicate groups (`M11`).
///
/// Visually Similar image groups are always excluded from automatic keep/trash selection (`ADR-014`).
public enum DuplicateKeepRule: String, Sendable, Codable, Equatable, CaseIterable, Identifiable {
    case oldest
    case newest
    case highestResolution
    case shortestPath

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .oldest: "Keep Oldest"
        case .newest: "Keep Newest"
        case .highestResolution: "Keep Highest Resolution"
        case .shortestPath: "Keep Shortest Path"
        }
    }

    /// Selects the file ID to keep for `group`, returning `nil` for `.visuallySimilar` groups (`ADR-014`).
    public func recommendedKeepFileID(
        in group: DuplicateGroup,
        resolutionHints: [UUID: Int] = [:]
    ) -> UUID? {
        guard group.kind != .visuallySimilar else { return nil }
        return orderedItems(group.items, resolutionHints: resolutionHints).first?.file.id
    }

    /// Orders items from most-preferred keep candidate to least-preferred keep candidate.
    public func orderedItems(
        _ items: [DuplicateFileItem],
        resolutionHints: [UUID: Int] = [:]
    ) -> [DuplicateFileItem] {
        items.sorted { lhs, rhs in
            compare(lhs, rhs, resolutionHints: resolutionHints)
        }
    }

    private func compare(
        _ lhs: DuplicateFileItem,
        _ rhs: DuplicateFileItem,
        resolutionHints: [UUID: Int]
    ) -> Bool {
        let lhsDate = lhs.file.createdAt ?? lhs.file.modifiedAt ?? lhs.file.indexedAt
        let rhsDate = rhs.file.createdAt ?? rhs.file.modifiedAt ?? rhs.file.indexedAt

        switch self {
        case .oldest:
            if lhsDate != rhsDate { return lhsDate < rhsDate }
        case .newest:
            if lhsDate != rhsDate { return lhsDate > rhsDate }
        case .highestResolution:
            let lhsPixels = resolutionHints[lhs.file.id] ?? lhs.pixelCount ?? 0
            let rhsPixels = resolutionHints[rhs.file.id] ?? rhs.pixelCount ?? 0
            if lhsPixels != rhsPixels { return lhsPixels > rhsPixels }
            if lhs.file.sizeBytes != rhs.file.sizeBytes {
                return lhs.file.sizeBytes > rhs.file.sizeBytes
            }
            if lhsDate != rhsDate { return lhsDate < rhsDate }
        case .shortestPath:
            if lhs.file.path.count != rhs.file.path.count {
                return lhs.file.path.count < rhs.file.path.count
            }
            if lhsDate != rhsDate { return lhsDate < rhsDate }
        }

        if lhs.file.path.count != rhs.file.path.count {
            return lhs.file.path.count < rhs.file.path.count
        }
        return lhs.file.path < rhs.file.path
    }
}
