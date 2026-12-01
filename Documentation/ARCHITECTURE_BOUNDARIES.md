# Module Boundaries and Engineering Conventions (M0)

## Dependency Direction

```text
Apps/Sutra (SwiftUI + AppKit) ──┐
Sources/SutraBackground       ──┼──> SutraFileSystem ──> SutraPersistence ──┐
Sources/sutra (CLI)           ──┼──> SutraIPC ──────────────────────────────┼──> SutraCore
                                └──> SutraConfiguration ────────────────────┘
```

Rules enforced from M0 onward:

1. **No GUI frameworks in shared packages, helper, or CLI:** `SutraCore`, `SutraConfiguration`, `SutraIPC`, `SutraPersistence`, `SutraFileSystem`, `Sources/SutraBackground`, and `Sources/sutra` must never import `AppKit` or `SwiftUI`.
2. **Pragmatic package growth (`ADR-024`):** New modules under `Packages/` are extracted only when a milestone introduces a clear dependency boundary, reuse requirement, or test isolation boundary (`SutraPersistence` and `SutraFileSystem` in M1; `SutraExtraction` and `SutraVision` in M2; `SutraSearch` in M3).
3. **Swift 6 strict concurrency:** All targets compile with Swift 6 language mode and complete concurrency checking. Cross-actor models conform to `Sendable`.
4. **Privacy-safe logging:** Use `SutraLogger` (`os.Logger`) with explicit redaction. Never log extracted document content or unredacted sensitive file paths by default.
5. **Typed errors and exit codes:** Throw `SutraError` with stable `SutraErrorCode` values. Map CLI failures deterministically to exit codes `0` through `5`.
