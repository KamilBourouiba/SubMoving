// InferenceCache.swift
// SubtitlesMovingApp
//
// Two-level cache (in-memory LRU + disk JSON) for FastVLM placement results.
// Keyed by a hash of (videoURL, segmentID, promptTemplate, modelVersion).

import CryptoKit
import Foundation

// MARK: - Cache key

struct InferenceCacheKey: Hashable, Sendable {
    let videoURLPath: String
    let segmentID: UUID
    let promptHash: String   // SHA-256 of the prompt string used
    let modelVersion: String

    var stableKey: String {
        let raw = "\(videoURLPath)|\(segmentID)|\(promptHash)|\(modelVersion)"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.compactMap { String(format: "%02x", $0) }.joined()
    }

    static func make(
        videoURL: URL,
        segment: SubtitleSegment,
        prompt: String,
        modelVersion: String = "fastvlm-1.5b-int8"
    ) -> InferenceCacheKey {
        let promptDigest = SHA256.hash(data: Data(prompt.utf8))
        let promptHash = promptDigest.compactMap { String(format: "%02x", $0) }.joined()
        return InferenceCacheKey(
            videoURLPath: videoURL.path,
            segmentID: segment.id,
            promptHash: promptHash,
            modelVersion: modelVersion
        )
    }
}

// MARK: - Cache actor

/// Thread-safe two-level cache: memory LRU + disk JSON persistence.
actor InferenceCache {

    private let diskURL: URL
    private var memoryCache: [String: PlacementResult] = [:]
    private var accessOrder: [String] = []    // for LRU eviction
    private let memoryCacheLimit = 200        // max entries in memory
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    // MARK: Init

    init(cacheDirectory: URL? = nil) {
        if let dir = cacheDirectory {
            diskURL = dir
        } else {
            let appSupport = FileManager.default.urls(
                for: .applicationSupportDirectory, in: .userDomainMask
            ).first!
            diskURL = appSupport
                .appendingPathComponent("SubtitlesMovingApp", isDirectory: true)
                .appendingPathComponent("InferenceCache", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: diskURL, withIntermediateDirectories: true)
    }

    // MARK: Public API

    func get(key: InferenceCacheKey) -> PlacementResult? {
        let k = key.stableKey
        if let result = memoryCache[k] {
            touch(k)
            return result
        }
        // Try disk
        let fileURL = diskURL.appendingPathComponent("\(k).json")
        guard let data = try? Data(contentsOf: fileURL),
              let result = try? decoder.decode(PlacementResult.self, from: data) else {
            return nil
        }
        store(result, forKey: k)
        return result
    }

    func set(_ result: PlacementResult, key: InferenceCacheKey) {
        let k = key.stableKey
        store(result, forKey: k)
        // Persist to disk asynchronously
        let fileURL = diskURL.appendingPathComponent("\(k).json")
        if let data = try? encoder.encode(result) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    func invalidate(key: InferenceCacheKey) {
        let k = key.stableKey
        memoryCache.removeValue(forKey: k)
        accessOrder.removeAll { $0 == k }
        try? FileManager.default.removeItem(
            at: diskURL.appendingPathComponent("\(k).json")
        )
    }

    func clearAll() throws {
        memoryCache.removeAll()
        accessOrder.removeAll()
        let files = try FileManager.default.contentsOfDirectory(
            at: diskURL, includingPropertiesForKeys: nil)
        for file in files where file.pathExtension == "json" {
            try FileManager.default.removeItem(at: file)
        }
    }

    /// Returns the number of entries currently on disk.
    func diskEntryCount() throws -> Int {
        let files = try FileManager.default.contentsOfDirectory(
            at: diskURL, includingPropertiesForKeys: nil)
        return files.filter { $0.pathExtension == "json" }.count
    }

    // MARK: Private helpers

    private func store(_ result: PlacementResult, forKey key: String) {
        memoryCache[key] = result
        touch(key)
        evictIfNeeded()
    }

    private func touch(_ key: String) {
        accessOrder.removeAll { $0 == key }
        accessOrder.append(key)
    }

    private func evictIfNeeded() {
        while memoryCache.count > memoryCacheLimit, let oldest = accessOrder.first {
            memoryCache.removeValue(forKey: oldest)
            accessOrder.removeFirst()
        }
    }
}
