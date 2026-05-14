# SubtitlesMoving

A macOS app that uses **FastVLM** (Apple's fast vision-language model) to automatically place subtitles at non-obstructive positions in a video.

## How it works

1. **Import** — drop a video file (MP4/MOV) and a subtitle file (SRT/VTT) onto the app.
2. **Analysis** — for each subtitle segment the app extracts the corresponding video frame and sends it to FastVLM along with the subtitle text. The model examines the frame, locates faces/hands/objects, and returns precise bounding-box coordinates for 2–3 empty screen regions where the subtitle can appear without covering anything important.
3. **Post-processing** — a placement engine applies temporal smoothing (so subtitles don't jump around between adjacent segments), collision avoidance (so two simultaneous subtitles don't overlap), and safe-zone clamping (so nothing gets clipped at the edges).
4. **Preview** — a live SwiftUI preview shows the subtitles at their computed positions over the video. You can drag any subtitle to a custom position, type exact normalised coordinates (0.0–1.0) in the inline editor, or revert it back to automatic placement.
5. **Export** — the app composites the styled subtitle pills directly into the video using AVFoundation and exports a new MP4/MOV file with the subtitles baked in.

## Project layout

```
SubtitlesMoving/
├── SubtitlesMovingApp/          # Xcode project (SwiftUI · MVVM · Swift 6)
│   └── SubtitlesMovingApp/
│       ├── Models/              # SubtitleSegment, PlacementResult, SubtitleStyle, Project
│       ├── Services/            # FastVLMInferenceService, VideoCompositor, PlacementEngine
│       ├── ViewModels/          # ProjectViewModel, InferenceViewModel
│       └── Views/               # ContentView, VideoPreviewView, SegmentListView, …
└── ml-fastvlm-main/             # Apple FastVLM source + MLX model weights
```

## Requirements

- macOS 15+, Apple Silicon (M1 or later)
- Xcode 16+

### Model weights (not in this repo)

Large files are listed in `.gitignore` (GitHub’s 100 MB file limit). After cloning, download **FastVLM** assets into `ml-fastvlm-main/app/FastVLM/model/` as described in [Apple’s ml-fastvlm repository](https://github.com/apple/ml-fastvlm). The app expects `fastvithd.mlpackage` and `model.safetensors` in that folder; `SubtitlesMovingApp/.../FastVLMCore/fastvithd.mlpackage` is a **relative symlink** to that path.

## Build & run

Open `SubtitlesMoving.xcworkspace` in Xcode, select the **SubtitlesMovingApp** scheme, and press ⌘R.

## Remote

Upstream: [github.com/KamilBourouiba/SubMoving](https://github.com/KamilBourouiba/SubMoving)
