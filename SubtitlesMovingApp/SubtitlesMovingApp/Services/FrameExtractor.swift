// FrameExtractor.swift
// SubtitlesMovingApp
//
// Extracts representative video frames at requested timestamps using AVFoundation.
// Runs on a background actor to keep the main thread free.

import AVFoundation
import CoreGraphics
import CoreImage
import Foundation

// MARK: - Errors

enum FrameExtractionError: LocalizedError {
    case unreadableAsset(URL)
    case noVideoTrack
    case generatorFailed(Error)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .unreadableAsset(let url): return "Impossible de lire la vidéo : \(url.lastPathComponent)"
        case .noVideoTrack:             return "La vidéo ne contient aucune piste vidéo."
        case .generatorFailed(let e):   return "Erreur d'extraction : \(e.localizedDescription)"
        case .cancelled:                return "Extraction annulée."
        }
    }
}

// MARK: - Frame extractor

/// Extracts CIImages from a video asset at specific timestamps.
/// Backed by a serial background actor to avoid concurrent AVAssetImageGenerator access.
actor FrameExtractor {

    private var generator: AVAssetImageGenerator?
    private var asset: AVAsset?

    // MARK: Setup

    /// Prepare the extractor for a given video URL. Must be called before `frame(at:)`.
    func load(url: URL) async throws {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard !tracks.isEmpty else { throw FrameExtractionError.noVideoTrack }

        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
        gen.requestedTimeToleranceAfter  = CMTime(seconds: 0.5, preferredTimescale: 600)
        gen.maximumSize = CGSize(width: 768, height: 768)   // cap resolution for inference

        self.asset = asset
        self.generator = gen
    }

    // MARK: Single frame

    /// Returns the CIImage closest to `time` (seconds).
    func frame(at time: TimeInterval) async throws -> CIImage {
        guard let gen = generator else {
            throw FrameExtractionError.unreadableAsset(URL(fileURLWithPath: ""))
        }
        let cmTime = CMTime(seconds: time, preferredTimescale: 600)
        do {
            let (cgImage, _) = try await gen.image(at: cmTime)
            return CIImage(cgImage: cgImage)
        } catch {
            let avErr = error as? AVError
            if avErr?.code == .fileFailedToParse || (error as NSError).code == AVError.Code.operationCancelled.rawValue {
                throw FrameExtractionError.cancelled
            }
            throw FrameExtractionError.generatorFailed(error)
        }
    }

    // MARK: Batch extraction

    /// Extracts frames for all timestamps in `times`, yielding (index, CIImage) pairs
    /// through an AsyncStream. The stream ends when all frames are produced or cancelled.
    func frames(at times: [TimeInterval]) -> AsyncStream<(Int, CIImage)> {
        guard let gen = generator else {
            return AsyncStream { $0.finish() }
        }
        let cmTimes = times.map {
            NSValue(time: CMTime(seconds: $0, preferredTimescale: 600))
        }
        return AsyncStream { continuation in
            var idx = 0
            gen.generateCGImagesAsynchronously(forTimes: cmTimes) { _, cgImage, _, result, _ in
                defer { idx += 1 }
                guard result == .succeeded, let cg = cgImage else { return }
                continuation.yield((idx, CIImage(cgImage: cg)))
                if idx == times.count - 1 { continuation.finish() }
            }
        }
    }

    // MARK: Video metadata

    /// Returns the total duration of the loaded asset in seconds.
    func duration() async -> TimeInterval {
        guard let asset else { return 0 }
        let dur = try? await asset.load(.duration)
        return dur?.seconds ?? 0
    }

    /// Returns the natural video size (width × height) of the first video track.
    func naturalSize() async -> CGSize {
        guard let asset else { return .zero }
        guard let track = try? await asset.loadTracks(withMediaType: .video).first else { return .zero }
        let size = try? await track.load(.naturalSize)
        let transform = try? await track.load(.preferredTransform)
        if let size, let transform {
            let transformed = size.applying(transform)
            return CGSize(width: abs(transformed.width), height: abs(transformed.height))
        }
        return size ?? .zero
    }

    // MARK: Frame sampling strategy

    /// Returns a list of timestamps at which to sample for subtitle `segment`,
    /// using a reduced set of sample points to minimise inference calls.
    ///
    /// Strategy: sample at segment mid-time plus, for longer segments,
    /// additional points spaced by `intervalSeconds`.
    static func sampleTimestamps(
        for segment: SubtitleSegment,
        intervalSeconds: TimeInterval = 2.0
    ) -> [TimeInterval] {
        var timestamps: [TimeInterval] = [segment.midTime]
        guard segment.duration > intervalSeconds * 2 else { return timestamps }
        var t = segment.startTime + intervalSeconds
        while t < segment.endTime - intervalSeconds {
            timestamps.append(t)
            t += intervalSeconds
        }
        return timestamps.sorted()
    }
}
