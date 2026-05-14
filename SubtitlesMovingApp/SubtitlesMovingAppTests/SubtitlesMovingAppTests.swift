// SubtitlesMovingAppTests.swift
// SubtitlesMovingAppTests
//
// Unit tests for subtitle parsing and placement engine logic.

import XCTest
@testable import SubtitlesMovingApp

// MARK: - SRT Parser Tests

final class SubtitleParserSRTTests: XCTestCase {

    func testParsesBasicSRTFile() async throws {
        let srt = """
        1
        00:00:01,000 --> 00:00:04,500
        Hello, World!

        2
        00:00:05,000 --> 00:00:08,200
        Second subtitle line.
        """
        let segments = try await SubtitleParser.parse(url: writeTempFile(srt, ext: "srt"))
        XCTAssertEqual(segments.count, 2)
        XCTAssertEqual(segments[0].text, "Hello, World!")
        XCTAssertEqual(segments[0].startTime, 1.0, accuracy: 0.001)
        XCTAssertEqual(segments[0].endTime,   4.5, accuracy: 0.001)
        XCTAssertEqual(segments[1].text, "Second subtitle line.")
    }

    func testSRTStripsHTMLTags() async throws {
        let srt = """
        1
        00:00:01,000 --> 00:00:03,000
        <b>Bold</b> and <i>italic</i> text.
        """
        let segments = try await SubtitleParser.parse(url: writeTempFile(srt, ext: "srt"))
        XCTAssertEqual(segments[0].text, "Bold and italic text.")
    }

    func testSRTMultiLineSegment() async throws {
        let srt = """
        1
        00:00:00,000 --> 00:00:05,000
        Line one
        Line two
        """
        let segments = try await SubtitleParser.parse(url: writeTempFile(srt, ext: "srt"))
        XCTAssertTrue(segments[0].text.contains("Line one"))
        XCTAssertTrue(segments[0].text.contains("Line two"))
    }

    func testSRTWithWindowsLineEndings() async throws {
        let srt = "1\r\n00:00:01,000 --> 00:00:03,000\r\nHello\r\n\r\n"
        let segments = try await SubtitleParser.parse(url: writeTempFile(srt, ext: "srt"))
        XCTAssertEqual(segments.count, 1)
        XCTAssertEqual(segments[0].text, "Hello")
    }

