// PlacementEngine.swift
// SubtitlesMovingApp
//
// Post-processing pipeline applied to raw FastVLM placement candidates:
//   1. Temporal smoothing  – interpolates anchor positions across adjacent segments
//   2. Collision avoidance – resolves overlapping subtitles
//   3. Safe-zone clamping  – keeps subtitles inside configurable margins
//   4. Priority arbitration – resolves conflicts for simultaneous segments

import CoreGraphics
import Foundation

// MARK: - Configuration

struct PlacementEngineConfig: Codable, Sendable {
    /// Fraction of the frame to use as margin on each edge (0–0.1 typical).
    var marginFraction: CGFloat
    /// Smoothing window in seconds: positions within this window are blended.
    var smoothingWindowSeconds: TimeInterval
    /// Minimum vertical gap between two subtitle boxes (normalised).
    var minVerticalGap: CGFloat
    /// Jump threshold: if anchor moves more than this (normalised), snap rather than interpolate.
    var snapThreshold: CGFloat

    static let `default` = PlacementEngineConfig(
        marginFraction: 0.03,
        smoothingWindowSeconds: 1.5,
        minVerticalGap: 0.04,
        snapThreshold: 0.35
    )
}

// MARK: - Engine

/// Stateless engine – all methods are static pure functions.
enum PlacementEngine {

    // MARK: Main pipeline

    /// Applies the full post-processing pipeline to an ordered array of segments.
    /// Returns a new array with updated placement results.
    static func process(
        segments: [SubtitleSegment],
        config: PlacementEngineConfig = .default
    ) -> [SubtitleSegment] {
        var result = segments
        result = applyTemporalSmoothing(to: result, config: config)
        result = resolveCollisions(in: result, config: config)
        result = clampToSafeZone(in: result, config: config)
        return result
    }

    // MARK: 1 – Temporal smoothing

    /// Smooths anchor positions across segments within the smoothing window.
    /// Prevents jarring jumps between consecutive subtitle positions.
    static func applyTemporalSmoothing(
        to segments: [SubtitleSegment],
        config: PlacementEngineConfig
    ) -> [SubtitleSegment] {
        guard segments.count > 1 else { return segments }

        var smoothed = segments
        let window = config.smoothingWindowSeconds

        for i in smoothed.indices {
            guard !smoothed[i].isPlacementPinned else { continue }
            guard smoothed[i].placement != nil else { continue }

            let currentAnchor = smoothed[i].effectiveAnchor()

            // Gather nearby segments within the smoothing window
            let tStart = smoothed[i].startTime - window
            let tEnd   = smoothed[i].endTime   + window

            var neighbours: [(anchor: CGPoint, weight: CGFloat)] = []
            for j in smoothed.indices where j != i {
                guard smoothed[j].placement != nil && !smoothed[j].isPlacementPinned else { continue }
                let s = smoothed[j]
                if s.endTime < tStart || s.startTime > tEnd { continue }

                // Temporal distance: closer in time → higher weight
                let dist = abs(s.midTime - smoothed[i].midTime)
                let weight = CGFloat(1.0 - (dist / window))
                if weight > 0 {
                    neighbours.append((anchor: s.effectiveAnchor(), weight: weight))
                }
            }

            guard !neighbours.isEmpty else { continue }

            // Detect large jumps: if movement exceeds snap threshold, keep current
            let avgNeighbour = weightedAverage(neighbours)
            let distance = hypot(
                currentAnchor.x - avgNeighbour.x,
                currentAnchor.y - avgNeighbour.y
            )
            if distance > config.snapThreshold { continue }

            // Blend current anchor with neighbourhood average
            let blendFactor: CGFloat = 0.35
            let blended = CGPoint(
                x: currentAnchor.x * (1 - blendFactor) + avgNeighbour.x * blendFactor,
                y: currentAnchor.y * (1 - blendFactor) + avgNeighbour.y * blendFactor
            )

            // Inject blended anchor as a synthetic candidate while preserving others
            if let existing = smoothed[i].placement {
                var best = existing.best ?? PlacementCandidate(
                    bbox: CGRect(x: blended.x - 0.25, y: blended.y - 0.05, width: 0.5, height: 0.10),
                    confidence: existing.modelConfidence,
                    anchor: .bottomCenter,
                    rationale: "Temporally smoothed"
                )
                best.bbox = CGRect(
                    x: blended.x - best.bbox.width / 2,
                    y: blended.y - best.bbox.height / 2,
                    width: best.bbox.width,
                    height: best.bbox.height
                )
                best.rationale = "Temporally smoothed: " + best.rationale
                var updated = existing
                updated.candidates = [best] + existing.candidates.filter { $0 != existing.best }
                smoothed[i].placement = updated
            }
        }
        return smoothed
    }

