# Sutra --- Architecture Decision Records

This file records decisions that should remain stable unless explicitly
revisited through a documented ADR.

## ADR-001 --- Product identity

**Status:** Accepted

-   Product name: Sutra.
-   Tagline: "Connect the dots in your files."
-   Category descriptor: Local File Intelligence for macOS.
-   CLI command: `sutra`.

The name is selected as the project identity, but legal and availability
clearance is still required. Do not assume domain or trademark
availability.

## ADR-002 --- Local-first and offline-first

**Status:** Accepted

All file indexing, extraction, OCR, search and optional AI processing
happen locally. No cloud services, external AI APIs, uploads, accounts,
analytics or telemetry.

## ADR-003 --- User-selected indexing roots

**Status:** Accepted

Sutra indexes only folders explicitly selected by the user. No full-disk
scan by default. Respect macOS TCC and permission boundaries.

## ADR-004 --- Native macOS stack

**Status:** Accepted

Swift 6, SwiftUI and AppKit. Use native Apple frameworks where suitable.

## ADR-005 --- Apple Silicon first

**Status:** Accepted

Initial target is arm64. macOS 26 is the proposed minimum OS, subject to
API/SDK validation. Intel compatibility is deferred.

## ADR-006 --- SQLite and FTS5

**Status:** Accepted

Use local SQLite with FTS5 for structured metadata and full-text
retrieval. The database is a rebuildable index/cache, not a store for
original file binaries.

## ADR-007 --- AFM is optional

**Status:** Accepted

Apple Foundation Models enhance the product but are not a dependency for
core search, indexing, OCR or duplicate detection.

## ADR-008 --- Never configure Apple Intelligence on the user's behalf

**Status:** Accepted

Sutra must not enable Apple Intelligence or accept Apple's system
agreements. Inspect framework availability and explain user-controlled
setup when relevant. Do not infer a specific setup failure without an
explicit system signal.

## ADR-009 --- Floating search is the primary interaction

**Status:** Accepted

Use an AppKit `NSPanel` with SwiftUI content. Shortcut is configurable;
no final default shortcut has been selected.

## ADR-010 --- Command mode and future Ask mode

**Status:** Accepted

-   Normal typing: file search.
-   `>` prefix: command mode.
-   `?` prefix: reserved for future Ask My Files.

## ADR-011 --- Per-user background helper

**Status:** Accepted

Use a login-started per-user helper via ServiceManagement. No privileged
root daemon.

## ADR-012 --- One logical database writer

**Status:** Accepted

The helper owns normal indexing/processing writes. GUI/CLI submit
mutations through XPC. Read-only connections are allowed. Foreground CLI
writing requires an exclusive writer lease if helper is unavailable.

## ADR-013 --- Review-first file operations

**Status:** Accepted

No autonomous moves or deletion. Move to macOS Trash, journal
operations, revalidate file identity/revision and support restore/undo
where possible.

## ADR-014 --- Similarity is not duplication

**Status:** Accepted

Exact duplicates require hash confirmation. Near-duplicate and visually
similar images are separate categories. Never auto-select similar images
for deletion.

## ADR-015 --- No account or sign-in

**Status:** Accepted

Sutra has no account, login, registration or cloud identity requirement.

## ADR-016 --- Optional LocalAuthentication app lock

**Status:** Accepted

Use LocalAuthentication with `.deviceOwnerAuthentication`. No
Sutra-managed password and no storage/access to biometric data. The OS
presents available authentication methods.

## ADR-017 --- GUI lock is not database encryption

**Status:** Accepted

App lock protects the GUI against casual access. It does not encrypt
SQLite or prevent another process under the same macOS user from
accessing local data. CLI remains independently usable. Database
encryption is deferred.

## ADR-018 --- Native, beginner-friendly design

**Status:** Accepted

Use native macOS conventions, semantic colours, SF Symbols and system
typography. Avoid generic AI-dashboard styling. Support light/dark mode
and accessibility.

## ADR-019 --- Progressive disclosure and optional onboarding

**Status:** Accepted

