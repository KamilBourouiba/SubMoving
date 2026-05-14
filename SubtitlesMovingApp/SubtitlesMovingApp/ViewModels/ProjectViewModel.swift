// ProjectViewModel.swift
// SubtitlesMovingApp
//
// Main ViewModel that coordinates the entire workflow:
// import → parse → inference → smooth → export.
// Uses @Observable (Swift 5.9 Observation framework) + Swift concurrency.

import AVFoundation
import Combine
import CoreGraphics
import Foundation
import SwiftUI

@MainActor
@Observable
final class ProjectViewModel {

    // MARK: Project state

    var project = Project()

    // MARK: UI state

    var currentTime: TimeInterval = 0
    var isPlaying: Bool = false
    var isInferenceRunning: Bool = false
    var exportProgress: ExportProgress = .init(fraction: 0, status: "")
    var isExporting: Bool = false

    // MARK: Alerts / errors

    var alertItem: AlertItem?
    var importError: String?

    // MARK: Undo stack

    private var undoHistory: [[SubtitleSegment]] = []
    private let maxUndoHistory = 20

    // MARK: Services

    let inferenceService   = FastVLMInferenceService()
    let frameExtractor     = FrameExtractor()
    let cache              = InferenceCache()
    let compositor         = VideoCompositor()

    private var inferenceTask: Task<Void, Never>?

    // MARK: Computed

    var activeSegments: [SubtitleSegment] {
        project.segments.filter {
            $0.startTime <= currentTime && $0.endTime > currentTime
        }
    }

    var selectedSegment: SubtitleSegment? {
        activeSegments.first
    }

    var canExport: Bool {
        project.videoURL != nil && !project.segments.isEmpty
    }

    var hasVideo: Bool { project.videoURL != nil }
    var hasSubtitles: Bool { !project.segments.isEmpty }

    // MARK: - Import

