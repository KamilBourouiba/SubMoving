// PlacementResult.swift
// SubtitlesMovingApp
//
// Data structures representing FastVLM's placement response and the
// expected JSON schema returned by the model.

import CoreGraphics
import Foundation

// MARK: - Anchor enumeration

/// Named anchor positions matching FastVLM JSON response.
enum AnchorPosition: String, Codable, CaseIterable, Sendable {
    case topLeft      = "top-left"
    case topCenter    = "top-center"
    case topRight     = "top-right"
    case middleLeft   = "middle-left"
    case center       = "center"
    case middleRight  = "middle-right"
    case bottomLeft   = "bottom-left"
    case bottomCenter = "bottom-center"
    case bottomRight  = "bottom-right"

    /// Returns a normalized CGPoint representing the anchor in (0–1)² space.
    var normalizedPoint: CGPoint {
        switch self {
        case .topLeft:      return CGPoint(x: 0.05, y: 0.05)
        case .topCenter:    return CGPoint(x: 0.50, y: 0.05)
        case .topRight:     return CGPoint(x: 0.95, y: 0.05)
        case .middleLeft:   return CGPoint(x: 0.05, y: 0.50)
        case .center:       return CGPoint(x: 0.50, y: 0.50)
        case .middleRight:  return CGPoint(x: 0.95, y: 0.50)
        case .bottomLeft:   return CGPoint(x: 0.05, y: 0.90)
        case .bottomCenter: return CGPoint(x: 0.50, y: 0.90)
        case .bottomRight:  return CGPoint(x: 0.95, y: 0.90)
        }
    }
}

// MARK: - Placement candidate

/// A single recommended placement returned by FastVLM.
/// Corresponds to one element in the JSON array response.
///
/// Expected JSON shape:
/// ```json
/// {
///   "bbox": [x, y, w, h],
///   "confidence": 0.92,
///   "anchor": "bottom-left",
///   "rationale": "no faces or hands in lower-left region"
/// }
/// ```
struct PlacementCandidate: Codable, Equatable, Sendable {
    /// Normalized bounding box  ─ x, y, width, height all in [0, 1].
    var bbox: CGRect
    /// Model confidence for this candidate (0–1).
    var confidence: Float
    /// Named anchor descriptor.
    var anchor: AnchorPosition
    /// Short natural-language rationale from the model.
    var rationale: String

    // MARK: Custom Codable (bbox is serialised as a 4-element array)

    private enum CodingKeys: String, CodingKey {
        case bbox, confidence, anchor, rationale
    }

    init(bbox: CGRect, confidence: Float, anchor: AnchorPosition, rationale: String) {
        self.bbox = bbox
        self.confidence = confidence
        self.anchor = anchor
        self.rationale = rationale
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let bboxArray = try container.decode([Double].self, forKey: .bbox)
        guard bboxArray.count == 4 else {
            throw DecodingError.dataCorruptedError(
                forKey: .bbox, in: container,
                debugDescription: "bbox must be [x, y, width, height]")
        }
        bbox = CGRect(x: bboxArray[0], y: bboxArray[1], width: bboxArray[2], height: bboxArray[3])
        confidence = try container.decode(Float.self, forKey: .confidence)
        anchor = (try? container.decode(AnchorPosition.self, forKey: .anchor)) ?? .bottomCenter
        rationale = (try? container.decode(String.self, forKey: .rationale)) ?? ""
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode([bbox.origin.x, bbox.origin.y, bbox.width, bbox.height], forKey: .bbox)
        try container.encode(confidence, forKey: .confidence)
        try container.encode(anchor, forKey: .anchor)
        try container.encode(rationale, forKey: .rationale)
    }
}

// MARK: - Placement result

/// Full FastVLM response for one subtitle segment, wrapping 1–3 candidates.
struct PlacementResult: Codable, Equatable, Sendable {

    var segmentID: UUID
    /// All candidates returned (1–3), sorted by confidence descending.
    var candidates: [PlacementCandidate]
    /// Overall model confidence derived from the best candidate.
    var modelConfidence: Float
    /// True when FastVLM confidence was below threshold and safe defaults were applied.
    var usedFallback: Bool
    /// Wall-clock time the inference completed; used for cache invalidation.
    var inferredAt: Date

    // MARK: Convenience

    /// Highest-confidence candidate.
    var best: PlacementCandidate? {
        candidates.max { $0.confidence < $1.confidence }
    }

