# Sutra --- Post-v0.1 Milestones (M8--M14): Clean Code, UI/UX & Feature Roadmap

**Purpose:** Detailed engineering, UI/UX, and clean-code blueprint for all milestones following v0.1 (`M0`--`M7`).  
**Baseline:** Must preserve all constraints in [`ADRs.md`](ADRs.md), [`PRODUCT_SPEC.md`](PRODUCT_SPEC.md), [`UI_UX_DESIGN.md`](UI_UX_DESIGN.md), and [`Documentation/ARCHITECTURE_BOUNDARIES.md`](../Documentation/ARCHITECTURE_BOUNDARIES.md).  
**Execution model:** Implement one milestone at a time in order, keeping `swift build`, `swift test`, `xcodebuild test`, and `swift-format lint --strict` green at the end of every milestone.

---

## Summary Table

| Milestone | Theme | Primary Focus | Target Release | Status |
| :--- | :--- | :--- | :--- | :--- |
| **M8** | Clean Code & Modularity Foundation | Split monoliths (`SutraCommandRunner`, `SutraAppStore`, `SutraRepositories`), eliminate N+1 DB reads, inject protocol seams | Pre-v0.2 | Completed |
| **M9** | Search UX Polish, Tags & Smart Collections | Highlighted snippets, overlay preview pane, ergonomic shortcuts, tag UI/CLI, Smart Collections, optional AFM query intent | `v0.2` | Completed |
| **M10** | Safe Organizer Apply, Exclusions & Richer Formats | Hierarchy-aware Organizer with journaled Apply/Undo, per-root exclusion globs, iWork/EML/archive-TOC extraction, stepped Onboarding | `v0.3` | Completed |
| **M11** | Duplicate UX, Scale & At-Rest Security | LSH image clustering, Smart Keep rules, metadata diff, loupe & Undo toast, DB security hardening & shell completions | `v0.4` | Completed |
| **M12** | Ask My Files (`?`) & Hybrid Semantic Retrieval | Local chunking + hybrid BM25/vector search, grounded AFM Q&A with clickable page citations in Overlay, App, and `sutra ask` | `v0.5` | Completed |
| **M13** | Clean Code Governance, Profiling & E2E Test Hardening | Swift 6 concurrency/memory benchmarks, CI complexity/file-size guardrails, full GUI/Overlay/XPC integration & VoiceOver test suites | `v0.5+` / Continuous | Planned |
| **M14** | UX Clarity, Live Background Visibility & View Decongestion | Live Overview/Locations/MenuBar preparation progress, decongestion of Search & Ask My Files default views, and native macOS polish across all secondary screens | `v0.6` | Completed |

---

## M8 --- Clean Code & Modularity Foundation (Refactoring Milestone)

**Status:** Completed (`ADR-032`). Decomposed `SutraRepositories.swift` into per-aggregate files with chunked `SQLiteBatchQuery` lookups (`IndexedFileRepository`, `FileContentRepository`, `FileHashRepository`, `FileInsightRepository`), split `SutraCommandRunner.swift` into `CLICommandContext.swift` and seven domain command files under `Sources/sutra/Commands/`, and decomposed `SutraAppStore.swift` into four `@Observable` coordinators (`LocationsCoordinator`, `SearchCoordinator`, `DuplicatesOrganizerCoordinator`, `SecurityPreferencesCoordinator`) behind `FolderPickerServicing`, `WorkspaceFileActionServicing`, and `BackgroundHelperControlling` protocol seams.

### Why M8 Comes First
The v0.1 codebase (`~18,970` lines of Swift) has three high-growth files that concentrate unrelated responsibilities, making upcoming UI, CLI, and persistence features harder to test and modify cleanly:
- `Sources/sutra/SutraCommandRunner.swift` (`2,229` lines) --- all 17 CLI subcommands, flag parsing, XPC/lease boilerplate, JSON encoding, and text formatting in one type.
- `Apps/Sutra/App/SutraAppStore.swift` (`1,150` lines) --- single `@Observable` store owning navigation requests, scanning, search, helper registration, duplicates, organizer, operation journal, preferences, onboarding, AppKit panels, and App Lock.
- `Packages/SutraPersistence/SutraRepositories.swift` (`1,075` lines) --- five distinct repositories in one file, alongside per-item N+1 query loops in `DuplicateDetectionService` and `FolderOrganizerService`.

