import AppKit
import SutraConfiguration
import SutraCore
import SwiftUI

/// Sidebar sections defined in UI_UX_DESIGN.md section 6 (MVP scope).
public enum MainSidebarSection: String, CaseIterable, Identifiable, Sendable {
    case overview = "Overview"
    case search = "Search"
    case ask = "Ask My Files"
    case organizer = "Organizer"
    case duplicates = "Duplicates"
    case locations = "Locations"
    case activity = "Activity"
    case settings = "Settings"

    public var id: String {
        return rawValue
    }

    public var symbolName: String {
        switch self {
        case .overview:
            return "square.grid.2x2"
        case .search:
            return "magnifyingglass"
        case .ask:
            return "bubble.left.and.text.bubble.right"
        case .organizer:
            return "folder.badge.gearshape"
        case .duplicates:
            return "square.on.square"
        case .locations:
            return "externaldrive"
        case .activity:
            return "clock.arrow.circlepath"
        case .settings:
            return "gearshape"
        }
    }
}

/// Finder-inspired main management window shell.
struct MainWindowView: View {
    @State private var selection: MainSidebarSection? = .overview
    @State private var isProgressStripDismissed: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var store: SutraAppStore
    let hotKeyError: String?
    let onUpdateShortcut: (SearchShortcut?) -> Void
    let onOpenSearchOverlay: () -> Void

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section {
                    ForEach(MainSidebarSection.allCases) { section in
                        Label(section.rawValue, systemImage: section.symbolName)
                            .tag(section)
                    }
                }
                if !store.smartCollections.isEmpty {
                    Section("Smart Collections") {
                        ForEach(store.smartCollections) { collection in
                            Button {
                                Task {
                                    selection = .search
                                    await store.openSmartCollection(collection)
                                }
                            } label: {
                                HStack {
                                    Label(collection.name, systemImage: collection.symbolName)
                                        .lineLimit(1)
                                    Spacer()
                                    if selection == .search
                                        && store.activeSmartCollectionID == collection.id
                                    {
                                        Image(systemName: "checkmark")
                                            .font(.caption2)
                                            .foregroundStyle(SutraTheme.copperAccent)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Run Collection") {
                                    Task {
                                        selection = .search
                                        await store.openSmartCollection(collection)
                                    }
                                }
                                Divider()
                                Button("Delete Collection", role: .destructive) {
                                    Task { await store.deleteSmartCollection(id: collection.id) }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(SutraIdentity.productName)
            .navigationSplitViewColumnWidth(min: 205, ideal: 225, max: 280)
            .safeAreaInset(edge: .bottom) {
                sidebarBrandFooter
            }
        } detail: {
            let active = selection ?? .overview
            Group {
                switch active {
                case .overview:
                    OverviewView(
                        store: store,
                        onNavigate: { destination in
                            selection = destination
                        },
                        onOpenSearchOverlay: onOpenSearchOverlay
                    )
                case .search:
                    FilesMetadataView(
                        store: store,
                        onNavigate: { destination in
                            selection = destination
                        }
                    )
                case .ask:
                    AskMyFilesView(
                        store: store,
                        ask: store.ask,
                        onNavigate: { destination in
                            selection = destination
                        }
                    )
                case .locations:
                    LocationsView(store: store)
                case .activity:
                    ActivityView(store: store)
                case .settings:
                    SettingsView(
                        store: store,
                        hotKeyError: hotKeyError,
                        onUpdateShortcut: onUpdateShortcut
                    )
                case .organizer:
                    OrganizerView(
                        store: store,
                        onNavigate: { destination in
                            selection = destination
                        }
                    )
                case .duplicates:
                    DuplicatesView(
                        store: store,
                        onNavigate: { destination in
                            selection = destination
                        }
                    )
                }
            }
            .frame(minWidth: 620, minHeight: 460)
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    if store.preferences.isAppLockEnabled {
                        Button {
                            store.lockApp()
                        } label: {
                            Label("Lock Sutra", systemImage: "lock")
                        }
                        .help("Lock the Sutra interface")
                    }

                    Button {
                        onOpenSearchOverlay()
                    } label: {
                        Label("Search Overlay", systemImage: "magnifyingglass")
                    }
                    .help(
                        "Open floating search overlay (\(store.preferences.searchShortcut?.displayString ?? "⇧⌘K"))"
                    )

                    Menu {
                        ForEach(AppAppearanceMode.allCases) { mode in
                            Button {
                                store.updateAppearanceMode(mode)
                            } label: {
                                if store.preferences.appearanceMode == mode {
                                    Label(mode.displayName, systemImage: "checkmark")
                                } else {
                                    Label(mode.displayName, systemImage: mode.symbolName)
                                }
                            }
                        }
                    } label: {
                        Label(
                            "Appearance: \(store.preferences.appearanceMode.displayName)",
                            systemImage: store.preferences.appearanceMode.symbolName
                        )
                    }
                    .help(
                        "Switch appearance (Current: \(store.preferences.appearanceMode.displayName))"
                    )
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 0) {
                    let progress = store.indexingProgress
                    if !isProgressStripDismissed && (progress.isVisible || progress.isPaused) {
                        Divider()
                        HStack(spacing: 10) {
                            if progress.totalCount > 0 && !progress.isPaused {
                                ProgressView(value: progress.fractionCompleted)
                                    .frame(width: 110)
                                    .tint(SutraTheme.copperAccent)
                            } else if progress.isScanning && !progress.isPaused {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "pause.circle")
                                    .foregroundStyle(.secondary)
                            }
                            Text(progress.statusLine)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button(progress.isPaused ? "Resume" : "Pause") {
                                Task { await store.setIndexingPaused(!progress.isPaused) }
                            }
                            .controlSize(.small)
                            Button {
                                isProgressStripDismissed = true
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Dismiss indexing progress")
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(.bar)
                    }

                    if let errorMessage = store.errorMessage {
                        HStack {
                            Label(errorMessage, systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.orange)
                            Spacer()
                            Button("Dismiss") {
                                store.errorMessage = nil
                            }
                        }
                        .padding(10)
                        .background(.bar)
                    } else if let statusMessage = store.statusMessage {
                        HStack {
                            Label(statusMessage, systemImage: "checkmark.circle")
                                .foregroundStyle(.green)
                            Spacer()
                            Button("Dismiss") {
                                store.statusMessage = nil
                            }
                        }
                        .padding(10)
                        .background(.bar)
                    }
                }
            }
        }
        .preferredColorScheme(store.preferences.appearanceMode.swiftUIColorScheme)
        .onChange(of: store.isScanning) { _, scanning in
            if scanning { isProgressStripDismissed = false }
        }
        .onChange(of: store.pendingJobCount) { oldValue, newValue in
            if newValue > 0 && oldValue == 0 { isProgressStripDismissed = false }
        }
        .onChange(of: store.hasActiveScanSession) { _, active in
            if active { isProgressStripDismissed = false }
        }
        .task(
            id:
                "\(store.isScanning)|\(store.hasActiveScanSession)|\(store.pendingJobCount)|\(store.preferences.isIndexingPaused)"
        ) {
            guard
                store.isScanning
                    || store.hasActiveScanSession
                    || (!store.preferences.isIndexingPaused && store.pendingJobCount > 0)
            else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { break }
                await store.refreshFromDatabase(fallbackMessage: "Unable to refresh progress.")
            }
        }
        .task(id: store.statusMessage) {
            guard let message = store.statusMessage else { return }
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled, store.statusMessage == message else { return }
            store.statusMessage = nil
        }
        .task {
            await store.bootstrap()
        }
        .sheet(isPresented: $store.isOnboardingPresented) {
            OnboardingView(store: store, onSelectShortcut: onUpdateShortcut)
                .preferredColorScheme(store.preferences.appearanceMode.swiftUIColorScheme)
        }
        .onChange(of: store.requestedSidebarSection) {
            guard let requested = store.requestedSidebarSection else { return }
            if reduceMotion {
                selection = requested
            } else {
                withAnimation(.easeInOut(duration: 0.16)) {
                    selection = requested
                }
            }
            store.requestedSidebarSection = nil
        }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
        ) { _ in
            store.handleAppDidResignActive()
        }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
        ) { _ in
            Task { await store.refreshOnAppActivation() }
        }
        .onReceive(
            NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)
        ) { _ in
            store.handleSystemWillSleep()
        }
        .overlay {
            if store.isAppLocked {
                AppLockOverlayView(store: store)
                    .transition(reduceMotion ? .identity : .opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: store.isAppLocked)
    }

    private var sidebarBrandFooter: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            HStack(spacing: 6) {
                SutraWordmarkView(style: .sidebar, showTagline: false)
                    .layoutPriority(1)
                Spacer(minLength: 4)
                if store.indexingProgress.isVisible && !store.indexingProgress.isPaused {
                    HStack(spacing: 5) {
                        ProgressView()
                            .controlSize(.small)
                        if store.activeFileCount > 0 {
                            Text("\(store.activeFileCount)")
                                .font(.caption2.weight(.medium))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                    .help(store.indexingProgress.statusLine)
                } else {
                    Text("\(store.activeFileCount)")
                        .font(.caption2.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: Capsule())
                        .help("\(store.activeFileCount) prepared files")
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
        }
        .background(.bar)
    }
}
