import SutraCore
import SwiftUI

/// Collapsible destination-folder section supporting category checkboxes and target folder renaming.
struct OrganizerMoveGroupCard: View {
    let category: String
    let moves: [ProposedFileMove]
    var initiallyExpanded: Bool = true
    @Binding var customFolderName: String
    let selectedIDs: Set<UUID>
    let resolvedDestination: (ProposedFileMove) -> String
    let onToggleCategory: (Bool) -> Void
    let onToggleMove: (UUID) -> Void
    let onQuickLook: (String) -> Void
    let onRevealInFinder: (String) -> Void

    @State private var isExpanded: Bool
    @State private var isRenamePopoverPresented = false

    init(
        category: String,
        moves: [ProposedFileMove],
        initiallyExpanded: Bool = true,
        customFolderName: Binding<String>,
        selectedIDs: Set<UUID>,
        resolvedDestination: @escaping (ProposedFileMove) -> String,
        onToggleCategory: @escaping (Bool) -> Void,
        onToggleMove: @escaping (UUID) -> Void,
        onQuickLook: @escaping (String) -> Void,
        onRevealInFinder: @escaping (String) -> Void
    ) {
        self.category = category
        self.moves = moves
        self.initiallyExpanded = initiallyExpanded
        self._customFolderName = customFolderName
        self.selectedIDs = selectedIDs
        self.resolvedDestination = resolvedDestination
        self.onToggleCategory = onToggleCategory
        self.onToggleMove = onToggleMove
        self.onQuickLook = onQuickLook
        self.onRevealInFinder = onRevealInFinder
        self._isExpanded = State(initialValue: initiallyExpanded)
    }

    private var selectedCountInCategory: Int {
        moves.filter { selectedIDs.contains($0.fileID) }.count
    }

    private var allSelected: Bool {
        !moves.isEmpty && selectedCountInCategory == moves.count
    }

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Button {
                        onToggleCategory(!allSelected)
                    } label: {
                        Image(
                            systemName: allSelected
                                ? "checkmark.square.fill"
                                : (selectedCountInCategory > 0
                                    ? "minus.square.fill" : "square")
                        )
                        .foregroundStyle(
                            selectedCountInCategory > 0 ? SutraTheme.copperAccent : .secondary
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Select all in \(category)")

                    Button {
                        isExpanded.toggle()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(category)
                                .font(.headline)
                        }
                    }
                    .buttonStyle(.plain)

                    SutraBadgePill(
                        text: "\(selectedCountInCategory)/\(moves.count)",
                        tint: SutraTheme.copperAccent
                    )

                    Spacer()

                    Button {
                        isRenamePopoverPresented.toggle()
                    } label: {
                        Label(
                            customFolderName == category
                                ? "Rename Folder" : "Folder: \(customFolderName)",
                            systemImage: "pencil"
                        )
                        .font(.caption)
                    }
                    .controlSize(.small)
                    .popover(isPresented: $isRenamePopoverPresented, arrowEdge: .bottom) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Target Folder Name")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            TextField(category, text: $customFolderName)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 210)
                            HStack {
                                if customFolderName != category {
                                    Button("Reset") {
                                        customFolderName = category
                                    }
                                    .controlSize(.small)
                                }
                                Spacer()
                                Button("Done") {
                                    isRenamePopoverPresented = false
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }
                        }
                        .padding(12)
                    }
                }

                if isExpanded {
                    Divider()
                    ForEach(moves) { move in
                        moveRow(move)
                    }
                }
            }
            .padding(4)
        }
    }

    private func moveRow(_ move: ProposedFileMove) -> some View {
        let isSelected = selectedIDs.contains(move.fileID)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 10) {
                Button {
                    onToggleMove(move.fileID)
                } label: {
                    Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                        .foregroundStyle(isSelected ? SutraTheme.copperAccent : .secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Select \(move.filename)")

                VStack(alignment: .leading, spacing: 2) {
                    Text(move.filename)
                        .fontWeight(.medium)
                    if let summary = move.insightSummary, !summary.isEmpty {
                        Text("\(summary) • \(move.reason)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer()

                Text(resolvedDestination(move))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Button {
                    onQuickLook(move.sourcePath)
                } label: {
                    Image(systemName: "eye")
                }
                .controlSize(.small)
                .accessibilityLabel("Quick Look \(move.filename)")

                Button("Finder") {
                    onRevealInFinder(move.sourcePath)
                }
                .controlSize(.small)
            }
        }
        .padding(.vertical, 2)
    }
}

/// Explicit confirmation modal summarizing exact source -> destination moves and collision policy.
struct OrganizerConfirmApplySheet: View {
    let moves: [(move: ProposedFileMove, destination: String)]
    let isApplying: Bool
    let onConfirm: (MoveCollisionPolicy) -> Void
    let onCancel: () -> Void

    @State private var collisionPolicy: MoveCollisionPolicy = .renameWithSuffix

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Confirm Organizer Moves", systemImage: "folder.badge.gearshape")
                .font(.headline)

            Text(
                "Sutra will move \(moves.count) selected file(s) inside their registered folder and record every change in the undo journal."
            )
            .font(.callout)
            .foregroundStyle(.secondary)

            Picker("If destination exists", selection: $collisionPolicy) {
                ForEach(MoveCollisionPolicy.allCases) { policy in
                    Text(policy.displayName).tag(policy)
                }
            }
            .pickerStyle(.segmented)

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(moves, id: \.move.id) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.move.filename)
                                .font(.caption.weight(.semibold))
                            Text("\(item.move.sourcePath)  →  \(item.destination)")
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Divider()
                    }
                }
            }
            .frame(maxHeight: 220)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                    .disabled(isApplying)
                Button(isApplying ? "Moving…" : "Apply \(moves.count) Move(s)") {
                    onConfirm(collisionPolicy)
                }
                .buttonStyle(.borderedProminent)
                .disabled(moves.isEmpty || isApplying)
            }
        }
        .padding(20)
        .frame(width: 540)
    }
}