### Scope & Clean-Code Principles

1. **Decompose `SutraCommandRunner` (`Sources/sutra/`):**
   - Split into focused command modules under `Sources/sutra/Commands/` (e.g., `StatusDoctorCommand.swift`, `RootsScanCommand.swift`, `SearchInspectCommand.swift`, `DuplicatesCommand.swift`, `OrganizeCommand.swift`, `TrashRestoreCommand.swift`, `QueueConfigResetCommand.swift`).
   - Extract reusable `CLIFlagParser`, `CLIOutputFormatter` (JSON envelopes + human tables), and `CLIDatabaseSession` (shared read-only open + XPC-with-writer-lease helper) so individual command handlers stay under ~150 lines with shallow nesting.
2. **Decompose `SutraAppStore` (`Apps/Sutra/App/`):**
   - Split state and actions into cohesive feature stores/coordinators injected by `SutraApp`:
     - `LocationsCoordinator` (roots, scanning, helper registration, bookmarks)
     - `SearchCoordinator` (query state, scope/root filters, pagination, inspection)
     - `DuplicatesOrganizerCoordinator` (duplicate report, selection, Trash/Restore, Organizer proposals)
     - `SecurityPreferencesCoordinator` (preferences, appearance, onboarding, App Lock, local reset)
   - Keep `SutraAppStore` (or `AppShellState`) as a thin coordinator holding shared status/error banners, navigation requests, and cross-feature refresh hooks.
   - Introduce lightweight protocols (`FolderPickerService`, `WorkspaceFileActions`, `BackgroundHelperControlling`) so ViewModels/coordinators can be unit-tested in `SutraAppTests` without triggering live `NSOpenPanel` or `NSWorkspace` calls.
3. **Decompose `SutraRepositories` & Fix N+1 Database Loops (`Packages/SutraPersistence/`, `SutraSimilarity/`, `SutraIntelligence/`):**
   - Split `SutraRepositories.swift` into one file per aggregate (`ScanRootRepository.swift`, `IndexedFileRepository.swift`, `ScanSessionRepository.swift`, `ProcessingJobRepository.swift`, `FileContentRepository.swift`).
   - Add batch fetch methods (`FileHashRepository.findByFileIDs(_:on:)`, `FileInsightRepository.findByFileIDs(_:on:)`, `FileContentRepository.findExcerptsByFileIDs(_:on:)`) using chunked `IN (...)` queries and replace single-file DB loops in `DuplicateDetectionService.analyze` and `FolderOrganizerService.analyzeFolder`.
4. **Unify Shared Helper Patterns:**
   - Extract a shared `XPCFallbackExecutor` helper in `SutraIPC` / app/CLI layers so every mutation isn't repeating the same `withWriterDatabase` + `sendWithFallback` boilerplate.
   - Centralize `SearchResult` / `IndexedFile` formatting helpers and standardize early-return error handling across views (`QuickLookService` errors, etc.).

### Target File & Function Guardrails
- Soft target: `<= 350` lines per Swift file (`<= 450` hard ceiling for complex views); `<= 60` lines per function.
- Zero behavioral regressions; all existing unit/integration tests pass unchanged plus new coordinator unit tests.

### Exit Criteria
- `SutraCommandRunner.swift`, `SutraAppStore.swift`, and `SutraRepositories.swift` are decomposed into focused single-responsibility files.
- N+1 per-file DB read loops in `DuplicateDetectionService` and `FolderOrganizerService` are replaced with batch queries.
- App coordinators are unit-tested with mocked `FolderPickerService` / `WorkspaceFileActions` in `SutraAppTests`.

---

