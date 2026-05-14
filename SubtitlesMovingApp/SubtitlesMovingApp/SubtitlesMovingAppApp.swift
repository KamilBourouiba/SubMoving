// SubtitlesMovingAppApp.swift
// SubtitlesMovingApp
//
// macOS application entry point.
// FastVLM library must be linked via Swift Package Manager (see README.md).

import SwiftUI

@main
struct SubtitlesMovingAppApp: App {

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified(showsTitle: true))
        .defaultSize(width: 1280, height: 800)
        .commands {
            // File menu additions
            CommandGroup(replacing: .newItem) {
                // New project is handled inside the app
            }
        }
    }
}
