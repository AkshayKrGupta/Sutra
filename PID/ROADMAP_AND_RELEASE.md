# Sutra --- Roadmap and Release Plan

## 1. Delivery strategy

Build a reliable deterministic foundation before adding advanced AI.
Each milestone should produce a testable increment. Do not start with
conversational AI or automatic organisation.

## 2. Milestones

| Milestone | Scope | Status |
| :--- | :--- | :--- |
| **M0** | Project foundation, targets, module boundaries, Swift 6 | Completed |
| **M1** | SQLite schema/migrations, scan-root registry, discovery & reconciliation | Completed |
| **M2** | TXT/MD/RTF/CSV/JSON/PDFKit/OOXML extraction, Vision OCR, durable job queue | Completed |
| **M3** | SQLite FTS5 indexing, typed query parser, BM25 ranking, `sutra search` & `doctor` | Completed |
| **M4** | Floating search overlay (`NSPanel`), global shortcut, Quick Look | Completed |
| **M5** | Background helper (`ServiceManagement`, XPC, FSEvents) | Completed |
| **M6** | Intelligence, duplicates & safe move-to-Trash operations | Completed |
| **M7** | Release hardening (local hardening complete; packaging/signing deferred) | In Progress |

### M0 --- Project foundation

-   Create public repository structure.
-   Create Xcode project and Swift Package Manager setup.
-   Establish app, helper and CLI targets.
-   Establish initial module boundaries and dependency rules.
-   Configure Swift 6, lint/format policy if adopted, logging and error
    conventions.
-   Add CI build and test workflow.
-   Add architecture decision record process.

**Exit criteria:** clean build on supported Apple Silicon development
environment; CI compiles and runs initial tests.

### M1 --- Persistence and file discovery

-   SQLite connection management and migrations.
-   Scan-root registry.
-   Folder selection and permission handling.
-   File discovery, identity and metadata.
-   Initial scan sessions and durable job schema.
-   Reconciliation of renamed, moved, deleted and inaccessible files.

**Exit criteria:** user can select a folder, scan it and inspect stored
metadata; no full-disk scan occurs by default.

### M2 --- Extraction and OCR

-   TXT, Markdown, RTF, CSV and JSON extraction.
-   PDFKit text extraction.
-   DOCX, XLSX and PPTX extraction with bounded archive handling.
-   Vision OCR for supported images and scanned PDF pages.
-   Page references and extraction provenance.
-   Retry/skipped-file reporting.

**Exit criteria:** representative fixture corpus is indexed and
extracted; failures do not crash the scan; processing is resumable.

### M3 --- Search and CLI

-   FTS5 indexing.
-   Search parser and structured operators.
-   Ranking and result snippets.
-   CLI `sutra` commands and JSON output.
-   `sutra doctor`.
-   CLI/helper communication contract.

**Exit criteria:** useful search works without AFM; CLI can inspect
roots/status and search the index; JSON output is versioned.

### M4 --- Floating search GUI

-   Main application shell.
-   AppKit `NSPanel` overlay.
-   Configurable global shortcut.
-   Focus, keyboard navigation and dismiss behaviour.
-   Quick Look, Reveal in Finder, copy path and action palette.
-   Expand results into full Search view.

**Exit criteria:** overlay feels responsive, keyboard-first and native;
no AI dependency for normal search.

### M5 --- Background helper

-   Per-user helper packaging and registration with ServiceManagement.
-   XPC protocol and typed requests.
-   Helper status and diagnostics.
-   FSEvents incremental change detection.
-   Durable queue, pause/resume and crash recovery.
-   Exclusive writer lease for foreground fallback if helper
    unavailable.

**Exit criteria:** helper starts at login when enabled, processes
changes incrementally, resumes after restart and can be disabled
cleanly.

### M6 --- Intelligence, duplicates and safe operations

-   AFM availability handling and optional classification/tagging.
-   Exact duplicate detection using SHA-256.
-   Similar-image candidate generation and Vision feature comparison.
-   Similarity groups and confidence presentation.
-   Safe move-to-Trash operation journal.
-   Restore/undo where possible.
-   Optional LocalAuthentication app lock.

**Exit criteria:** deterministic functionality remains complete with AFM
unavailable; duplicate categories are distinct; no irreversible action
occurs without explicit user approval.

### M7 --- Release hardening

-   Finish main window screens and settings.
-   Folder analysis and organisation proposals.
-   Performance and memory tuning.
-   Accessibility and light/dark mode review.
-   Upgrade, uninstall and recovery tests.
-   Signing, notarisation, stapling and Gatekeeper verification.
-   DMG and CLI archive packaging.
-   Release notes, checksums and documentation.

**Exit criteria:** release definition of done is met.

## 3. MVP / v0.1 release scope

