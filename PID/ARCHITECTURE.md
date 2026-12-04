# Sutra --- System Architecture

## 1. Architecture overview

Sutra consists of three cooperating execution surfaces sharing domain
logic and one local database:

1.  **GUI application:** SwiftUI + AppKit. Hosts the main window and
    floating search overlay.
2.  **Background helper:** per-user login item/LaunchAgent. Owns
    background indexing, FSEvents processing and durable job execution.
3.  **CLI (`sutra`):** standalone command-line interface. Uses shared
    services and communicates with the helper for mutations when it is
    running.

All components are local. There is no cloud backend.

## 2. Process model

### GUI application

-   SwiftUI for the main window and most views.
-   AppKit `NSPanel` for the floating search overlay.
-   Uses shared search/domain services.
-   Sends indexing and mutation requests to the helper over XPC.
-   May read through read-only database connections for responsive UI
    queries.
-   Owns user interaction, onboarding, preferences, app lock and review
    workflows.

### Background helper

-   Runs as a per-user login item, not as root and not as a privileged
    daemon.
-   Registered using ServiceManagement `SMAppService.agent(plistName: "dev.sutra.Sutra.Background.plist")`
    embedded inside `Sutra.app/Contents/Library/LaunchAgents/` (with helper
    binary at `Contents/MacOS/SutraBackground`, `ADR-030`).
-   Performs indexing, extraction, OCR scheduling, FSEvents monitoring
    and queue recovery.
-   Is the normal logical owner of database writes.
-   Must expose explicit registration and runtime status: enabled,
    registered, approved, running, unavailable/error.
-   Continues requested background indexing while the GUI is locked.

### CLI

-   Binary command: `sutra`.
-   Must not import SwiftUI or AppKit.
-   Uses shared packages for models, search parsing and output
    formatting.
-   Read-only queries may use read-only SQLite connections.
-   Mutating/indexing commands submit jobs through XPC to the helper.
-   If helper is unavailable, CLI may offer a foreground mode only after
    acquiring an exclusive writer lease. Do not allow two independent
    writers.

## 3. Logical write ownership

Use one logical write coordinator: - Background helper owns indexing and
processing writes during normal operation. - GUI and CLI submit
mutations as typed requests/jobs. - Read-only database connections are
allowed for search and status. - If the helper is not running, a
foreground CLI mode may acquire an exclusive writer lease before
writing. - Use SQLite WAL and transactions. - Do not expose arbitrary
SQL through XPC or CLI. - Use idempotent jobs and explicit state
transitions.

This avoids concurrent independent writers and inconsistent queue
ownership.

## 4. XPC contract

Use typed, versioned request/response contracts. Initial operations: -
get status; - list/add/remove scan roots; - start scan; - pause/resume
processing; - search; - read queue/activity; - request an approved file
operation.

Security and robustness: - validate request fields and paths; - validate
client identity/entitlements/signing as appropriate; - never accept
arbitrary SQL, shell commands or arbitrary filesystem operations; -
enforce root scope and file identity checks; - version the IPC
contract; - handle helper restarts and client disconnects; - return
actionable errors.

## 5. Proposed repository structure

``` text
Sutra/
├── Apps/
│   └── Sutra/
│       ├── App/
│       ├── SearchOverlay/
│       ├── MainWindow/
│       ├── Features/
│       │   ├── Overview/
│       │   ├── Search/
│       │   ├── Organizer/
│       │   ├── Duplicates/
│       │   ├── Locations/
│       │   ├── Activity/
│       │   ├── Settings/
│       │   ├── Onboarding/
│       │   └── Security/
│       └── Resources/
├── Sources/
│   ├── SutraBackground/
│   └── sutra/
├── Packages/
│   ├── SutraCore/
│   ├── SutraFileSystem/
│   ├── SutraExtraction/
│   ├── SutraIntelligence/
│   ├── SutraVision/
│   ├── SutraSearch/
│   ├── SutraSimilarity/
│   ├── SutraPersistence/
│   ├── SutraProcessing/
│   ├── SutraFileOperations/
│   ├── SutraIPC/
│   ├── SutraAuthentication/
│   └── SutraConfiguration/
├── Tests/
├── Distribution/
├── Documentation/
├── Package.swift
├── Sutra.xcodeproj
├── README.md
├── LICENSE
└── .github/workflows/
```

This is a proposed logical layout, not a mandate to create every package
immediately. Start with a small number of modules and split only where
dependency direction, reuse or testing justifies it.

