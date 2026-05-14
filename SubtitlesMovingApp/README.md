# SubtitlesMovingApp

**macOS MVVM SwiftUI application** — subtitles dynamically placed by FastVLM so they never cover important on-screen action.

---

## Architecture overview

```
Input files
  (video MP4/MOV + SRT/VTT)
        │
        ▼
┌───────────────────┐
│  SubtitleParser   │  Parses SRT & VTT → [SubtitleSegment]
└────────┬──────────┘
         │
         ▼
┌───────────────────┐
│  FrameExtractor   │  AVFoundation → sample CIImages at segment mid-times
└────────┬──────────┘
         │
         ▼
┌──────────────────────────┐
│  FastVLMInferenceService │  For each segment:
│  (batched, rate-limited) │    UserInput(prompt, image) → MLXLMCommon.generate
│  + InferenceCache        │    Parse JSON → [PlacementCandidate]
└────────┬─────────────────┘
         │
         ▼
┌───────────────────┐
│  PlacementEngine  │  1. Temporal smoothing (blend nearby anchors)
│                   │  2. Collision avoidance (push overlapping boxes apart)
│                   │  3. Safe-zone clamping (respect margin)
└────────┬──────────┘
         │
         ▼
┌───────────────────┐
│  VideoCompositor  │  AVVideoComposition + CALayer animation → export
└────────┬──────────┘
         │
         ▼
  Output MP4/MOV with
  composited subtitles
```

---

## Repository layout

```
SubtitlesMovingApp/
├── SubtitlesMovingApp/
│   ├── Models/
│   │   ├── SubtitleSegment.swift      Core subtitle data model
│   │   ├── PlacementResult.swift      FastVLM response + PlacementCandidate
│   │   ├── SubtitleStyle.swift        Visual styling parameters
│   │   └── Project.swift              Top-level project state
│   ├── Services/
│   │   ├── SubtitleParser.swift       SRT + VTT parser (pure Swift)
│   │   ├── FrameExtractor.swift       AVFoundation frame sampling actor
│   │   ├── FastVLMInferenceService.swift  FastVLM wrapper + batch processing
│   │   ├── InferenceCache.swift       Two-level cache (memory + JSON disk)
│   │   ├── PlacementEngine.swift      Smoothing, collision, clamping
│   │   └── VideoCompositor.swift      AVFoundation compositing + export
│   ├── ViewModels/
│   │   ├── ProjectViewModel.swift     Main coordinator @Observable
│   │   └── InferenceViewModel.swift   Inference progress state
│   ├── Views/
│   │   ├── ContentView.swift          Root NavigationSplitView
│   │   ├── ImportDropView.swift       Drag-and-drop + file picker
│   │   ├── TimelineView.swift         Horizontal segment scrubber
│   │   ├── VideoPreviewView.swift     AVPlayer wrapper
│   │   ├── SubtitleOverlayView.swift  Draggable subtitle bubbles
│   │   ├── SubtitleStylePanel.swift   Font / colour / background controls
│   │   ├── InferencePanelView.swift   FastVLM control + progress + prompt editor
│   │   ├── ExportPanel.swift          Export preset + progress
│   │   └── SegmentListView.swift      Scrollable segment list with status
│   └── Resources/
└── SubtitlesMovingAppTests/
    └── SubtitlesMovingAppTests.swift  Unit + integration tests
```

---

## Build & Run

### Requirements

| Tool | Version |
|------|---------|
| macOS | 14 Sonoma or later |
| Xcode | 16+ |
| Swift | 5.10+ |
| FastVLM model | fastvlm-0.5b (see below) |

### Swift Package dependencies

Add the following packages in Xcode → **File › Add Package Dependencies…**:

| Package | URL | Minimum version |
|---------|-----|-----------------|
| mlx-swift | `https://github.com/ml-explore/mlx-swift` | 0.21 |
| mlx-swift-examples | `https://github.com/ml-explore/mlx-swift-examples` | 0.21 |

**Local FastVLM framework** — add the `FastVLM` target from the sibling repo:
1. In Xcode, drag `../ml-fastvlm-main/app/FastVLM.xcodeproj` into the workspace.
2. Under **SubtitlesMovingApp** target → **Frameworks, Libraries** → add `FastVLM.framework`.

### Download the FastVLM model

```bash
cd ../ml-fastvlm-main/app
bash get_pretrained_mlx_model.sh
```

The model is bundled with the FastVLM framework and loaded automatically at runtime.

### Run

