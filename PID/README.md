# Sutra --- Project Blueprint

**Tagline:** Connect the dots in your files.\
**Product category:** Local File Intelligence for macOS\
**Status:** Product direction and architecture decisions consolidated
for implementation\
**Audience:** Coding assistants, maintainers, contributors and reviewers

This folder contains the product requirements, architecture, technical
design, UI/UX direction, implementation roadmap and architecture
decision records for Sutra.

## Product in one paragraph

Sutra is an offline-first, local-only file intelligence application for
macOS. It indexes folders explicitly selected by the user, extracts
useful metadata and text, performs OCR, and makes local files searchable
through a fast floating search interface, a full management application
and a CLI. It can identify exact and visually similar images, analyse
folders and propose organisation plans. Apple Foundation Models may add
optional on-device intelligence when available, but the product must
remain useful without Apple Intelligence. Sutra does not upload files,
call external AI APIs, require an account, or collect telemetry.

## Product identity

-   **Name:** Sutra
-   **Tagline:** Connect the dots in your files.
-   **Category descriptor:** Local File Intelligence for macOS
-   **Application name:** Sutra
-   **CLI command:** `sutra`
-   **Background component:** `SutraBackground`
-   **Database filename:** `sutra.sqlite`

The name is selected as the product direction, but trademark,
company-name, software-name, GitHub and domain clearance remain
outstanding. Do not represent the name as legally cleared.

## Read these documents in order

1.  [`PRODUCT_SPEC.md`](PRODUCT_SPEC.md) --- vision, principles, users,
    scope and functional requirements.
2.  [`ARCHITECTURE.md`](ARCHITECTURE.md) --- process model, component
    boundaries, data flow and system architecture.
3.  [`TECHNICAL_DESIGN.md`](TECHNICAL_DESIGN.md) --- stack, database,
    indexing, extraction, search, AI, IPC, CLI and safety details.
4.  [`UI_UX_DESIGN.md`](UI_UX_DESIGN.md) --- native macOS interaction
    model, screens, design system, accessibility and onboarding.
5.  [`ROADMAP_AND_RELEASE.md`](ROADMAP_AND_RELEASE.md) --- milestones,
    MVP scope, release engineering and definition of done.
6.  [`MILESTONES_M8_ONWARD.md`](MILESTONES_M8_ONWARD.md) --- detailed
    post-v0.1 roadmap covering clean-code refactoring, UI/UX upgrades,
    Smart Collections, Organizer Apply, and Ask My Files.
7.  [`ADRs.md`](ADRs.md) --- decisions and constraints that coding
    assistants must preserve.

## Non-negotiable product constraints

-   Local-first and offline-first. No cloud processing, external AI
    APIs, file uploads, account system, analytics or telemetry.
-   No full-disk scan by default. Index only folders the user explicitly
    selects.
-   Never bypass macOS privacy controls or TCC permissions.
-   Apple Foundation Models are optional. Core indexing and search must
    work without them.
-   Never enable Apple Intelligence or accept Apple system agreements on
    the user's behalf.
-   All file moves/deletions are review-first, journalled and
    recoverable where possible. Similarity is not proof of duplication.
-   GUI lock is not database encryption. Do not claim otherwise.
-   The background process is a per-user login helper, never a
    privileged root daemon.
-   One logical write coordinator owns database mutations.
-   Beginner-friendly defaults; advanced controls are progressively
    disclosed.
-   Native macOS design, not a generic web-dashboard aesthetic.

## Implementation guidance for coding assistants

Treat these documents as the current product and architecture baseline.
Before implementing a feature: - identify the relevant requirement and
milestone; - preserve privacy, permission and recovery constraints; -
add tests for deterministic behaviour and failure paths; - avoid
speculative abstractions and unnecessary package boundaries; - document
any proposed change to a frozen decision as an ADR; - do not silently
expand MVP scope.

Where a framework/API detail depends on the actual Xcode SDK or macOS
release, validate it against current Apple documentation and the
compiler rather than guessing. In particular, verify Foundation Models
availability cases, `SMAppService` registration behaviour, XPC packaging
and signing, and notarisation requirements during implementation.

## Initial platform target

-   Apple Silicon first (`arm64`).
-   macOS 26 is the proposed minimum deployment target, subject to
    validation against actual API availability and the selected Xcode
    SDK.
-   Intel support is not part of the initial release commitment.
-   Direct distribution outside the Mac App Store.
-   Public source repository and GitHub Releases.
-   Signed and notarised DMG plus a separately installable CLI archive.

## Suggested repository layout

See `ARCHITECTURE.md` for the full proposed layout. Keep the initial
implementation pragmatic: package boundaries should reflect real
dependency boundaries, not create a package for every folder.