## M9 --- Search UX Polish, Tags & Smart Collections (`v0.2`)

**Status:** Completed (`ADR-033`). Implemented styled FTS5 snippet & matched-page highlighting (`SnippetHighlightFormatting`), `FileDetailPane` matched-page auto-scroll and full-text expansion, sort controls (`Relevance`, `Newest Modified`, `Largest Size`, `Name`), `⌘F` / `⌘1`–`⌘7` shortcuts, Search Overlay v2 (`⌘I` inline preview split pane, ergonomic `⌘C`, dynamic operator chips, inline operational `>` commands), tag CRUD & surfaced `file_insights` across GUI/CLI/XPC, SQLite `v5` Smart Collections (`SmartCollectionRepository`, starter seeding, sidebar group, `sutra collections`), and optional opt-in `SearchQueryInterpreter`.

### 1. Search & Inspection UX Upgrades
- **Styled FTS5 Snippet Highlighting:** Parse `[...]` match markers emitted by `SearchIndexRepository` into a structured `SnippetHighlight` / `AttributedString` renderer in `FileResultRow` and `FileDetailPane` using bold + `SutraTheme.copperAccent` tint (never relying on color alone; bold weight preserves accessibility).
- **Matched-Page Jump & Full Page Inspection:** Pass `hit.matchedPageNumber` when opening a file in `FileDetailPane` (`FilesMetadataView.swift`), auto-scrolling to the matching page, highlighting matched terms, and replacing the hard `pages.prefix(8)` / `600`-char cap with on-demand `"Show All Pages"` / `"Expand Full Text"` controls.
- **Sorting & Navigation Shortcuts:** Add result sorting in Main Search (`Relevance`, `Date Modified`, `Size`, `Name`), `⌘F` to focus the search input, and `⌘1`--`⌘7` keyboard shortcuts for sidebar sections in `MainWindowView`.

### 2. Floating Search Overlay v2 (`SearchOverlayView.swift`, `SearchOverlayState.swift`)
- **Toggleable Inline Preview Pane (`⌘I` / `→`):** Optional right-hand inspector inside the floating `NSPanel` displaying an image/PDF thumbnail (`SutraAsyncThumbnailView` / PDFKit page thumbnail), highlighted snippet, matched page/OCR badge, file metadata, and tags.
- **Ergonomic Shortcut Fixes:**
  - Allow `⌘C` to copy the selected result's path whenever no text is actively selected in the search field (without requiring `Tab` into `.resultsList`).
  - Allow quick preview via `⌘Y` from anywhere and `Space` consistently when navigating results.
- **Dynamic Operator Chips & Expanded `>` Commands:**
  - Generate `SutraOperatorChipRow` chips dynamically from the user's actual indexed `ScanRoot` names (`in:<root>`), top indexed file extensions, and tags.
  - Expand `OverlayCommandItem` with direct execution commands: `> Pause Indexing`, `> Resume Indexing`, `> Lock Sutra`, `> Scan <RootName>`, and `> Copy Database Path`.

### 3. Tag Management & Surfaced Insights
- **Expose Existing `file_tags` & `file_insights`:**
  - Show `file_insights` (`category`, `summary`, `suggestedTags`) and current `file_tags` in `FileDetailPane`.
  - Allow users to add/remove manual tags in GUI (`FileDetailPane` + multi-select batch tagging) and CLI (`sutra tag add <file> <tag...>`, `sutra tag remove`, `sutra tag list`), plus one-click adoption of AI-suggested tags.
  - Sync all tag updates transactionally into `search_index_fts` via `SearchIndexRepository`.

### 4. Smart Collections (`PRODUCT_SPEC.md` §6.6)
- **Saved Dynamic Queries:** Schema `v5` table `smart_collections` (`id`, `name`, `icon_symbol`, `raw_query`, `root_id`, `sort_order`, `created_at`, `updated_at`).
- **Default Starter Collections (Editable/Deletable):** e.g., *Recent PDFs* (`type:pdf`), *Large Files (>100 MB)* (`size:>100MB`), *Scanned & OCR Text* (`scope:ocr`), *Tagged Files*.
- **Sidebar & CLI Integration:** Add a collapsible **Collections** group in `MainWindowView` sidebar (`UI_UX_DESIGN.md` §6), `"Save as Collection…"` button in Main Search, and `sutra collections list|create|delete|run` CLI subcommands.