Onboarding is brief and skippable. Deterministic indexing/search begins
without requiring AFM, background helper setup or app lock.

## ADR-020 --- AFM structured and advisory output

**Status:** Accepted

AFM output must be structured, validated and versioned. It cannot
execute SQL, commands, paths or filesystem operations. AI
recommendations are never approval.

## ADR-021 --- MVP is deterministic-first

**Status:** Accepted

Deliver indexing, extraction, OCR, FTS5 search, CLI and overlay before
advanced conversational AI. Ask My Files and Smart Collections are
deferred.

## ADR-022 --- Folder organisation is proposal-only in v0.1

**Status:** Accepted

MVP analyses folders and proposes organisation. It does not
automatically move files. Any later apply flow requires complete review
and explicit approval.

## ADR-023 --- Direct distribution

**Status:** Accepted

Distribute through GitHub Releases, not the Mac App Store. Provide
signed/notarised DMG and standalone CLI archive.

## ADR-024 --- Package boundaries should be pragmatic

**Status:** Accepted

Use Swift Package Manager and shared modules, but do not create a
separate package for every conceptual folder prematurely. Extract
boundaries where dependency direction, reuse or testing justifies them.

## ADR-025 --- M0 module boundaries and SwiftPM/Xcode integration

**Status:** Accepted

Start M0 with a single root `Package.swift` (Swift 6 language mode,
`.macOS(.v26)` validated against the macOS SDK per ADR-005) exposing
three shared library targets under `Packages/` (`SutraCore`,
`SutraConfiguration`, `SutraIPC`), plus `sutra` (`Sources/sutra/`) and
`SutraBackground` (`Sources/SutraBackground/`). `Sutra.xcodeproj` hosts
the macOS application target (`Apps/Sutra/`), embeds `SutraBackground`,
includes the `sutra` CLI and `SutraAppTests` targets, and links the local
Swift package modules. Automated tests enforce that shared packages,
`SutraBackground`, and `sutra` never import `AppKit` or `SwiftUI`.
Remaining domain modules (`SutraPersistence`, `SutraFileSystem`,
`SutraExtraction`, `SutraVision`, `SutraSearch`, `SutraSimilarity`,
`SutraIntelligence`, `SutraFileOperations`, `SutraAuthentication`,
`SutraProcessing`) will be extracted incrementally in M1--M6 per ADR-024.

## ADR-026 --- M0 formatting, privacy-safe logging, and provisional identifiers

**Status:** Accepted

-   Adopt Xcode toolchain `swift-format` (`.swift-format`) for
    formatting and lint checks in CI without third-party linter
    dependencies.
-   Standardise on `SutraLogger` (`os.Logger`) with default `.private`
    redaction so extracted document contents and unredacted sensitive
    file paths are never logged by default, and `SutraError` /
    `SutraExitCode` (`0`--`5`) for deterministic error mapping.
-   Use provisional identifiers (`dev.sutra.Sutra`,
    `dev.sutra.Sutra.Background`, `dev.sutra.cli`) subject to ADR-001
    legal/domain clearance and M7 Developer ID signing setup.

## ADR-027 --- M2 dependency-free RTF, bounded zlib OOXML, and deterministic UTType routing

**Status:** Accepted

-   Implement RTF plain-text extraction in pure Swift
    (`RTFTextExtractor`) rather than importing `AppKit`'s
    `NSAttributedString` `.rtf` parser, keeping `SutraExtraction`,
    `SutraBackground`, and `sutra` completely free of GUI framework
    dependencies.
-   Implement OOXML (`DOCX`, `XLSX`, `PPTX`) archive reading via a
    bounded PKZIP parser (`BoundedZipArchiveReader`) over system `zlib`
    plus Foundation `XMLParser`, enforcing entry-count, single-entry, and
    cumulative expanded-byte caps during streaming inflation to prevent
    ZIP bombs with zero third-party dependencies.
-   Use deterministic extension-to-`UTType` mapping (with
    `UTType(importedAs:)` fallback for OOXML types) alongside stored
    `UTType` so extraction routing does not depend on LaunchServices
    availability.
