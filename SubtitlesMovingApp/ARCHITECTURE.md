# Architecture — SubtitlesMovingApp

## Data flow (one page)

```
┌──────────────────────────────────────────────────────────────────────────────┐
│                              USER ACTIONS                                     │
│  Drop video file  │  Drop subtitle file  │  Drag subtitle  │  Export button  │
└────────┬──────────┴──────────┬───────────┴────────┬────────┴────────┬────────┘
         │                     │                     │                 │
         ▼                     ▼                     ▼                 ▼
┌────────────────────────────────────────────────────────────────────────────┐
│                          ProjectViewModel  (@MainActor @Observable)         │
│  importVideo()  importSubtitles()  startInference()  pinSubtitle()  export()│
└───────┬──────────────────┬───────────────────────────────────┬─────────────┘
        │                  │                                   │
        ▼                  ▼                                   ▼
┌────────────┐   ┌──────────────────────────────┐   ┌─────────────────────┐
│FrameExtractor│  │   FastVLMInferenceService     │   │  VideoCompositor    │
│  (Actor)   │  │        (Actor)                │   │     (Actor)         │
│            │  │                               │   │                     │
│AVFoundation│  │ 1. FastVLM.register()         │   │AVMutableComposition │
│AVAsset     │  │ 2. VLMModelFactory.shared     │   │CALayer animation    │
│AVAssetImage│  │    .loadContainer()           │   │AVVideoComposition   │
│Generator   │  │ 3. context.processor.prepare()│   │CoreAnimationTool    │
│            │  │    (UserInput: frame+prompt)  │   │AVAssetExportSession │
│CIImage out │  │ 4. MLXLMCommon.generate()     │   │                     │
└────────────┘  │ 5. Parse JSON → candidates    │   └─────────────────────┘
        │       │ 6. InferenceCache.set()       │
        │       └──────────────┬────────────────┘
        │                      │
        │              PlacementResult
        │              [PlacementCandidate]
        │                      │
        │                      ▼
        │           ┌───────────────────────┐
        │           │   PlacementEngine     │
        │           │   (stateless enum)    │
        │           │                       │
        │           │ 1. Temporal smoothing │
        │           │    weighted average   │
        │           │    of nearby anchors  │
        │           │                       │
        │           │ 2. Collision avoidance│
        │           │    push overlapping   │
        │           │    boxes apart        │
        │           │                       │
        │           │ 3. Safe-zone clamp    │
        │           │    margin % from edge │
        └───────────┴──────────┬────────────┘
                               │
                     [SubtitleSegment]
                     .placement updated
                               │
                               ▼
┌──────────────────────────────────────────────────────────────┐
│                         SwiftUI Views                         │
│                                                               │
│  ContentView (NavigationSplitView 3 columns)                  │
│  ┌────────────────┐ ┌───────────────────┐ ┌───────────────┐  │
│  │ Sidebar        │ │ Content            │ │ Inspector     │  │
│  │                │ │                   │ │               │  │
│  │ ImportDropView │ │ VideoPreviewView   │ │ InferencePanelView│
│  │ SegmentListView│ │  └ AVPlayerView   │ │ SubtitleStylePanel│
│  │                │ │  └ SubtitleOverlay│ │ ExportPanel   │  │
│  │                │ │ TimelineView      │ │               │  │
│  │                │ │  └ segment chips  │ │               │  │
│  └────────────────┘ └───────────────────┘ └───────────────┘  │
└──────────────────────────────────────────────────────────────┘
```

## Key design decisions

| Concern | Decision | Rationale |
|---------|----------|-----------|
| Concurrency | Swift `Actor` for services, `@MainActor` for VMs | Thread safety without manual locking |
| Reactivity | `@Observable` (Swift 5.9) | Fine-grained SwiftUI updates, no Combine boilerplate |
| ML inference | Reuse `FastVLMModel` pattern from reference app | Direct reuse of `UserInput` / `MLXLMCommon.generate` |
| Caching | Two-level: memory LRU + JSON disk | Avoids redundant inference on re-runs; survives app restart |
| Compositing | `AVVideoCompositionCoreAnimationTool` | Pure AVFoundation, no third-party; correct timing precision |
| Placement post-processing | Stateless `enum PlacementEngine` | Easily unit-testable pure functions |
| Platform | macOS 14+ | Heavy video processing; MLX requires Apple Silicon |

## Threading model

```
Main thread (MainActor)
  └── ProjectViewModel, InferenceViewModel, all SwiftUI views

Background Actors
  ├── FastVLMInferenceService actor  — serialises MLX model access
  ├── FrameExtractor actor           — serialises AVAssetImageGenerator
  ├── InferenceCache actor           — serialises disk + memory cache
  └── VideoCompositor actor          — serialises AVFoundation export

TaskGroup (batchSize=2)
  └── up to N concurrent inference tasks, each on the service actor
```

## Prompt → response lifecycle

```
SubtitleSegment { startTime, endTime, text }
        │
        ├─ FrameExtractor.frame(at: midTime) → CIImage
        │
        ├─ PlacementPromptConfig.buildPrompt(text, timestampMs) → String
        │
        ├─ UserInput(prompt: .text(systemPrompt + "\n\n" + prompt),
        │            images: [.ciImage(frame)])
        │
        ├─ context.processor.prepare(input:) → LMInput
        │
        ├─ MLXLMCommon.generate(input:parameters:context:) → GenerateResult
        │
        ├─ parsePlacementResponse() → [PlacementCandidate]  (JSON decode)
        │
        └─ PlacementResult { segmentID, candidates, modelConfidence, usedFallback }
```
