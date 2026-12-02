import Foundation

/// Cross-module global shortcut definition backed by Carbon virtual key codes and modifier flags
/// so `SutraConfiguration` remains strictly free of `AppKit` and `SwiftUI` imports.
public struct SearchShortcut: Sendable, Codable, Equatable {
    // Standard ANSI US virtual key codes matching `<HIToolbox/Events.h>`.
    public static let spaceKeyCode: UInt32 = 49
    public static let kKeyCode: UInt32 = 40

    // Standard Carbon modifier bitmasks matching `<HIToolbox/Events.h>`.
    public static let carbonCmdKey: UInt32 = 1 << 8
    public static let carbonShiftKey: UInt32 = 1 << 9
    public static let carbonOptionKey: UInt32 = 1 << 11
    public static let carbonControlKey: UInt32 = 1 << 12

    public let keyCode: UInt32
    public let keyLabel: String
    public let command: Bool
    public let option: Bool
    public let control: Bool
    public let shift: Bool

    public init(
        keyCode: UInt32,
        keyLabel: String,
        command: Bool = false,
        option: Bool = false,
        control: Bool = false,
        shift: Bool = false
    ) {
        self.keyCode = keyCode
        self.keyLabel = keyLabel
        self.command = command
        self.option = option
        self.control = control
        self.shift = shift
    }

    public var hasModifiers: Bool {
        command || option || control || shift
    }

    /// Carbon modifier bitmask suitable for `RegisterEventHotKey`.
    public var carbonModifierFlags: UInt32 {
        var flags: UInt32 = 0
        if command { flags |= Self.carbonCmdKey }
        if shift { flags |= Self.carbonShiftKey }
        if option { flags |= Self.carbonOptionKey }
        if control { flags |= Self.carbonControlKey }
        return flags
    }

    /// Human-readable macOS shortcut label (for example `⌥ Space` or `⌘ ⇧ K`).
    public var displayString: String {
        var parts: [String] = []
        if control { parts.append("⌃") }
        if option { parts.append("⌥") }
        if shift { parts.append("⇧") }
        if command { parts.append("⌘") }
        parts.append(keyLabel)
        return parts.joined(separator: " ")
    }

    public static let optionSpace = SearchShortcut(
        keyCode: spaceKeyCode,
        keyLabel: "Space",
        option: true
    )

    public static let commandShiftSpace = SearchShortcut(
        keyCode: spaceKeyCode,
        keyLabel: "Space",
        command: true,
        shift: true
    )

    public static let commandOptionSpace = SearchShortcut(
        keyCode: spaceKeyCode,
        keyLabel: "Space",
        command: true,
        option: true
    )

    public static let commandShiftK = SearchShortcut(
        keyCode: kKeyCode,
        keyLabel: "K",
        command: true,
        shift: true
    )

    public static let presets: [SearchShortcut] = [
        .optionSpace,
        .commandShiftSpace,
        .commandOptionSpace,
        .commandShiftK,
    ]
}
