// VideoCompositor.swift
// SubtitlesMovingApp
//
// Composites subtitle overlays onto a video using AVFoundation and CoreGraphics,
// then exports the result via AVAssetExportSession.
//
// Architecture:
//   1. AVVideoComposition with a custom AVVideoCompositing instruction per subtitle window
//   2. For each subtitle visible at a given composition time, a CoreGraphics frame
//      renders styled text at the FastVLM-determined position.
//   3. Export via AVAssetExportSession with the chosen preset.

import AppKit
import AVFoundation
import CoreGraphics
import CoreImage
import CoreText
import Foundation

// MARK: - Export progress

struct ExportProgress: Sendable {
    var fraction: Float
    var status: String
}

// MARK: - Compositor

actor VideoCompositor {

    // MARK: Public entry point

    /// Exports the video with composited subtitles.
    ///
    /// - Parameters:
    ///   - videoURL:     Source video file.
    ///   - segments:     Processed subtitle segments (with placement results).
    ///   - style:        Visual style for subtitle rendering.
    ///   - preset:       AVFoundation export quality preset.
    ///   - outputURL:    Destination file. Must not already exist.
    ///   - onProgress:   Called periodically with export progress.
    func export(
        videoURL: URL,
        segments: [SubtitleSegment],
        style: SubtitleStyle,
        preset: ExportPreset,
        outputURL: URL,
        onProgress: @escaping @Sendable (ExportProgress) -> Void
    ) async throws {

        let asset = AVURLAsset(url: videoURL)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        guard let videoTrack = tracks.first else {
            throw VideoCompositorError.noVideoTrack
        }
        let duration   = try await asset.load(.duration)
        let naturalSize = try await videoTrack.load(.naturalSize)
        let transform  = try await videoTrack.load(.preferredTransform)
        let videoSize  = naturalSize.applying(transform).absoluteSize

        // Build mutable composition
        let composition = AVMutableComposition()
        guard let compVideoTrack = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else { throw VideoCompositorError.compositionFailed }

        try compVideoTrack.insertTimeRange(
            CMTimeRange(start: .zero, duration: duration),
            of: videoTrack,
            at: .zero
        )

        // Copy audio tracks
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        for audioTrack in audioTracks {
            guard let compAudioTrack = composition.addMutableTrack(
                withMediaType: .audio,
                preferredTrackID: kCMPersistentTrackID_Invalid
            ) else { continue }
            try? compAudioTrack.insertTimeRange(
                CMTimeRange(start: .zero, duration: duration),
                of: audioTrack,
                at: .zero
            )
        }

        // Build video composition with subtitle overlay
        let videoComposition = buildVideoComposition(
            for: composition,
            videoSize: videoSize,
            segments: segments,
            style: style,
            duration: duration
        )

        // Remove any pre-existing file — AVAssetExportSession refuses to overwrite.
        try? FileManager.default.removeItem(at: outputURL)

        // Configure export — do NOT set outputURL/outputFileType here when using
        // the async export(to:as:) API; it owns those properties.
        guard let exportSession = AVAssetExportSession(
            asset: composition,
            presetName: preset.avPreset
        ) else {
            throw VideoCompositorError.exportSessionFailed
        }

        exportSession.videoComposition = videoComposition
        exportSession.shouldOptimizeForNetworkUse = true

        // Progress monitoring — runs concurrently while export is in flight.
        let progressTask = Task {
            while !Task.isCancelled {
                onProgress(ExportProgress(
                    fraction: exportSession.progress,
                    status: "Exporting…"
                ))
                try? await Task.sleep(for: .milliseconds(250))
            }
        }

        // macOS 15+ async export API: sets outputURL + outputFileType internally.
        do {
            try await exportSession.export(to: outputURL, as: preset.avFileType)
        } catch {
            progressTask.cancel()
            throw error
        }

        progressTask.cancel()
        onProgress(ExportProgress(fraction: 1.0, status: "Export complete"))
    }

    // MARK: Video composition builder

    private func buildVideoComposition(
        for composition: AVComposition,
        videoSize: CGSize,
        segments: [SubtitleSegment],
        style: SubtitleStyle,
        duration: CMTime
    ) -> AVVideoComposition {

        // Use CALayer-based overlay for subtitle rendering.
        // isGeometryFlipped = true is REQUIRED on macOS: CATextLayer renders text
        // from the top-left, but the default CALayer coordinate system has the
        // origin at the bottom-left (y increases upward). Without the flip, text
        // content is drawn outside the visible area — the background rect appears
        // but the text is invisible.
        let parentLayer = CALayer()
        parentLayer.frame = CGRect(origin: .zero, size: videoSize)
        parentLayer.isGeometryFlipped = true

        let videoLayer = CALayer()
        videoLayer.frame = CGRect(origin: .zero, size: videoSize)
        parentLayer.addSublayer(videoLayer)

        // Build one CATextLayer per subtitle segment with animation timing
        for segment in segments {
            let frame = subtitleFrame(
                bbox: segment.effectiveBBox(),
                text: segment.text,
                style: style,
                videoSize: videoSize
            )

            let textLayer = makeTextLayer(
                text: segment.text,
                frame: frame,
                style: style
            )

            // Visibility via opacity animations
            let animation = buildVisibilityAnimation(
                startTime: segment.startTime,
                endTime: segment.endTime,
                duration: CMTimeGetSeconds(duration)
            )
            textLayer.add(animation, forKey: "opacity")
            textLayer.opacity = 0

            parentLayer.addSublayer(textLayer)
        }

        // AVVideoComposition(propertiesOf:) is deprecated in macOS 15.
        // Build AVMutableVideoComposition directly. AVFoundation requires at least
        // one instruction covering the full duration even when using animationTool.
        let mutableVC = AVMutableVideoComposition()
        mutableVC.renderSize = videoSize
        mutableVC.frameDuration = CMTime(value: 1, timescale: 30)

        // Passthrough instruction covering the full clip duration.
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
        if let compVideoTrack = composition.tracks(withMediaType: .video).first {
            let layerInstruction = AVMutableVideoCompositionLayerInstruction(
                assetTrack: compVideoTrack
            )
            instruction.layerInstructions = [layerInstruction]
        }
        mutableVC.instructions = [instruction]

        mutableVC.animationTool = AVVideoCompositionCoreAnimationTool(
            postProcessingAsVideoLayer: videoLayer,
            in: parentLayer
        )
        return mutableVC
    }

    // MARK: Layer factory

    /// Returns a plain CALayer whose `contents` is a pre-rendered CGImage of the
    /// subtitle pill (background + text).
    ///
    /// CATextLayer is NOT used here.  On macOS, CATextLayer is rendered by the
    /// display-server rasteriser which is unavailable in AVFoundation's offline
    /// export pipeline.  Pre-rendering to a CGImage via Core Graphics / Core Text
    /// bypasses this limitation — a CALayer with a CGImage `contents` always composites.
    ///
    /// isGeometryFlipped MUST match the parent layer (which is set to true for
    /// correct subtitle positioning).  When parent.isGeometryFlipped == true and
    /// a child's isGeometryFlipped == false, Core Animation visually flips the
    /// child's contents — causing upside-down text.  Setting isGeometryFlipped = true
    /// on the subtitle layer makes them match and prevents the extra flip.
    private func makeTextLayer(text: String, frame: CGRect, style: SubtitleStyle) -> CALayer {
        let layer = CALayer()
        layer.frame = frame
        layer.isGeometryFlipped = true   // must match parentLayer.isGeometryFlipped
        layer.contents = renderSubtitleImage(text: text, size: frame.size, style: style)
        layer.contentsGravity = .resize
        return layer
    }

    /// Renders a subtitle pill (rounded background + centred text) into a CGImage.
    private func renderSubtitleImage(text: String, size: CGSize, style: SubtitleStyle) -> CGImage? {
        let w = max(Int(size.width),  1)
        let h = max(Int(size.height), 1)

        guard let ctx = CGContext(
            data: nil, width: w, height: h,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        // ── Background rounded-rect ──────────────────────────────────────────
        let fullRect = CGRect(x: 0, y: 0, width: w, height: h)
        let bgPath   = CGPath(roundedRect: fullRect,
                              cornerWidth: style.cornerRadius,
                              cornerHeight: style.cornerRadius,
                              transform: nil)
        ctx.addPath(bgPath)
        ctx.setFillColor(resolveColor(style.backgroundColorHex, alpha: style.backgroundOpacity))
        ctx.fillPath()

        // ── Text via Core Text ───────────────────────────────────────────────
        // Do NOT flip the CTM.
        //
        // Analysis: a CGContext has origin at bottom-left, y increases upward.
        // Core Text draws glyph ascenders at y_baseline + ascent (higher CG y).
        // In the stored CGImage (row 0 = top, row h = bottom):
        //   image_row = h - cg_y
        // So ascenders land at a SMALLER row index than the baseline → they are
        // ABOVE the baseline in the image → text is right-side up. ✓
        //
        // Applying a y-flip (translateBy+scaleBy) inverts this: ascenders then
        // land at a LARGER row index → BELOW baseline → text is upside-down. ✗
        //
        // CTFramesetter fills the rect from its CG-top (y = rect.maxY) downward,
        // which maps to image rows near the TOP of the image — correct padding.

        let font      = buildCTFont(style: style)
        let textColor = resolveNSColor(style.textColorHex).cgColor

        // Build a proper CTParagraphStyle (NSParagraphStyle is not accepted here).
        // `withUnsafePointer` keeps the pointer alive for the full duration of the call,
        // satisfying the requirement that `value` outlives `CTParagraphStyleSetting.init`.
        var alignment = CTTextAlignment.center
        let ctParaStyle: CTParagraphStyle = withUnsafePointer(to: &alignment) { ptr in
            let alignSetting = CTParagraphStyleSetting(
                spec: .alignment,
                valueSize: MemoryLayout<CTTextAlignment>.size,
                value: ptr
            )
            return CTParagraphStyleCreate([alignSetting], 1)
        }

        // Apply a drop shadow on the text to match SwiftUI's .shadow(radius:x:y:)
        // CGContext y-axis goes up, so a downward screen shadow → negative y offset.
        if style.shadowRadius > 0 {
            ctx.setShadow(
                offset: CGSize(width: 1, height: -1),
                blur:   style.shadowRadius,
                color:  CGColor(red: 0, green: 0, blue: 0, alpha: 0.45)
            )
        }

        let cfAttrs: [CFString: Any] = [
            kCTFontAttributeName:            font,
            kCTForegroundColorAttributeName: textColor,
            kCTParagraphStyleAttributeName:  ctParaStyle
        ]
        let cfStr  = CFAttributedStringCreate(nil, text as CFString, cfAttrs as CFDictionary)!
        let setter = CTFramesetterCreateWithAttributedString(cfStr)

        // Text rect in standard CG coords: origin near bottom-left of context.
        // CTFramesetter starts from rect.maxY (the CG-top) and fills downward,
        // which corresponds to image rows near the top — exactly what we want.
        let textRect = CGRect(
            x: style.paddingH,
            y: style.paddingV,
            width:  CGFloat(w) - style.paddingH * 2,
            height: CGFloat(h) - style.paddingV * 2
        )
        let ctFrame = CTFramesetterCreateFrame(
            setter, CFRangeMake(0, 0),
            CGPath(rect: textRect, transform: nil), nil
        )
        CTFrameDraw(ctFrame, ctx)

        return ctx.makeImage()
    }

    private func buildCTFont(style: SubtitleStyle) -> CTFont {
        var traits: CTFontSymbolicTraits = []
        if style.isBold   { traits.insert(.traitBold) }
        if style.isItalic { traits.insert(.traitItalic) }
        let base      = CTFontDescriptorCreateWithNameAndSize(style.fontName as CFString, style.fontSize)
        let withTraits = CTFontDescriptorCreateCopyWithSymbolicTraits(base, traits, traits) ?? base
        return CTFontCreateWithFontDescriptor(withTraits, style.fontSize, nil)
    }

    private func buildVisibilityAnimation(
        startTime: TimeInterval,
        endTime: TimeInterval,
        duration: TimeInterval
    ) -> CAKeyframeAnimation {
        let anim = CAKeyframeAnimation(keyPath: "opacity")
        let fadeInStart  = max(startTime / duration - 0.001, 0)
        let fadeInEnd    = startTime / duration
        let fadeOutStart = endTime / duration
        let fadeOutEnd   = min(endTime / duration + 0.001, 1)
        anim.keyTimes = [
            0 as NSNumber,
            NSNumber(value: fadeInStart),
            NSNumber(value: fadeInEnd),
            NSNumber(value: fadeOutStart),
            NSNumber(value: fadeOutEnd),
            1 as NSNumber
        ]
        anim.values = [0, 0, 1, 1, 0, 0]
        anim.duration = duration
        anim.calculationMode = .linear
        anim.fillMode = .both
        anim.isRemovedOnCompletion = false
        anim.beginTime = AVCoreAnimationBeginTimeAtZero
        return anim
    }

    // MARK: Geometry

    /// Computes the pixel frame for a subtitle pill so it matches the SwiftUI preview bubble:
    /// the pill is content-sized (text + padding), not stretched to the bbox width.
    ///
    /// • Width  — natural single-line text width + horizontal padding, capped at 85% of
    ///            video width.  Long lines wrap and the width stays at the cap.
    /// • Height — measured with Core Text for the chosen width, so multi-line text fits.
    /// • Position — centred horizontally inside the bbox strip; centred vertically too.
    private func subtitleFrame(
        bbox: CGRect,
        text: String,
        style: SubtitleStyle,
        videoSize: CGSize
    ) -> CGRect {
        let ctFont = buildCTFont(style: style)
        let attrs: [CFString: Any] = [kCTFontAttributeName: ctFont]
        let cfStr  = CFAttributedStringCreate(nil, text as CFString, attrs as CFDictionary)!
        let setter = CTFramesetterCreateWithAttributedString(cfStr)

        // ── Step 1: natural single-line width ───────────────────────────────
        let naturalSize = CTFramesetterSuggestFrameSizeWithConstraints(
            setter, CFRangeMake(0, 0), nil,
            CGSize(width: CGFloat.greatestFiniteMagnitude,
                   height: CGFloat.greatestFiniteMagnitude), nil)

        // Cap at 85% of video width so it never spans the whole screen.
        let maxPillW = videoSize.width * 0.85
        let pillW    = min(ceil(naturalSize.width) + style.paddingH * 2, maxPillW)
        let textW    = max(pillW - style.paddingH * 2, 1)

        // ── Step 2: actual height for the chosen width (may wrap) ────────────
        let wrappedSize = CTFramesetterSuggestFrameSizeWithConstraints(
            setter, CFRangeMake(0, 0), nil,
            CGSize(width: textW, height: CGFloat.greatestFiniteMagnitude), nil)

        let pillH = ceil(wrappedSize.height) + style.paddingV * 2

        // ── Step 3: position — centred inside the bbox strip ─────────────────
        // Horizontally: centre inside the bbox region (or clamp to video bounds).
        let bboxCentreX = bbox.midX * videoSize.width
        let x = min(max(bboxCentreX - pillW / 2, 0), videoSize.width - pillW)
        // Vertically: centre inside the bbox strip.
        let centreY = bbox.midY * videoSize.height
        let y = min(max(centreY - pillH / 2, 0), videoSize.height - pillH)

        return CGRect(x: x, y: y, width: pillW, height: pillH)
    }

    // MARK: Colour helpers

    private func resolveColor(_ hex: String, alpha: CGFloat) -> CGColor {
        resolveNSColor(hex).withAlphaComponent(alpha).cgColor
    }

    private func resolveNSColor(_ hex: String) -> NSColor {
        var h = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if h.hasPrefix("#") { h.removeFirst() }
        guard h.count == 6, let v = UInt64(h, radix: 16) else { return .white }
        let r = CGFloat((v >> 16) & 0xFF) / 255
        let g = CGFloat((v >> 8)  & 0xFF) / 255
        let b = CGFloat(v & 0xFF) / 255
        return NSColor(red: r, green: g, blue: b, alpha: 1)
    }
}

// MARK: - Errors

enum VideoCompositorError: LocalizedError {
    case noVideoTrack
    case compositionFailed
    case exportSessionFailed
    case cancelled
    case unknown

    var errorDescription: String? {
        switch self {
        case .noVideoTrack:        return "No video track found."
        case .compositionFailed:   return "Failed to create composition."
        case .exportSessionFailed: return "Failed to create export session."
        case .cancelled:           return "Export cancelled."
        case .unknown:             return "Unknown export error."
        }
    }
}

// MARK: - AVExportPreset helpers

private extension ExportPreset {
    var avFileType: AVFileType {
        switch self {
        case .prores422: return .mov
        default:         return .mp4
        }
    }
}

private extension CGSize {
    var absoluteSize: CGSize {
        CGSize(width: abs(width), height: abs(height))
    }
}
