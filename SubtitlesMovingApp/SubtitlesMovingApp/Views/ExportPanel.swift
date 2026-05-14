// ExportPanel.swift
// SubtitlesMovingApp
//
// Export configuration and execution panel.

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ExportPanel: View {

    @Environment(ProjectViewModel.self) private var vm

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {

            // Header
            HStack {
                Image(systemName: "square.and.arrow.up")
                    .foregroundStyle(.blue)
                Text("Export Video")
                    .font(.headline)
            }

            Divider()

            // Preset picker
            HStack {
                Text("Quality")
                Spacer()
                @Bindable var project = vm.project
                Picker("Qualité", selection: $project.exportPreset) {
                    ForEach(ExportPreset.allCases, id: \.self) { preset in
                        Text(preset.rawValue).tag(preset)
                    }
                }
                .labelsHidden()
                .frame(width: 180)
            }

            // Readiness check
            if !vm.project.isReadyToExport {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(readinessMessage)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.08)))
            }

            // Export progress
            if vm.isExporting {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        ProgressView()
                            .controlSize(.small)
                        Text(vm.exportProgress.status)
                            .font(.subheadline)
                        Spacer()
                        Text("\(Int(vm.exportProgress.fraction * 100))%")
                            .monospacedDigit()
                            .font(.subheadline)
                    }
                    ProgressView(value: Double(vm.exportProgress.fraction))
                        .progressViewStyle(.linear)
                }
            }

            // Export button
            Button {
                presentSavePanel()
            } label: {
                HStack {
                    Image(systemName: "film.fill")
                    Text("Export video…")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!vm.canExport || vm.isExporting)

            // Warning if analysis not complete
            if vm.hasVideo && vm.hasSubtitles && vm.project.progressFraction < 1.0 {
                Text("⚠️ AI analysis not complete. Export will use current positions (or safe fallbacks).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(.controlBackgroundColor))
        )
    }

    // MARK: Save panel

    private func presentSavePanel() {
        let panel = NSSavePanel()
        panel.title = "Export video"
        panel.nameFieldStringValue = exportFilename
        panel.allowedContentTypes = [vm.project.exportPreset.utType]
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await vm.export(to: url) }
    }

    // MARK: Helpers

    private var readinessMessage: String {
        var issues: [String] = []
        if vm.project.videoURL == nil { issues.append("no video") }
        if vm.project.segments.isEmpty { issues.append("no subtitles") }
        return "Required before export: " + issues.joined(separator: ", ")
    }

    private var exportFilename: String {
        let name = vm.project.name.isEmpty ? "export" : vm.project.name
        return "\(name)_subtitled.\(vm.project.exportPreset.fileExtension)"
    }
}

private extension ExportPreset {
    var utType: UTType {
        switch self {
        case .prores422: return .quickTimeMovie
        default:         return .mpeg4Movie
        }
    }
}
