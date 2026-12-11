import Foundation
import SutraCore
import UniformTypeIdentifiers

/// Snapshot of a discovered file and its filesystem metadata prior to reconciliation.
public struct DiscoveredFileSnapshot: Sendable, Equatable {
    public let path: String
    public let filename: String
    public let fileExtension: String
    public let uti: String
    public let sizeBytes: Int64
    public let createdAt: Date?
    public let modifiedAt: Date?
    public let identity: FileIdentity
    public let localizedKind: String?
    public let isDirectory: Bool
    public let isPackage: Bool
    public let isHidden: Bool
    public let isSymbolicLink: Bool
    public let contentTypeDescription: String?

    public init(
        path: String,
        filename: String,
        fileExtension: String,
        uti: String,
        sizeBytes: Int64,
        createdAt: Date?,
        modifiedAt: Date?,
        identity: FileIdentity,
        localizedKind: String?,
        isDirectory: Bool,
        isPackage: Bool,
        isHidden: Bool,
        isSymbolicLink: Bool,
        contentTypeDescription: String?
    ) {
        self.path = path
        self.filename = filename
        self.fileExtension = fileExtension
        self.uti = uti
        self.sizeBytes = sizeBytes
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.identity = identity
        self.localizedKind = localizedKind
        self.isDirectory = isDirectory
        self.isPackage = isPackage
        self.isHidden = isHidden
        self.isSymbolicLink = isSymbolicLink
        self.contentTypeDescription = contentTypeDescription
    }
}

/// Options controlling folder traversal during discovery.
public struct DiscoveryOptions: Sendable, Equatable {
    public let includeHiddenFiles: Bool
    public let skipPackageDescendants: Bool
    public let excludedDirectoryPaths: Set<String>
    public let exclusionPatterns: [String]

    public init(
        includeHiddenFiles: Bool = false,
        skipPackageDescendants: Bool = true,
        excludedDirectoryPaths: Set<String> = [],
        exclusionPatterns: [String] = []
    ) {
        self.includeHiddenFiles = includeHiddenFiles
        self.skipPackageDescendants = skipPackageDescendants
        self.excludedDirectoryPaths = excludedDirectoryPaths
        self.exclusionPatterns = ScanRootExclusionMatcher.normalizePatterns(exclusionPatterns)
    }
}

/// Output of traversing a scan root on disk.
public struct DirectoryDiscoveryResult: Sendable, Equatable {
    public let discoveredFiles: [DiscoveredFileSnapshot]
    public let inaccessibleDirectories: [String]
    public let inaccessibleFiles: [String]

    public init(
        discoveredFiles: [DiscoveredFileSnapshot],
        inaccessibleDirectories: [String],
        inaccessibleFiles: [String]
    ) {
        self.discoveredFiles = discoveredFiles
        self.inaccessibleDirectories = inaccessibleDirectories
        self.inaccessibleFiles = inaccessibleFiles
    }
}

/// Extracts stable system identity and revision tokens from `URLResourceValues`.
public enum FileIdentityResolver {
    public static func encodeIdentifier(_ identifier: Any?) -> String? {
        guard let identifier else { return nil }
        if let data = identifier as? Data {
            return data.base64EncodedString()
        }
        if let codingObject = identifier as? NSSecureCoding {
            guard
                let archived = try? NSKeyedArchiver.archivedData(
                    withRootObject: codingObject,
                    requiringSecureCoding: true
                )
            else {
                return nil
            }
            return archived.base64EncodedString()
        }
        return nil
    }

    public static func makeRevisionToken(sizeBytes: Int64, modifiedAt: Date?) -> String {
        let nanos: Int64 =
            if let modifiedAt {
                Int64((modifiedAt.timeIntervalSince1970 * 1_000_000_000).rounded())
            } else {
                0
            }
        return "\(sizeBytes):\(nanos)"
    }

    /// Captures live filesystem identity and revision token for an existing regular file.
    public static func captureLiveIdentity(at url: URL) -> FileIdentity? {
        let keys: Set<URLResourceKey> = [
            .isRegularFileKey,
            .fileSizeKey,
            .contentModificationDateKey,
            .volumeIdentifierKey,
            .fileResourceIdentifierKey,
        ]
        guard let values = try? url.resourceValues(forKeys: keys),
            values.isRegularFile == true
        else {
            return nil
        }
        return FileIdentity(
            volumeIdentifier: encodeIdentifier(values.volumeIdentifier),
            resourceIdentifier: encodeIdentifier(values.fileResourceIdentifier),
            revisionToken: makeRevisionToken(
                sizeBytes: Int64(values.fileSize ?? 0),
                modifiedAt: values.contentModificationDate
            )
        )
    }
}

/// Discovers regular files inside a validated scan root without leaving root scope.
public enum DirectoryDiscoverer {
    private static let coreResourceKeys: Set<URLResourceKey> = [
        .nameKey,
        .isRegularFileKey,
        .isDirectoryKey,
        .isPackageKey,
        .isHiddenKey,
        .isSymbolicLinkKey,
        .fileSizeKey,
        .creationDateKey,
        .contentModificationDateKey,
        .volumeIdentifierKey,
        .fileResourceIdentifierKey,
    ]

