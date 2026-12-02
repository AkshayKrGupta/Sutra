# Sutra

**Connect the dots in your files.**  
*Local File Intelligence for macOS*

> **Status:** M3 — Search and CLI. Blueprint documents live in [`PID/`](PID/README.md).

## Overview

Sutra is an offline-first, local-only file intelligence application for macOS (Apple Silicon `arm64`, macOS 26+). It indexes explicitly user-selected folders, extracts metadata and document text, performs on-device OCR, detects exact duplicates and visually similar images, and exposes a fast floating search panel, a native management window, and the `sutra` CLI.

Sutra never uploads files, calls external AI APIs, requires an account, or collects telemetry.

## Milestone Progress

| Milestone | Scope | Status |
| :--- | :--- | :--- |
| **M0** | Project foundation, targets, module boundaries, Swift 6 | Completed |
| **M1** | SQLite schema/migrations, scan-root registry, discovery & reconciliation | Completed |
| **M2** | TXT/MD/RTF/CSV/JSON/PDFKit/OOXML extraction, Vision OCR, durable job queue | Completed |
| **M3** | SQLite FTS5 indexing, typed query parser, BM25 ranking, `sutra search` & `doctor` | Completed |
| **M4** | Floating search overlay (`NSPanel`), global shortcut, Quick Look | Upcoming |
| **M5** | Background helper (`ServiceManagement`, XPC, FSEvents) | Upcoming |
| **M6–M7** | Exact/similar duplicates, Trash journal, app lock, notarized release | Upcoming |

## Requirements

- **Hardware:** Apple Silicon Mac (`arm64`)
- **OS:** macOS 26.0 or later
- **Toolchain:** Xcode (Swift 6 toolchain and macOS 26+ SDK)
- **External dependencies:** None — Sutra builds with Apple system frameworks and SQLite3 only (no CocoaPods, Carthage, third-party Swift packages, or cloud keys required)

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

Build all Swift package libraries (`SutraCore`, `SutraConfiguration`, `SutraIPC`, `SutraPersistence`, `SutraFileSystem`, `SutraVision`, `SutraExtraction`, `SutraProcessing`, `SutraSearch`), `sutra`, and `SutraBackground`:

```bash
swift build
```

Run the SwiftPM test suite (persistence, migrations, FTS5 search, writer lease, file discovery/reconciliation, Vision OCR, document extractors, processing worker, CLI, and architecture boundary tests):

```bash
swift test
```

Run the `sutra` CLI locally with `swift run` (or directly via `.build/debug/sutra` after building):

```bash
# Show available commands
swift run sutra --help

# Run local database & environment diagnostics
swift run sutra doctor
swift run sutra doctor --json

# Register an explicit folder and scan it (full-disk '/' is rejected)
swift run sutra roots add ~/Downloads
swift run sutra scan ~/Downloads

# List registered folders, runtime counts, and stored file metadata
swift run sutra roots list
swift run sutra status
swift run sutra files --limit 25

# Inspect extracted content, page/slide/sheet provenance, and OCR status
swift run sutra inspect ~/Downloads/sample.pdf
swift run sutra queue
swift run sutra queue --failed --retry

# Search indexed filenames, extracted text, OCR text, and tags
swift run sutra search "invoice" --type pdf
swift run sutra search "OTP" --in ocr
swift run sutra search 'quarterly type:pdf after:2026-01-01' --json
```

Sutra stores its local SQLite database at `~/Library/Application Support/Sutra/database/sutra.sqlite`. Original user files are never moved or copied into the database.

### 2. macOS Application (`Sutra.app`) via Xcode

#### Option A: Xcode GUI

1. Open the project in Xcode:

   ```bash
   open Sutra.xcodeproj
   ```

2. Select the **`Sutra`** scheme and destination **`My Mac`**.
3. Press **`⌘R`** to build and launch `Sutra.app` (or **`⌘U`** to run `SutraAppTests`).
4. In the app, open **Locations** (or **Add Folder…** from **Overview**) to choose one or more folders via the native macOS folder picker. When macOS prompts for folder access (for example `Desktop`, `Documents`, or `Downloads`), approve access so Sutra can scan the folder.

