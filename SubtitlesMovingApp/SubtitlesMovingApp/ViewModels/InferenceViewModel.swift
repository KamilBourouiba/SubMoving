// InferenceViewModel.swift
// SubtitlesMovingApp
//
// ViewModel focused on FastVLM inference state, progress reporting,
// error recovery, and retry logic. Observed by the inference panel UI.

import Foundation
import SwiftUI

@MainActor
@Observable
final class InferenceViewModel {

    // MARK: Public state

    var modelStatus: ModelStatus = .notLoaded
    var progressFraction: Double = 0
    var processedCount: Int = 0
    var totalCount: Int = 0
    var currentSegmentText: String = ""
    var lastError: String?
    var retryCount: Int = 0
    var promptConfig: PlacementPromptConfig = .default

    // MARK: Types

    enum ModelStatus: Equatable {
        case notLoaded
        case loading(String)
        case ready
        case inferring
        case error(String)
    }

    // MARK: Derived

    var isRunning: Bool {
        if case .inferring = modelStatus { return true }
        return false
    }

    var statusLabel: String {
        switch modelStatus {
        case .notLoaded:          return "Model not loaded"
        case .loading(let msg):   return msg
        case .ready:              return "Ready"
        case .inferring:
            guard totalCount > 0 else { return "Inferring…" }
            return "Inferring \(processedCount) / \(totalCount)"
        case .error(let msg):     return "Error: \(msg)"
        }
    }

    var progressLabel: String {
        if totalCount > 0 {
            let pct = Int(progressFraction * 100)
            return "\(pct)%  (\(processedCount)/\(totalCount) segments)"
        }
        return ""
    }

    // MARK: Updates called by ProjectViewModel

    func reset(totalSegments: Int) {
        processedCount = 0
        totalCount = totalSegments
        progressFraction = 0
        currentSegmentText = ""
        lastError = nil
        retryCount = 0
        modelStatus = .inferring
    }

    func recordProgress(segmentText: String, usedFallback: Bool) {
        processedCount += 1
        currentSegmentText = segmentText
        progressFraction = totalCount > 0 ? Double(processedCount) / Double(totalCount) : 0
        if usedFallback {
            retryCount += 1
        }
    }

    func markComplete() {
        modelStatus = .ready
        progressFraction = 1.0
    }

    func markError(_ message: String) {
        lastError = message
        modelStatus = .error(message)
    }

    func markModelLoading(_ message: String) {
        modelStatus = .loading(message)
    }

    func markModelReady() {
        modelStatus = .ready
    }
}
