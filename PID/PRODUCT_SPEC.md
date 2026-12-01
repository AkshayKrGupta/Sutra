# Sutra --- Product Specification

## 1. Product identity

-   **Name:** Sutra
-   **Tagline:** Connect the dots in your files.
-   **Category:** Local File Intelligence for macOS
-   **Primary promise:** Your files stay on your Mac, while Sutra helps
    you find, understand, connect and safely organise them.

The name is inspired by the idea of a thread that connects things. It is
intended to express connections between information scattered across
local files. Name clearance is not complete.

## 2. Vision

Build a privacy-first macOS application that makes a user's local file
collection searchable and understandable without requiring cloud
services or sending personal files to third parties.

Sutra should feel like a native Mac utility: immediately accessible
through a keyboard shortcut, useful to beginners, powerful for advanced
users, and dependable enough to run in the background.

## 3. Target users

-   Everyday Mac users who have accumulated files across Downloads,
    Documents, Desktop and project folders.
-   Power users and developers who prefer keyboard-driven workflows, a
    CLI and automation-friendly output.
-   Privacy-conscious users who do not want their documents uploaded to
    cloud services.
-   Users who want help understanding and organising files but do not
    want autonomous destructive actions.

Design for both beginners and power users. Beginner-friendly defaults
are primary; advanced controls are available through progressive
disclosure.

## 4. Product principles

1.  **Local by default:** all indexing, extraction, OCR, search and
    optional AI processing happen on the Mac.
2.  **Useful without AI:** deterministic search, metadata, OCR and
    duplicate detection are first-class capabilities.
3.  **User-controlled scope:** only explicitly selected folders are
    indexed.
4.  **Fast first, intelligent second:** ordinary search must return
    without waiting for an AI model.
5.  **Explainable actions:** show why a file is suggested or grouped.
6.  **Review before change:** no autonomous file moves or deletion.
7.  **Recoverability:** use Trash, operation journals and undo/restore
    wherever possible.
8.  **Native Mac experience:** keyboard-first, accessible and visually
    restrained.
9.  **Progressive disclosure:** expose complexity only when it is
    useful.
10. **No misleading security claims:** explain exactly what app lock
    protects and what it does not.

## 5. Privacy and trust commitments

Sutra must not: - upload user files or extracted file content; - call
cloud AI services or external AI APIs; - require a user account, sign-in
or registration; - send analytics, telemetry, usage events or crash
content to a remote service; - scan the entire disk without explicit
user selection; - bypass macOS TCC, sandbox, privacy or security
protections; - enable Apple Intelligence or accept Apple system terms
for the user.

All indexing data is stored locally. The database is a searchable
index/cache, not a replacement for original files. Originals remain in
their existing locations.

Provide clear UI copy explaining: - which folders are indexed; - what
metadata and content are extracted; - whether OCR or on-device AI is
enabled; - where the local database is stored; - how to pause indexing,
remove a location and delete the index.

## 6. Functional modules

### 6.1 Intelligent File Search --- MVP

Search by: - filename and extension; - file metadata and dates; -
extracted document text; - OCR text from supported images and scanned
PDFs; - user tags and optional AI-generated topics.

Support structured operators such as: - `type:pdf invoice` -
`in:Downloads screenshot` - `after:2026-01-01` - `before:2026-06-01` -
`size:>100MB` - `tag:architecture`

Normal typing performs file search. `>` enters command mode. `?` is
reserved for Ask My Files, which is deferred beyond the first release.

### 6.2 Duplicate Finder --- MVP

-   Exact duplicate detection using file size as a prefilter and SHA-256
    for confirmation.
-   Similar-image detection using perceptual hashing and Apple Vision
    feature prints.
-   Present exact duplicates, near-duplicates and visually similar
    images as distinct categories.
-   Similarity must never be represented as proof that files are
    identical.
-   Never preselect visually similar images for deletion.
-   Use Quick Look and clear file metadata to support user review.

### 6.3 Folder Intelligence / Organizer --- MVP analysis and proposals

