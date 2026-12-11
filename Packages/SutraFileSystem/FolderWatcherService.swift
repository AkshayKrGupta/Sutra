import CoreServices
import Foundation
import SutraCore

/// Watches user-selected `ScanRoot` folders using macOS `FSEvents`, debouncing rapid changes
/// and batching impacted root IDs cleanly to incremental scan/reconciliation handlers.
public final class FolderWatcherService: @unchecked Sendable {
    private final class StreamCallbackBox: @unchecked Sendable {
        let onPathsChanged: @Sendable ([String]) -> Void

        init(onPathsChanged: @escaping @Sendable ([String]) -> Void) {
            self.onPathsChanged = onPathsChanged
        }
    }

    private let queue = DispatchQueue(label: "dev.sutra.fsevents.watcher", qos: .utility)
    private let stateLock = NSLock()
    private let debounceInterval: Duration
    private let excludedDirectoryPaths: [String]
    private let onRootsChanged: @Sendable (Set<UUID>) async -> Void
    private let logger = SutraLogger(category: .fileSystem)

    private var streamRef: FSEventStreamRef?
    private var callbackBox: StreamCallbackBox?
    private var watchedRoots: [(id: UUID, path: String, exclusionPatterns: [String])] = []
    private var pendingRootIDs: Set<UUID> = []
    private var debounceTask: Task<Void, Never>?

    public init(
        debounceInterval: Duration = .milliseconds(450),
        excludedDirectoryPaths: [String] = [],
        onRootsChanged: @escaping @Sendable (Set<UUID>) async -> Void
    ) {
        self.debounceInterval = debounceInterval
        self.excludedDirectoryPaths = excludedDirectoryPaths.map {
            SutraStoragePaths.normalizedPath(
                for: URL(fileURLWithPath: $0, isDirectory: true),
                resolvingSymlinks: true
            )
        }
        self.onRootsChanged = onRootsChanged
    }

    deinit {
        stop()
    }

    /// Updates the watched root set; restarts the FSEvents stream only when active paths or exclusions change.
    public func updateWatchedRoots(_ roots: [ScanRoot]) {
        let activeRoots: [(id: UUID, path: String, exclusionPatterns: [String])] =
            roots
            .filter { !$0.isPaused && $0.accessStatus == .accessible }
            .map { root in
                let normalized = SutraStoragePaths.normalizedPath(
                    for: URL(fileURLWithPath: root.path, isDirectory: true),
                    resolvingSymlinks: true
                )
                return (id: root.id, path: normalized, exclusionPatterns: root.exclusionPatterns)
            }
            .sorted { $0.path < $1.path }

        stateLock.lock()
        let unchanged =
            watchedRoots.count == activeRoots.count
            && zip(watchedRoots, activeRoots).allSatisfy { lhs, rhs in
                lhs.id == rhs.id && lhs.path == rhs.path
                    && lhs.exclusionPatterns == rhs.exclusionPatterns
            }
        if unchanged && (activeRoots.isEmpty || streamRef != nil) {
            stateLock.unlock()
            return
        }

        tearDownStreamLocked()
        watchedRoots = activeRoots

        guard !activeRoots.isEmpty else {
            pendingRootIDs.removeAll()
            debounceTask?.cancel()
            debounceTask = nil
            stateLock.unlock()
            return
        }

        startStreamLocked(paths: activeRoots.map(\.path))
        stateLock.unlock()
    }

    /// Stops watching all paths and cancels any pending debounce work.
    public func stop() {
        stateLock.lock()
        tearDownStreamLocked()
        watchedRoots = []
        pendingRootIDs.removeAll()
        debounceTask?.cancel()
        debounceTask = nil
        stateLock.unlock()
    }

    // MARK: - Private FSEvents Management

    private func startStreamLocked(paths: [String]) {
        let box = StreamCallbackBox { [weak self] changedPaths in
            self?.recordChangedPaths(changedPaths)
        }
        self.callbackBox = box

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(box).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes
                | kFSEventStreamCreateFlagFileEvents
                | kFSEventStreamCreateFlagNoDefer
        )

        let latency = CFTimeInterval(0.15)
        guard
            let stream = FSEventStreamCreate(
                kCFAllocatorDefault,
                { _, clientInfo, _, eventPaths, _, _ in
                    guard let clientInfo else { return }
                    let box = Unmanaged<StreamCallbackBox>.fromOpaque(clientInfo)
                        .takeUnretainedValue()
                    let paths =
                        Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as? [String]
                        ?? []
                    if !paths.isEmpty {
                        box.onPathsChanged(paths)
                    }
                },
                &context,
                paths as CFArray,
                FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                latency,
                flags
            )
        else {
            logger.warning("Failed to create FSEvents stream for \(paths.count) folder(s)")
            self.callbackBox = nil
            return
        }

        FSEventStreamSetDispatchQueue(stream, queue)
        if FSEventStreamStart(stream) {
            self.streamRef = stream
            logger.info("FSEvents watcher started for \(paths.count) active root(s)")
        } else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.callbackBox = nil
            logger.warning("FSEvents stream failed to start")
        }
    }

    private func tearDownStreamLocked() {
        if let stream = streamRef {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            streamRef = nil
        }
        callbackBox = nil
    }

    private func recordChangedPaths(_ rawPaths: [String]) {
        let normalizedPaths = rawPaths.map { raw in
            SutraStoragePaths.normalizedPath(
                for: URL(fileURLWithPath: raw),
                resolvingSymlinks: true
            )
        }

        stateLock.lock()
        var matchedRoots: Set<UUID> = []
        for path in normalizedPaths {
            if excludedDirectoryPaths.contains(where: {
                path == $0 || path.hasPrefix($0 + "/")
            }) {
                continue
            }
            for root in watchedRoots {
                if path == root.path || path.hasPrefix(root.path + "/") {
                    if !root.exclusionPatterns.isEmpty,
                        ScanRootExclusionMatcher.isExcluded(
                            path: path,
                            underRootPath: root.path,
                            patterns: root.exclusionPatterns
                        )
                    {
                        continue
                    }
                    matchedRoots.insert(root.id)
                }
            }
        }

        guard !matchedRoots.isEmpty else {
            stateLock.unlock()
            return
        }

        pendingRootIDs.formUnion(matchedRoots)
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: self.debounceInterval)
            guard !Task.isCancelled else { return }
            await self.flushPendingChanges()
        }
        stateLock.unlock()
    }

    private func flushPendingChanges() async {
        let rootIDs = takePendingRootIDs()
        guard !rootIDs.isEmpty else { return }
        await onRootsChanged(rootIDs)
    }

    private func takePendingRootIDs() -> Set<UUID> {
        stateLock.withLock {
            let rootIDs = pendingRootIDs
            pendingRootIDs.removeAll()
            debounceTask = nil
            return rootIDs
        }
    }
}
