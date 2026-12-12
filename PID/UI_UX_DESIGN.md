# Sutra --- UI/UX and Design Direction

## 1. Design objective

Sutra should feel like a carefully made native macOS utility: the
immediacy of Spotlight, the keyboard efficiency of Alfred/Raycast, the
familiarity of Finder and the focused document experience of Preview.

Avoid a generic AI dashboard aesthetic. The application should feel
useful and trustworthy before the user discovers its advanced
intelligence features.

## 2. Design principles

-   Native macOS conventions first.
-   Clean hierarchy and restrained visual decoration.
-   One clear primary action per screen.
-   Keyboard-first, mouse-friendly.
-   Beginner-friendly language and defaults.
-   Progressive disclosure for advanced features.
-   Clear progress, status and failure feedback.
-   Safe operations with explicit review.
-   Accessible and comfortable in light and dark modes.
-   Moderate, subtle animation; respect Reduce Motion.

## 3. Native visual language

Use: - SwiftUI and AppKit native controls where appropriate; - SF
Symbols; - system fonts (SF Pro); - SF Mono only for paths, technical
identifiers and code-like values; - semantic system colours and
materials; - standard toolbar, sidebar, context menu, sheet, alert and
popover patterns.

Do not hard-code a bespoke palette that fights macOS appearance. Support
light and dark modes using semantic colours. Keep accent usage
restrained and let the user's macOS accent colour work naturally where
suitable.

Avoid: - excessive gradients; - large decorative hero cards; - too many
badges; - unnecessary charts; - persistent AI-generated summaries on
every row; - web-style navigation and controls that feel foreign on Mac.

## 4. Primary search overlay

The floating search panel is Sutra's signature interaction.

Implementation direction: - AppKit `NSPanel` with SwiftUI content. -
Centre on the active display. - Focus search input immediately. -
Configurable global keyboard shortcut; no final default shortcut has
been selected. - Keyboard navigation and visible selection. - Escape
dismisses. - Outside click dismisses. - Enter opens selected item. -
Space (or `⌘Y` anywhere) opens Quick Look. - `⌘I` toggles the inline
preview split pane (thumbnail, tags, cached insight, and highlighted
snippet). - `⌘↵` reveals in Finder. - `⌘C` copies selected path
whenever no search text is highlighted. - `⌘K` opens action palette. -
Dynamic operator chips reflect the user's scanned roots, tags, and file
types, and inline `>` commands cover operational triggers (`> Pause Indexing`,
`> Lock Sutra`, `> Scan <Root>`, `> Copy Database Path`). - Provide a
route to expand results into the main Search window.

Search hint: \> Search by name, file type or anything written inside
your documents.

Optional secondary hint: \> Try `type:pdf invoice` or search for a
phrase.

The overlay should be compact and focused. Results should prioritise
filename, location, type and useful matching context. Avoid overwhelming
users with too many metadata fields.

## 5. Search modes

-   Normal typing: file search.
-   `>` prefix: command mode.
-   `?` prefix: Ask My Files grounded passage retrieval & optional on-device synthesis (`M12`).

Show concise examples in an empty state or contextual hint. Do not force
users to learn operators before they can search.

## 6. Main window and navigation

Use a standard macOS window with a Finder-inspired sidebar.

Navigation: - Overview - Search - Ask My Files - Organizer - Duplicates -
Locations - Activity - Settings - **Smart Collections** sidebar section
(starter + user-saved dynamic filter queries that jump straight to
Search).

Keyboard shortcuts: `⌘1`--`⌘8` switches primary sidebar sections and
`⌘F` focuses the Main Search bar from anywhere in the main window.

Use native toolbar controls and standard window behaviour. The main
window is for deeper management and review, while the overlay is for
quick retrieval.

## 7. Screen guidance

### Overview

Show a calm summary: - live preparation status card whenever Sutra is scanning, extracting text/OCR, paused, or has attention items (plus a compact "up to date" state when idle); - indexed locations; - number of indexed files and extraction readiness; - background helper activity; - recent activity; - useful entry points to Search, Duplicates and Organizer.

Avoid vanity metrics and large dashboard cards.

### Search & Ask My Files (Progressive Disclosure)

-   **Search (`FilesMetadataView`):** Do not reserve half the window for an empty `"Select a File"` inspector before a file is chosen. On empty query, show a calm start page with operator hints, Smart Collections, and a compact recently-indexed preview (with an explicit `"Browse All"` toggle) rather than dumping hundreds of unranked rows. Tuck diagnostic/secondary pickers (`Scope`, `Status`) into a `Filters` popover.
-   **Ask My Files (`AskMyFilesView`):** Start as a focused single-column canvas with clickable starter prompts and clean scope menus; reveal the split `Cited Source Inspector` only once a citation is available or selected. Hide composer/scope chrome when no folders are added yet.

### Locations

-   List user-selected roots with indexed file count, total bytes,
    extraction coverage metrics, and live per-root preparation counts.
-   Show permission/access status, last indexed time, and editable
    per-root exclusion patterns (`Exclusions…` sheet with live ignored-path
    preview); group secondary row actions (`Reveal in Finder`, `Remove Location…`)
    into an overflow/context menu to keep rows legible at narrow widths.
-   Add/remove locations explicitly.
-   Explain that removing a location removes it from indexing; make the
    index-data deletion choice clear.
-   No default full-disk root.

### Activity

-   Show current and recent scan/processing work, including live
    `"Preparing X / Y files…"` progress in Activity and a dismissible
    bottom progress strip in the main window.
