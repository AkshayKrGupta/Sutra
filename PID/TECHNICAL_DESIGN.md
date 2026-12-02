# Sutra --- Technical Design

## 1. Technology stack

  -----------------------------------------------------------------------
  Area                    Technology              Purpose
  ----------------------- ----------------------- -----------------------
  Language                Swift 6                 Primary implementation
                                                  language

  UI                      SwiftUI + AppKit        Native main window and
                                                  floating panel

  Persistence             SQLite + FTS5           Local metadata,
                                                  extracted text and
                                                  full-text search

  AI                      Apple Foundation Models Optional on-device
                                                  reasoning and
                                                  classification

  OCR / vision            Apple Vision            OCR and image feature
                                                  prints

  PDF                     PDFKit                  Native PDF text
                                                  extraction and page
                                                  handling

  Filesystem              FileManager, URL        Discovery, metadata and
                          resource values, UTType file type

  File change events      FSEvents                Incremental change
                                                  detection

  Image processing        ImageIO, Accelerate     Image decoding and
                                                  vector operations

  Authentication          LocalAuthentication     Optional GUI lock

  Login helper            ServiceManagement /     Per-user background
                          `SMAppService`          startup

  IPC                     XPC                     GUI/CLI to helper
                                                  communication

  Build/dependencies      Swift Package Manager + Shared modules and app
                          Xcode project           packaging

  Tests                   XCTest / Swift Testing  Unit, integration and
                          as appropriate          UI coverage
  -----------------------------------------------------------------------

Apple Silicon (`arm64`) first. macOS 26 is the proposed minimum, subject
to validation against the actual SDK and API availability. Intel support
is deferred.

## 2. File indexing pipeline

1.  **Root selection:** user explicitly selects a folder.
2.  **Discovery:** FileManager enumerates descendants, respecting
    exclusions and permissions.
3.  **Identity/type:** resolve UTType, volume/resource identifiers and
    current path.
4.  **Metadata:** collect file size, dates, extension, kind and
    available resource metadata.
5.  **Queue:** enqueue required processing tasks durably.
6.  **Text extraction:** extract text from supported document formats.
7.  **OCR:** run Vision on image files and PDF pages where usable text
    is absent.
8.  **Hashing/similarity:** calculate exact hashes and optional image
    similarity features.
9.  **Optional AI:** classify, tag or summarise if AFM is available and
    enabled.
10. **Persistence:** store results transactionally and update FTS5.
11. **Completion:** mark jobs and scan progress; expose errors and
    skipped items.

### Processing priorities

-   P0: interactive search and user-triggered actions.
-   P1: metadata for new/modified files.
-   P2: text extraction and OCR.
-   P3: optional AI analysis.
-   P4: similarity analysis.
-   P5: periodic reconciliation and maintenance.

Use bounded concurrency. Initial tuning hypotheses for Apple Silicon: -
discovery: 2--4 concurrent workers; - metadata: 4; - extraction: 2--3; -
OCR: 1--2; - AFM: 1; - image feature extraction: 2.

These are starting points only. Benchmark memory, thermal behaviour and
throughput on real hardware before fixing defaults. Provide pause/resume
and avoid starving interactive search.

## 3. Supported formats --- initial target

-   TXT, Markdown, RTF, CSV, JSON.
-   PDF.
-   DOCX, XLSX, PPTX.
-   JPEG, PNG, HEIC for OCR and image analysis.

Implementation notes: - PDFKit text extraction first; OCR pages that
have no usable text. - Preserve page references for extracted PDF
text. - RTF text extraction uses a pure-Swift parser (avoiding `AppKit`
dependencies in shared extraction modules). - DOCX/PPTX/XLSX use bounded
PKZIP (`zlib`) and `XMLParser` parsing with strict entry-count,
per-entry, and total expanded-byte limits to defend against archive
bombs and unbounded expansion. - Do not recursively unpack archives in
v0.1. - Pages, Numbers and Keynote are deferred. - Unsupported files
should still be indexed by name, path, type, size and dates.

Define a `FileContentExtractor` protocol similar to:

``` swift
protocol FileContentExtractor: Sendable {
    var identifier: String { get }
    func supports(_ type: UTType) -> Bool
    func extract(
        from file: IndexedFile,
        options: ExtractionOptions
    ) async throws -> ExtractedContent
}
```

Keep extraction output structured, with source type, page/slide/sheet
references where available, extractor version and warnings.

## 4. OCR and Vision

-   Use Vision text recognition for supported images and PDF pages
    requiring OCR.
-   Store extracted text and source page reference.
-   Store bounding boxes only if they materially support later
    navigation or highlighting.
-   Record recognition level and detected language where available.
-   OCR must work without AFM.
-   Image feature prints are for similarity, not semantic text
    understanding.
-   Do not claim that Vision feature prints are general-purpose text
    embeddings.

## 5. Optional Apple Foundation Models integration

Use a provider abstraction so the rest of the application does not
depend directly on AFM APIs.

Potential MVP tasks: - document classification; - topic/tag
suggestions; - concise document summary; - validated natural-language
search intent interpretation.

### Availability handling

Check `SystemLanguageModel.default.availability` at runtime. Handle
actual cases exposed by the selected SDK, including: - available; -
Apple Intelligence not enabled; - model not ready; - device not
eligible; - other unavailable reasons as applicable.

Do not infer a specific cause such as unaccepted terms unless the
framework explicitly reports it.

-   If model is not ready, show a preparing/downloading state and retry
    later.
-   If Apple Intelligence is not enabled, explain that the user can
    enable it in System Settings → Apple Intelligence & Siri and
    complete any setup macOS presents.
-   If device is not eligible, disable AI features gracefully.
-   Never attempt to enable Apple Intelligence or accept system
    agreements for the user.
-   Do not block onboarding, indexing or search on AFM.
-   Re-check availability dynamically.

### Model output safety

-   Request structured output.
-   Validate all returned values against application schemas.
-   Version prompts, schemas and model-derived records.
-   Never let model output execute SQL, arbitrary commands, paths or
    filesystem operations.
-   Model suggestions are advisory and must be reviewed.
-   Keep AI tasks bounded and cancellable.

Do not assume AFM provides a general embeddings API. Begin with FTS5
plus AI query interpretation/tags. Evaluate richer semantic retrieval
only after measuring quality and validating available APIs.

## 6. Search architecture

### Deterministic baseline

-   SQLite FTS5 for filenames, extracted text, OCR text and selected
    tags/summaries.
-   BM25 ranking plus explicit metadata weighting.
-   Structured query parser for operators.
-   Search results must work fully without AFM.

### Query operators

Initial syntax: - `type:pdf` - `in:Downloads` - `after:YYYY-MM-DD` -
`before:YYYY-MM-DD` - `size:>100MB` - `tag:architecture` -
`scope:all|filename|content|ocr` (matching CLI `--in` field scope)

The parser should produce a typed `SearchQuery`/`SearchIntent`, not SQL
fragments. Validate dates, sizes, types and folder names. Escape and
bind all SQL parameters.

### AI-assisted interpretation

AFM may convert natural language into a typed search intent. Validate
the intent, then run the same deterministic query pipeline. Never let
the model generate executable SQL. AI interpretation is asynchronous or
optional; do not delay ordinary keyword search.

## 7. SQLite schema --- initial logical tables

-   `schema_migrations`
-   `scan_roots`
-   `files`
-   `file_content`
-   `file_pages`
-   `file_metadata`
-   `file_analysis`
-   `file_tags`
-   `file_hashes`
-   `similarity_groups`
-   `similarity_members`
-   `processing_jobs`
-   `scan_sessions`
-   `operation_journal`
-   `app_settings`

Add FTS5 virtual tables for filenames/extensions, extracted text, OCR
and selected summaries/tags. Page-level content should retain page
references. Avoid storing original file binaries.

Suggested pragmas (validate workload and durability requirements):

``` sql
PRAGMA journal_mode=WAL;
PRAGMA foreign_keys=ON;
PRAGMA busy_timeout=5000;
PRAGMA synchronous=NORMAL;
PRAGMA temp_store=MEMORY;
```