-   Store extracted text and per-page/slide/sheet provenance
    (`sourceKind`, `recognitionLevel`, `detectedLanguage`, warnings) in
    SQLite schema `v2` (`file_content`, `file_pages`), verifying
    `fileRevisionToken` before committing job results.

## ADR-028 --- M3 unified SQLite FTS5 search index and typed query parser

**Status:** Accepted

-   Maintain a unified SQLite FTS5 virtual table (`search_index_fts` in
    schema `v3`, using `unicode61 remove_diacritics 2`) indexing
    filename, extension, path, extracted body text, OCR text, and tags
    (`file_tags`), kept synchronized transactionally by
    `SearchIndexRepository` across scans, removals, extractions, and
    tag writes.
-   Rank matches with column-weighted BM25 (`filename` > `tags_text` >
    `file_extension` > `path` > body/OCR) plus exact filename boosts,
    producing bounded context snippets and page/OCR provenance from
    `file_pages`.
-   Parse queries into a typed `SearchQuery` (`SutraSearch.SearchQueryParser`),
    distinguishing query-level folder scoping (`in:<folder>`) and field
    scoping (`scope:<all|filename|content|ocr>`) from CLI `--in <scope>`
    and `--folder <name>` flags, and quote every search token before
    binding parameterized FTS5 `MATCH` queries (never interpolating raw
    SQL or raw user FTS5 operators).
-   Share the same `SearchService` across both `sutra search` CLI and the
    macOS GUI Search view (`FilesMetadataView`).

## ADR-029 --- M4 global hotkey registration, Quick Look lifecycle, and shared overlay actions

**Status:** Accepted

-   Store `SearchShortcut` (Carbon virtual key code + modifier flags)
    inside `SutraConfiguration` without importing `AppKit` or `SwiftUI`,
    persisted atomically via `SutraPreferencesStore`
    (`Application Support/Sutra/preferences.json`), keeping
    `searchShortcut` defaulting to `nil` (`ADR-009`).
-   Implement global hotkey registration via Carbon
    `RegisterEventHotKey` / `InstallEventHandler` in
    `GlobalHotKeyManager` so overlay toggle works system-wide without
    requiring Accessibility permissions or CGEvent keystroke taps.
-   Host the floating search experience (`SearchOverlayView`) inside a
    key-capable `NSPanel` (`SearchOverlayController`), supporting `>`
    command mode, reserved `?` Ask placeholder (`ADR-010`), keyboard
    selection, `QuickLookUI` (`QLPreviewPanel`) previews, Finder reveal,
    clipboard copy, `⌘K` action palette, and query/selection handoff
    to the main window's Search view.
-   Suspend outside-click auto-dismissal while `QLPreviewPanel` is
    visible so previewing a file does not prematurely close the search
    overlay.

## ADR-030 --- M5 per-user LaunchAgent packaging, FSEvents debouncing, and XPC-first fallback routing

**Status:** Accepted

-   Package `SutraBackground` inside `Sutra.app/Contents/MacOS/SutraBackground`
    alongside `dev.sutra.Sutra.Background.plist` in
    `Sutra.app/Contents/Library/LaunchAgents/`, registered exclusively via
    `SMAppService.agent(plistName:)` (`BackgroundHelperController`) with
    live status surfaced in `SettingsView`, `OverviewView`, `sutra status`,
    and `sutra doctor`.
-   Enforce `IPCContractVersion.current` (`2`) over a length/type-validated
    JSON envelope (`IPCWireCodec`) on top of `@objc SutraXPCHelperProtocol`
    (`NSXPCListener` / `NSXPCConnection`), rejecting version mismatches with
    `.ipcVersionMismatch` and accepting only typed `IPCRequest` commands.
-   Watch active `ScanRoot` directories incrementally via CoreServices
    `FSEventStreamCreate` (`FolderWatcherService`) on a dedicated
    `DispatchQueue` with debounced per-root batching (`Set<UUID>`), symlink
    normalization, internal database exclusion, and startup crash recovery
    for interrupted scan sessions and running extraction jobs
    (`BackgroundHelperRuntime`).