-   Use plain-language status and progress.
-   Explain skipped or failed files.
-   Provide inline pause/resume and retry controls where appropriate.
-   Do not expose internal queue terminology to beginners.

### Duplicates

-   Separate exact duplicates from near-duplicates and visually similar
    images.
-   Provide configurable Smart Keep rules (`Keep Oldest`, `Keep Newest`,
    `Keep Highest Resolution`, `Keep Shortest Path`) across Exact and
    Near-Duplicate groups; never auto-select visually similar files (`ADR-014`).
-   Highlight differing resolution, file size, modified date, and parent
    folder in the side-by-side comparison strip and provide a modal
    zoomable Image Loupe sheet for close inspection.
-   Move to Trash (never silently permanently delete) with an immediate
    bottom Undo toast (`"Moved N file(s) to Trash"`) backed by
    `SafeFileOperationService.restore`.
-   Avoid duplicating the primary scan CTA in both the header card and
    empty state; split category tabs and keep-rule/trash selection controls
    onto separate rows so narrow windows stay uncluttered.
-   Prefer beginner-friendly labels (`Exact Copies`, `Near-Duplicates`) in
    summary headings while retaining verification details as secondary context.

### Organizer

-   Begin with hierarchy-aware folder analysis (skipping files already
    under matching category subfolders unless flattening is enabled).
-   Show type distribution, large files and duplicate overview.
-   Present collapsible destination-folder move groups with insight
    rationales, editable target folder names, and per-item/category
    checkboxes.
-   Require an explicit confirmation summary sheet (`MoveCollisionPolicy`:
    skip or rename with suffix) before calling `SafeFileOperationService`,
    with one-click **Undo Batch** recovery.
-   No autonomous move action; clearly distinguish proposed vs applied changes.

### Settings

Organise settings into approachable groups: - Appearance (`System` /
`Light` / `Dark` synchronised across the main window and floating
overlay) - Floating Search Shortcut - Background Helper - Indexing &
Privacy - On-device AI - App Lock - Welcome & Setup - Advanced &
Diagnostics (database path, redacted diagnostics export, local index reset)

Keep advanced controls collapsed inside a clearly marked `Advanced &
Diagnostics` disclosure group.

## 8. Onboarding

Guided, skippable, 4-step wizard with progress dots and Back/Next/Skip:
1. Welcome & privacy guarantee (+ appearance choice).
2. Choose explicit folders.
3. Quick search global shortcut presets.
4. Optional LaunchAgent background helper, on-device AI insights, and App Lock.

Do not make AFM, helper setup or app lock mandatory.

### AFM onboarding copy and states

Use `SystemLanguageModel.default.availability` at runtime.

-   Available: explain that on-device AI features can be enabled.
-   Apple Intelligence not enabled: explain how to enable it in System
    Settings → Apple Intelligence & Siri. The app must not enable it or
    accept system agreements.
-   Model not ready: say the model is preparing/downloading and retry
    later.
-   Device not eligible: explain that AI features are unavailable on
    this Mac; normal search and indexing still work.
-   Other states: show a neutral explanation and keep deterministic
    features enabled.

Do not imply that a particular system agreement was not accepted unless
macOS explicitly exposes that information.

## 9. App lock experience

-   Optional setting, off by default unless product testing suggests
    otherwise.
-   Use macOS system authentication UI.
-   No custom password field.
-   Locked view should be minimal and explain how to unlock.
-   Support manual Lock Now and configured auto-lock triggers.
-   Authenticate before exposing overlay results when locked.
-   Explain that background indexing may continue.
-   Explain the limitation: this is GUI privacy protection, not database
    encryption or CLI protection.

## 10. Plain-language vocabulary

Prefer: - "Preparing your files for search" instead of "Indexing" in
beginner-facing contexts. - "Background activity" instead of "Processing
queue". - "Reading text inside images" instead of "OCR". - "On-device
AI" instead of "AI availability". - "Image similarity" instead of
"Perceptual hash" or "Feature print". - "Folder location" instead of
"Filesystem root". - "Suggested organisation" instead of "AI-generated
move plan".

Technical terms may appear in advanced settings, diagnostics and
developer documentation.

## 11. Accessibility and interaction quality

-   Full keyboard navigation.
-   Visible focus indicators.
-   VoiceOver labels and meaningful accessibility grouping.
-   Sufficient contrast in light and dark modes.
-   Dynamic Type where appropriate.
-   Respect Reduce Motion.
-   Do not use colour alone to communicate status.
-   Ensure menus and controls have accessible names.
-   Support predictable focus restoration when the overlay opens/closes.
-   Make destructive/review actions explicit and understandable.

## 12. Motion and feedback

Use moderate, subtle transitions: - overlay appearance/disappearance; -
result updates; - progress changes; - sheet transitions; - selection
feedback.

Avoid animations that delay search or make a utility feel sluggish.
Respect Reduce Motion and keep motion nonessential.

## 13. Brand expression

-   Product name: Sutra (`सूत्र · Sutra`).
-   Tagline: Connect the dots in your files.
-   Category descriptor: Local File Intelligence for macOS.

Brand should be calm, intelligent, precise and trustworthy. Avoid
stereotypical or ornamental Indian visual motifs. The Indian inspiration
is expressed through the name, the continuous-thread icon metaphor, and
an architectural `Kohinoor Devanagari` + `SF Pro` typographic lockup with
a restrained Copper-Saffron focal accent (`#C96428` light / `#E59553`
dark), not decorative cultural styling. See [`Documentation/BRANDING.md`](../Documentation/BRANDING.md).
