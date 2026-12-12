<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Documentation/Assets/sutra-wordmark-dark.png">
    <source media="(prefers-color-scheme: light)" srcset="Documentation/Assets/sutra-wordmark-light.png">
    <img alt="सूत्र · Sutra — Connect the dots in your files." src="Documentation/Assets/sutra-wordmark-light.png" width="540">
  </picture>
</p>

<p align="center">
  <strong>Local File Intelligence for macOS</strong> · Offline-first · Apple Silicon (<code>arm64</code>) · macOS 26+
</p>

<p align="center">
  <a href="LICENSE"><img alt="License: PolyForm Noncommercial 1.0.0" src="https://img.shields.io/badge/License-PolyForm%20Noncommercial%201.0.0-C96428?style=flat-square"></a>
  <img alt="Platform: macOS 26+ arm64" src="https://img.shields.io/badge/Platform-macOS%2026%2B%20(arm64)-121826?style=flat-square">
  <img alt="Swift 6.2 Strict Concurrency" src="https://img.shields.io/badge/Swift-6.2%20Strict%20Concurrency-F05138?style=flat-square">
  <img alt="Privacy: Offline-First · Zero Telemetry" src="https://img.shields.io/badge/Privacy-Offline--First%20%C2%B7%20Local%20Only-1E7E4A?style=flat-square">
  <img alt="Zero Third-Party Dependencies" src="https://img.shields.io/badge/Dependencies-Zero%203rd--Party-3B4A62?style=flat-square">
  <a href="PID/ROADMAP_AND_RELEASE.md"><img alt="Blueprint & Roadmap" src="https://img.shields.io/badge/Docs-Architecture%20%26%20Roadmap-4E5D78?style=flat-square"></a>
</p>

---

## What Is Sutra?

**Sutra** (*"thread"* in Sanskrit) is a fast, offline-first, local-only file intelligence application and CLI built natively for **Apple Silicon Macs (`arm64`, macOS 26+)**.

It lets you choose specific folders to index, extracts structured text and metadata from documents and images on-device, and helps you find information across scattered local files through a native macOS app, a quick floating search bar, and a scriptable `sutra` CLI — while keeping every byte on your Mac.

## The Problem It Solves

Modern work leaves critical information fragmented across downloads, PDFs, scanned receipts, screenshots, Office files, and notes:

- **Important text is trapped inside scans and documents.** Filenames rarely describe what is inside a scanned PDF, receipt photo, spreadsheet, or slide deck.
- **Cloud-powered search trades away privacy.** Most "smart search" tools upload private documents to remote servers, require user accounts, meter external AI APIs, or stop working offline.
- **Opaque results and risky file cleanup.** Users need to see *why* a file matched (filename, extracted body text, or OCR page number) and inspect changes carefully before moving duplicates or reorganizing folders.

Sutra solves this locally with deterministic indexing and strict user control:

- **Explicit Folder Scope Only:** Indexes only directories you explicitly select — never performs hidden full-disk scans and never copies or moves original files into its index.
- **Zero Cloud, Zero Telemetry, Zero 3rd-Party Packages:** Built purely on Apple system frameworks (`AppKit`, `SwiftUI`, `PDFKit`, `Vision`, `UniformTypeIdentifiers`, optional on-device `FoundationModels`) and system SQLite3.
- **Deep Local Extraction & OCR:** Parses plain text, Markdown, RTF, CSV, JSON, native PDFs, Apple iWork (`.pages`, `.numbers`, `.key`), `.eml` messages, bounded OOXML (`DOCX`, `XLSX`, `PPTX` with archive-bomb limits), bounded archive tables of contents (`.zip`, `.tar`, `.gz`), and recognizes text in images and scanned PDF pages with page-level provenance.
- **Fast Deterministic Search (`FTS5` + `BM25`) & Smart Collections:** Supports natural keywords, quoted phrases, structured filters (`type:`, `in:`, `after:`, `before:`, `size:`, `tag:`, `scope:`), user tags, saved Smart Collections, and instant snippets — completely functional with or without Apple Intelligence enabled.
- **Grounded Ask My Files (`?` Mode):** Combines page-aligned chunking (`content_chunks`) with local `NaturalLanguage` + `Accelerate` hybrid retrieval to answer questions strictly from local excerpts with clickable file & page citations (and deterministic offline passage retrieval when Apple Foundation Models is off).
- **Exact Duplicates, Visual Similarity & Recoverable Trash:** Separates SHA-256 byte-identical duplicates from perceptual `dHash` + Apple Vision visually similar images (never auto-selecting similar images), supports configurable Smart Keep rules and a side-by-side image loupe, revalidates file identity/revisions before moving items to macOS Trash, and maintains a persistent operation journal for safe restore/undo.
- **Folder Organizer & Optional On-Device Intelligence:** Summarizes folder composition, type distribution, and largest files with hierarchy-aware category proposals, safe journaled Apply/Undo moves, optional opt-in `FoundationModels` classification, and optional `LocalAuthentication` GUI App Lock.
- **Per-User Background Watcher (`SMAppService` + `FSEvents` + XPC):** Optionally enables `SutraBackground` as a per-user LaunchAgent from **Settings** to watch chosen folders incrementally via `FSEvents`, respect per-root exclusion globs, recover interrupted jobs cleanly, and coordinate writes over typed versioned XPC (with automatic local writer-lease fallback when disabled).
- **Calm, Progressive-Disclosure macOS App & CLI:** Surfaces live file preparation status across Overview, Locations, Activity, and the menu bar, keeps Search and Ask My Files default views uncluttered until items or citations are selected, and shares one core engine with the headless `sutra` CLI (including `sutra ask`, `sutra collections`, `sutra tag`, and redacted `sutra doctor --export`).

## Requirements

| Component | Requirement |
| :--- | :--- |
| **Hardware** | Apple Silicon Mac (`arm64`) |
| **Operating System** | macOS 26.0 or later |
| **Toolchain** | Xcode with Swift 6.2 toolchain and macOS 26+ SDK |
| **External Dependencies** | None — builds using Apple system frameworks and SQLite3 only |

## Local MacBook Setup

1. **Clone the repository:**

   ```bash
   git clone https://github.com/AkshayKrGupta/Sutra.git
   cd Sutra
   ```

2. **Verify Xcode and Swift toolchain setup:**

   ```bash
   xcode-select -p
   swift --version
   ```

   If `xcode-select -p` does not point to Xcode, or if Xcode was recently installed/updated and `xcodebuild` reports missing system frameworks, run:

   ```bash
   sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
   sudo xcodebuild -runFirstLaunch
   ```

## Build, Test, and Run Locally

### 1. CLI & Core Modules (Swift Package Manager)

Build all shared Swift packages (`SutraCore`, `SutraConfiguration`, `SutraIPC`, `SutraPersistence`, `SutraFileSystem`, `SutraVision`, `SutraExtraction`, `SutraProcessing`, `SutraSearch`), the `sutra` CLI, and `SutraBackground`:

```bash
swift build
```

Run the full Swift Testing suite (persistence, schema migrations, writer lease, folder reconciliation, Vision OCR, document/archive extractors, extraction worker, search parsing/ranking, CLI, and module boundary tests):

```bash
swift test
```

Run the `sutra` CLI locally with `swift run` (or directly via `.build/debug/sutra` after building):

```bash
# Show all commands and options
swift run sutra --help

# Run local database, FTS5, Vision OCR, and Apple Foundation Models diagnostics
swift run sutra doctor
swift run sutra doctor --json

# Register an explicit folder and scan it (full-disk '/' is rejected)
swift run sutra roots add ~/Downloads
swift run sutra scan ~/Downloads

# List registered folders, runtime counts, and stored file metadata
swift run sutra roots list
swift run sutra status
swift run sutra files --limit 25

# Inspect extracted content, page/slide/sheet provenance, and OCR queue status
swift run sutra inspect ~/Downloads/sample.pdf
swift run sutra queue
swift run sutra queue --failed --retry

# Search indexed filenames, extracted text, OCR text, and tags
swift run sutra search "invoice" --type pdf
swift run sutra search "OTP" --in ocr
swift run sutra search 'quarterly type:pdf after:2026-01-01' --json

# Inspect or toggle saved preferences
swift run sutra config
swift run sutra pause
swift run sutra resume

# Review exact SHA-256 duplicates, similar images, folder proposals, and safe Trash history
swift run sutra duplicates --exact
swift run sutra organize analyse ~/Downloads
swift run sutra trash ~/Downloads/duplicate.pdf          # Dry-run review
swift run sutra trash ~/Downloads/duplicate.pdf --apply  # Move to macOS Trash
swift run sutra history
swift run sutra restore <operation-id>

# Reset local Sutra database & caches cleanly (user files are never touched)
swift run sutra reset                # Dry-run preview
swift run sutra reset --apply        # Clear local index and caches
```