-   Route all GUI (`SutraAppStore`) and CLI (`SutraCommandRunner`) index
    mutations through `SutraXPCClient.sendWithFallback(_:localFallback:)`:
    live XPC helper domain errors propagate without bypassing single-writer
    ownership, while `.ipcUnavailable` falls back to short-lived
    `SQLiteWriterLease` writes (`ADR-012`), paired with read-only database
    connections for UI queries.

## ADR-031 --- M6 content hashing, Vision image similarity, safe Trash journaling, and optional AFM / App Lock

**Status:** Accepted

-   Persist SQLite schema `v4` (`file_hashes`, `file_insights`,
    `file_operations_journal`) alongside `FileStatus.trashed`, keying cached
    SHA-256 digests, `64`-bit perceptual `dHash` signatures, archived
    `VNFeaturePrintObservation` payloads, and classification insights by
    `file_revision_token` so stale derived data automatically invalidates when
    files change.
-   Implement streaming 64 KB `CryptoKit.SHA256` exact duplicate detection with
    file-size prefiltering separately from Union-Find visual similarity
    clustering (`SutraSimilarity` + `VisionFeatureService` in `SutraVision`),
    keeping `exactDuplicate`, `nearDuplicate`, and `visuallySimilar` strict,
    separate categories and never preselecting visually similar images for
    deletion (`ADR-005`).
-   Route user-approved Trash (`FileManager.trashItem`), Restore, and M6 helper operations
    through `SafeFileOperationService` (`SutraFileOperations`) and typed IPC
    v4 requests (`.moveToTrash`, `.restoreOperation`, `.retryFailedJobs`, `.analyzeDuplicates`, `.analyzeOrganizer`), revalidating active
    `ScanRoot` scope and live file identity/revision immediately prior to
    mutation and blocking overwrite collisions during restore unless explicit
    collision rename is requested.
-   Provide optional opt-in on-device classification and Folder Organizer
    proposals (`SutraIntelligence`) powered by `FoundationModels` when enabled
    and `.available`, falling back deterministically with zero autonomous moves,
    plus optional `LocalAuthentication` GUI App Lock (`SutraAuthentication`)
    that clearly discloses it does not encrypt the database (`ADR-008`).

## ADR-032 --- M8 aggregate repositories, modular CLI handlers, and protocol-injected app coordinators

**Status:** Accepted

-   Split `Packages/SutraPersistence/SutraRepositories.swift` into one file per
    aggregate (`ScanRootRepository`, `IndexedFileRepository`,
    `ScanSessionRepository`, `ProcessingJobRepository`, `FileContentRepository`)
    backed by chunked `SQLiteBatchQuery` `IN (...)` helpers (`<= 450` UUIDs per
    statement) to eliminate N+1 database read loops in
    `DuplicateDetectionService`, `FolderOrganizerService`, and
    `SutraAppStore.refreshAllState`.
-   Decompose `Sources/sutra/SutraCommandRunner.swift` into a thin router plus
    `CLICommandContext` and focused domain command handlers under
    `Sources/sutra/Commands/`, keeping CLI targets free of GUI imports.
-   Decompose `Apps/Sutra/App/SutraAppStore.swift` into four cohesive
    `@MainActor @Observable` feature coordinators (`LocationsCoordinator`,
    `SearchCoordinator`, `DuplicatesOrganizerCoordinator`,
    `SecurityPreferencesCoordinator`) behind `FolderPickerServicing`,
    `WorkspaceFileActionServicing`, and `BackgroundHelperControlling` protocol
    seams so app-layer flows can be unit-tested in `SutraAppTests` without
    invoking live `NSOpenPanel` or `NSWorkspace` side effects.

## ADR-033 --- M9 Search UX polish, tag management, Smart Collections (SQLite v5), and validated query interpretation

**Status:** Accepted

-   Persist SQLite schema `v5` adding `smart_collections` (`SmartCollectionRepository`),
    idempotently seeding five built-in starter collections once per index (`app_settings`
    key `"smart_collections_seeded_v1"`) so deleted defaults stay deleted across refreshes.
