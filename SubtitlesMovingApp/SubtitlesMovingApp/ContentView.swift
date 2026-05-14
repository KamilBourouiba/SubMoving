// ContentView.swift
// SubtitlesMovingApp
//
// Root macOS view: three-column NavigationSplitView layout.
//   Sidebar   → import zone + segment list
//   Content   → video preview + timeline scrubber
//   Inspector → inference panel + style + export

import SwiftUI

struct ContentView: View {

    @State private var vm = ProjectViewModel()
    @State private var selectedTab: SidebarTab = .segments
    @State private var inspectorTab: InspectorTab = .inference
    @State private var columnVisibility = NavigationSplitViewVisibility.all

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            // MARK: Sidebar
            sidebarView
                .navigationSplitViewColumnWidth(min: 260, ideal: 300, max: 360)

        } content: {
            // MARK: Centre: Preview + Timeline
            centreView
                .navigationSplitViewColumnWidth(min: 500, ideal: 720)

        } detail: {
            // MARK: Inspector / right panel
            inspectorView
                .navigationSplitViewColumnWidth(min: 280, ideal: 320, max: 380)
        }
        .navigationTitle(vm.project.name)
        .toolbar { toolbarItems }
        .environment(vm)
        .alert(item: Binding(
            get: { vm.alertItem },
            set: { vm.alertItem = $0 }
        )) { item in
            Alert(title: Text(item.title), message: Text(item.message))
        }
    }

    // MARK: - Sidebar

    private var sidebarView: some View {
        VStack(spacing: 0) {
            Picker("", selection: $selectedTab) {
                ForEach(SidebarTab.allCases) { tab in
                    Label(tab.label, systemImage: tab.icon).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(8)

            Divider()

            switch selectedTab {
            case .import_:
                ImportDropView()
            case .segments:
                SegmentListView()
            }
        }
    }

    // MARK: - Centre

    private var centreView: some View {
        VStack(spacing: 0) {
            VideoPreviewView()
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            if vm.hasVideo {
                playbackBar
                    .padding(.horizontal)
                    .padding(.vertical, 6)
                Divider()
            }

            if !vm.project.segments.isEmpty {
                TimelineView()
                    .padding(.vertical, 8)
                TimelineLegend()
                    .padding(.bottom, 8)
            }
        }
    }

    private var playbackBar: some View {
        HStack(spacing: 12) {
            Button {
                vm.currentTime = max(vm.currentTime - 5, 0)
            } label: {
                Image(systemName: "gobackward.5")
            }
            .buttonStyle(.plain)

            Image(systemName: "play.fill")
                .foregroundStyle(.secondary)

            Button {
                vm.currentTime += 5
            } label: {
                Image(systemName: "goforward.5")
            }
            .buttonStyle(.plain)

            Spacer()

            Text(SubtitleSegment.timecode(from: vm.currentTime))
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Inspector

    private var inspectorView: some View {
        VStack(spacing: 0) {
            Picker("", selection: $inspectorTab) {
                ForEach(InspectorTab.allCases) { tab in
                    Label(tab.label, systemImage: tab.icon).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(8)

            Divider()

            ScrollView {
                VStack(spacing: 16) {
                    switch inspectorTab {
                    case .inference:
                        InferencePanelView()
                    case .style:
                        SubtitleStylePanel()
                    case .export:
                        ExportPanel()
                    }
                }
                .padding(12)
            }
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarItems: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                vm.undo()
            } label: {
                Image(systemName: "arrow.uturn.backward")
            }
            .disabled(!vm.canUndo)
            .help("Undo")

            Divider()

            Button {
                vm.startInference()
            } label: {
                Label("Analyse", systemImage: "brain")
            }
            .disabled(vm.isInferenceRunning || !vm.hasVideo || !vm.hasSubtitles)
            .help("Run FastVLM analysis")

            if vm.isInferenceRunning {
                Button {
                    vm.cancelInference()
                } label: {
                    Image(systemName: "stop.fill")
                }
                .help("Stop inference")
            }
        }
    }
}

// MARK: - Sidebar / Inspector tabs

enum SidebarTab: String, CaseIterable, Identifiable {
    case import_ = "import"
    case segments

    var id: String { rawValue }
    var label: String {
        switch self {
        case .import_:  return "Import"
        case .segments: return "Segments"
        }
    }
    var icon: String {
        switch self {
        case .import_:  return "arrow.down.doc"
        case .segments: return "list.bullet"
        }
    }
}

enum InspectorTab: String, CaseIterable, Identifiable {
    case inference
    case style
    case export

    var id: String { rawValue }
    var label: String {
        switch self {
        case .inference: return "AI"
        case .style:     return "Style"
        case .export:    return "Export"
        }
    }
    var icon: String {
        switch self {
        case .inference: return "brain"
        case .style:     return "paintpalette"
        case .export:    return "square.and.arrow.up"
        }
    }
}

#Preview {
    ContentView()
}