### 5. Optional AFM Natural-Language Query Translation (`TECHNICAL_DESIGN.md` §6)
- Add a toggleable `"Natural Language Search Assist"` mode when AFM is `.available` and enabled:
  - Normal keyword FTS5 search runs immediately (`0` AI latency).
  - If the user clicks `"Interpret Query"` (or enables async assist on multi-word natural queries like *"invoices from downloads bigger than 5 MB last month"*), `IntelligenceProvider` maps the prompt to a `@Generable` typed `SearchIntent` validated into a standard `SearchQuery` (`type:`, `in:`, `after:`, `before:`, `size:`) and displays the interpreted filter pills transparently so the user sees *why* results matched.

### Exit Criteria
- Snippets render styled highlights without raw `[...]` artifacts.
- `FileDetailPane` jumps to `hit.matchedPageNumber`, displays/edits tags, and shows `file_insights`.
- Overlay supports inline preview (`⌘I`), ergonomic `⌘C`, dynamic chips, and inline `>` actions.
- Smart Collections persist in SQLite `v5`, appear in the sidebar, and work in `sutra collections`.
- AFM query intent translation is validated, optional, and never delays deterministic FTS5 search.

---

## M10 --- Safe Organizer Apply, Exclusion Rules & Richer Formats (`v0.3`)

**Status:** Completed (`ADR-034`). Added SQLite `v6` per-root exclusion patterns (`ScanRootExclusionMatcher`, `DirectoryDiscoverer` directory descendant skipping, `FolderWatcherService` `FSEvents` filtering, `RootExclusionsSheet`, `sutra roots exclude`), richer document/archive extractors (`IWorkDocumentExtractor`, `EmailDocumentExtractor`, `ArchiveTOCExtractor`), hierarchy-aware `FolderOrganizerService` + journaled `SafeFileOperationService.applyMoves` / `undoBatch` + `OrganizerView` / `sutra organize apply`, 4-step `OnboardingView` wizard, per-root `LocationsView` metrics, and live `ActivityView` / `MainWindowView` progress strip with Pause/Resume.

### 1. Folder Organizer Review & Safe Apply (`ADR-022` Evolution)
- **Hierarchy-Aware Proposals (`FolderOrganizerService`):**
  - Respect already-organized nested directories (do not suggest moving files already under a matching category path unless the user requests flattening/re-bucketing).
  - Surface `FileInsightRecord.summary` and move rationale on every proposed row in `OrganizerView`.
  - Group proposed moves into collapsible destination-folder sections and allow editing target folder names.
- **Explicit Review & Apply Workflow (`ADR-013`, `ADR-022`):**
  - Add per-item/per-category checkboxes on `ProposedFileMove` rows (`"Apply Selected Moves…"`).
  - Require a confirmation summary sheet showing exact source → destination paths and collision handling (`Skip`, `Rename with suffix`, or cancel).
  - Execute moves inside `SafeFileOperationService.applyMoves(...)` (via XPC helper or writer lease): revalidate `ScanRoot` scope + live `revisionToken`, create destination folders safely within the selected root, record every move in `file_operations_journal` (`operationKind = .move`), update `files.path` & `search_index_fts`, and support one-click **Undo Batch** / **Restore** from the journal (`sutra organize apply` with mandatory `--apply` flag; dry-run by default).

### 2. Per-Root Exclusion Rules (`SutraFileSystem`, `LocationsView`, `sutra roots`)
- Schema `v6` (or root config column `exclusion_patterns_json`) storing per-root and global default ignore globs (e.g., `.git`, `node_modules`, `.venv`, `DerivedData`, `*.tmp`).
- Enforce exclusions in both `FileDiscovery` (full scan) and `FolderWatcherService` (`FSEvents` debounce filtering).
- Expose an editable `"Excluded Patterns"` sheet in `LocationsView` and `--exclude` flags in `sutra roots`, with preview count of ignored paths and automatic pruning of newly excluded entries.

