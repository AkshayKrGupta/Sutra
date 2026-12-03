# Sutra Brand & Visual Identity

> **Tagline:** Connect the dots in your files.  
> **Wordmark:** सूत्र · Sutra  
> **Category:** Local File Intelligence for macOS

## 1. Visual Concept

Sutra's identity is grounded in the Sanskrit word *sūtra* ("thread") and the UI/UX principles in [`PID/UI_UX_DESIGN.md`](../PID/UI_UX_DESIGN.md): calm, intelligent, precise, and native to macOS—avoiding generic AI-sparkle tropes or stereotypical ornamental styling.

- **The S-Thread:** A continuous, precision-curved platinum filament connecting scattered elements into a single ordered path.
- **The 3 Nodes:** Two cool-slate outer nodes representing local documents, images, and metadata, linked through a central **Brushed Copper-Saffron** focal node (the *bindu* / found search match).
- **The Vessel:** A Midnight Indigo macOS superellipse squircle with a subtle internal file-frame guide and top-lit specular rim, ensuring crisp contrast against both Light Mode desktops and Dark Mode Docks.

## 2. Typography

Sutra uses a bilingual typographic lockup pairing an architectural Indian-script typeface with native macOS system typography:

| Element | Typeface | Weight & Style | Notes |
| :--- | :--- | :--- | :--- |
| **Devanagari Wordmark (`सूत्र`)** | `Kohinoor Devanagari` (fallback: `Noto Sans Devanagari`) | Semibold | Native macOS typeface; its horizontal *shirorekha* visually reinforces the connecting thread. |
| **Latin Wordmark (`Sutra`)** | `SF Pro` | Semibold, tight tracking (`-2%`) | Harmonizes with native macOS windows and Finder-inspired chrome. |
| **Separator** | Copper-Saffron *Bindu* (`•`) | 15px diameter circle | Ties the dual-script lockup to the focal node of the app icon. |
| **Tagline & Descriptor** | `SF Pro` | Medium / Semibold Uppercase | `"Connect the dots in your files."` / `"LOCAL FILE INTELLIGENCE FOR MACOS"` |

## 3. Adaptive Color Palette

| Role | Light Mode / Light Surfaces | Dark Mode / Dark Surfaces |
| :--- | :--- | :--- |
| **App Icon Base** | `#1D273D` → `#141C2E` → `#0E1422` | `#1D273D` → `#141C2E` → `#0E1422` |
| **Primary Ink** | `#161C28` (Ink Charcoal) | `#F3F2EE` (Warm Alabaster) |
| **Secondary Ink** | `#526075` (Slate Ink) | `#94A3B8` (Cool Mist) |
| **The Thread** | `#161C28` (light lockup) / `#EAE8E1` (icon) | `#F3F2EE` (Warm Platinum) |
| **Outer Nodes** | `#64748B` (Muted Steel) | `#94A3B8` / `#D8E0EB` (Silver Slate) |
| **Focal Node / Accent** | `#C96428` (Terracotta-Saffron) | `#E59553` (Brushed Copper-Gold) |

## 4. Asset Inventory

- **Xcode Asset Catalog:** [`Apps/Sutra/Resources/Assets.xcassets`](../Apps/Sutra/Resources/Assets.xcassets)
  - `AppIcon.appiconset` — Full macOS icon set (`16×16` through `512×512@2x`).
  - `SutraMark.imageset` — High-DPI squircle mark (`1x`, `2x`, `3x`) for in-app views.
  - `MenuBarIcon.imageset` — Monochrome template glyph (`18×18`, `36×36`) for macOS menu bar adaptation.
- **Documentation & Web Assets:** [`Documentation/Assets/`](Assets/)
  - `sutra-app-icon.png` / `sutra-app-icon.svg` — Master app icon preview and vector source.
  - `sutra-wordmark-light.png` / `sutra-wordmark-light.svg` — Light Mode hero lockup (`सूत्र • Sutra`).
  - `sutra-wordmark-dark.png` / `sutra-wordmark-dark.svg` — Dark Mode hero lockup (`सूत्र • Sutra`).
  - `sutra-mark-light.svg` / `sutra-mark-dark.svg` — Standalone vector S-thread glyph variants.

## 5. In-App Implementation (`Apps/Sutra`)

- **Theme Tokens ([`SutraTheme.swift`](../Apps/Sutra/Theme/SutraTheme.swift)):** Provides dynamic Light/Dark `NSColor`-backed tokens (`copperAccent`, `slateInk`, `cardFill`, `hairlineBorder`) plus `KohinoorDevanagari-Semibold` and `SF Pro` typography helpers.
- **Reusable Lockups & Surfaces ([`SutraBrandComponents.swift`](../Apps/Sutra/Theme/SutraBrandComponents.swift)):** Implements `SutraWordmarkView` (`.hero`, `.compact`, `.sidebar` single-line layout), `SutraSurfaceCard`, and `SutraBadgePill` using `SutraIdentity.devanagariName` (`"सूत्र"`).
- **Appearance Switching (`AppAppearanceMode`):** Persisted in [`SutraPreferences.swift`](../Packages/SutraConfiguration/SutraPreferences.swift) (`system`, `light`, `dark`) and applied simultaneously via `NSApp.appearance` and SwiftUI `.preferredColorScheme(...)` across the main window, onboarding sheet, and floating `NSPanel` search overlay. Users can switch modes from **Settings → Appearance**, the main window toolbar menu, onboarding, or `> Switch Light / Dark Appearance` in the search overlay.