Open `SubtitlesMovingApp.xcodeproj` in Xcode, select the **SubtitlesMovingApp** scheme and a Mac destination, then press **⌘R**.

---

## FastVLM prompt templates

The prompts are fully configurable via the **IA › Configuration du prompt** panel in the app and stored in `Project.promptConfig` (persisted per project).

### System prompt

```
You are a subtitle placement assistant.
You analyse video frames and return safe, non-obstructing positions
for subtitle text. Always respond with valid JSON only.
```

### Main prompt template

```
The subtitle text displayed at {timestamp_ms} ms is: "{subtitle_text}"
Analyse the attached video frame and return 1 to 3 recommended bounding boxes
where the subtitle can be placed without covering faces, hands, eyes,
important objects, or regions of significant action.
Each bounding box must be normalised to [0, 1] on both axes (origin top-left).
```

### JSON enforcement suffix

```
Respond ONLY with a JSON array. No markdown fences. Example:
[{"bbox":[0.05,0.82,0.90,0.10],"confidence":0.93,"anchor":"bottom-center","rationale":"clear lower band, no subjects present"}]
```

### Expected JSON response schema

```json
[
  {
    "bbox":       [x, y, width, height],  // normalised floats in [0, 1]
    "confidence": 0.93,                    // float 0–1
    "anchor":     "bottom-center",         // one of: top-left | top-center | top-right
                                           //          middle-left | center | middle-right
                                           //          bottom-left | bottom-center | bottom-right
    "rationale":  "clear lower band, no subjects present"
  }
  // ... up to 3 candidates
]
```

The service accepts 1–3 candidates per segment. The highest-confidence candidate becomes the effective placement. If confidence falls below `confidenceThreshold` (default **0.55**), a safe fallback position (lower-centre strip) is applied automatically.

---

## Inference parameters

| Parameter | Default | Description |
|-----------|---------|-------------|
| `temperature` | `0.0` | Deterministic output — best for structured JSON |
| `maxTokens` | `300` | Max tokens per inference call |
| `confidenceThreshold` | `0.55` | Below this → safe fallback |
| `smoothingWindowSeconds` | `1.5` | Temporal blend window |
| `batchSize` | `2` | Concurrent inference tasks |

---

## How placement works

1. **Frame sampling** — For each subtitle segment, `FrameExtractor` samples the video at the segment's mid-time (plus additional points for segments > 4 s). This minimises inference calls while preserving accuracy.

2. **FastVLM call** — `FastVLMInferenceService` builds a `UserInput` with the frame as a `CIImage` and the prompt as plain text, then calls `MLXLMCommon.generate` (same pattern as the reference FastVLM app). The raw output is parsed into `[PlacementCandidate]`.

3. **Temporal smoothing** — `PlacementEngine.applyTemporalSmoothing` blends anchor positions with a weighted average of nearby segments within the smoothing window, preventing jitter. Large positional jumps (> `snapThreshold` = 0.35) are kept as-is to allow legitimate scene cuts.

4. **Collision avoidance** — Overlapping simultaneous subtitles are pushed apart vertically by `PlacementEngine.resolveCollisions`.

5. **Safe-zone clamping** — All bounding boxes are clamped inside a configurable margin (default 3 % of each edge).

6. **User overrides** — Any subtitle can be dragged in the preview to pin it at a specific position, bypassing the automatic algorithm. The pin is reflected in `SubtitleSegment.isPlacementPinned`.

7. **Compositing** — `VideoCompositor` builds an `AVVideoComposition` with an `AVVideoCompositionCoreAnimationTool` that uses `CATextLayer` + `CAKeyframeAnimation` to show/hide each subtitle at the correct time and position, then exports via `AVAssetExportSession`.

---

## Sample files

Place sample `.srt` / `.vtt` files and a test `.mp4` in `SubtitlesMovingApp/Resources/` to use them for testing. The app accepts any video format supported by AVFoundation (MP4, MOV, M4V, MKV via system codecs).

---

## Running tests

```bash
xcodebuild test \
  -project SubtitlesMovingApp.xcodeproj \
  -scheme SubtitlesMovingApp \
  -destination 'platform=macOS'
```

Tests cover:
- SRT parsing (basic, multi-line, Windows CRLF, HTML stripping)
- VTT parsing (cue IDs, NOTE blocks, tag stripping)
- `PlacementResult` Codable round-trips
- `PlacementEngine` collision avoidance, safe-zone clamping, temporal smoothing
- Prompt template injection

---

## Licence

Source code: MIT  
FastVLM model weights: Apple Model Licence (see `ml-fastvlm-main/LICENSE_MODEL`)