-   Upgrade `SearchIndexRepository` with deterministic sort orders (`SearchSortOrder`),
    standalone `scope:ocr`/`scope:content` filter evaluation when no FTS terms are
    supplied, tag CRUD synced atomically into `search_index_fts`, and bracketed snippet/page
    highlight rendering (`SnippetHighlightFormatting`) using `AttributedString` (bold +
    Copper-Saffron tint).
-   Extend IPC v5 (`IPCContractVersion.current = 5`) with `.addTag`, `.removeTag`,
    `.upsertSmartCollection`, and `.deleteSmartCollection` executed through the XPC helper or
    `SQLiteWriterLease` fallback (`ADR-012`), and add matching `sutra tag`, `sutra collections`,
    and `sutra search --sort` CLI commands.
-   Surface `file_tags` (including one-click adoption of AI-suggested tags), `file_insights`,
    and matched-page jump in `FileDetailPane`, plus an inline `⌘I` preview split pane,
    ergonomic `⌘C` copy-path handling, dynamic operator chips, and operational `>` commands
    inside `SearchOverlayView`.
-   Implement opt-in `SearchQueryInterpreter` (`SutraIntelligence`) powered by Apple
    Foundation Models when enabled and `.available` with a deterministic rule-based
    fallback, translating natural-language queries strictly into parsed/validated
    `SearchQuery` operator strings without generating SQL or delaying normal FTS5 search
    (`ADR-020`).

## ADR-034 --- M10 SQLite v6 exclusions, richer formats, and journaled Organizer moves

**Status:** Accepted

-   Persist SQLite schema `v6` adding `exclusion_patterns_json` on `scan_roots` (guarded by
    column inspection in `ScanRootRepository` for safe `v1` upgrade paths) alongside
    `ScanRootExclusionMatcher`. Enforce exclusions symmetrically in `DirectoryDiscoverer`
    (calling `skipDescendants()` strictly on matching directories), `FolderScanService`
    (pruning newly excluded records cleanly), `FolderWatcherService` (`FSEvents` path
    filtering), `RootExclusionsSheet`, IPC v6 (`.updateRootExclusions`), and `sutra roots exclude`.
-   Extend `SutraExtraction` with bounded, `AppKit`-free extractors for Apple iWork
    (`.pages`, `.numbers`, `.key` XML/package/IWA text runs via `IWorkDocumentExtractor`),
    RFC 5322 emails (`.eml` headers and text/HTML body via `EmailDocumentExtractor`), and
    non-recursive archive tables of contents (`.zip` via `BoundedZipArchiveReader`, POSIX `.tar`,
    and RFC 1952 `.gz` via `ArchiveTOCExtractor`) without extracting payloads to disk.
-   Make `FolderOrganizerService` hierarchy-aware (respecting files already inside matching
    category subdirectories unless `flattenAlreadyOrganized` is true) and surface per-file
    `FileInsightRecord.summary` values on `ProposedFileMove`.
-   Implement recoverable Folder Organizer execution in `SafeFileOperationService.applyMoves`
    and `undoBatch` (`FileOperationKind.move` / `.undoMove`, `MoveCollisionPolicy`),
    validating live revision identity and destination containment within the owning
    `ScanRoot`, updating `files.path` and `search_index_fts`, and exposing explicit review,
    Apply, and Undo across `OrganizerView`, IPC v6 (`.applyOrganizerMoves`,
    `.undoOperationBatch`), and `sutra organize apply` (dry-run by default without `--apply`).

## ADR-035 --- M11 sub-quadratic LSH similarity, SQLite v7 scale indexes, Duplicate UX, completions, and database encryption evaluation

**Status:** Accepted

