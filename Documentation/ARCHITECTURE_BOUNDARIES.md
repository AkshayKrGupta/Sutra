# Module Boundaries and Engineering Conventions

## Dependency Direction

```text
Apps/Sutra (SwiftUI + AppKit) ──┬──> SutraAuthentication ────────────────────────────────────┐
                                ├──> SutraIntelligence   ──> SutraSimilarity ───────────────┤
Sources/SutraBackground       ──┼──> SutraFileOperations ──> SutraFileSystem ───────────────┤
Sources/sutra (CLI)           ──┼──> SutraSearch         ───────────────────────────────────┤
                                ├──> SutraProcessing     ──> SutraExtraction ──> SutraVision ──┼──> SutraCore
                                │                        └──> SutraSearch    ──┘
                                ├──> SutraPersistence    ───────────────────────────────────┤
                                ├──> SutraIPC            ───────────────────────────────────┤
                                └──> SutraConfiguration  ───────────────────────────────────┘
```

Rules enforced from M0 onward:

1. **No GUI frameworks in shared packages, helper, or CLI:** `SutraCore`, `SutraConfiguration`, `SutraIPC`, `SutraPersistence`, `SutraFileSystem`, `SutraVision`, `SutraExtraction`, `SutraProcessing`, `SutraSearch`, `SutraSimilarity`, `SutraFileOperations`, `SutraIntelligence`, `SutraAuthentication`, `Sources/SutraBackground`, and `Sources/sutra` must never import `AppKit` or `SwiftUI`.
2. **Pragmatic package growth (`ADR-024`):** New modules under `Packages/` are extracted only when a milestone introduces a clear dependency boundary, reuse requirement, or test isolation boundary (`SutraPersistence` and `SutraFileSystem` in M1; `SutraVision`, `SutraExtraction`, and `SutraProcessing` in M2; `SutraSearch` and `SutraIPC` in M3/M5; `SutraSimilarity`, `SutraFileOperations`, `SutraIntelligence`, and `SutraAuthentication` in M6).
3. **Swift 6 strict concurrency:** All targets compile with Swift 6 language mode and complete concurrency checking. Cross-actor models conform to `Sendable`.
4. **Privacy-safe logging:** Use `SutraLogger` (`os.Logger`) with explicit redaction. Never log extracted document content or unredacted sensitive file paths by default.
5. **Typed errors and exit codes:** Throw `SutraError` with stable `SutraErrorCode` values. Map CLI failures deterministically to exit codes `0` through `5`.
6. **Single-writer & XPC-first mutation routing (`ADR-012`, `ADR-030`):** GUI (`SutraAppStore`) and CLI (`SutraCommandRunner`) read via `.readOnly` SQLite connections and route indexing/pause mutations through `SutraXPCClient.sendWithFallback(_:localFallback:)` to `SutraBackground`, acquiring short-lived `SQLiteWriterLease` connections only when the helper is unavailable.
7. **Clean code & single-responsibility decomposition (`PID/MILESTONES_M8_ONWARD.md`):** Keep files focused by aggregate or feature (`<= 350` lines soft target, `<= 450` lines hard ceiling for complex SwiftUI views) and functions concise (`<= 60` lines) with shallow nesting and early returns. Eliminate N+1 SQLite query loops via batch repository lookups, share XPC-with-fallback and formatting utilities rather than duplicating boilerplate, and inject protocol seams for AppKit panels/workspace actions so coordinators remain unit-testable.
