// SubtitleOverlayView.swift
// SubtitlesMovingApp
//
// Transparent overlay rendering active subtitle segments at their
// FastVLM-computed bounding boxes.
// Supports drag-to-reposition and shows live normalised coordinates.

import SwiftUI

struct SubtitleOverlayView: View {

    var segments: [SubtitleSegment]
    var style: SubtitleStyle
    var viewSize: CGSize
    /// Called when the user drags a subtitle to a new position.
    /// Arguments: segment id, new normalised CGRect bbox.
    var onMove: (UUID, CGRect) -> Void

    var body: some View {
        ZStack {
            ForEach(segments) { segment in
                DraggableSubtitleBubble(
                    segment: segment,
                    style: style,
                    viewSize: viewSize,
                    onMove: onMove
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Individual draggable bubble

struct DraggableSubtitleBubble: View {

    let segment: SubtitleSegment
    let style: SubtitleStyle
    let viewSize: CGSize
    let onMove: (UUID, CGRect) -> Void

    @State private var dragOffset: CGSize = .zero
    @State private var isDragging: Bool   = false
    @State private var isHovering: Bool   = false

    /// Centre of the bbox strip in view-space pixels (where the pill is anchored).
    private var bboxCentre: CGPoint {
        let n = segment.effectiveBBox()
        return CGPoint(
            x: n.midX * viewSize.width  + dragOffset.width,
            y: n.midY * viewSize.height + dragOffset.height
        )
    }

    /// Live normalised bbox built from the drag position.
    /// Width/height come from the original bbox so the stored bbox remains meaningful.
    private var liveNorm: CGRect {
        guard viewSize.width > 0, viewSize.height > 0 else {
            return segment.effectiveBBox()
        }
        let orig = segment.effectiveBBox()
        return CGRect(
            x:      (bboxCentre.x / viewSize.width)  - orig.width  / 2,
            y:      (bboxCentre.y / viewSize.height) - orig.height / 2,
            width:  orig.width,
            height: orig.height
        )
    }

    var body: some View {
        subtitleBubble
            // Let SwiftUI auto-size the bubble to fit the text (no fixed width).
            // The bubble is centred at bboxCentre, matching the compositor layout.
            .position(bboxCentre)
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { value in
                        isDragging = true
                        dragOffset = value.translation
                    }
                    .onEnded { _ in
                        let newNorm = liveNorm
                        dragOffset  = .zero
                        isDragging  = false
                        onMove(segment.id, newNorm)
                    }
            )
            .onHover { isHovering = $0 }
            .help(segment.isPlacementPinned ? "Pinned · drag to reposition" : "Auto-placed · drag to pin")
            .transition(.opacity)
            .animation(.easeInOut(duration: 0.15), value: segment.effectiveAnchor())
    }

    private var subtitleBubble: some View {
        VStack(spacing: 2) {
            Text(segment.text)
                .font(style.resolvedFont)
                .foregroundStyle(style.textColor)
                .multilineTextAlignment(.center)
                .padding(.horizontal, style.paddingH)
                .padding(.vertical, style.paddingV)

            // Coordinate badge — visible when hovered or dragging
            if isHovering || isDragging {
                coordinateBadge
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
            }
        }
        .background(
            RoundedRectangle(cornerRadius: style.cornerRadius)
                .fill(style.backgroundColor.opacity(style.backgroundOpacity))
        )
        .overlay(
            RoundedRectangle(cornerRadius: style.cornerRadius)
                .stroke(
                    isDragging ? Color.accentColor : (isHovering ? Color.accentColor.opacity(0.5) : .clear),
                    lineWidth: isDragging ? 2 : 1
                )
        )
        .shadow(color: .black.opacity(0.4), radius: style.shadowRadius, x: 1, y: 1)
        .scaleEffect(isDragging ? 1.03 : 1.0)
        .animation(.spring(duration: 0.2), value: isDragging)
        .overlay(alignment: .topTrailing) {
            if segment.isPlacementPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(Color.accentColor)
                    .padding(3)
            }
        }
    }

    /// Small pill showing the live normalised centre coordinates while hovering/dragging.
    private var coordinateBadge: some View {
        let cx = bboxCentre.x / max(viewSize.width,  1)
        let cy = bboxCentre.y / max(viewSize.height, 1)
        return Text(String(format: "cx %.2f  cy %.2f", cx, cy))
            .font(.system(size: 9, design: .monospaced))
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.black.opacity(0.65)))
    }
}

// MARK: - Preview

#Preview {
    SubtitleOverlayView(
        segments: [
            {
                var s = SubtitleSegment(index: 1, start: 0, end: 5, text: "Coordinate-based subtitle")
                s.placement = .fallback(for: s.id)
                return s
            }()
        ],
        style: .default,
        viewSize: CGSize(width: 640, height: 360),
        onMove: { _, _ in }
    )
    .frame(width: 640, height: 360)
    .background(Color.black.opacity(0.6))
}
