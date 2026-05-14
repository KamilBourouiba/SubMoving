// FastVLMInferenceService.swift
// SubtitlesMovingApp
//
// Wraps FastVLM inference (sources embedded in FastVLMCore/).
// No external FastVLM.framework needed — the Swift source files are
// compiled directly into this target.
//
// Model loading priority:
//   1. Bundle.main (model folder added to Copy Bundle Resources in Xcode)
//   2. Sibling path in the source tree (development without bundling)

import CoreImage
import Foundation
import MLX
import MLXLMCommon
import MLXRandom
import MLXVLM

// MARK: - Inference log entry

struct InferenceLogEntry: Identifiable, Sendable {
    let id        = UUID()
    let segmentIndex: Int
    let segmentText:  String
    let rawOutput:    String
    let parsed:       Bool      // false = fallback was used
    let timestamp:    Date
}

// MARK: - Errors

enum InferenceServiceError: LocalizedError {
    case modelNotLoaded
    case modelDirectoryNotFound
    case responseParsingFailed(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .modelNotLoaded:           return "FastVLM model is not loaded."
        case .modelDirectoryNotFound:   return "Model directory not found. See README.md."
        case .responseParsingFailed(let r): return "Failed to parse JSON response: \(r)"
        case .cancelled:                return "Inference cancelled."
        }
    }
}

// MARK: - Load state

private enum LoadState {
    case idle
    case loading
    case loaded(ModelContainer)
    case failed(Error)
}

// MARK: - Service

