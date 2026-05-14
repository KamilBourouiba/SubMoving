// InferencePanelView.swift
// SubtitlesMovingApp
//
// Panel that controls and monitors FastVLM inference execution.
// Shows model status, progress, fallback stats, and prompt configuration.

import SwiftUI

struct InferencePanelView: View {

    @Environment(ProjectViewModel.self) private var vm
    @State private var inferenceVM = InferenceViewModel()
    @State private var isEditingPrompt = false
    @State private var isShowingLog    = false
    @State private var logEntries: [InferenceLogEntry] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {

            // Header
            HStack {
                Image(systemName: "brain.head.profile")
                    .foregroundStyle(.purple)
                Text("FastVLM · AI Placement")
                    .font(.headline)
                Spacer()
                modelStatusBadge
            }

            Divider()

            // Action buttons
            actionButtons

            // Progress
            if vm.isInferenceRunning {
                progressSection
            }

            // Stats
            if vm.project.progressFraction > 0 {
                statsSection
            }

            // Raw model output log
            if !logEntries.isEmpty {
                DisclosureGroup("Model output log (\(logEntries.count))", isExpanded: $isShowingLog) {
                    inferenceLogView
                }
            }

            // Prompt config
            DisclosureGroup("Prompt configuration", isExpanded: $isEditingPrompt) {
                promptConfigView
            }
        }
        .onChange(of: vm.isInferenceRunning) { _, running in
            if !running {
                Task { logEntries = await vm.inferenceService.inferenceLog }
            }
        }
        .padding()
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(.controlBackgroundColor))
        )
    }

    // MARK: Model status badge

    private var modelStatusBadge: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)
            Text(vm.isInferenceRunning ? "Running" : "Ready")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Capsule().fill(Color(.separatorColor).opacity(0.3)))
    }

    private var statusColor: Color {
        if vm.isInferenceRunning { return .blue }
        if vm.project.progressFraction >= 1.0 { return .green }
        return .gray
    }

    // MARK: Action buttons

    private var actionButtons: some View {
        HStack(spacing: 12) {
            Button {
                vm.startInference()
            } label: {
                Label("Analyse", systemImage: "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .disabled(vm.isInferenceRunning || !vm.hasVideo || !vm.hasSubtitles)

            Button {
                vm.cancelInference()
            } label: {
                Label("Cancel", systemImage: "stop.fill")
            }
            .buttonStyle(.bordered)
            .disabled(!vm.isInferenceRunning)

            Spacer()

            if vm.project.progressFraction >= 1.0 {
                Button {
                    vm.applyTemporalSmoothing()
                } label: {
                    Label("Re-smooth", systemImage: "waveform.path.ecg")
                }
                .buttonStyle(.bordered)
            }
        }
    }

    // MARK: Progress section

    private var progressSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Analysing segments…")
                    .font(.subheadline)
                Spacer()
                Text("\(Int(vm.project.progressFraction * 100))%")
                    .font(.subheadline)
                    .monospacedDigit()
            }
            ProgressView(value: vm.project.progressFraction)
                .progressViewStyle(.linear)

            Text(vm.project.segments
                    .filter { $0.inferenceStatus == .inProgress }
                    .first?.text ?? "")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    // MARK: Stats section

    private var statsSection: some View {
        HStack(spacing: 20) {
            statItem(
                value: "\(vm.project.completedSegments.count)",
                label: "Analysed",
                color: .green
            )
            statItem(
                value: "\(vm.project.segments.filter { $0.placement?.usedFallback == true }.count)",
                label: "Fallbacks",
                color: .orange
            )
            statItem(
                value: "\(vm.project.inferenceErrorCount)",
                label: "Errors",
                color: .red
            )
            statItem(
                value: "\(vm.project.totalInferenceCallsCached)",
                label: "Cached",
                color: .blue
            )
        }
        .padding(.vertical, 4)
    }

    private func statItem(value: String, label: String, color: Color) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.title3)
                .bold()
                .foregroundStyle(color)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Inference log

    private var inferenceLogView: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(logEntries) { entry in
                InferenceLogRowView(entry: entry)
            }
        }
        .padding(.top, 6)
    }

    // MARK: Prompt configuration

    private var promptConfigView: some View {
        @Bindable var project = vm.project
        return VStack(alignment: .leading, spacing: 12) {

            VStack(alignment: .leading, spacing: 4) {
                Text("Prompt template")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextEditor(text: $project.promptConfig.promptTemplate)
                    .font(.system(.caption, design: .monospaced))
                    .frame(minHeight: 80)
                    .padding(4)
                    .background(Color(.textBackgroundColor))
                    .cornerRadius(6)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("JSON suffix (do not modify)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextEditor(text: $project.promptConfig.jsonEnforcementSuffix)
                    .font(.system(.caption, design: .monospaced))
                    .frame(minHeight: 60)
                    .padding(4)
                    .background(Color(.textBackgroundColor))
                    .cornerRadius(6)
            }

            HStack {
                Text("Confidence threshold")
                Spacer()
                Slider(value: $project.promptConfig.confidenceThreshold, in: 0.1...0.99, step: 0.05)
                    .frame(width: 120)
                Text(String(format: "%.2f", project.promptConfig.confidenceThreshold))
                    .monospacedDigit()
                    .frame(width: 36, alignment: .trailing)
            }

            HStack {
                Text("Max tokens")
                Spacer()
                Stepper(value: $project.promptConfig.maxTokens, in: 50...600, step: 50) {
                    Text("\(project.promptConfig.maxTokens)")
                        .monospacedDigit()
                }
            }

            Button("Reset to defaults") {
                vm.project.promptConfig = .default
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.top, 8)
    }
}

// MARK: - Log row

private struct InferenceLogRowView: View {

    let entry: InferenceLogEntry
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Header row
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: entry.parsed ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(entry.parsed ? .green : .orange)
                        .font(.caption)

                    Text("#\(entry.segmentIndex)  \(entry.segmentText)")
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer()

                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)

            // Raw output (collapsible)
            if isExpanded {
                ScrollView(.vertical) {
                    Text(entry.rawOutput.isEmpty ? "(no output)" : entry.rawOutput)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(6)
                }
                .frame(maxHeight: 180)
                .background(Color(.textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
        }
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(entry.parsed
                      ? Color.green.opacity(0.06)
                      : Color.orange.opacity(0.08))
        )
    }
}