    /// Normalized mid-point of the best candidate's bbox.
    var bestAnchor: CGPoint {
        guard let b = best else { return CGPoint(x: 0.5, y: 0.88) }
        return CGPoint(x: b.bbox.midX, y: b.bbox.midY)
    }

    // MARK: Factory helpers

    /// Safe fallback placement used when FastVLM confidence < threshold.
    static func fallback(for segmentID: UUID) -> PlacementResult {
        PlacementResult(
            segmentID: segmentID,
            candidates: [
                    PlacementCandidate(
                    bbox: CGRect(x: 0.05, y: 0.82, width: 0.90, height: 0.10),
                    confidence: 0.50,
                    anchor: .bottomCenter,
                    rationale: "Fallback: default lower-center strip"
                )
            ],
            modelConfidence: 0.50,
            usedFallback: true,
            inferredAt: .now
        )
    }
}

// MARK: - Prompt configuration

/// Configurable FastVLM prompt template for placement queries.
/// All fields are user-tunable so prompts can be adjusted without recompilation.
struct PlacementPromptConfig: Codable, Sendable {

    /// Minimum model confidence below which safe fallback is used.
    var confidenceThreshold: Float

    /// Maximum tokens the model may generate per segment.
    var maxTokens: Int

    /// Sampling temperature (0 = deterministic, recommended for structured JSON).
    var temperature: Float

    /// Prompt injected before the image token.
    var systemPrompt: String

    /// Prompt template; use {subtitle_text} and {timestamp_ms} as placeholders.
    var promptTemplate: String

    /// Suffix appended to every prompt to enforce JSON output.
    var jsonEnforcementSuffix: String

    static let `default` = PlacementPromptConfig(
        confidenceThreshold: 0.25,
        maxTokens: 350,
        temperature: 0.0,
        systemPrompt: """
            You are a precise subtitle placement assistant.
            Your job is to find EXACT pixel regions in THIS specific video frame where \
            a subtitle can appear without overlapping any visual content.
            HARD RULES:
            [1] NEVER place a bbox over any face, eye, hand, body, or foreground object.
            [2] Prefer edge strips: a top strip (y 0.01–0.15) or bottom strip (y 0.82–0.98).
            [3] CENTER of frame (x 0.25–0.75 AND y 0.25–0.75) is FORBIDDEN unless all \
                edge strips are fully occupied by content.
            [4] Use PRECISE fractional coordinates that describe exactly how much empty \
                space is in that region for THIS frame — not rounded generic values.
            [5] Output valid JSON only. No markdown, no prose outside the array.
            """,
        promptTemplate: """
            Subtitle text to be shown: "{subtitle_text}"
            Frame timestamp: {timestamp_ms} ms.

            Examine this frame carefully and follow these steps:

            STEP 1 — Locate all content:
            Describe WHERE in the frame characters / faces / objects are positioned. \
            (e.g. "two people stand in the bottom-center, sky occupies top 30%")

            STEP 2 — Identify clear regions:
            List the screen areas that are EMPTY (no people/objects) and could hold text \
            without overlap.  Be specific — estimate exact y-ranges.

            STEP 3 — Output 2–3 placement candidates from DIFFERENT areas.
            For each candidate choose bbox coordinates that tightly describe the empty \
            region you identified.  Wider width (0.7–0.95) is fine for edge strips; \
            narrower width (0.3–0.5) is appropriate for side margins.
            Height should reflect the actual usable space (usually 0.08–0.15).
            Use precise floats, not rounded values like 0.0 / 0.5 / 1.0 unless exactly correct.
            """,
        jsonEnforcementSuffix: """
            Output ONLY a valid JSON array.  No markdown fences, no extra text.
            Each element must have exactly these keys:
              "bbox": [x, y, width, height]  — precise floats in 0.0–1.0, top-left origin
              "confidence": float 0.0–1.0    — how empty and clear is this exact region
              "rationale": one sentence      — describe the empty region you observed
            The "anchor" key is OPTIONAL; omit it if unsure.
            Use real measured values from the frame — not copied examples.
            """
    )

    /// Constructs the full prompt string for a given segment.
    func buildPrompt(subtitleText: String, timestampMs: Int) -> String {
        let body = promptTemplate
            .replacingOccurrences(of: "{subtitle_text}", with: subtitleText)
            .replacingOccurrences(of: "{timestamp_ms}", with: String(timestampMs))
        return body + "\n" + jsonEnforcementSuffix
    }
}
