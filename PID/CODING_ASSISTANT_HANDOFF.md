# Coding Assistant Handoff --- Sutra

You are implementing **Sutra**, a native macOS local file intelligence
application.

Before writing code: 1. Read `README.md`, `PRODUCT_SPEC.md`,
`ARCHITECTURE.md`, `TECHNICAL_DESIGN.md`, `UI_UX_DESIGN.md`,
`ROADMAP_AND_RELEASE.md` and `ADRs.md`. 2. Summarise the constraints you
will preserve. 3. Propose the smallest implementation increment aligned
with the current milestone. 4. Identify SDK/API details that need
validation against current Apple documentation.

Implementation rules: - Do not introduce cloud services, external AI
APIs, telemetry, accounts or uploads. - Do not scan outside explicitly
selected folders. - Do not bypass macOS privacy controls. - Do not make
AFM a prerequisite for core features. - Do not enable Apple Intelligence
or accept system terms for the user. - Do not use arbitrary SQL or
arbitrary commands over XPC. - Maintain one logical database writer. -
Do not implement autonomous moves or deletion. - Do not treat similar
images as exact duplicates. - Do not claim GUI app lock encrypts the
database. - Keep the CLI independent of AppKit and SwiftUI. - Prefer
native macOS controls and progressive disclosure. - Add tests for normal
paths, permissions, interruptions, stale file identity, migrations and
recovery. - If a frozen decision must change, explain why and add/update
an ADR before implementing the change.

Do not implement the entire product in one pass. Follow
`ROADMAP_AND_RELEASE.md` milestone by milestone and keep each increment
buildable and testable.