### Suggested package responsibilities

-   `SutraCore`: domain models, protocols, errors, identifiers.
-   `SutraFileSystem`: folder roots, file discovery, identity, FSEvents.
-   `SutraExtraction`: PDF/text/Office parsers and extraction
    orchestration.
-   `SutraVision`: Vision OCR and image feature extraction.
-   `SutraIntelligence`: AFM provider abstraction and structured tasks.
-   `SutraSearch`: query parser, retrieval and ranking.
-   `SutraSimilarity`: exact hashes, perceptual hashes, Vision feature
    comparison and clustering.
-   `SutraPersistence`: SQLite connection management, migrations,
    repositories.
-   `SutraProcessing`: durable job queue and workers.
-   `SutraFileOperations`: safe move-to-Trash, journal and restore.
-   `SutraIPC`: XPC contracts and client/server adapters.
-   `SutraAuthentication`: LocalAuthentication and lock policy.
-   `SutraConfiguration`: preferences, onboarding state and
    capabilities.

Dependency direction must remain inward toward domain contracts. CLI
cannot depend on GUI frameworks.

## 6. Data flow

``` text
User selects a folder
        |
        v
Scan Root Registry
        |
        v
File Discovery (FileManager)
        |
        v
Identity + Type + Metadata (UTType, URLResourceValues)
        |
        v
Durable Processing Queue
        |
        +--> Text / PDF / Office extraction
        |
        +--> Vision OCR
        |
        +--> SHA-256 / image similarity
        |
        +--> Optional AFM analysis
        |
        v
SQLite repositories + FTS5
        |
        v
SearchService
        |
        +--> Floating search overlay
        +--> Main Search view
        +--> CLI
```

## 7. Indexing and file identity

-   Only scan user-selected roots.
-   Use FileManager for traversal.
-   Use UTType and resource values for type and metadata.
-   Treat a path as a location, not a permanent identity.
-   Maintain an internal UUID and, where available, volume identifier
    and file resource identifier.
-   Store current path, size, modification time and content
    revision/fingerprint.
-   Handle rename/move as identity reconciliation where possible.
-   Revalidate file identity and revision before destructive or move
    operations.

## 8. File change monitoring

-   Use FSEvents for incremental change notifications.
-   FSEvents is a change signal, not a complete transactional history.
-   Debounce and coalesce events.
-   Re-stat changed paths and enqueue idempotent work.
-   Periodically reconcile selected roots to recover from missed,
    coalesced or dropped events.
-   Handle root removal, permission loss, volume unmount and file
    disappearance.
-   Persist scan checkpoints and job state so work can resume after
    restart.

## 9. Failure handling and recovery

-   Durable queue with explicit queued/running/completed/failed/retry
    states.
-   Bounded retries with backoff for transient failures.
-   Permanent failures should be visible in Activity with an
    understandable explanation.
-   Jobs must be idempotent.
-   Check file revision before committing extraction results.
-   Interrupted jobs return to a recoverable state after helper restart.
-   Database migrations must be versioned and transactional where
    possible.
-   Provide `sutra doctor` diagnostics.

## 10. Security boundaries

-   No root daemon.
-   No arbitrary IPC execution.
-   No full-disk scanning by default.
-   Respect TCC and user-granted folder access.
-   Use `NSOpenPanel` for folder selection and security-scoped bookmarks
    where needed by the chosen packaging/access model.
-   Direct distribution without App Store sandboxing does not bypass
    macOS TCC protections.
-   Keep originals untouched during indexing.
-   App lock is a GUI privacy feature, not a database security boundary.
-   Database encryption is not in the MVP.

## 11. Runtime and storage locations

Suggested database path:

`~/Library/Application Support/Sutra/database/sutra.sqlite`

Other application support data, logs, cache and derived artifacts should
live under an appropriately named Sutra subdirectory in
`~/Library/Application Support/` or `~/Library/Caches/`.

Do not store original files in the database. Store metadata, extracted
text, analysis and references to originals.

## 12. Architecture quality attributes

-   Search responsiveness must not depend on AI model availability.
-   Indexing must be resumable and bounded in CPU, memory and
    concurrency.
-   Database access must be transactional and migration-safe.
-   All file operations must be auditable and recoverable where
    possible.
-   GUI, helper and CLI must share domain logic without creating GUI
    framework dependencies in the CLI.
-   All processing must remain local.