    private static let launchServicesKeys: Set<URLResourceKey> = [
        .contentTypeKey,
        .localizedTypeDescriptionKey,
    ]

    public static func discover(
        rootURL: URL,
        options: DiscoveryOptions = DiscoveryOptions(),
        fileManager: FileManager = .default
    ) -> DirectoryDiscoveryResult {
        let rootPath = SutraStoragePaths.normalizedPath(for: rootURL, resolvingSymlinks: true)
        let canonicalRoot = URL(fileURLWithPath: rootPath, isDirectory: true)

        var enumOptions: FileManager.DirectoryEnumerationOptions = []
        if !options.includeHiddenFiles {
            enumOptions.insert(.skipsHiddenFiles)
        }
        if options.skipPackageDescendants {
            enumOptions.insert(.skipsPackageDescendants)
        }

        var inaccessibleDirs: [String] = []
        var inaccessibleFiles: [String] = []

        let enumerator = fileManager.enumerator(
            at: canonicalRoot,
            includingPropertiesForKeys: Array(coreResourceKeys),
            options: enumOptions
        ) { url, error in
            let nsError = error as NSError
            if ScanRootValidator.isPermissionError(nsError) {
                inaccessibleDirs.append(
                    SutraStoragePaths.normalizedPath(for: url, resolvingSymlinks: false)
                )
            }
            return true
        }

        var discovered: [DiscoveredFileSnapshot] = []
        while let itemURL = enumerator?.nextObject() as? URL {
            let itemPath = SutraStoragePaths.normalizedPath(for: itemURL, resolvingSymlinks: false)

            let isDirectory =
                (try? itemURL.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true

            if options.excludedDirectoryPaths.contains(where: {
                itemPath == $0 || itemPath.hasPrefix($0 + "/")
            }) {
                if isDirectory { enumerator?.skipDescendants() }
                continue
            }

            if !options.exclusionPatterns.isEmpty,
                ScanRootExclusionMatcher.isExcluded(
                    path: itemPath,
                    underRootPath: rootPath,
                    patterns: options.exclusionPatterns
                )
            {
                if isDirectory { enumerator?.skipDescendants() }
                continue
            }

            do {
                let values = try itemURL.resourceValues(forKeys: coreResourceKeys)

                // Never follow symlinks outside or within the root.
                if values.isSymbolicLink == true {
                    if values.isDirectory == true {
                        enumerator?.skipDescendants()
                    }
                    continue
                }

                // Enforce strict root boundary after resolving symlinks.
                let resolvedPath = SutraStoragePaths.normalizedPath(
                    for: itemURL,
                    resolvingSymlinks: true
                )
                guard
                    SutraStoragePaths.isNormalizedPath(
                        resolvedPath,
                        insideNormalizedDirectory: rootPath
                    )
                else {
                    if values.isDirectory == true {
                        enumerator?.skipDescendants()
                    }
                    continue
                }

                guard values.isRegularFile == true else {
                    continue
                }

                let filename = values.name ?? itemURL.lastPathComponent
                let fileExtension = itemURL.pathExtension.lowercased()
                let lsValues = try? itemURL.resourceValues(forKeys: launchServicesKeys)
                let contentType =
                    lsValues?.contentType
                    ?? (fileExtension.isEmpty ? nil : UTType(filenameExtension: fileExtension))
                    ?? .data
                let sizeBytes = Int64(values.fileSize ?? 0)
                let modifiedAt = values.contentModificationDate
                let volumeID = FileIdentityResolver.encodeIdentifier(values.volumeIdentifier)
                let resourceID = FileIdentityResolver.encodeIdentifier(
                    values.fileResourceIdentifier
                )
                let revisionToken = FileIdentityResolver.makeRevisionToken(
                    sizeBytes: sizeBytes,
                    modifiedAt: modifiedAt
                )

                let snapshot = DiscoveredFileSnapshot(
                    path: resolvedPath,
                    filename: filename,
                    fileExtension: fileExtension,
                    uti: contentType.identifier,
                    sizeBytes: sizeBytes,
                    createdAt: values.creationDate,
                    modifiedAt: modifiedAt,
                    identity: FileIdentity(
                        volumeIdentifier: volumeID,
                        resourceIdentifier: resourceID,
                        revisionToken: revisionToken
                    ),
                    localizedKind: lsValues?.localizedTypeDescription
                        ?? contentType.localizedDescription,
                    isDirectory: values.isDirectory ?? false,
                    isPackage: values.isPackage ?? false,
                    isHidden: values.isHidden ?? false,
                    isSymbolicLink: false,
                    contentTypeDescription: contentType.localizedDescription
                )
                discovered.append(snapshot)
            } catch let error as NSError {
                if ScanRootValidator.isPermissionError(error) {
                    inaccessibleFiles.append(itemPath)
                }
            }
        }

        return DirectoryDiscoveryResult(
            discoveredFiles: discovered,
            inaccessibleDirectories: inaccessibleDirs,
            inaccessibleFiles: inaccessibleFiles
        )
    }
}