Include: - explicit folder selection and indexing; - metadata
extraction; - supported text, PDF and Office extraction; - OCR for
supported images and scanned PDFs; - SQLite + FTS5 search; -
configurable floating search shortcut and overlay; - main management
window; - CLI with JSON support; - per-user login helper and incremental
indexing; - optional AFM classification where available; - exact
duplicates and basic similar-image detection; - safe move to Trash and
restore/undo; - optional app lock.

Do not block v0.1 on: - Ask My Files; - Smart Collections; - advanced
semantic search; - advanced document similarity; - autonomous folder
organisation; - database encryption; - archive indexing; - iWork
document support.

## 4. Release distribution

-   Public GitHub repository.
-   GitHub Releases.
-   Direct distribution; not Mac App Store.
-   Apple Silicon arm64 first.
-   Signed and notarised `.dmg`.
-   Separately distributed CLI archive.
-   No silent shell-profile modification.

Suggested assets: - `Sutra-0.1.0-arm64.dmg` -
`sutra-0.1.0-arm64.tar.gz` - `checksums.txt` - release notes.

## 5. Signing and notarisation pipeline

Proposed release workflow: 1. Tag a version. 2. Build GUI, helper and
CLI for arm64. 3. Run unit and integration tests. 4. Sign app, helper
and CLI with Developer ID. 5. Apply Hardened Runtime and required
entitlements. 6. Package DMG and CLI archive. 7. Submit notarisation. 8.
Wait for accepted status. 9. Staple ticket where applicable. 10. Verify
Gatekeeper assessment and signatures. 11. Generate checksums. 12.
Publish GitHub Release.

-   Store signing/notarisation secrets only in protected GitHub Actions
    secrets.
-   Never commit certificates, private keys or credentials.
-   Test clean install and first launch on a machine without
    Xcode/development tools.
-   Validate helper registration and permissions in the distributed
    build, not just from Xcode.

## 6. Versioning

Use semantic versioning where practical: - `0.x` while the product and
data model are evolving. - Document database migration compatibility. -
Define upgrade and rollback behaviour before stable 1.0. - Do not
promise backward compatibility for pre-1.0 data without an explicit
policy.

## 7. Definition of done --- v0.1

### Installation and trust

-   [ ] Clean install on supported Apple Silicon Mac.
-   [ ] Developer ID signature valid.
-   [ ] Notarisation accepted and stapled where applicable.
-   [ ] Gatekeeper verification passes.
-   [ ] No account or network dependency.

### Indexing

-   [x] User can select one or more folders.
-   [x] No full-disk scan by default.
-   [x] Supported files are indexed.
-   [x] Unsupported files retain useful metadata.
-   [x] OCR and extraction failures are visible and recoverable.
-   [x] Pause/resume works.
-   [x] Reboot/helper restart resumes work.
-   [x] File changes are detected incrementally.
-   [x] Removed roots and lost permissions are handled clearly.

### Search

-   [x] Filename, metadata, extracted text and OCR search work.
-   [x] Structured operators work and are validated.
-   [x] Search works when AFM is unavailable.
-   [x] Overlay opens with configured shortcut.
-   [x] Keyboard navigation, Quick Look and Reveal in Finder work.
-   [x] Main Search view uses the same search service.

### CLI

-   [x] `sutra status`, roots, scan, search, queue and doctor work.
-   [x] JSON output is valid and versioned.
-   [x] Exit codes are predictable.
-   [x] CLI does not depend on GUI frameworks.

### Background

-   [x] Login helper registration and disable flows work.
-   [x] Helper status is accurately represented.
-   [x] XPC requests are typed and validated.
-   [x] Single logical writer rule is enforced.
-   [x] Queue recovery works after interruption.

### Duplicates and file operations

-   [x] Exact duplicate detection is hash-confirmed.
-   [x] Similar images are labelled separately.
-   [x] Similarity is not treated as proof of duplication.
-   [x] No similar images are preselected for deletion.
-   [x] File identity/revision is revalidated before operation.
-   [x] Move to Trash and restore/undo work where supported.
-   [x] Operation journal is persisted.

### Privacy and app lock

-   [x] No file uploads, external AI APIs, analytics or telemetry.
-   [x] AFM is optional and availability is checked at runtime.
-   [x] Sutra never enables Apple Intelligence or accepts terms for the
    user.
-   [x] App lock uses LocalAuthentication.
-   [x] UI clearly explains app lock is not database encryption.

### Quality

-   [x] Light and dark appearance reviewed.
-   [x] Keyboard and VoiceOver paths tested.
-   [x] Reduce Motion respected.
-   [x] Large-folder performance and memory use measured.
-   [x] Database integrity and migration tests pass.
-   [x] Logs do not expose extracted content by default.