Sutra stores its local SQLite WAL database under `~/Library/Application Support/Sutra/database/sutra.sqlite`. Original user files always remain in their original locations.

### 2. macOS Application (`Sutra.app`) via Xcode

#### Option A: Xcode GUI

1. Open the project in Xcode:

   ```bash
   open Sutra.xcodeproj
   ```

2. Select the **`Sutra`** scheme and destination **`My Mac`**.
3. Press **`⌘R`** to build and launch `Sutra.app` (or **`⌘U`** to run `SutraAppTests`).
4. Open **Locations** (or **Add Folder…** from **Overview**) to select one or more folders via the native macOS folder picker and approve macOS folder access if prompted.

> Use the **`SutraCLI`** scheme in Xcode to build or debug the `sutra` command-line binary inside Xcode.

#### Option B: Command Line (`xcodebuild`)

Build and test the macOS app and `SutraAppTests` from Terminal:

```bash
xcodebuild \
  -project Sutra.xcodeproj \
  -scheme Sutra \
  -destination 'platform=macOS,arch=arm64' \
  clean build test
```

To build `Sutra.app` into a workspace-local `.build/` folder and launch it:

```bash
xcodebuild \
  -project Sutra.xcodeproj \
  -scheme Sutra \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath .build/XcodeDerivedData \
  build

open .build/XcodeDerivedData/Build/Products/Debug/Sutra.app
```

> Note: `.build/` is git-ignored, keeping Xcode DerivedData isolated without dirtying git status.

## Formatting and Linting

Sutra uses Apple's built-in `swift-format` tool from the Xcode toolchain (configured via [`.swift-format`](.swift-format)):

```bash
# Check formatting and lint rules strictly
xcrun swift-format lint --strict --recursive Packages Sources Apps Tests

# Auto-format all Swift sources in place
xcrun swift-format format -i --recursive Packages Sources Apps Tests
```

## Repository Structure

```text
Sutra/
├── Apps/
│   └── Sutra/                 # macOS SwiftUI + AppKit app, Theme, Assets.xcassets, LaunchAgents plist
├── Sources/
│   ├── SutraBackground/       # Per-user XPC + FSEvents LaunchAgent helper (--recover / --process)
│   └── sutra/                 # CLI executable target (strictly free of AppKit/SwiftUI)
├── Packages/
│   ├── SutraCore/             # Domain models, errors, storage paths, privacy-safe logging
│   ├── SutraConfiguration/    # Typed preferences, onboarding & runtime capability checks
│   ├── SutraIPC/              # Versioned XPC server/client, wire codec & SMAppService controller
│   ├── SutraPersistence/      # SQLite3 connections, WAL, writer lease, migrations, repositories
│   ├── SutraFileSystem/       # Scan-root validation, discovery, identity, FSEvents watcher
│   ├── SutraVision/           # On-device Apple Vision OCR wrapper
│   ├── SutraExtraction/       # TXT, MD, RTF, CSV, JSON, PDFKit, bounded OOXML, and image extractors
│   ├── SutraProcessing/       # Bounded-concurrency resumable extraction/OCR job worker
│   ├── SutraSearch/           # Typed search query parser, filters, FTS5/BM25 ranking, snippets
│   ├── SutraSimilarity/       # Streaming SHA-256 exact duplicates & perceptual/Vision clustering
│   ├── SutraFileOperations/   # Identity-revalidated move-to-Trash, journal, and collision-safe restore
│   ├── SutraIntelligence/     # Optional opt-in AFM classification & review-only Folder Organizer
│   └── SutraAuthentication/   # Optional LocalAuthentication GUI App Lock wrapper
├── Tests/                     # Swift Testing suites + module boundary checks
├── Distribution/              # Packaging, entitlements, and release artifacts
├── Documentation/             # ADR process, engineering boundaries, and brand assets
├── PID/                       # Project Initiation Documents, roadmap, and ADRs
├── Package.swift              # Swift 6 package manifest for shared modules, CLI, and helper
├── Sutra.xcodeproj            # Xcode project for Sutra.app, SutraBackground, SutraCLI, and SutraAppTests
└── .github/                   # Issue templates, CODEOWNERS, and GitHub Actions CI workflow
```