-   **Sub-Quadratic Image Similarity (`SutraSimilarity`):** Replace the $O(N^2)$ pairwise scan in `DuplicateDetectionService` with `ImageSimilarityClusterer`, using pre-decoded 64-bit `dHash` values, a 4×16-bit multi-table LSH index backed by a 32 KB L1 occupancy bitset prefilter and 1-bit neighbor probes (100% recall for Hamming distances <= 7 plus multi-band coverage up to <= 20), lazy single-decode `VNFeaturePrintObservation` caching, and spanning-component skip guards, scaling cleanly to `50,000+` images (`< 3s` in debug tests).
-   **Scale Indexing, Batched Page Resolution & Thumbnail Memory Budget (`SutraPersistence`, `Apps/Sutra`):**
    -   Persist SQLite schema `v7` adding compound and expression indexes on `files` (`idx_files_status_path`, `idx_files_root_status_path`, `idx_files_status_sort_modified`, `idx_files_status_sort_size`, `idx_files_status_sort_name`) for indexed 100k-row scrolling and sorting.
    -   Add `FileContentRepository.findPagesByFileIDs` batched chunked lookup so `SearchIndexRepository.search` resolves matched page provenance without per-hit N+1 SQL queries.
    -   Enforce a bounded decoded-byte LRU memory budget (`32 MB` / `240` entry cap) on `SutraThumbnailLoader`.
-   **Duplicate Review UX (`DuplicatesView`, `DuplicateKeepRule`):** Add configurable `DuplicateKeepRule` strategies (`oldest`, `newest`, `highestResolution`, `shortestPath`) across Exact and Near-Duplicate groups while keeping **Visually Similar** groups strictly excluded from automatic selection (`ADR-014`), highlight resolution/size/date/folder differences in `DuplicateSideBySideStrip`, provide a modal `DuplicateImageLoupeSheet` zoom inspector, and display a bottom Trash Undo toast backed by `SafeFileOperationService.undoBatch` / `restore`.
-   **CLI Shell Completions:** Add `sutra completions <zsh|bash|fish>` emitting completion scripts strictly to `stdout` without touching user shell dotfiles.
-   **Database Encryption Evaluation (`TECHNICAL_DESIGN.md` §12, `ADR-017`):**
    -   *SQLCipher:* macOS system `libsqlite3` omits encryption hooks (`sqlite3_key`); adopting SQLCipher would require bundling a custom C SQLite build, maintaining cryptographic build/FTS5 parity, violating the zero-third-party dependency constraint, and complicating Keychain Sharing entitlements across the unsigned standalone `sutra` CLI binary, `Sutra.app`, and `SutraBackground`.
    -   *CryptoKit column encryption:* Encrypting extracted text columns breaks FTS5 tokenization in `search_index_fts` and would constitute a custom encryption scheme prohibited by `TECHNICAL_DESIGN.md` §12.
    -   *Decision & Hardening:* Retain non-encrypted system `libsqlite3` + WAL for `v0.4`, harden database directories to `0700` and SQLite/WAL/SHM/lock files to `0600` owner-only permissions (reported in `sutra doctor`), rely on macOS FileVault for full-disk at-rest confidentiality, and surface explicit threat-model boundaries in `SettingsView` and `ADR-035` (silent single-UID Keychain decryption cannot defend against code already running in the unlocked user session). Re-evaluate SQLCipher post-v1 only if enterprise distribution adopts Developer ID Keychain Sharing across signed binaries.


## ADR-036 --- M12 SQLite v8 page-aligned chunking, hybrid BM25/Accelerate retrieval, and strictly grounded Ask My Files

**Status:** Accepted

-   **Page-Aligned Chunking & Embeddings (`SutraPersistence`, `SutraSearch`, `SutraProcessing`):**
    -   Persist SQLite schema `v8` adding `content_chunks` (linked to `files(id)` with `file_revision_token`, `page_number`, `page_label`, `source_kind`), `chunk_embeddings` (compact little-endian `[Float]` blobs via `VectorBlobCodec`), and `chunks_fts` virtual table (`ContentChunkRepository`).
    -   Split `FilePageRecord` text via `PageTextChunker` (`240` words per chunk, `45`-word overlap) during `ExtractionJobWorker` extraction passes (and lazily via `HybridRetrievalService.syncPendingExtractedFiles` for pre-v8 databases), encoding semantic vectors through `NaturalLanguage.NLEmbedding` sentence embeddings with deterministic normalized hashed-trigram projection fallback and `Accelerate` (`vDSP_svesq`/`vDSP_vsdiv`/`vDSP_dotpr`) L2 normalization and cosine similarity.
    -   Combine chunk-level FTS5 BM25 hits and `Accelerate` cosine rankings using Reciprocal Rank Fusion (`k = 60`), scoped strictly to `FileStatus.active`, valid matching `file_revision_token`, and optional folder/type/tag/root filters.