Use schema migrations and repository abstractions. Keep transactions
short. Define retention and cleanup for stale derived data and
deleted/moved files.

## 8. File identity and revision

A path is not a stable identity. Maintain: - internal UUID; - volume
identifier where available; - file resource identifier where
available; - current path; - file size; - modification timestamp; -
content revision/hash as appropriate.

Reconcile rename/move where possible. Before applying an operation,
revalidate the file identity, current path and expected revision to
avoid acting on a replacement file.

## 9. Duplicate detection

### Exact duplicates

-   Use file size as a fast prefilter.
-   Calculate SHA-256 for candidate groups.
-   Confirm exact duplicate only when hashes match (and apply any
    additional byte-level validation chosen by implementation).

### Similar images

-   Use perceptual hash as a fast candidate generator.
-   Use Vision feature prints for visual similarity.
-   Use Accelerate for vector-distance calculations where appropriate.
-   Use Union-Find or equivalent clustering for grouping.
-   Persist similarity results and invalidate when file revision
    changes.

Keep categories separate: - exact duplicate; - near duplicate; -
visually similar.

Never auto-delete similar images. Similarity threshold must be
empirically tested and explainable.

## 10. Safe file operations

-   Move files to macOS Trash rather than permanently deleting them.
-   Show a complete review before applying operations.
-   Use an operation journal containing source identity/path,
    destination/trash reference, timestamp, status and recovery
    metadata.
-   Validate identity/revision immediately before operation.
-   Handle destination collisions with explicit user choice.
-   Support restore/undo where possible.
-   Do not perform autonomous moves in MVP.
-   Never treat an AI recommendation as user approval.

## 11. CLI design

Command name: `sutra`.

Initial commands:

``` text
sutra status
sutra roots list
sutra roots add ~/Downloads
sutra roots remove <root-id>
sutra scan ~/Downloads
sutra files
sutra inspect <file-id-or-path>
sutra search "enterprise AI governance"
sutra search "invoice" --type pdf
sutra search "OTP" --in ocr
sutra duplicates --exact
sutra duplicates --similar-images
sutra organize analyse ~/Downloads
sutra queue
sutra pause
sutra resume
sutra config
sutra doctor
```

Later: - `sutra ask` - `sutra collections`

Requirements: - `--json` for read-only commands, with versioned output
schema. - predictable exit codes: - 0 success; - 1 general error; - 2
invalid arguments; - 3 permission denied; - 4 index unavailable; - 5
unsupported operation. - Destructive commands require confirmation or
explicit `--apply`. - Do not silently modify shell profiles. -
Distribute CLI as a separate archive/binary. - `sutra doctor` checks DB
integrity/schema, helper status, root permissions, AFM status, Vision
availability, queue/cache health and relevant diagnostics. - CLI must
not depend on AppKit or SwiftUI.

## 12. App lock implementation

Use LocalAuthentication: -
`LAContext.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock Sutra")`. -
No Sutra password storage. - No access to biometric data by Sutra. -
Handle cancellation, lockout, unavailable authentication and fallback
errors. - Make lock policy configurable. - Clearly state that it does
not encrypt the database or lock the CLI.

Database encryption is deferred. If added later, evaluate a maintained
SQLite encryption solution and secure key management carefully; do not
invent a home-grown encryption layer.

## 13. Background service and login item

-   Use a per-user login item/agent through ServiceManagement
    `SMAppService` where supported.
-   No root privileges.
-   User must be able to disable it and understand its status.
-   Helper handles indexing, FSEvents and processing queue.
-   Package and sign the helper correctly inside the app bundle.
-   Test registration, approval, launch, upgrade, disable and uninstall
    flows on supported macOS versions.

## 14. Logging and diagnostics

-   Local logs only.
-   Do not log extracted document contents, sensitive filenames or file
    contents by default.
-   Use structured error codes and redacted diagnostics.
-   Provide a user-controlled way to export diagnostics, with
    preview/redaction before export.
-   No telemetry endpoint.
