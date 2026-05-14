// SubtitleSegment.swift
// SubtitlesMovingApp
//
// Core data model for a single subtitle entry, including timing,
// text content, and computed/override placement.

import CoreGraphics
import Foundation

/// A single subtitle entry parsed from SRT or VTT input.
struct SubtitleSegment: Identifiable, Codable, Equatable, Sendable {

    let id: UUID
    /// Index in the original subtitle file (1-based).
    var index: Int
    /// Start time in seconds from video beginning.
    var startTime: TimeInterval
    /// End time in seconds from video beginning.
    var endTime: TimeInterval
    /// Plain text content (HTML stripped for VTT).
    var text: String

    // MARK: Placement state

    /// FastVLM placement result; nil until inference completes.
    var placement: PlacementResult?
    /// True when the user has manually positioned this subtitle.
    var isPlacementPinned: Bool
    /// Full normalised bbox (0–1) set by the user when dragging in the preview.
    /// When present, this is used verbatim by `effectiveBBox()`.
    var pinnedBBox: CGRect?
    /// Legacy centre-point pin (preserved for backward-compat / Codable round-trips).
    /// Prefer `pinnedBBox`; this is only used when `pinnedBBox` is nil.
    var pinnedPosition: CGPoint?
    /// Whether automatic placement is enabled for this segment.
    var autoPlacementEnabled: Bool

    // MARK: Inference status

    enum InferenceStatus: String, Codable, Sendable {
        case pending
        case inProgress
        case completed
        case failed
        case skipped   // low-confidence → safe fallback applied
    }

    var inferenceStatus: InferenceStatus

    // MARK: Initialiser

    init(
        id: UUID = UUID(),
        index: Int,
        start: TimeInterval,
        end: TimeInterval,
        text: String
    ) {
        self.id = id
        self.index = index
        self.startTime = start
        self.endTime = end
        self.text = text
        self.placement = nil
        self.isPlacementPinned = false
        self.pinnedBBox = nil
        self.pinnedPosition = nil
        self.autoPlacementEnabled = true
        self.inferenceStatus = .pending
    }

    // MARK: Computed helpers

    var duration: TimeInterval { endTime - startTime }
    var midTime: TimeInterval { (startTime + endTime) / 2 }

    /// Safe-zone default: bottom strip.
    static let defaultBBox = CGRect(x: 0.05, y: 0.84, width: 0.90, height: 0.10)

    /// Full normalised bounding box (0–1 on both axes) used for compositing and preview.
    /// Priority order: pinnedBBox > pinnedPosition (legacy) > FastVLM best > safe default.
    func effectiveBBox() -> CGRect {
        if isPlacementPinned {
            if let b = pinnedBBox { return b }
            if let pin = pinnedPosition {
                let w = placement?.best?.bbox.width  ?? 0.90
                let h = placement?.best?.bbox.height ?? 0.10
                return CGRect(x: pin.x - w / 2, y: pin.y - h / 2, width: w, height: h)
            }
        }
        if let result = placement, !result.usedFallback, let best = result.best {
            return best.bbox
        }
        return SubtitleSegment.defaultBBox
    }

    /// Centre of `effectiveBBox()` — kept for callers that only need a point.
    func effectiveAnchor() -> CGPoint {
        let b = effectiveBBox()
        return CGPoint(x: b.midX, y: b.midY)
    }

    /// Returns the best placement candidate respecting the override chain.
    func effectivePlacementCandidate() -> PlacementCandidate? {
        if isPlacementPinned {
            let bbox = effectiveBBox()
            return PlacementCandidate(
                bbox: bbox,
                confidence: 1.0,
                anchor: .bottomCenter,
                rationale: "User-pinned position"
            )
        }
        return placement?.best
    }
}

// MARK: - Formatting helpers

extension SubtitleSegment {
    /// Human-readable timecode "HH:MM:SS,mmm".
    static func timecode(from seconds: TimeInterval) -> String {
        let ms = Int((seconds.truncatingRemainder(dividingBy: 1)) * 1000)
        let s  = Int(seconds) % 60
        let m  = (Int(seconds) / 60) % 60
        let h  = Int(seconds) / 3600
        return String(format: "%02d:%02d:%02d,%03d", h, m, s, ms)
    }
}
