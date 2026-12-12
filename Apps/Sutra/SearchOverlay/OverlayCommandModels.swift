import Foundation

/// Search modes defined in `ADR-010`.
enum OverlaySearchMode: Equatable, Sendable {
    case fileSearch
    case commandMode
    case askMode
}

/// Built-in and dynamic commands surfaced when typing `>` in the floating overlay.
struct OverlayCommandItem: Identifiable, Equatable, Sendable {
    enum Kind: Hashable, Sendable {
        case openMainWindow
        case openFullSearch
        case openAskMyFiles
        case openLocations
        case openDuplicates
        case openOrganizer
        case openActivity
        case openSettings
        case toggleAppearance
        case scanAllLocations
        case scanRoot(UUID)
        case retryFailedJobs
        case pauseIndexing
        case resumeIndexing
        case lockApp
        case copyDatabasePath
    }

    let kind: Kind
    let title: String
    let subtitle: String
    let symbolName: String
    let keywords: [String]

    var id: String {
        switch kind {
        case .scanRoot(let id): "scanRoot-\(id.uuidString)"
        default: "\(kind)"
        }
    }

    static let allCommands: [OverlayCommandItem] = [
        OverlayCommandItem(
            kind: .openFullSearch,
            title: "Open in Full Search",
            subtitle: "Expand results in the main window Search view",
            symbolName: "arrow.up.left.and.arrow.down.right",
            keywords: ["search", "expand", "window", "results"]
        ),
        OverlayCommandItem(
            kind: .openAskMyFiles,
            title: "Open Ask My Files",
            subtitle: "Ask grounded questions with page citations across indexed files",
            symbolName: "bubble.left.and.text.bubble.right",
            keywords: ["ask", "qa", "question", "citations", "ai"]
        ),
        OverlayCommandItem(
            kind: .scanAllLocations,
            title: "Scan All Locations",
            subtitle: "Discover changed files and run pending extraction",
            symbolName: "arrow.clockwise",
            keywords: ["scan", "refresh", "index", "folders"]
        ),
        OverlayCommandItem(
            kind: .pauseIndexing,
            title: "Pause Indexing",
            subtitle: "Pause background extraction and scheduled scans",
            symbolName: "pause.circle",
            keywords: ["pause", "indexing", "battery", "quiet"]
        ),
        OverlayCommandItem(
            kind: .resumeIndexing,
            title: "Resume Indexing",
            subtitle: "Resume background extraction and scheduled scans",
            symbolName: "play.circle",
            keywords: ["resume", "indexing", "start"]
        ),
        OverlayCommandItem(
            kind: .lockApp,
            title: "Lock Sutra",
            subtitle: "Lock Sutra behind Touch ID / macOS authentication",
            symbolName: "lock",
            keywords: ["lock", "security", "privacy", "touchid"]
        ),
        OverlayCommandItem(
            kind: .openLocations,
            title: "Manage Locations",
            subtitle: "Add or remove folders Sutra is allowed to read",
            symbolName: "externaldrive",
            keywords: ["folders", "locations", "roots"]
        ),
        OverlayCommandItem(
            kind: .openDuplicates,
            title: "Open Duplicate Finder",
            subtitle: "Review exact duplicates, similar images, and Trash recovery",
            symbolName: "square.on.square",
            keywords: ["duplicates", "similar", "images", "trash", "cleanup"]
        ),
        OverlayCommandItem(
            kind: .openOrganizer,
            title: "Open Folder Organizer",
            subtitle: "Analyze folder structure, large files, and category proposals",
            symbolName: "folder.badge.gearshape",
            keywords: ["organize", "organizer", "analyse", "categories", "cleanup"]
        ),
        OverlayCommandItem(
            kind: .openActivity,
            title: "Open Activity",
            subtitle: "Review recent scans and extraction issues",
            symbolName: "clock.arrow.circlepath",
            keywords: ["activity", "jobs", "queue", "failed"]
        ),
        OverlayCommandItem(
            kind: .retryFailedJobs,
            title: "Retry Failed Extraction Jobs",
            subtitle: "Re-run any failed document or OCR jobs",
            symbolName: "arrow.triangle.2.circlepath",
            keywords: ["retry", "ocr", "failed", "jobs"]
        ),
        OverlayCommandItem(
            kind: .openSettings,
            title: "Open Settings",
            subtitle: "Configure global search shortcut and local preferences",
            symbolName: "gearshape",
            keywords: ["settings", "shortcut", "hotkey", "preferences"]
        ),
        OverlayCommandItem(
            kind: .toggleAppearance,
            title: "Switch Light / Dark Appearance",
            subtitle: "Cycle between System, Light, and Dark modes",
            symbolName: "circle.lefthalf.filled",
            keywords: ["appearance", "theme", "light", "dark", "mode"]
        ),
        OverlayCommandItem(
            kind: .copyDatabasePath,
            title: "Copy Database Path",
            subtitle: "Copy Sutra's local SQLite index file path to the clipboard",
            symbolName: "doc.on.clipboard",
            keywords: ["database", "sqlite", "path", "copy", "debug"]
        ),
        OverlayCommandItem(
            kind: .openMainWindow,
            title: "Open Sutra Window",
            subtitle: "Bring the management window to the front",
            symbolName: "macwindow",
            keywords: ["window", "overview", "home"]
        ),
    ]
}

/// Actions exposed in the `⌘K` overlay action palette for the currently selected search result.
enum OverlayFileAction: String, CaseIterable, Identifiable, Sendable {
    case open
    case quickLook
    case revealInFinder
    case copyPath
    case openInFullSearch

    var id: String { rawValue }

    var title: String {
        switch self {
        case .open: "Open File"
        case .quickLook: "Quick Look"
        case .revealInFinder: "Reveal in Finder"
        case .copyPath: "Copy Path"
        case .openInFullSearch: "Open in Full Search"
        }
    }

    var shortcutHint: String {
        switch self {
        case .open: "↩"
        case .quickLook: "⌘Y"
        case .revealInFinder: "⌘↩"
        case .copyPath: "⌘C"
        case .openInFullSearch: "⇧⌘↩"
        }
    }

    var symbolName: String {
        switch self {
        case .open: "arrow.up.forward.app"
        case .quickLook: "eye"
        case .revealInFinder: "finder"
        case .copyPath: "doc.on.doc"
        case .openInFullSearch: "magnifyingglass"
        }
    }
}
