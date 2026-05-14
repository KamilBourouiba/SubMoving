// SubtitleParser.swift
// SubtitlesMovingApp
//
// Parses SRT and WebVTT subtitle files into an array of SubtitleSegment.
// Pure Swift, no dependencies.

import Foundation

// MARK: - Errors

enum SubtitleParseError: LocalizedError {
    case unsupportedFormat(String)
    case malformedTimecode(String)
    case emptyFile
    case ioError(Error)

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let ext): return "Format de sous-titres non supporté : .\(ext)"
        case .malformedTimecode(let raw): return "Code temporel invalide : \"\(raw)\""
        case .emptyFile:                  return "Le fichier de sous-titres est vide."
        case .ioError(let err):           return "Erreur de lecture : \(err.localizedDescription)"
        }
    }
}

// MARK: - Parser entry point

enum SubtitleParser {

    /// Parse a subtitle file at `url`. Detects SRT vs VTT from extension.
    static func parse(url: URL) async throws -> [SubtitleSegment] {
        let ext = url.pathExtension.lowercased()
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw SubtitleParseError.ioError(error)
        }
        guard let text = String(data: data, encoding: .utf8)
                      ?? String(data: data, encoding: .isoLatin1) else {
            throw SubtitleParseError.emptyFile
        }
        switch ext {
        case "srt": return try parseSRT(text)
        case "vtt": return try parseVTT(text)
        default:    throw SubtitleParseError.unsupportedFormat(ext)
        }
    }
}

// MARK: - SRT parser

private extension SubtitleParser {

    static func parseSRT(_ raw: String) throws -> [SubtitleSegment] {
        let normalised = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let blocks = normalised.components(separatedBy: "\n\n")
        var segments: [SubtitleSegment] = []

        for block in blocks {
            let lines = block.components(separatedBy: "\n").filter { !$0.isEmpty }
            guard lines.count >= 3 else { continue }

            // Line 0: index (may be missing in some non-standard SRT files)
            var lineOffset = 0
            var index = segments.count + 1
            if let idx = Int(lines[0].trimmingCharacters(in: .whitespaces)) {
                index = idx
                lineOffset = 1
            }

            // Line 1 (or 0): timecode "00:00:01,000 --> 00:00:04,500"
            guard lines.count > lineOffset else { continue }
            let timecodeLine = lines[lineOffset]
            let times = try parseTimecodeRange(timecodeLine, separator: "-->")

            // Remaining lines: text
            let text = lines[(lineOffset + 1)...].joined(separator: "\n")
            guard !text.isEmpty else { continue }

            segments.append(SubtitleSegment(
                index: index,
                start: times.start,
                end: times.end,
                text: stripHTML(text)
            ))
        }

        if segments.isEmpty { throw SubtitleParseError.emptyFile }
        return segments.sorted { $0.startTime < $1.startTime }
    }
}

// MARK: - WebVTT parser

private extension SubtitleParser {

    static func parseVTT(_ raw: String) throws -> [SubtitleSegment] {
        let normalised = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        // Remove the WEBVTT header
        var lines = normalised.components(separatedBy: "\n")
        if let first = lines.first, first.hasPrefix("WEBVTT") {
            lines.removeFirst()
        }

        // Re-join and split into blocks
        let body = lines.joined(separator: "\n")
        let blocks = body.components(separatedBy: "\n\n")
        var segments: [SubtitleSegment] = []

        for block in blocks {
            let blockLines = block
                .components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard !blockLines.isEmpty else { continue }

            // Skip NOTE and STYLE blocks
            if blockLines[0].hasPrefix("NOTE") || blockLines[0].hasPrefix("STYLE") { continue }

            // Optional cue identifier line (no "-->" in it)
            var startLine = 0
            if !blockLines[0].contains("-->") { startLine = 1 }
            guard blockLines.count > startLine else { continue }

            let timecodeLine = blockLines[startLine]
            guard timecodeLine.contains("-->") else { continue }

            let times: (start: TimeInterval, end: TimeInterval)
            do {
                times = try parseTimecodeRange(timecodeLine, separator: "-->")
            } catch {
                continue  // Skip malformed cues rather than aborting
            }

            let text = blockLines[(startLine + 1)...].joined(separator: "\n")
            guard !text.isEmpty else { continue }

            segments.append(SubtitleSegment(
                index: segments.count + 1,
                start: times.start,
                end: times.end,
                text: stripHTML(text)
            ))
        }

        if segments.isEmpty { throw SubtitleParseError.emptyFile }
        return segments.sorted { $0.startTime < $1.startTime }
    }
}

// MARK: - Shared helpers

private extension SubtitleParser {

    /// Parses "HH:MM:SS,mmm --> HH:MM:SS,mmm" (SRT) or "HH:MM:SS.mmm --> …" (VTT).
    /// Also handles "MM:SS,mmm" short form.
    static func parseTimecodeRange(
        _ line: String,
        separator: String
    ) throws -> (start: TimeInterval, end: TimeInterval) {
        let parts = line.components(separatedBy: separator)
        guard parts.count >= 2 else {
            throw SubtitleParseError.malformedTimecode(line)
        }
        let rawStart = parts[0].trimmingCharacters(in: .whitespaces)
        // VTT may append position/align settings after the end time
        let rawEnd = parts[1].trimmingCharacters(in: .whitespaces)
            .components(separatedBy: " ").first ?? parts[1].trimmingCharacters(in: .whitespaces)

        return (
            try parseTimecode(rawStart),
            try parseTimecode(rawEnd)
        )
    }

    static func parseTimecode(_ raw: String) throws -> TimeInterval {
        // Normalise comma to dot for milliseconds
        let s = raw.replacingOccurrences(of: ",", with: ".")
        let components = s.components(separatedBy: ":")
        switch components.count {
        case 3:
            guard let h = Double(components[0]),
                  let m = Double(components[1]),
                  let sec = Double(components[2]) else {
                throw SubtitleParseError.malformedTimecode(raw)
            }
            return h * 3600 + m * 60 + sec
        case 2:
            guard let m = Double(components[0]),
                  let sec = Double(components[1]) else {
                throw SubtitleParseError.malformedTimecode(raw)
            }
            return m * 60 + sec
        default:
            throw SubtitleParseError.malformedTimecode(raw)
        }
    }

    /// Strips HTML/VTT tags from subtitle text.
    static func stripHTML(_ text: String) -> String {
        var result = text
        // Remove tags like <b>, <i>, <c.colour>, <00:00:00.000>
        result = result.replacingOccurrences(
            of: "<[^>]+>",
            with: "",
            options: .regularExpression)
        // Decode common HTML entities
        result = result
            .replacingOccurrences(of: "&amp;",  with: "&")
            .replacingOccurrences(of: "&lt;",   with: "<")
            .replacingOccurrences(of: "&gt;",   with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&#39;",  with: "'")
            .replacingOccurrences(of: "&quot;", with: "\"")
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
