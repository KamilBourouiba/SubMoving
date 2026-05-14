// TimelineView.swift
// SubtitlesMovingApp
//
// Horizontal timeline scrubber showing subtitle segments as colour-coded chips.
// Tap a chip to seek; drag the playhead to scrub.

import AVFoundation
import SwiftUI

struct TimelineView: View {

    @Environment(ProjectViewModel.self) private var vm

    private let trackHeight: CGFloat = 48
    private let playheadWidth: CGFloat = 2

    var body: some View {
        GeometryReader { geo in
            let totalDuration = vm.project.segments.last?.endTime ?? 1
            let scale = geo.size.width / totalDuration

            ZStack(alignment: .leading) {
                // Track background
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color(.separatorColor).opacity(0.15))

                // Segment chips
                ForEach(vm.project.segments) { seg in
                    segmentChip(seg, scale: scale, totalWidth: geo.size.width)
                }

                // Playhead
                playhead(scale: scale, totalDuration: totalDuration, totalWidth: geo.size.width)
            }
            .frame(height: trackHeight)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let t = (value.location.x / geo.size.width) * totalDuration
                        vm.currentTime = min(max(t, 0), totalDuration)
                    }
            )
        }
        .frame(height: trackHeight)
        .padding(.horizontal)
    }

    // MARK: Segment chip

    private func segmentChip(
        _ seg: SubtitleSegment,
        scale: CGFloat,
        totalWidth: CGFloat
    ) -> some View {
        let x = seg.startTime * scale
        let w = max(seg.duration * scale, 4)
        let isActive = vm.activeSegments.contains { $0.id == seg.id }

        return RoundedRectangle(cornerRadius: 3)
            .fill(chipColor(for: seg).opacity(isActive ? 1.0 : 0.7))
            .frame(width: w, height: trackHeight * 0.6)
            .offset(x: x)
            .overlay(alignment: .leading) {
                if w > 40 {
                    Text(seg.text)
                        .font(.system(size: 9))
                        .lineLimit(1)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .allowsHitTesting(false)
                }
            }
            .onTapGesture {
                vm.currentTime = seg.startTime
            }
            .help(seg.text)
    }

    // MARK: Playhead

    private func playhead(scale: CGFloat, totalDuration: TimeInterval, totalWidth: CGFloat) -> some View {
        let x = vm.currentTime * scale

        return Rectangle()
            .fill(Color.accentColor)
            .frame(width: playheadWidth, height: trackHeight * 1.2)
            .offset(x: x - playheadWidth / 2)
            .shadow(color: Color.accentColor.opacity(0.5), radius: 3)
    }

    // MARK: Colour coding

    private func chipColor(for seg: SubtitleSegment) -> Color {
        switch seg.inferenceStatus {
        case .completed: return seg.usedFallback ? .orange : .green
        case .inProgress: return .blue
        case .failed: return .red
        case .pending: return .gray
        case .skipped: return .orange
        }
    }
}

// MARK: - Legend

struct TimelineLegend: View {
    var body: some View {
        HStack(spacing: 16) {
            legendItem(color: .green,  label: "Placé par IA")
            legendItem(color: .orange, label: "Repli sûr")
            legendItem(color: .blue,   label: "En cours")
            legendItem(color: .gray,   label: "En attente")
            legendItem(color: .red,    label: "Erreur")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal)
    }

    private func legendItem(color: Color, label: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label)
        }
    }
}

// MARK: - SubtitleSegment helper

private extension SubtitleSegment {
    var usedFallback: Bool { placement?.usedFallback ?? false }
}