### 3. Richer Document & Archive Coverage (`SutraExtraction`)
- **Apple iWork Support (`.pages`, `.numbers`, `.key`):** Extract readable text from iWork package/zip XML/protobuf metadata or QuickLook/indexable text streams without `AppKit` dependencies in `SutraExtraction`.
- **Email & Plain Structured Formats (`.eml`):** Parse headers (`Subject`, `From`, `To`, `Date`) and plain-text/HTML-stripped bodies with provenance.
- **Non-Recursive Archive Table-of-Contents Indexing (`.zip`, `.tar`, `.gz`):** Use `BoundedZipArchiveReader` to index inner entry filenames and sizes as searchable metadata (`archive_toc`) without unpacking payload binaries to disk (`PRODUCT_SPEC.md` §11).

### 4. Onboarding, Locations & Activity UX Upgrades
- **Stepped `OnboardingView` Wizard:** Replace the single stacked card list with a clean 4-step guided flow (`Welcome & Privacy` → `Choose Folders` → `Quick Search Shortcut` → `Optional AI, Helper & Lock`) with progress dots and Back/Next/Skip.
- **Locations Metrics:** Display per-root indexed file count, total bytes, and extraction coverage on each `LocationRowView`.
- **Live Activity & Global Progress Strip:** Surface real-time scan/extraction progress (`"Preparing 142 / 380 files…"`) in `ActivityView` and a subtle dismissible progress bar at the bottom of `MainWindowView`, plus inline Pause/Resume buttons.

### Exit Criteria
- Users can review, customize, apply, and undo Folder Organizer move batches safely through `SafeFileOperationService` and `file_operations_journal`.
- Exclusion rules prevent `node_modules`/`.git`/custom globs from entering discovery or `FSEvents`.
- iWork, `.eml`, and bounded archive TOC extraction pass fixture tests in `SutraExtractionTests`.

---

## M11 --- Duplicate UX, Scale Optimization & At-Rest Security (`v0.4`)

**Status:** Completed (`ADR-035`). Replaced the $O(N^2)$ image similarity scan with 4×16-bit LSH + 32 KB bitset clustering (`ImageSimilarityClusterer`), added SQLite `v7` compound/expression indexes and batched `FileContentRepository.findPagesByFileIDs` lookups alongside a `32 MB` LRU decoded-byte budget on `SutraThumbnailLoader`, shipped `DuplicateKeepRule` selection, metadata diff highlights, modal `DuplicateImageLoupeSheet`, and Trash Undo toast backed by `SafeFileOperationService.undoBatch` / `restore`, added `sutra completions zsh|bash|fish`, hardened DB file permissions (`0700`/`0600`), and finalized the SQLite at-rest encryption evaluation in `ADR-035`.

### 1. Large-Library Performance & Scale (`SutraSimilarity`, `SutraPersistence`)
- **Sub-Quadratic Image Similarity Clustering:** Replace the $O(N^2)$ pairwise loop in `DuplicateDetectionService.buildImageSimilarityGroups` with multi-table Hamming-bucket / LSH indexing over the 64-bit `dHash` (e.g., 4×16-bit prefix buckets) before computing exact `VNFeaturePrintObservation` distances, scaling cleanly to `50,000+` images.
- **Query & Scroll Performance:** Profile FTS5 queries, `IndexedFileRepository.listSummaries`, and thumbnail memory budgets on a synthetic `100,000`-file corpus (`Tests/` scale benchmark).