actor FastVLMInferenceService {

    // MARK: State

    private var loadState: LoadState = .idle
    var promptConfig: PlacementPromptConfig = .default
    private let generateParameters = GenerateParameters(temperature: 0.0)

    /// Chronological log of raw model outputs, one entry per processed segment.
    private(set) var inferenceLog: [InferenceLogEntry] = []

    func clearLog() { inferenceLog.removeAll() }

    // MARK: Model configuration

    /// Resolves the FastVLM model directory from the app bundle.
    /// The `model` folder is included in Copy Bundle Resources and copied
    /// alongside the app at build time (folder reference in project.pbxproj).
    private static var modelDirectory: URL {
        get throws {
            // The model folder is bundled as a folder reference named "model".
            // Its files (config.json, model.safetensors, fastvithd.mlpackage, …)
            // are accessible via Bundle.main.resourceURL/model/.
            if let resourceURL = Bundle.main.resourceURL {
                let candidate = resourceURL.appendingPathComponent("model", isDirectory: true)
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDir),
                   isDir.boolValue {
                    return candidate
                }
            }
            // config.json at top level (some Xcode configurations flatten resources)
            if let configURL = Bundle.main.url(forResource: "config", withExtension: "json") {
                return configURL.deletingLastPathComponent()
            }
            throw InferenceServiceError.modelDirectoryNotFound
        }
    }

    private static var modelConfiguration: ModelConfiguration {
        get throws {
            let dir = try modelDirectory
            return ModelConfiguration(directory: dir)
        }
    }

    // MARK: Model loading

    func ensureLoaded() async throws -> ModelContainer {
        switch loadState {
        case .loaded(let container):
            return container
        case .loading:
            while case .loading = loadState {
                try await Task.sleep(for: .milliseconds(100))
            }
            return try await ensureLoaded()
        case .failed(let error):
            throw error
        case .idle:
            loadState = .loading
            do {
                // Register FastVLM types with the shared factory.
                // FastVLM class is in FastVLMCore/FastVLM.swift (same module).
                FastVLM.register(modelFactory: VLMModelFactory.shared)
                MLX.Memory.cacheLimit = 32 * 1024 * 1024

                let config = try Self.modelConfiguration
                let container = try await VLMModelFactory.shared.loadContainer(
                    configuration: config
                ) { _ in }

                loadState = .loaded(container)
                return container
            } catch {
                loadState = .failed(error)
                throw error
            }
        }
    }

    // MARK: Placement inference

    func requestPlacement(
        frame: CIImage,
        segment: SubtitleSegment,
        videoURL: URL,
        cache: InferenceCache? = nil
    ) async throws -> PlacementResult {
        let prompt = promptConfig.buildPrompt(
            subtitleText: segment.text,
            timestampMs: Int(segment.midTime * 1000)
        )
        let cacheKey = InferenceCacheKey.make(
            videoURL: videoURL,
            segment: segment,
            prompt: prompt
        )

        if let cached = await cache?.get(key: cacheKey) {
            return cached
        }

        guard !Task.isCancelled else { throw InferenceServiceError.cancelled }

        // Build UserInput — identical pattern to the FastVLM reference app's
        // ContentView.processSingleFrame(_:) and analyzeVideoFrames(_:)
        let userInput = UserInput(
            prompt: .text(promptConfig.systemPrompt + "\n\n" + prompt),
            images: [.ciImage(frame)]
        )

        let container = try await ensureLoaded()
        MLXRandom.seed(UInt64(Date.timeIntervalSinceReferenceDate * 1000))

        // Capture actor-isolated values before entering the non-isolated perform closure.
        let maxTok = promptConfig.maxTokens
        let params = generateParameters

        let generateResult = try await container.perform { context in
            let input = try await context.processor.prepare(input: userInput)
            return try MLXLMCommon.generate(
                input: input,
                parameters: params,
                context: context
            ) { tokens in
                if Task.isCancelled { return .stop }
                return tokens.count >= maxTok ? .stop : .more
            }
        }

        guard !Task.isCancelled else { throw InferenceServiceError.cancelled }

        let fullOutput = generateResult.output.trimmingCharacters(in: .whitespacesAndNewlines)
        let result = parsePlacementResponse(fullOutput, segmentID: segment.id)

        inferenceLog.append(InferenceLogEntry(
            segmentIndex: segment.index,
            segmentText:  segment.text,
            rawOutput:    fullOutput,
            parsed:       !result.usedFallback,
            timestamp:    .now
        ))

        await cache?.set(result, key: cacheKey)
        return result
    }

    // MARK: Batch processing

    func processBatch(
        segments: [SubtitleSegment],
        videoURL: URL,
        extractor: FrameExtractor,
        cache: InferenceCache,
        batchSize: Int = 2,
        onProgress: @escaping @Sendable (UUID, PlacementResult) -> Void
    ) async {
        await withTaskGroup(of: Void.self) { group in
            var inFlight = 0
            for segment in segments {
                while inFlight >= batchSize {
                    await group.next()
                    inFlight -= 1
                }
                inFlight += 1
                group.addTask { [weak self] in
                    guard let self else { return }
                    do {
                        let timestamps = FrameExtractor.sampleTimestamps(for: segment)
                        let frame = try await extractor.frame(at: timestamps[0])
                        let result = try await self.requestPlacement(
                            frame: frame, segment: segment,
                            videoURL: videoURL, cache: cache
                        )
                        onProgress(segment.id, result)
                    } catch {
                        onProgress(segment.id, PlacementResult.fallback(for: segment.id))
                    }
                }
            }
            for await _ in group {}
        }
    }

    // MARK: Response parsing

    private func parsePlacementResponse(_ raw: String, segmentID: UUID) -> PlacementResult {
        // Strip markdown code fences.
        let cleaned = raw
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Extract a JSON array of candidate objects.
        // The model sometimes returns a bare "[{...}]" array, sometimes a single "{...}" object.
        // `extractCandidatesData` handles both cases robustly.
        guard let jsonData = extractCandidatesData(from: cleaned) else {
            return .fallback(for: segmentID)
        }

        do {
            var candidates = try JSONDecoder().decode([PlacementCandidate].self, from: jsonData)
            candidates = candidates
                .map { clampCandidate($0) }
                .sorted { $0.confidence > $1.confidence }
                .prefix(3).map { $0 }

            guard !candidates.isEmpty else { return .fallback(for: segmentID) }

            let bestConf = candidates[0].confidence
            if bestConf < promptConfig.confidenceThreshold {
                var r = PlacementResult.fallback(for: segmentID)
                r.modelConfidence = bestConf
                return r
            }
            return PlacementResult(
                segmentID: segmentID,
                candidates: candidates,
                modelConfidence: bestConf,
                usedFallback: false,
                inferredAt: .now
            )
        } catch {
            return .fallback(for: segmentID)
        }
    }

    /// Finds JSON data representing `[PlacementCandidate]` from raw model output.
    ///
    /// Strategy (tried in order):
    ///  1. Find the outermost `[…]` that directly contains at least one `{` — this is the
    ///     candidates array when the model returns the correct array format.
    ///  2. Find the outermost `{…}` object and wrap it in `[…]` — handles the case where
    ///     the model returns a single bare object instead of an array.
    private func extractCandidatesData(from text: String) -> Data? {
        let chars = Array(text)

        // Pass 1: look for '[' that is followed (after optional whitespace) by '{'
        for i in chars.indices {
            guard chars[i] == "[" else { continue }
            // Peek ahead to see if this bracket opens an array of objects
            let peek = chars[(i + 1)...].drop(while: \.isWhitespace).first
            guard peek == "{" else { continue }
            // Found a candidate array start – find its balanced closing ']'
            if let closeIdx = balancedClose(in: chars, from: i, open: "[", close: "]") {
                let slice = String(chars[i...closeIdx])
                return slice.data(using: .utf8)
            }
        }

        // Pass 2: wrap the first outermost '{…}' in an array
        for i in chars.indices {
            guard chars[i] == "{" else { continue }
            if let closeIdx = balancedClose(in: chars, from: i, open: "{", close: "}") {
                let slice = "[" + String(chars[i...closeIdx]) + "]"
                return slice.data(using: .utf8)
            }
        }

        return nil
    }

    /// Returns the index of the closing bracket that balances the opening bracket at `from`.
    private func balancedClose(in chars: [Character], from: Int, open: Character, close: Character) -> Int? {
        guard from < chars.count, chars[from] == open else { return nil }
        var depth = 0
        var inString = false
        var i = from
        while i < chars.count {
            let c = chars[i]
            if inString {
                if c == "\\" { i += 1 }      // skip escaped character
                else if c == "\"" { inString = false }
            } else {
                if c == "\"" { inString = true }
                else if c == open  { depth += 1 }
                else if c == close {
                    depth -= 1
                    if depth == 0 { return i }
                }
            }
            i += 1
        }
        return nil
    }

    private func clampCandidate(_ c: PlacementCandidate) -> PlacementCandidate {
        var c = c
        let x = min(max(c.bbox.origin.x, 0), 1)
        let y = min(max(c.bbox.origin.y, 0), 1)
        c.bbox = CGRect(x: x, y: y,
                        width: min(max(c.bbox.width, 0.01), 1 - x),
                        height: min(max(c.bbox.height, 0.01), 1 - y))
        c.confidence = min(max(c.confidence, 0), 1)
        return c
    }
}
