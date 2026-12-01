# Architecture Decision Record (ADR) Process

[`PID/ADRs.md`](../PID/ADRs.md) is the canonical record of architectural decisions for Sutra.

## When to Record or Update an ADR

Record a new ADR (or amend/supersede an existing one) before implementing code whenever a change:

1. Modifies a frozen decision in `PID/ADRs.md` (for example: process boundaries, security/privacy constraints, distribution model, deployment target, or storage technology).
2. Introduces or splits a package boundary beyond pragmatic defaults (`ADR-024`).
3. Changes cross-process IPC contracts, database ownership, or authentication policy.
4. Resolves an open SDK/API validation item (such as `FoundationModels` availability handling, `SMAppService` bundling, or signing/notarisation requirements).

## ADR Format

Append new decisions sequentially (`ADR-025`, `ADR-026`, ...) in `PID/ADRs.md` using the existing structure:

```markdown
## ADR-NNN --- Short descriptive title

**Status:** Proposed | Accepted | Superseded by ADR-XXX

Context, decision, constraints preserved, and consequences.
```

## Review Checklist

Before merging an ADR change, verify it preserves Sutra's non-negotiable constraints:

- Local-first and offline-first (no cloud services, external AI APIs, accounts, or telemetry).
- Explicit user-selected folder roots only (no full-disk scan by default; respect TCC).
- Optional Apple Foundation Models (core indexing and search remain deterministic).
- One logical SQLite write coordinator.
- Review-first, recoverable file operations.