Analyse a selected folder and provide: - file counts and type
distribution; - large-file overview; - duplicate summary; - optional
on-device AI category suggestions; - a proposed folder structure and
proposed moves.

The first release is analysis and planning only. Do not automatically
reorganise folders. Any later move workflow must show a complete review,
require explicit approval and use the controlled file-operation manager.

### 6.4 On-device intelligence --- optional MVP capability

Apple Foundation Models (AFM) may support: - document classification; -
topic/tag suggestions; - short document summaries; - natural-language
query interpretation, initially limited and validated.

AFM is an enhancement, not a prerequisite. If unavailable, deterministic
functionality remains complete.

### 6.5 Ask My Files --- later

A conversational interface that answers questions grounded in indexed
local content. Deferred until retrieval, citations/provenance, grounding
and answer-quality controls are mature.

### 6.6 Smart Collections --- later

Saved dynamic searches, such as recent PDFs, large files, tax documents
or files tagged with a topic.

### 6.7 Folder Cleanup Assistant --- later

A guided cleanup workflow built on the safe proposal/approval/undo
foundation. No autonomous destructive actions.

## 7. Search experience

The primary interaction is a floating search overlay inspired by
Spotlight, Alfred and Raycast.

-   Configurable global keyboard shortcut. Do not hard-code a final
    default yet.
-   Floating panel centred on the active display.
-   Focus the search field immediately.
-   Keyboard navigation through results.
-   Escape dismisses.
-   Outside click dismisses.
-   Enter opens the selected file.
-   Space opens Quick Look.
-   `⌘↵` reveals the file in Finder.
-   `⌘C` copies the path.
-   `⌘K` opens an action palette.
-   Search results can expand into the full Search view in the main app.

Normal text searches files. A `>` prefix opens command mode, for
example: - `> status` - `> scan ~/Downloads` - `> duplicates` -
`> organize ~/Downloads`

The `?` prefix is reserved for future Ask My Files functionality.

## 8. Main application information architecture

Finder-inspired sidebar: - Overview - Search - Organizer - Duplicates -
Ask My Files (later; may be hidden until implemented) - Collections
(later) - Locations - Activity - Settings

The main window is for management, review and configuration. The
floating overlay is the fast-access product surface.

## 9. Onboarding

Keep onboarding brief and skippable. Suggested sequence: 1. Welcome and
privacy promise. 2. Select folders to index. 3. Start deterministic
indexing immediately. 4. Explain optional on-device AI and show its
current availability. 5. Offer optional login background helper. 6.
Offer optional app lock. 7. Finish with the search shortcut and a quick
usage tip.

Do not block basic use on AI setup, background helper registration or
app-lock configuration.

## 10. App lock

-   No account and no Sutra-managed password.
-   Optional lock using Apple's LocalAuthentication framework.
-   Use `.deviceOwnerAuthentication` so macOS can offer available
    authentication methods, such as Touch ID, Apple Watch or the Mac
    account password.
-   User can enable/disable it.
-   Lock triggers may include manual Lock Now, app launch, Mac
    sleep/screen lock and a configurable idle timeout.
-   If the floating search shortcut is invoked while locked,
    authenticate before showing results.
-   The background helper may continue indexing while the GUI is locked,
    subject to user preferences.
-   App lock protects the GUI against casual access; it does not encrypt
    the SQLite database or prevent other processes running as the same
    macOS user from reading it.
-   Database encryption is deferred.

## 11. Explicit MVP scope

MVP / v0.1 includes: - folder selection and indexing; - metadata
extraction; - supported text/document extraction; - OCR for supported
images and scanned PDFs; - SQLite + FTS5 search; - floating global
search overlay; - full management window; - CLI and JSON output for
read-only commands; - login background helper and incremental
indexing; - optional AFM classification where available; - exact
duplicates and basic similar-image detection; - safe move to Trash and
restore/undo; - optional GUI app lock.

Deferred: - conversational Ask My Files; - Smart Collections; - advanced
semantic/vector search; - advanced document similarity; - autonomous
folder reorganisation; - database encryption; - richer storage
intelligence; - archive-content indexing and recursive archives; - Apple
iWork document extraction.