    // MARK: 2 – Collision avoidance

    /// Pushes overlapping simultaneous subtitle anchors apart vertically.
    static func resolveCollisions(
        in segments: [SubtitleSegment],
        config: PlacementEngineConfig
    ) -> [SubtitleSegment] {
        var result = segments
        let gap = config.minVerticalGap

        // For each pair of overlapping-in-time segments, check spatial overlap
        for i in result.indices {
            guard result[i].placement != nil && !result[i].isPlacementPinned else { continue }
            for j in (i + 1) ..< result.count {
                guard result[j].placement != nil && !result[j].isPlacementPinned else { continue }
                // Check if they overlap in time
                let overlaps = result[i].startTime < result[j].endTime
                           && result[j].startTime < result[i].endTime
                guard overlaps else { continue }

                let boxI = result[i].effectivePlacementCandidate()?.bbox ?? CGRect.zero
                let boxJ = result[j].effectivePlacementCandidate()?.bbox ?? CGRect.zero
                let expandedI = boxI.insetBy(dx: 0, dy: -gap / 2)
                let expandedJ = boxJ.insetBy(dx: 0, dy: -gap / 2)

                guard expandedI.intersects(expandedJ) else { continue }

                // Push the lower one down
                let midI = boxI.midY
                let midJ = boxJ.midY
                if midI <= midJ {
                    // Push J downward
                    result[j] = pushed(result[j], deltaY: expandedI.maxY - expandedJ.minY + gap)
                } else {
                    // Push I downward
                    result[i] = pushed(result[i], deltaY: expandedJ.maxY - expandedI.minY + gap)
                }
            }
        }
        return result
    }

    // MARK: 3 – Safe-zone clamping

    static func clampToSafeZone(
        in segments: [SubtitleSegment],
        config: PlacementEngineConfig
    ) -> [SubtitleSegment] {
        let m = config.marginFraction
        let safeRect = CGRect(x: m, y: m, width: 1 - 2 * m, height: 1 - 2 * m)

        return segments.map { seg in
            guard var placement = seg.placement, !seg.isPlacementPinned else { return seg }
            placement.candidates = placement.candidates.map { candidate in
                var c = candidate
                c.bbox = c.bbox.intersection(safeRect)
                return c
            }
            var updated = seg
            updated.placement = placement
            return updated
        }
    }

    // MARK: - Helpers

    private static func weightedAverage(_ pts: [(anchor: CGPoint, weight: CGFloat)]) -> CGPoint {
        let totalWeight = pts.reduce(0) { $0 + $1.weight }
        guard totalWeight > 0 else { return CGPoint(x: 0.5, y: 0.88) }
        let x = pts.reduce(0) { $0 + $1.anchor.x * $1.weight } / totalWeight
        let y = pts.reduce(0) { $0 + $1.anchor.y * $1.weight } / totalWeight
        return CGPoint(x: x, y: y)
    }

    private static func pushed(_ seg: SubtitleSegment, deltaY: CGFloat) -> SubtitleSegment {
        guard var placement = seg.placement else { return seg }
        placement.candidates = placement.candidates.map { c in
            var candidate = c
            candidate.bbox.origin.y = min(candidate.bbox.origin.y + deltaY, 0.9)
            return candidate
        }
        var updated = seg
        updated.placement = placement
        return updated
    }
}