### 2. Duplicate Review UX (`DuplicatesView.swift`)
- **Configurable Smart Keep Rules:** Let users choose `"Keep Oldest"`, `"Keep Newest"`, `"Keep Highest Resolution"`, or `"Keep Shortest Path"` when selecting non-keep copies in **Exact** and **Near-Duplicate** categories (preserving `ADR-014`: **Visually Similar** images are never auto-selected).
- **Side-by-Side Metadata Diff & Loupe Sheet:** Highlight differing resolution, file size, modified date, and parent folder in `sideBySideComparisonStrip`, plus a modal side-by-side image loupe view for close visual inspection.
- **Trash Undo Toast:** Display an immediate bottom notification bar (`"Moved N file(s) to Trash"`) with a one-click **Undo** button backed by `SafeFileOperationService.restore`.

### 3. Security & CLI Ergonomics
- **Optional Database Encryption Evaluation (`TECHNICAL_DESIGN.md` §12):** Produce an ADR evaluating SQLCipher (or Apple CryptoKit page/column encryption vs. maintained SQLite encryption) with macOS Keychain key storage, explicit migration/export flows, and honest disclosure of threat model boundaries (`ADR-017`). Implement opt-in encrypted DB support if the evaluation confirms zero-regression build/distribution viability.
- **CLI Shell Completions:** Add `sutra completions zsh|bash|fish` generating completion scripts cleanly without modifying user shell profiles silently (`ROADMAP_AND_RELEASE.md` §4).

### Exit Criteria
- `50,000`-image similarity clustering completes within target latency/memory benchmarks in automated tests.
- Smart Keep rules, metadata diff, loupe comparison, and Undo toast ship in `DuplicatesView`.
- Shell completions work cleanly for `zsh`, `bash`, and `fish`; database encryption ADR (and implementation if approved) is finalized.

---

## M12 --- Ask My Files (`?` Mode) & Hybrid Semantic Retrieval (`v0.5`)

**Status:** Completed (`ADR-036`). Implemented SQLite schema `v8` (`content_chunks`, `chunk_embeddings`, `chunks_fts` in `ContentChunkRepository`), overlapping page-aligned chunking (`PageTextChunker`), on-device `NaturalLanguage` + `Accelerate` (`vDSP`) hybrid BM25/cosine Reciprocal Rank Fusion (`HybridRetrievalService`), strictly validated grounded Q&A with deterministic offline fallback (`AskMyFilesService`), `sutra ask`, live `?` Ask mode + handoff in `SearchOverlayView`, and the `AskMyFilesView` sidebar tab with cited-page jump (`AskCoordinator`).

Implements deferred capability `PRODUCT_SPEC.md` §6.5 and `ADR-010` (`?` prefix).

### 1. Local Chunking & Hybrid Retrieval (`SutraSearch`, `SutraPersistence`)
- **Page-Aligned Text Chunking:** Schema `v7` tables (`content_chunks`, `chunk_embeddings`) splitting extracted `file_pages` into overlapping bounded chunks (`~300–500` tokens) linked to `file_id`, `page_number`, `source_kind`, and `file_revision_token`.
- **On-Device Embeddings & Hybrid Scoring:**
  - Generate local semantic vectors using Apple `NaturalLanguage` (`NLEmbedding` / sentence embeddings available on macOS) accelerated via `Accelerate` (`vDSP`), combined with FTS5 BM25 via Reciprocal Rank Fusion (RRF).
  - Respect scan-root scope and `FileStatus.active`; invalidate automatically on `revisionToken` change.

### 2. Grounded Q&A & Provenance Citations (`SutraIntelligence`)
- **Strict Grounding Contract (`ADR-020`):**
  - Pass only top-K retrieved chunks (bounded context window) to `FoundationModels` (`SystemLanguageModel.default`) with instructions to answer *only* from provided excerpts, state clearly when evidence is insufficient, and return structured `@Generable` citations (`fileID`, `pageNumber`, `quotedSpan`).
  - Validate every returned `fileID` and `pageNumber` against the retrieved chunk set before displaying—discard or flag ungrounded citations.
- **Deterministic Offline Fallback:** When AFM is off or unavailable, `?` mode still performs hybrid/BM25 passage retrieval and presents top matching excerpts with page citations instead of failing or faking an AI synthesis.

