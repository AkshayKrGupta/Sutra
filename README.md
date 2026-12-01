# Sutra

**Connect the dots in your files.**  
*Local File Intelligence for macOS*

> **Status:** M0 — Project Foundation. Blueprint documents live in [`PID/`](PID/README.md).

## Overview

Sutra is an offline-first, local-only file intelligence application for macOS (Apple Silicon `arm64`, macOS 26+). It indexes explicitly user-selected folders, extracts metadata and document text, performs on-device OCR, detects exact duplicates and visually similar images, and exposes a fast floating search panel, a native management window, and the `sutra` CLI.

Sutra never uploads files, calls external AI APIs, requires an account, or collects telemetry.

## Repository Structure

```text
Sutra/
├── Apps/
│   └── Sutra/                 # macOS SwiftUI + AppKit application target
├── Sources/
│   ├── SutraBackground/       # Per-user login helper executable target
│   └── sutra/                 # CLI executable target (no AppKit/SwiftUI)
├── Packages/
│   ├── SutraCore/             # Domain identifiers, errors, storage paths, privacy-safe logging
│   ├── SutraConfiguration/    # Typed preferences, onboarding & capability models
│   └── SutraIPC/              # Versioned typed IPC request/response contracts
├── Tests/                     # Swift Testing / XCTest suites + module boundary checks
├── Distribution/              # Packaging, entitlements, and release notes (M7)
├── Documentation/             # ADR process and engineering conventions
├── PID/                       # Project Initiation Documents (blueprint source of truth)
├── Package.swift              # Swift 6 package manifest for shared modules, CLI, and helper
├── Sutra.xcodeproj            # Xcode project for Sutra.app, SutraBackground, and sutra
└── .github/workflows/ci.yml   # CI build, test, and format/lint verification
```

## Build, Test, and Format

### Swift Package Manager (shared modules, CLI, helper, unit tests)

```bash
swift build
swift test
swift run sutra --help
```

### Xcode (macOS app, embedded helper, CLI, and app tests)

```bash
xcodebuild -project Sutra.xcodeproj -scheme Sutra -destination 'platform=macOS,arch=arm64' build test
```

### Formatting and Linting

```bash
xcrun swift-format lint --strict --recursive Packages Sources Apps Tests
```

## Architecture & Blueprint

All product requirements, architecture, technical design, UI/UX direction, roadmap milestones, and Architecture Decision Records are maintained in [`PID/`](PID/README.md). Any change to frozen architectural decisions must be recorded in [`PID/ADRs.md`](PID/ADRs.md) before implementation (see [`Documentation/ADR_PROCESS.md`](Documentation/ADR_PROCESS.md)).

## License

This project is licensed under the **PolyForm Noncommercial License 1.0.0** ([`LICENSE`](LICENSE)).

- **Permitted:** You may use, copy, fork, modify, and distribute this software and derivative works for any **noncommercial purpose** (personal use, study, hobby projects, research, and qualifying noncommercial organizations), provided you retain the license and `Required Notice` lines.
- **Not permitted:** You may **not** use, copy, fork, or distribute this software or its derivatives for commercial purposes or monetization without a separate commercial agreement from the copyright holder.
- **Note on project name (`ADR-001`):** The Sutra name is selected as the project direction, while trademark, domain, and name clearance remain outstanding.

