import Foundation

/// Canonical product and technical identity constants for Sutra.
///
/// Note: Per ADR-001, the Sutra name and identifiers are the product direction,
/// while legal/domain clearance remains outstanding.
public enum SutraIdentity: Sendable {
    public static let productName = "Sutra"
    public static let devanagariName = "सूत्र"
    public static let tagline = "Connect the dots in your files."
    public static let categoryDescriptor = "Local File Intelligence for macOS"
    public static let cliCommand = "sutra"
    public static let backgroundServiceName = "SutraBackground"
    public static let databaseFilename = "sutra.sqlite"

    public static let bundleIdentifier = "dev.sutra.Sutra"
    public static let backgroundBundleIdentifier = "dev.sutra.Sutra.Background"
    public static let logSubsystem = "dev.sutra.Sutra"
    public static let xpcMachServiceName = "dev.sutra.Sutra.Background.xpc"

    public static let version = "0.1.0-dev"
    public static let milestone = "M6"
}