    /// Handles a dropped or file-picker URL. Detects video vs subtitle automatically.
    func importFile(url: URL) async {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "srt", "vtt":
            await importSubtitles(url: url)
        case "mp4", "mov", "m4v", "mkv", "avi":
            await importVideo(url: url)
        default:
            alertItem = AlertItem(
                title: "Unsupported format",
                message: "File \"\(url.lastPathComponent)\" is not supported. Use MP4/MOV for video and SRT/VTT for subtitles."
            )
        }
    }

    func importVideo(url: URL) async {
        project.videoURL = url
        project.name = url.deletingPathExtension().lastPathComponent
        do {
            try await frameExtractor.load(url: url)
        } catch {
            alertItem = AlertItem(title: "Video error", message: error.localizedDescription)
        }
    }

    func importSubtitles(url: URL) async {
        do {
            let parsed = try await SubtitleParser.parse(url: url)
            saveUndoState()
            project.subtitleURL = url
            project.segments = parsed
            // Reset all inference state
            for i in project.segments.indices {
                project.segments[i].inferenceStatus = .pending
                project.segments[i].placement = nil
            }
        } catch {
            alertItem = AlertItem(title: "Parsing error", message: error.localizedDescription)
        }
    }

    // MARK: - Inference pipeline

    /// Starts the FastVLM placement inference for all pending segments.
    /// Live-updating log forwarded from the inference actor.
    var inferenceLog: [InferenceLogEntry] { get async { await inferenceService.inferenceLog } }

    func startInference() {
        guard let videoURL = project.videoURL else {
            alertItem = AlertItem(title: "No video", message: "Import a video first.")
            return
        }
        guard !project.segments.isEmpty else { return }

        inferenceTask?.cancel()
        isInferenceRunning = true
        Task { await inferenceService.clearLog() }

        inferenceTask = Task { [weak self] in
            guard let self else { return }
            let pendingSegments = self.project.pendingSegments

            await self.inferenceService.processBatch(
                segments: pendingSegments,
                videoURL: videoURL,
                extractor: self.frameExtractor,
                cache: self.cache,
                batchSize: 2
            ) { [weak self] segmentID, result in
                guard let self else { return }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.applyPlacementResult(result, for: segmentID)
                }
            }

            await MainActor.run { [weak self] in
                guard let self else { return }
                self.applyTemporalSmoothing()
                self.isInferenceRunning = false
            }
        }
    }

    func cancelInference() {
        inferenceTask?.cancel()
        inferenceTask = nil
        isInferenceRunning = false
    }

    /// Applies a FastVLM result to the matching segment in the project.
    private func applyPlacementResult(_ result: PlacementResult, for segmentID: UUID) {
        guard let idx = project.segments.firstIndex(where: { $0.id == segmentID }) else { return }
        project.segments[idx].placement = result
        project.segments[idx].inferenceStatus = result.usedFallback ? .skipped : .completed
        project.modifiedAt = .now
    }

    /// Applies temporal smoothing + collision avoidance to all processed segments.
    func applyTemporalSmoothing() {
        project.segments = PlacementEngine.process(
            segments: project.segments,
            config: PlacementEngineConfig.default
        )
    }

    // MARK: - Manual placement overrides

    /// User drags a subtitle in the preview — stores the full normalised bbox.
    func moveSubtitle(id: UUID, to bbox: CGRect) {
        guard let idx = project.segments.firstIndex(where: { $0.id == id }) else { return }
        saveUndoState()
        project.segments[idx].isPlacementPinned = true
        project.segments[idx].pinnedBBox        = bbox
        project.segments[idx].pinnedPosition    = CGPoint(x: bbox.midX, y: bbox.midY)
        project.modifiedAt = .now
    }

    /// Directly sets the normalised bbox for a segment (e.g. from coordinate editor).
    func setSubtitleBBox(id: UUID, bbox: CGRect) {
        guard let idx = project.segments.firstIndex(where: { $0.id == id }) else { return }
        saveUndoState()
        project.segments[idx].isPlacementPinned = true
        project.segments[idx].pinnedBBox        = bbox
        project.segments[idx].pinnedPosition    = CGPoint(x: bbox.midX, y: bbox.midY)
        project.modifiedAt = .now
    }

    /// Legacy point-based pin (kept for callers that only have a centre point).
    func pinSubtitle(id: UUID, at normalizedPoint: CGPoint) {
        guard let idx = project.segments.firstIndex(where: { $0.id == id }) else { return }
        saveUndoState()
        project.segments[idx].isPlacementPinned = true
        project.segments[idx].pinnedPosition    = normalizedPoint
        project.segments[idx].pinnedBBox        = nil   // will be reconstructed via effectiveBBox
        project.modifiedAt = .now
    }

    /// Releases a user pin, reverting to auto-placement.
    func unpinSubtitle(id: UUID) {
        guard let idx = project.segments.firstIndex(where: { $0.id == id }) else { return }
        saveUndoState()
        project.segments[idx].isPlacementPinned = false
        project.segments[idx].pinnedBBox        = nil
        project.segments[idx].pinnedPosition    = nil
        project.modifiedAt = .now
    }

    /// Toggles automatic placement for a specific segment.
    func toggleAutoPlacement(for id: UUID) {
        guard let idx = project.segments.firstIndex(where: { $0.id == id }) else { return }
        saveUndoState()
        project.segments[idx].autoPlacementEnabled.toggle()
        project.modifiedAt = .now
    }

    // MARK: - Export

    func export(to outputURL: URL) async {
        guard let videoURL = project.videoURL else { return }
        isExporting = true
        exportProgress = ExportProgress(fraction: 0, status: "Preparing…")

        do {
            try await compositor.export(
                videoURL: videoURL,
                segments: project.segments,
                style: project.style,
                preset: project.exportPreset,
                outputURL: outputURL
            ) { [weak self] progress in
                Task { @MainActor [weak self] in
                    self?.exportProgress = progress
                }
            }
        } catch {
            alertItem = AlertItem(title: "Export error", message: error.localizedDescription)
        }
        isExporting = false
    }

    // MARK: - Undo

    func saveUndoState() {
        undoHistory.append(project.segments)
        if undoHistory.count > maxUndoHistory {
            undoHistory.removeFirst()
        }
    }

    func undo() {
        guard let previous = undoHistory.popLast() else { return }
        project.segments = previous
    }

    var canUndo: Bool { !undoHistory.isEmpty }

    // MARK: - Style

    func updateStyle(_ style: SubtitleStyle) {
        saveUndoState()
        project.style = style
    }
}

// MARK: - Alert helper

struct AlertItem: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}
