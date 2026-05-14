// VideoPreviewView.swift
// SubtitlesMovingApp
//
// Live video preview using AVPlayer with a transparent subtitle overlay
// that renders at the FastVLM-determined positions.

import AVFoundation
import AVKit
import SwiftUI

struct VideoPreviewView: View {

    @Environment(ProjectViewModel.self) private var vm

    @State private var player: AVPlayer?
    @State private var playerObserver: Any?

    var body: some View {
        GeometryReader { geo in
            ZStack {
                // AVPlayer layer
                if let player {
                    PlayerView(player: player)
                        .ignoresSafeArea()
                } else {
                    placeholderView
                }

                // Subtitle overlay — overlay computes normalised bbox before calling back
                SubtitleOverlayView(
                    segments: vm.activeSegments,
                    style: vm.project.style,
                    viewSize: geo.size,
                    onMove: { id, bbox in
                        vm.moveSubtitle(id: id, to: bbox)
                    }
                )
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .cornerRadius(8)
        .onChange(of: vm.project.videoURL) { _, url in
            setupPlayer(url: url)
        }
        .onChange(of: vm.currentTime) { _, time in
            seek(to: time)
        }
        .onDisappear {
            tearDownPlayer()
        }
        .task {
            if let url = vm.project.videoURL {
                setupPlayer(url: url)
            }
        }
    }

    // MARK: Placeholder

    private var placeholderView: some View {
        ZStack {
            Color.black.opacity(0.8)
            VStack(spacing: 10) {
                Image(systemName: "play.rectangle.fill")
                    .font(.system(size: 48))
                    .foregroundStyle(.secondary)
                Text("Importez une vidéo pour commencer")
                    .foregroundStyle(.secondary)
                    .font(.subheadline)
            }
        }
    }

    // MARK: Player lifecycle

    private func setupPlayer(url: URL?) {
        tearDownPlayer()
        guard let url else { player = nil; return }
        let newPlayer = AVPlayer(url: url)
        newPlayer.isMuted = false
        self.player = newPlayer

        // Sync playhead position
        playerObserver = newPlayer.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 30),
            queue: .main
        ) { [weak newPlayer] time in
            guard let newPlayer, newPlayer.timeControlStatus == .playing else { return }
            Task { @MainActor in
                vm.currentTime = time.seconds
            }
        }
    }

    private func tearDownPlayer() {
        if let obs = playerObserver {
            player?.removeTimeObserver(obs)
        }
        player?.pause()
        player = nil
        playerObserver = nil
    }

    private func seek(to time: TimeInterval) {
        guard let player else { return }
        let status = player.timeControlStatus
        if status != .playing {
            player.seek(
                to: CMTime(seconds: time, preferredTimescale: 600),
                toleranceBefore: CMTime(value: 1, timescale: 60),
                toleranceAfter:  CMTime(value: 1, timescale: 60)
            )
        }
    }
}

// MARK: - AVPlayer SwiftUI wrapper

struct PlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = .none
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        view.player = player
    }
}

// MARK: - Play/pause controls

struct VideoPlaybackControls: View {

    @Environment(ProjectViewModel.self) private var vm
    @Binding var player: AVPlayer?

    var body: some View {
        HStack(spacing: 16) {
            // Rewind 5 s
            Button {
                vm.currentTime = max(vm.currentTime - 5, 0)
            } label: {
                Image(systemName: "gobackward.5")
            }
            .keyboardShortcut(.leftArrow, modifiers: [])

            // Play / Pause
            Button {
                togglePlayback()
            } label: {
                Image(systemName: vm.isPlaying ? "pause.fill" : "play.fill")
                    .frame(width: 20)
            }
            .keyboardShortcut(.space, modifiers: [])

            // Forward 5 s
            Button {
                vm.currentTime += 5
            } label: {
                Image(systemName: "goforward.5")
            }
            .keyboardShortcut(.rightArrow, modifiers: [])

            Spacer()

            // Current time
            Text(SubtitleSegment.timecode(from: vm.currentTime))
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .padding(.horizontal)
    }

    private func togglePlayback() {
        guard let player else { return }
        if player.timeControlStatus == .playing {
            player.pause()
            vm.isPlaying = false
        } else {
            player.play()
            vm.isPlaying = true
        }
    }
}