-   **Grounded Q&A Contract (`SutraIntelligence`, `ADR-020`):**
    -   Implement `AskMyFilesService` retrieving bounded top-K chunks (`<= 8` passages, `<= 5` excerpts of `<= 700` chars when synthesizing via `FoundationModels`), validating every returned `@Generable` citation (`AskMyFilesService.validateModelCitations`) strictly against the retrieved chunk indices, `fileID`, and `pageNumber` so hallucinated paths or pages are discarded.
    -   Default cleanly to deterministic local excerpt synthesis with verified citations whenever Apple Foundation Models is off, unavailable, or lacks evidence (`insufficientEvidence = true` on empty retrieval).
-   **Ask My Files UI, `?` Overlay Mode & CLI (`Apps/Sutra`, `Sources/sutra`):**
    -   Activate `OverlaySearchMode.askMode` (`?` prefix) inside `SearchOverlayView` / `SearchOverlayAskModeView` with live passage retrieval, clickable file/page pills, and `Continue in Ask My Files` handoff into the dedicated `AskMyFilesView` sidebar tab (`⌘1`–`⌘8`, `AskCoordinator`) featuring split `FileDetailPane` cited-page navigation.
    -   Add `sutra ask "<question>" [--folder ...] [--type ...] [--tag ...] [--limit <n>] [--json]` in `AskCommand` plus `sutra completions` entries.

## ADR-037 --- M14 progressive disclosure, live background preparation visibility, and default-view decongestion

**Status:** Accepted

-   **Full Queue & Running-Job Telemetry (`LocationsCoordinator`, `AppStoreSupport`, `MainWindowView`):**
    -   Surface `runningJobCount` and `retryScheduledJobCount` alongside `queuedJobCount` in `LocationsCoordinator.pendingJobCount`, add explicit `IndexingProgressState.Phase` states (`.idle`, `.discovering`, `.preparing`, `.paused`, `.attention`), and track per-root `pendingJobCount` in `RootMetricsSummary`.
    -   Keep `MainWindowView` background polling active whenever `store.isScanning`, `store.hasActiveScanSession`, or unpaused `store.pendingJobCount > 0`, ensuring `OverviewView`, `LocationsView`, `OnboardingView`, and `MenuBarExtra` stay current during `SutraBackground` FSEvents or startup extraction.
-   **Progressive Disclosure in Search & Ask My Files (`FilesMetadataView`, `AskMyFilesView`):**
    -   Do not reserve a permanent empty `HSplitView` inspector column before selection or citation retrieval: hide `FileDetailPane` in `FilesMetadataView` until a file is selected, and hide `sourceInspectorColumn` in `AskMyFilesView` until a citation is selected (`AskCoordinator.clearSelectedCitation()` restores single-column focus).
    -   Replace the eager 500-row empty-query Search dump with `SearchLandingView` (operator chips, Smart Collections, and a compact recently-indexed preview with an explicit `"Browse All"` toggle), tuck secondary `Scope`/`Status` pickers into `SearchFilterPopoverView`, and collapse low-level file identifiers under a `Technical Details` `DisclosureGroup` in `FileDetailPane`.
    -   Center `AskMyFilesView` empty states with clickable starter prompts, hide dead scope/composer chrome when no folders exist, and replace raw extension text entry with a menu selector.
-   **Secondary Surface Restraint:** Consolidate `LocationRowView` secondary actions into an overflow menu, keep `OrganizerView` / `DuplicatesView` single-CTA empty states and two-row review controls, collapse `SettingsView` technical paths/diagnostics/reset into `Advanced & Diagnostics`, and make `SearchOverlayAskModeView` answers scrollable.