### 3. UI & CLI Surfaces
- **Search Overlay (`?` Prefix):** Activate `reservedAskMode` into live passage retrieval + streaming/concise grounded answer card with clickable file/page pills and `"Continue in Ask My Files"` handoff.
- **Ask My Files Sidebar Tab (`MainWindowView`):** Conversational-style grounded Q&A workspace scoped optionally to a folder (`in:`) or Smart Collection, with a split source-inspector pane that opens the exact cited file and jumps directly to the cited page.
- **CLI (`sutra ask "<question>" [--folder ...] [--type ...] [--json]`):** Returns structured answer + provenance citations (or deterministic top passages when AFM is unavailable).

### Exit Criteria
- `?` mode in Overlay, Ask My Files view in Main Window, and `sutra ask` return grounded answers with verified file/page citations.
- No hallucinated paths or unverified citations reach the UI; deterministic passage retrieval works 100% offline with AFM disabled.

---

## M13 --- Clean Code Governance, Profiling & End-to-End Test Hardening

### 1. Automated Clean Code & Architecture Guardrails
- Enforce module boundary tests (`Documentation/ARCHITECTURE_BOUNDARIES.md`), file-size / function-length reporting in CI (warning thresholds), and zero `swift-format lint --strict` violations across all new M8–M12 modules.
- Audit all `Sendable`, actor isolation, and SQLite transaction scopes under Swift 6 strict concurrency to eliminate UI main-actor stalls during large scans/searches.

### 2. Comprehensive Integration, UI & Accessibility Testing
- **Coordinator & State Machine Suites (`SutraAppTests`):** Deterministic test coverage for all M8–M12 coordinators (`SearchOverlayState`, `LocationsCoordinator`, `SearchCoordinator`, `DuplicatesOrganizerCoordinator`, Ask/Collections flows) using mock filesystem/picker/AFM doubles.
- **Live XPC & Helper Lifecycle Tests:** Automated integration tests verifying `SutraBackground` startup recovery, `FSEvents` coalescing, XPC contract versioning, and `SQLiteWriterLease` handoff under concurrent CLI + GUI access.
- **Performance & Accessibility Regression Suite:** Automated `100k`-file benchmark gates (search p95 latency, memory high-water mark during PDF/Vision OCR, similarity clustering throughput) plus programmatic VoiceOver label/trait, Dynamic Type, Reduce Motion, and Light/Dark contrast audits across all views.

### Exit Criteria
- CI enforces formatting, boundary checks, scale benchmarks, and expanded `SutraAppTests` + integration coverage.
- Zero main-thread database/IO bottlenecks or Swift 6 concurrency warnings remain across the workspace.

---

## M14 --- UX Clarity, Live Background Visibility & View Decongestion (`v0.6`)

**Status:** Completed. Grounded in `PID/UI_UX_DESIGN.md` principles (*Visibility of System Status*, progressive disclosure, calm native macOS surfaces, one clear primary action per screen).

### M14.1 --- Live Preparation & Background Progress Visibility
- **Full Queue & Running-Job Telemetry (`LocationsCoordinator`, `MainWindowView`):** Forward `runningJobCount` and `retryScheduledJobCount` from `IndexHealthSnapshot`, expose preparation phases (`discovering`, `extracting`, `paused`, `attention`, `ready`) in `IndexingProgressState`, and keep `MainWindowView` polling active whenever background extraction or FSEvents/startup scans are running (even when `store.isScanning` is `false`). Also surface per-root pending extraction counts (`pendingJobCount`) in `RootMetricsSummary`.
- **Overview Preparation Card (`OverviewView`):** Surface a live Preparation Status card showing active scan/extraction progress (`"Preparing X / Y files…"`), progress bar, plain-language phase description, Pause/Resume & View Activity controls, and clearer readiness subtitles on the `Extracted Content` metric card and `Background Helper` status row.
- **Locations, Onboarding & Menu Bar Progress (`LocationsView`, `OnboardingView`, `SutraApp`):** Show per-location preparation badges on `LocationRowView`, non-blocking preparation feedback during Onboarding Step 2, and live preparation counts in `MenuBarExtra`.

