// SegmentListView.swift
// SubtitlesMovingApp
//
// Scrollable list of all subtitle segments with per-row status and controls.

import SwiftUI

struct SegmentListView: View {

    @Environment(ProjectViewModel.self) private var vm
    @State private var searchText = ""

    private var filteredSegments: [SubtitleSegment] {
        if searchText.isEmpty { return vm.project.segments }
        return vm.project.segments.filter {
            $0.text.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            Divider()
            if vm.project.segments.isEmpty {
                emptyState
            } else {
                segmentList
            }
        }
    }

    // MARK: Search bar

    private var searchBar: some View {
        HStack {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search…", text: $searchText)
                .textFieldStyle(.plain)
            if !searchText.isEmpty {
                Button { searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(8)
    }

    // MARK: Segment list

    private var segmentList: some View {
        List(filteredSegments) { segment in
            SegmentRowView(segment: segment)
                .listRowBackground(rowBackground(for: segment))
        }
        .listStyle(.plain)
        .animation(.easeInOut(duration: 0.2), value: vm.project.segments.map(\.inferenceStatus))
    }

    private func rowBackground(for segment: SubtitleSegment) -> some View {
        let isActive = vm.activeSegments.contains { $0.id == segment.id }
        return RoundedRectangle(cornerRadius: 6)
            .fill(isActive ? Color.accentColor.opacity(0.08) : Color.clear)
    }

    // MARK: Empty state

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "text.quote")
                .font(.system(size: 36))
                .foregroundStyle(.secondary)
                    Text("Import an SRT or VTT file")
                        .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Segment row

struct SegmentRowView: View {

    @Environment(ProjectViewModel.self) private var vm
    let segment: SubtitleSegment

    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                statusDot.padding(.top, 4)

                VStack(alignment: .leading, spacing: 3) {
                    Text("\(SubtitleSegment.timecode(from: segment.startTime))  →  \(SubtitleSegment.timecode(from: segment.endTime))")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)

                    Text(segment.text)
                        .font(.callout)
                        .lineLimit(2)

                    placementInfoRow
                }

                Spacer(minLength: 0)

                VStack(spacing: 6) {
                    // Coordinate edit toggle
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) { isExpanded.toggle() }
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.caption)
                            .foregroundStyle(isExpanded ? Color.accentColor : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Edit coordinates")

                    // Pin toggle
                    Button {
                        if segment.isPlacementPinned { vm.unpinSubtitle(id: segment.id) }
                    } label: {
                        Image(systemName: segment.isPlacementPinned ? "pin.fill" : "pin")
                            .font(.caption)
                            .foregroundStyle(segment.isPlacementPinned ? Color.accentColor : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .opacity(segment.isPlacementPinned ? 1 : 0.4)
                    .help(segment.isPlacementPinned ? "Unpin" : "Not pinned")

                    // Seek
                    Button {
                        vm.currentTime = segment.startTime
                    } label: {
                        Image(systemName: "arrow.right.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Jump to segment")
                }
            }
            .padding(.vertical, 4)

            if isExpanded {
                BBoxEditorView(segment: segment)
                    .padding(.leading, 18)
                    .padding(.bottom, 6)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    // MARK: - Placement info row

    private var placementInfoRow: some View {
        let bbox = segment.effectiveBBox()
        let isPinned = segment.isPlacementPinned
        let isFallback = segment.placement?.usedFallback == true

        return HStack(spacing: 5) {
            Image(systemName: isPinned ? "pin.fill" : (isFallback ? "arrow.down.to.line" : "brain"))
                .font(.system(size: 9))
            // Coordinates always shown regardless of source
            Text(String(format: "x:%.2f  y:%.2f  w:%.2f  h:%.2f",
                        bbox.minX, bbox.minY, bbox.width, bbox.height))
                .font(.system(.caption2, design: .monospaced))
            if let pl = segment.placement, !isFallback {
                Text(String(format: "· %.0f%%", pl.modelConfidence * 100))
                    .font(.caption2)
            }
        }
        .foregroundStyle(isPinned ? Color.accentColor : (isFallback ? .orange : .green))
    }

    private var statusDot: some View {
        Circle()
            .fill(dotColor)
            .frame(width: 8, height: 8)
    }

    private var dotColor: Color {
        switch segment.inferenceStatus {
        case .completed:  return segment.placement?.usedFallback == true ? .orange : .green
        case .inProgress: return .blue
        case .failed:     return .red
        case .pending:    return .gray
        case .skipped:    return .orange
        }
    }
}

// MARK: - Inline bbox coordinate editor

/// Four-field editor letting the user type exact normalised coordinates (0.00–1.00).
private struct BBoxEditorView: View {

    @Environment(ProjectViewModel.self) private var vm
    let segment: SubtitleSegment

    @State private var xStr: String = ""
    @State private var yStr: String = ""
    @State private var wStr: String = ""
    @State private var hStr: String = ""

    private var currentBBox: CGRect { segment.effectiveBBox() }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                coordField(label: "X", text: $xStr)
                coordField(label: "Y", text: $yStr)
                coordField(label: "W", text: $wStr)
                coordField(label: "H", text: $hStr)

                Button("Apply") { commit() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)

                Button("Reset") { vm.unpinSubtitle(id: segment.id) }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("Revert to auto-placement")
            }
            Text("Normalised 0.0 – 1.0  ·  top-left origin")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
        }
        .onAppear { loadCurrent() }
        .onChange(of: segment.effectiveBBox()) { _, _ in loadCurrent() }
    }

    private func coordField(label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
            TextField("0.00", text: text)
                .textFieldStyle(.roundedBorder)
                .font(.system(.caption, design: .monospaced))
                .frame(width: 52)
                .onSubmit { commit() }
        }
    }

    private func loadCurrent() {
        let b = currentBBox
        xStr = String(format: "%.3f", b.minX)
        yStr = String(format: "%.3f", b.minY)
        wStr = String(format: "%.3f", b.width)
        hStr = String(format: "%.3f", b.height)
    }

    private func commit() {
        guard
            let x = Double(xStr.replacingOccurrences(of: ",", with: ".")),
            let y = Double(yStr.replacingOccurrences(of: ",", with: ".")),
            let w = Double(wStr.replacingOccurrences(of: ",", with: ".")),
            let h = Double(hStr.replacingOccurrences(of: ",", with: "."))
        else { return }

        let clamped = CGRect(
            x:      min(max(x, 0), 0.99),
            y:      min(max(y, 0), 0.99),
            width:  min(max(w, 0.02), 1 - min(max(x, 0), 0.98)),
            height: min(max(h, 0.02), 1 - min(max(y, 0), 0.98))
        )
        vm.setSubtitleBBox(id: segment.id, bbox: clamped)
    }
}