    func testEmptySRTThrows() async {
        do {
            _ = try await SubtitleParser.parse(url: writeTempFile("", ext: "srt"))
            XCTFail("Should throw emptyFile")
        } catch SubtitleParseError.emptyFile {
            // expected
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testUnsupportedExtensionThrows() async {
        do {
            _ = try await SubtitleParser.parse(url: writeTempFile("data", ext: "ass"))
            XCTFail("Should throw unsupportedFormat")
        } catch SubtitleParseError.unsupportedFormat {
            // expected
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }
}

// MARK: - VTT Parser Tests

final class SubtitleParserVTTTests: XCTestCase {

    func testParsesBasicVTTFile() async throws {
        let vtt = """
        WEBVTT

        00:00:01.000 --> 00:00:04.500
        Hello VTT world!

        00:00:05.000 --> 00:00:08.200
        Another cue.
        """
        let segments = try await SubtitleParser.parse(url: writeTempFile(vtt, ext: "vtt"))
        XCTAssertEqual(segments.count, 2)
        XCTAssertEqual(segments[0].text, "Hello VTT world!")
        XCTAssertEqual(segments[0].startTime, 1.0, accuracy: 0.001)
    }

    func testVTTWithCueIdentifier() async throws {
        let vtt = """
        WEBVTT

        cue-1
        00:00:01.000 --> 00:00:03.000
        Cue with identifier.
        """
        let segments = try await SubtitleParser.parse(url: writeTempFile(vtt, ext: "vtt"))
        XCTAssertEqual(segments[0].text, "Cue with identifier.")
    }

    func testVTTSkipsNOTEBlocks() async throws {
        let vtt = """
        WEBVTT

        NOTE This is a comment

        00:00:01.000 --> 00:00:03.000
        Real cue.
        """
        let segments = try await SubtitleParser.parse(url: writeTempFile(vtt, ext: "vtt"))
        XCTAssertEqual(segments.count, 1)
        XCTAssertEqual(segments[0].text, "Real cue.")
    }

    func testVTTStripsVTTTags() async throws {
        let vtt = """
        WEBVTT

        00:00:01.000 --> 00:00:03.000
        <c.red>Coloured</c> text.
        """
        let segments = try await SubtitleParser.parse(url: writeTempFile(vtt, ext: "vtt"))
        XCTAssertEqual(segments[0].text, "Coloured text.")
    }
}

// MARK: - Timecode Tests

final class TimecodeTests: XCTestCase {

    func testTimecodeFormatting() {
        XCTAssertEqual(SubtitleSegment.timecode(from: 0),          "00:00:00,000")
        XCTAssertEqual(SubtitleSegment.timecode(from: 61.5),       "00:01:01,500")
        XCTAssertEqual(SubtitleSegment.timecode(from: 3661.123),   "01:01:01,123")
    }
}

// MARK: - PlacementResult Tests

final class PlacementResultTests: XCTestCase {

    func testFallbackHasLowConfidence() {
        let result = PlacementResult.fallback(for: UUID())
        XCTAssertTrue(result.usedFallback)
        XCTAssertEqual(result.modelConfidence, 0.5, accuracy: 0.001)
        XCTAssertFalse(result.candidates.isEmpty)
    }

    func testBestCandidateIsHighestConfidence() {
        let result = PlacementResult(
            segmentID: UUID(),
            candidates: [
                PlacementCandidate(bbox: .zero, confidence: 0.7,  anchor: .topLeft,    rationale: ""),
                PlacementCandidate(bbox: .zero, confidence: 0.95, anchor: .bottomCenter, rationale: ""),
                PlacementCandidate(bbox: .zero, confidence: 0.8,  anchor: .middleLeft, rationale: "")
            ],
            modelConfidence: 0.95,
            usedFallback: false,
            inferredAt: .now
        )
        XCTAssertEqual(result.best?.confidence, 0.95, accuracy: 0.001)
        XCTAssertEqual(result.best?.anchor, .bottomCenter)
    }

    func testPlacementCandidateCodableRoundTrip() throws {
        let candidate = PlacementCandidate(
            bbox: CGRect(x: 0.1, y: 0.8, width: 0.8, height: 0.1),
            confidence: 0.92,
            anchor: .bottomCenter,
            rationale: "safe zone"
        )
        let data = try JSONEncoder().encode(candidate)
        let decoded = try JSONDecoder().decode(PlacementCandidate.self, from: data)
        XCTAssertEqual(decoded.confidence, candidate.confidence, accuracy: 0.001)
        XCTAssertEqual(decoded.anchor,     candidate.anchor)
        XCTAssertEqual(decoded.bbox.origin.x, candidate.bbox.origin.x, accuracy: 0.001)
    }
}

// MARK: - PlacementEngine Tests

final class PlacementEngineTests: XCTestCase {

    private func makeSegment(start: TimeInterval, end: TimeInterval, anchor: CGPoint) -> SubtitleSegment {
        var seg = SubtitleSegment(index: 1, start: start, end: end, text: "Test")
        seg.placement = PlacementResult(
            segmentID: seg.id,
            candidates: [
                PlacementCandidate(
                    bbox: CGRect(x: anchor.x - 0.25, y: anchor.y - 0.05, width: 0.5, height: 0.1),
                    confidence: 0.9,
                    anchor: .bottomCenter,
                    rationale: "test"
                )
            ],
            modelConfidence: 0.9,
            usedFallback: false,
            inferredAt: .now
        )
        seg.inferenceStatus = .completed
        return seg
    }

    func testCollisionAvoidanceSeparatesOverlappingSegments() {
        let config = PlacementEngineConfig.default
        // Two segments that overlap in time and at the same vertical position
        let seg1 = makeSegment(start: 0, end: 5, anchor: CGPoint(x: 0.5, y: 0.85))
        let seg2 = makeSegment(start: 2, end: 7, anchor: CGPoint(x: 0.5, y: 0.85))

        let result = PlacementEngine.resolveCollisions(in: [seg1, seg2], config: config)
        let y1 = result[0].effectiveAnchor().y
        let y2 = result[1].effectiveAnchor().y
        XCTAssertGreaterThan(abs(y1 - y2), config.minVerticalGap / 2,
                             "Collision not resolved: \(y1) vs \(y2)")
    }

    func testSafeZoneClampingKeepsWithinBounds() {
        let config = PlacementEngineConfig(
            marginFraction: 0.05,
            smoothingWindowSeconds: 1,
            minVerticalGap: 0.04,
            snapThreshold: 0.35
        )
        var seg = makeSegment(start: 0, end: 3, anchor: CGPoint(x: 0.5, y: 0.02)) // near top edge
        seg.placement?.candidates[0].bbox = CGRect(x: 0.0, y: -0.05, width: 0.5, height: 0.1)

        let result = PlacementEngine.clampToSafeZone(in: [seg], config: config)
        let bbox = result[0].placement?.candidates[0].bbox ?? .zero
        XCTAssertGreaterThanOrEqual(bbox.origin.y, 0,
                                    "Bbox clipped above safe zone: y=\(bbox.origin.y)")
    }

    func testTemporalSmoothingDoesNotSnapDistantAnchors() {
        let config = PlacementEngineConfig.default
        // Two segments far apart in anchor position
        let seg1 = makeSegment(start: 0, end: 2, anchor: CGPoint(x: 0.5, y: 0.1))  // top
        let seg2 = makeSegment(start: 1, end: 3, anchor: CGPoint(x: 0.5, y: 0.85)) // bottom

        let before = seg2.effectiveAnchor()
        let result = PlacementEngine.applyTemporalSmoothing(to: [seg1, seg2], config: config)
        let after  = result[1].effectiveAnchor()

        // Large jump → should not blend (exceeds snap threshold)
        XCTAssertEqual(before.y, after.y, accuracy: 0.01,
                       "Should not smooth across snap threshold")
    }
}

// MARK: - Prompt config tests

final class PromptConfigTests: XCTestCase {

    func testBuildPromptInjectsValues() {
        let config = PlacementPromptConfig.default
        let prompt = config.buildPrompt(subtitleText: "Hello World", timestampMs: 2500)
        XCTAssertTrue(prompt.contains("Hello World"))
        XCTAssertTrue(prompt.contains("2500"))
    }
}

// MARK: - Test helpers

private func writeTempFile(_ content: String, ext: String) -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString)
        .appendingPathExtension(ext)
    try? content.write(to: url, atomically: true, encoding: .utf8)
    return url
}
