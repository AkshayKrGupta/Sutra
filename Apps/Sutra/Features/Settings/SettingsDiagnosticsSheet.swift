import AppKit
import SutraPersistence
import SwiftUI
import UniformTypeIdentifiers

/// Previews Sutra's strictly path- and content-free diagnostics JSON before saving to disk.
struct SettingsDiagnosticsSheet: View {
    let report: RedactedDiagnosticsReport
    let onSaved: (URL) -> Void
    let onDismiss: () -> Void

    @State private var formattedJSON: String = ""
    @State private var saveErrorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Redacted Diagnostics Bundle", systemImage: "shield.lefthalf.filled")
                    .font(.headline)
                Spacer()
                Button("Close", action: onDismiss)
                    .keyboardShortcut(.cancelAction)
            }

            HStack(spacing: 8) {
                Image(systemName: "checkmark.shield")
                    .foregroundStyle(.green)
                Text(
                    "Verified redacted: file paths, filenames, folder names, search queries, tags, and extracted text are excluded."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))

            if let saveErrorMessage {
                Text(saveErrorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            ScrollView {
                Text(formattedJSON)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(nsColor: .textBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(SutraTheme.hairlineBorder, lineWidth: 1)
            )

            HStack {
                Button("Copy JSON") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(formattedJSON, forType: .string)
                }

                Spacer()

                Button("Save Redacted JSON…") {
                    saveBundle()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 620, height: 500)
        .onAppear {
            if let data = try? DiagnosticsExportService.encodePrettyJSON(report),
                let string = String(data: data, encoding: .utf8)
            {
                formattedJSON = string
            } else {
                formattedJSON = "{}"
            }
        }
    }

    private func saveBundle() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "sutra-diagnostics-redacted.json"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let destinationURL = panel.url else {
            return
        }
        do {
            let writtenURL = try DiagnosticsExportService.export(
                report: report,
                to: destinationURL
            )
            onSaved(writtenURL)
            onDismiss()
        } catch {
            saveErrorMessage = "Failed to save diagnostics: \(error.localizedDescription)"
        }
    }
}
