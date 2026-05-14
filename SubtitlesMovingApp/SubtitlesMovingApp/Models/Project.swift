// Project.swift
// SubtitlesMovingApp
//
// Top-level project state that is serialised to disk for persistence.

import AVFoundation
import CoreGraphics
import Foundation

/// The complete state of one subtitle-placement project.
// @Observable generates mutable backing stores (_id, _name, …) which are
// incompatible with the strict Sendable requirement.  We gate all mutation
// behind MainActor in the view-model layer, so @unchecked is safe here.
@Observable
final class Project: Codable, @unchecked Sendable {

    // MARK: Metadata

    var id: UUID
    var name: String
    var createdAt: Date
    var modifiedAt: Date

    // MARK: Source files

    var videoURL: URL?
    var subtitleURL: URL?

    // MARK: Content

    var segments: [SubtitleSegment]
    var style: SubtitleStyle
    var promptConfig: PlacementPromptConfig

    // MARK: Export settings

    var exportPreset: ExportPreset

    // MARK: Processing stats

    var totalInferenceCallsMade: Int
    var totalInferenceCallsCached: Int
    var inferenceErrorCount: Int

    // MARK: Codable
    // @Observable wraps every stored property in a backing store named `_x`.
    // Without explicit CodingKeys the synthesised Codable tries to encode those
    // backing stores (which carry initial values and therefore cannot be
    // decoded).  Providing CodingKeys forces the synthesiser to use the *public*
    // property names instead.

    enum CodingKeys: String, CodingKey {
        case id, name, createdAt, modifiedAt
        case videoURL, subtitleURL
        case segments, style, promptConfig, exportPreset
        case totalInferenceCallsMade, totalInferenceCallsCached, inferenceErrorCount
    }

    required init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id                         = try c.decode(UUID.self,                   forKey: .id)
        name                       = try c.decode(String.self,                 forKey: .name)
        createdAt                  = try c.decode(Date.self,                   forKey: .createdAt)
        modifiedAt                 = try c.decode(Date.self,                   forKey: .modifiedAt)
        videoURL                   = try c.decodeIfPresent(URL.self,           forKey: .videoURL)
        subtitleURL                = try c.decodeIfPresent(URL.self,           forKey: .subtitleURL)
        segments                   = try c.decode([SubtitleSegment].self,      forKey: .segments)
        style                      = try c.decode(SubtitleStyle.self,          forKey: .style)
        promptConfig               = try c.decode(PlacementPromptConfig.self,  forKey: .promptConfig)
        exportPreset               = try c.decode(ExportPreset.self,           forKey: .exportPreset)
        totalInferenceCallsMade    = try c.decode(Int.self, forKey: .totalInferenceCallsMade)
        totalInferenceCallsCached  = try c.decode(Int.self, forKey: .totalInferenceCallsCached)
        inferenceErrorCount        = try c.decode(Int.self, forKey: .inferenceErrorCount)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id,                        forKey: .id)
        try c.encode(name,                      forKey: .name)
        try c.encode(createdAt,                 forKey: .createdAt)
        try c.encode(modifiedAt,                forKey: .modifiedAt)
        try c.encodeIfPresent(videoURL,         forKey: .videoURL)
        try c.encodeIfPresent(subtitleURL,      forKey: .subtitleURL)
        try c.encode(segments,                  forKey: .segments)
        try c.encode(style,                     forKey: .style)
        try c.encode(promptConfig,              forKey: .promptConfig)
        try c.encode(exportPreset,              forKey: .exportPreset)
        try c.encode(totalInferenceCallsMade,   forKey: .totalInferenceCallsMade)
        try c.encode(totalInferenceCallsCached, forKey: .totalInferenceCallsCached)
        try c.encode(inferenceErrorCount,       forKey: .inferenceErrorCount)
    }

    // MARK: Init

    init(name: String = "New project") {
        self.id = UUID()
        self.name = name
        self.createdAt = .now
        self.modifiedAt = .now
        self.videoURL = nil
        self.subtitleURL = nil
        self.segments = []
        self.style = .default
        self.promptConfig = .default
        self.exportPreset = .h264_1080p
        self.totalInferenceCallsMade = 0
        self.totalInferenceCallsCached = 0
        self.inferenceErrorCount = 0
    }

    // MARK: Computed helpers

    var pendingSegments: [SubtitleSegment] {
        segments.filter { $0.inferenceStatus == .pending }
    }

    var completedSegments: [SubtitleSegment] {
        segments.filter { $0.inferenceStatus == .completed }
    }

    var progressFraction: Double {
        guard !segments.isEmpty else { return 0 }
        let done = segments.filter {
            $0.inferenceStatus == .completed || $0.inferenceStatus == .skipped
        }.count
        return Double(done) / Double(segments.count)
    }

    var isReadyToExport: Bool {
        videoURL != nil && !segments.isEmpty && progressFraction >= 1.0
    }
}

// MARK: - Export preset

enum ExportPreset: String, Codable, CaseIterable, Sendable {
    case h264_720p  = "H.264 720p"
    case h264_1080p = "H.264 1080p"
    case h264_4K    = "H.264 4K"
    case hevc_1080p = "HEVC 1080p"
    case hevc_4K    = "HEVC 4K"
    case prores422  = "ProRes 422"

    var avPreset: String {
        switch self {
        case .h264_720p:  return AVAssetExportPreset1280x720
        case .h264_1080p: return AVAssetExportPreset1920x1080
        case .h264_4K:    return AVAssetExportPreset3840x2160
        case .hevc_1080p: return AVAssetExportPresetHEVC1920x1080
        case .hevc_4K:    return AVAssetExportPresetHEVC3840x2160
        case .prores422:  return AVAssetExportPresetHighestQuality
        }
    }

    var fileExtension: String {
        switch self {
        case .prores422: return "mov"
        default:         return "mp4"
        }
    }
}