### M14.2 --- Search Tab Default View Decongestion (`FilesMetadataView`)
- **Conditional Inspector (`Progressive Disclosure`):** Hide the empty right-hand `FileDetailPane` until a file is selected (or multi-selection is active), giving the search canvas full horizontal breathing room. Tuck low-level fields (`Revision Token`, `System Identity`, `Internal ID`, `UTI`) inside a `Technical Details` disclosure group in `FileDetailPane`.
- **Streamlined Header & Filter Popover:** Keep a single calm search input bar + primary `Location` / `Sort` controls, moving secondary `Scope` and `Status` pickers into a compact `Filters` popover with an active-filter indicator.
- **Calm Search Landing State:** When the query is empty and `Browse All Files` is not toggled on, show operator chips, Smart Collection quick-launch cards, and a compact `"Recently Indexed"` preview (`10` items) with a one-click `"Browse All (N)"` control instead of dumping 500 unranked rows on tab load.

### M14.3 --- Ask My Files Default View Decongestion (`AskMyFilesView`)
- **Contextual Split Reveal:** Collapse `sourceInspectorColumn` until an answer returns a citation or the user selects a citation pill, keeping the initial prompt view centered and unobstructed (`~740 pt` reading width).
- **Clean Empty States & Starter Prompts:** Hide dead `scopeHeaderBar` / disabled `composerBar` chrome when `store.roots.isEmpty`. When folders exist and `askTurns.isEmpty`, show a calm prompt hero with clickable starter questions tailored to the user's indexed folders/types and a comfortable multi-line composer.
- **Cleaner Scope Controls:** Replace the cramped inline `Type (e.g. pdf)` text field with a clean `File Type` menu (`All Types`, indexed extensions, or custom clearable filter) alongside `Folder Scope` and optional `Collection` menus.

### M14.4 --- Secondary Screens & Windows UX Polish
- **Main Window Shell (`MainWindowView`):** Auto-dismiss routine `statusMessage` confirmations after a brief toast interval, clear `activeSmartCollectionID` when search input is manually cleared, and consolidate bottom insets cleanly.
- **Locations & Exclusions (`LocationsView`, `RootExclusionsSheet`):** Move secondary row actions (`Reveal in Finder`, `Remove Location`) into a clean overflow menu alongside the context menu so paths and metrics never squeeze at `620 pt`; show sample matched relative paths and a loading indicator in `RootExclusionsSheet`.
- **Activity (`ActivityView`):** Use an adaptive grid for job summary cards, label each scan session with its folder name (or `"All Locations"`), and use plain-language error summaries.
- **Organizer & Duplicates (`OrganizerView`, `DuplicatesView`):** Remove duplicate empty-state action buttons, collapse Organizer categories by default when >3 groups exist, move target folder renaming into a compact popover/inline trigger, split `DuplicatesView`'s crowded toolbar into two calm rows, and soften `SHA-256`/`dHash` terminology in beginner-facing labels.
- **Settings, Overlay & App Lock (`SettingsView`, `SearchOverlayAskModeView`, `SearchOverlaySubcomponents`, `AppLockOverlayView`):** Group technical paths/diagnostics/reset into an `Advanced & Diagnostics` section in `SettingsView`; make `SearchOverlayAskModeView` answers scrollable instead of truncating at 6 lines; tighten `SearchOverlayFooterBar` at `680 pt`; ensure `AppLockOverlayView` fits comfortably within `460 pt` minimum height.

### Exit Criteria
- Adding or scanning a folder visibly reports live progress on `Overview`, `Locations`, `Activity`, and `MenuBarExtra` throughout discovery and extraction.
- Opening `Search` or `Ask My Files` presents an uncrowded, progressive-disclosure default view without empty split-pane dead space.
- All secondary screens remain legible and uncluttered at `620×460` minimum window size in Light and Dark modes, with `swift test` green.