> Use the **`SutraCLI`** scheme in Xcode if you want to build or debug the `sutra` command-line binary from Xcode.

#### Option B: Command Line (`xcodebuild`)

Build and run the macOS app and `SutraAppTests` from Terminal:

```bash
xcodebuild \
  -project Sutra.xcodeproj \
  -scheme Sutra \
  -destination 'platform=macOS,arch=arm64' \
  clean build test
```

To build only and open the compiled `Sutra.app` from `DerivedData`:

```bash
xcodebuild \
  -project Sutra.xcodeproj \
  -scheme Sutra \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath .build/XcodeDerivedData \
  build

open .build/XcodeDerivedData/Build/Products/Debug/Sutra.app
```

> Note: `.build/` is git-ignored, so using `-derivedDataPath .build/XcodeDerivedData` keeps local Xcode build products inside the workspace without polluting git status.

## Formatting and Linting

Sutra uses Apple's built-in `swift-format` tool from the Xcode toolchain (configured via [`.swift-format`](.swift-format)):

```bash
# Check formatting and lint rules strictly (matches CI)
xcrun swift-format lint --strict --recursive Packages Sources Apps Tests

# Auto-format all Swift sources in place
xcrun swift-format format -i --recursive Packages Sources Apps Tests
```

## Repository Structure

```text
Sutra/
├── Apps/
│   └── Sutra/                 # macOS SwiftUI + AppKit application target
├── Sources/
│   ├── SutraBackground/       # Per-user login helper executable target
│   └── sutra/                 # CLI executable target (no AppKit/SwiftUI)
├── Packages/
│   ├── SutraCore/             # Domain models, errors, storage paths, privacy-safe logging
│   ├── SutraConfiguration/    # Typed preferences, onboarding & capability models
│   ├── SutraIPC/              # Versioned typed IPC request/response contracts
│   ├── SutraPersistence/      # SQLite3 connections, WAL, writer lease, migrations, repositories
│   ├── SutraFileSystem/       # Scan-root validation, discovery, identity, and reconciliation
│   ├── SutraVision/           # On-device Apple Vision OCR wrapper
│   ├── SutraExtraction/       # TXT, MD, RTF, CSV, JSON, PDFKit, bounded OOXML, and image extractors
│   ├── SutraProcessing/       # Bounded-concurrency resumable extraction/OCR job worker
│   └── SutraSearch/           # Typed search query parser, filters, FTS5/BM25 ranking, snippets
├── Tests/                     # Swift Testing suites + module boundary checks
├── Distribution/              # Packaging, entitlements, and release notes (M7)
├── Documentation/             # ADR process and engineering boundaries
├── PID/                       # Project Initiation Documents (blueprint source of truth)
├── Package.swift              # Swift 6 package manifest for shared modules, CLI, and helper
├── Sutra.xcodeproj            # Xcode project for Sutra.app, SutraBackground, SutraCLI, and SutraAppTests
└── .github/workflows/ci.yml   # CI build, test, and format/lint verification
```

## Architecture & Blueprint

All product requirements, architecture, technical design, UI/UX direction, roadmap milestones, and Architecture Decision Records are maintained in [`PID/`](PID/README.md). Any change to frozen architectural decisions must be recorded in [`PID/ADRs.md`](PID/ADRs.md) before implementation (see [`Documentation/ADR_PROCESS.md`](Documentation/ADR_PROCESS.md)).

## License

This project is licensed under the **PolyForm Noncommercial License 1.0.0** ([`LICENSE`](LICENSE)).

- **Permitted:** You may use, copy, fork, modify, and distribute this software and derivative works for any **noncommercial purpose** (personal use, study, hobby projects, research, and qualifying noncommercial organizations), provided you retain the license and `Required Notice` lines.
- **Not permitted:** You may **not** use, copy, fork, or distribute this software or its derivatives for commercial purposes or monetization without a separate commercial agreement from the copyright holder.
- **Note on project name (`ADR-001`):** The Sutra name is selected as the project direction, while trademark, domain, and name clearance remain outstanding.