## Branding & Visual Identity

Sutra's visual identity reflects its Sanskrit root *sūtra* ("thread") and its promise to connect scattered local files cleanly without cloud dependencies or generic AI tropes:

- **Icon Mark:** A Midnight Indigo macOS squircle (`#121826`–`#1D273D`) housing a continuous platinum S-thread linking two cool-slate file nodes through a central brushed Copper-Saffron focal node (`#C96428` light / `#E59553` dark).
- **Typography:** Bilingual **`सूत्र · Sutra`** lockup pairing **Kohinoor Devanagari** (whose *shirorekha* headline echoes the connecting thread) with native **SF Pro**.
- **In-App Appearance & Theme:** Includes a persisted **System / Light / Dark** appearance switch (synchronized across the main window, onboarding, and floating `NSPanel` overlay via **Settings**, the window toolbar, and `> Switch Light / Dark Appearance`), backed by [`Apps/Sutra/Theme/`](Apps/Sutra/Theme).
- **Adaptive Assets:**
  - App icon, in-app mark, and menu bar template glyph: [`Apps/Sutra/Resources/Assets.xcassets`](Apps/Sutra/Resources/Assets.xcassets)
  - Light/Dark hero wordmarks and vector SVGs: [`Documentation/Assets/`](Documentation/Assets/)
  - Full palette, typography, and usage spec: [`Documentation/BRANDING.md`](Documentation/BRANDING.md)

## Architecture, Roadmap & Documentation

- **Product & Technical Blueprint:** [`PID/`](PID/README.md) ([Product Spec](PID/PRODUCT_SPEC.md), [Architecture](PID/ARCHITECTURE.md), [Technical Design](PID/TECHNICAL_DESIGN.md), [UI/UX Design](PID/UI_UX_DESIGN.md))
- **Milestones & Release Tracking:** [`PID/ROADMAP_AND_RELEASE.md`](PID/ROADMAP_AND_RELEASE.md)
- **Engineering Boundaries:** [`Documentation/ARCHITECTURE_BOUNDARIES.md`](Documentation/ARCHITECTURE_BOUNDARIES.md)
- **Architecture Decision Records:** [`PID/ADRs.md`](PID/ADRs.md) (governed by [`Documentation/ADR_PROCESS.md`](Documentation/ADR_PROCESS.md))

## Issues & Contributing

If you encounter a bug, crash, or unexpected behavior—or have a feature suggestion that fits Sutra's offline-first, local-only principles—please open an issue from the [**Issues** tab](https://github.com/AkshayKrGupta/Sutra/issues) using the [**Issue Templates**](https://github.com/AkshayKrGupta/Sutra/issues/new/choose):

- **Bug Reports:** Use the **Bug Report** template and include your macOS version, Apple Silicon model, and `sutra doctor --json` output (redact any personal folder paths if needed).
- **Feature Requests:** Use the **Feature Request** template and reference [`PID/`](PID/README.md) if relevant.
- **Pull Requests:** Direct pushes to `main` are restricted. Create a dedicated sub-branch (or fork branch) and open a pull request targeting `main` for review.

## Maintainer

Created and maintained by **Akshay Kumar Gupta** — [akshaykgupta.me](https://akshaykgupta.me).

## License

Licensed under the **PolyForm Noncommercial License 1.0.0** ([`LICENSE`](LICENSE)).

- **Permitted:** Use, copy, fork, modify, and distribute this software and derivative works for any **noncommercial purpose** (personal use, study, hobby projects, research, and qualifying noncommercial organizations), provided you retain the license and `Required Notice` lines.
- **Not permitted:** Use, copy, fork, or distribute this software or its derivatives for commercial purposes or monetization without a separate commercial agreement from the copyright holder.
- **Trademarks & Naming (`ADR-001`):** The Sutra name is selected as the project direction; trademark, domain, and name clearance remain outstanding.
