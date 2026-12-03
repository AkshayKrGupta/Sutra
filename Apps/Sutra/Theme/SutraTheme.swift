import AppKit
import SutraConfiguration
import SwiftUI

extension AppAppearanceMode {
    var swiftUIColorScheme: ColorScheme? {
        switch self {
        case .system:
            return nil
        case .light:
            return .light
        case .dark:
            return .dark
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system:
            return nil
        case .light:
            return NSAppearance(named: .aqua)
        case .dark:
            return NSAppearance(named: .darkAqua)
        }
    }

    var symbolName: String {
        switch self {
        case .system:
            return "circle.lefthalf.filled"
        case .light:
            return "sun.max"
        case .dark:
            return "moon.stars"
        }
    }
}

/// Adaptive brand palette and typography tokens aligned with `Documentation/BRANDING.md` and `ADR-018`.
enum SutraTheme {
    /// Focal Copper-Saffron accent (`#C96428` light / `#E59553` dark).
    static let copperAccent = Color(
        nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            if isDark {
                return NSColor(srgbRed: 229 / 255.0, green: 149 / 255.0, blue: 83 / 255.0, alpha: 1)
            }
            return NSColor(srgbRed: 201 / 255.0, green: 100 / 255.0, blue: 40 / 255.0, alpha: 1)
        }
    )

    /// Secondary slate ink (`#526075` light / `#94A3B8` dark).
    static let slateInk = Color(
        nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            if isDark {
                return NSColor(
                    srgbRed: 148 / 255.0, green: 163 / 255.0, blue: 184 / 255.0, alpha: 1)
            }
            return NSColor(srgbRed: 82 / 255.0, green: 96 / 255.0, blue: 117 / 255.0, alpha: 1)
        }
    )

    /// Subtle native surface fill for cards and summary strips.
    static let cardFill = Color(nsColor: .controlBackgroundColor).opacity(0.65)

    /// Crisp 1px hairline border that adapts to both Light and Dark appearances.
    static let hairlineBorder = Color.primary.opacity(0.09)

    static func devanagariFont(size: CGFloat) -> Font {
        if let nsFont = NSFont(name: "KohinoorDevanagari-Semibold", size: size) {
            return Font(nsFont)
        }
        return .system(size: size, weight: .semibold)
    }

    static func latinWordmarkFont(size: CGFloat) -> Font {
        return .system(size: size, weight: .semibold)
    }
}
