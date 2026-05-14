// ImportDropView.swift
// SubtitlesMovingApp
//
// Drag-and-drop zone that accepts video and subtitle files.
// Also provides a file-browser button as an alternative.

import SwiftUI
import UniformTypeIdentifiers

struct ImportDropView: View {

    @Environment(ProjectViewModel.self) private var vm

    @State private var isDroppingOver = false
    @State private var isFilePickerOpen = false

    private let videoTypes: [UTType] = [.mpeg4Movie, .quickTimeMovie, .movie, .video, .audiovisualContent]
    private let subtitleTypes: [UTType] = [.init(filenameExtension: "srt") ?? .plainText,
                                            .init(filenameExtension: "vtt") ?? .plainText]

    var body: some View {
        VStack(spacing: 20) {

            // Drop area
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        isDroppingOver ? Color.accentColor : Color.secondary.opacity(0.4),
                        style: StrokeStyle(lineWidth: 2, dash: [8, 4])
                    )
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(isDroppingOver
                                  ? Color.accentColor.opacity(0.08)
                                  : Color(.windowBackgroundColor).opacity(0.4))
                    )
                    .animation(.easeInOut(duration: 0.2), value: isDroppingOver)

                VStack(spacing: 12) {
                    Image(systemName: "arrow.down.doc.fill")
                        .font(.system(size: 44))
                        .foregroundStyle(isDroppingOver ? Color.accentColor : Color.secondary)
                        .animation(.spring(duration: 0.3), value: isDroppingOver)

                    VStack(spacing: 4) {
                        Text("Drop your video and subtitles here")
                            .font(.headline)
                        Text("MP4, MOV, MKV  •  SRT, VTT")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    Button("Choose files…") {
                        isFilePickerOpen = true
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                }
                .padding(32)
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: 200)
            .onDrop(of: [.fileURL], isTargeted: $isDroppingOver) { providers in
                handleDrop(providers: providers)
                return true
            }

            // Status summary
            if vm.hasVideo || vm.hasSubtitles {
                importStatusView
            }
        }
        .padding()
        .fileImporter(
            isPresented: $isFilePickerOpen,
            allowedContentTypes: videoTypes + subtitleTypes,
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                Task { for url in urls { await vm.importFile(url: url) } }
            case .failure(let error):
                Task { @MainActor in
                    vm.alertItem = AlertItem(title: "Import error", message: error.localizedDescription)
                }
            }
        }
    }

    // MARK: Status summary

    private var importStatusView: some View {
        VStack(spacing: 8) {
            Divider()
            HStack(spacing: 24) {
                statusBadge(
                    icon: vm.hasVideo ? "checkmark.circle.fill" : "video.slash",
                    label: vm.hasVideo
                        ? (vm.project.videoURL?.lastPathComponent ?? "")
                        : "No video",
                    active: vm.hasVideo
                )
                statusBadge(
                    icon: vm.hasSubtitles ? "checkmark.circle.fill" : "text.quote",
                    label: vm.hasSubtitles
                        ? "\(vm.project.segments.count) segment(s)"
                        : "No subtitles",
                    active: vm.hasSubtitles
                )
            }
        }
    }

    private func statusBadge(icon: String, label: String, active: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .foregroundStyle(active ? .green : .secondary)
            Text(label)
                .font(.caption)
                .foregroundStyle(active ? .primary : .secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    // MARK: Drop handling

    private func handleDrop(providers: [NSItemProvider]) {
        for provider in providers {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) { item, _ in
                guard let data = item as? Data,
                      let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                let started = url.startAccessingSecurityScopedResource()
                Task { @MainActor in
                    await self.vm.importFile(url: url)
                    if started { url.stopAccessingSecurityScopedResource() }
                }
            }
        }
    }
}
