// SubtitleStylePanel.swift
// SubtitlesMovingApp
//
// Inspector panel for configuring subtitle visual style:
// font, size, colours, background, outline.

import SwiftUI

struct SubtitleStylePanel: View {

    @Environment(ProjectViewModel.self) private var vm
    @State private var style: SubtitleStyle = .default

    var body: some View {
        Form {
            Section("Typography") {
                fontSection
            }

            Section("Colors") {
                colorSection
            }

            Section("Background") {
                backgroundSection
            }

            Section("Preview") {
                previewSection
            }
        }
        .formStyle(.grouped)
        .onAppear { style = vm.project.style }
        .onChange(of: style) { _, newStyle in
            vm.updateStyle(newStyle)
        }
    }

    // MARK: Font section

    private var fontSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Font")
                Spacer()
                Picker("Font", selection: $style.fontName) {
                    ForEach(preferredFonts, id: \.self) { name in
                        Text(name).tag(name)
                    }
                }
                .labelsHidden()
                .frame(width: 200)
            }

            HStack {
                Text("Size")
                Spacer()
                Slider(value: $style.fontSize, in: 12...60, step: 1)
                    .frame(width: 130)
                Text("\(Int(style.fontSize))pt")
                    .monospacedDigit()
                    .frame(width: 40, alignment: .trailing)
            }

            HStack(spacing: 16) {
                Toggle("Bold", isOn: $style.isBold)
                Toggle("Italic", isOn: $style.isItalic)
            }
        }
    }

    // MARK: Color section

    private var colorSection: some View {
        VStack(spacing: 10) {
            colorRow(label: "Text", hexBinding: $style.textColorHex)
            colorRow(label: "Outline", hexBinding: $style.outlineColorHex)
            HStack {
                Text("Outline width")
                Spacer()
                Slider(value: $style.outlineWidth, in: 0...4, step: 0.5)
                    .frame(width: 100)
                Text(String(format: "%.1f", style.outlineWidth))
                    .monospacedDigit()
                    .frame(width: 30, alignment: .trailing)
            }
        }
    }

    private func colorRow(label: String, hexBinding: Binding<String>) -> some View {
        HStack {
            Text(label)
            Spacer()
            ColorPicker("", selection: Binding(
                get: { Color(hex: hexBinding.wrappedValue) ?? .white },
                set: { hexBinding.wrappedValue = $0.hexString }
            ))
            .labelsHidden()
            .frame(width: 40)
        }
    }

    // MARK: Background section

    private var backgroundSection: some View {
        VStack(spacing: 10) {
            colorRow(label: "Background", hexBinding: $style.backgroundColorHex)

            HStack {
                Text("Opacity")
                Spacer()
                Slider(value: $style.backgroundOpacity, in: 0...1)
                    .frame(width: 100)
                Text("\(Int(style.backgroundOpacity * 100))%")
                    .monospacedDigit()
                    .frame(width: 40, alignment: .trailing)
            }

            HStack {
                Text("Corner radius")
                Spacer()
                Slider(value: $style.cornerRadius, in: 0...20, step: 1)
                    .frame(width: 100)
                Text("\(Int(style.cornerRadius))pt")
                    .monospacedDigit()
                    .frame(width: 40, alignment: .trailing)
            }

            HStack {
                Text("Drop shadow")
                Spacer()
                Slider(value: $style.shadowRadius, in: 0...10, step: 0.5)
                    .frame(width: 100)
                Text(String(format: "%.1f", style.shadowRadius))
                    .monospacedDigit()
                    .frame(width: 30, alignment: .trailing)
            }
        }
    }

    // MARK: Preview

    private var previewSection: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.gray.opacity(0.3))
                .frame(height: 80)

            Text("Subtitle style preview")
                .font(style.resolvedFont)
                .foregroundStyle(style.textColor)
                .padding(.horizontal, style.paddingH)
                .padding(.vertical, style.paddingV)
                .background(
                    RoundedRectangle(cornerRadius: style.cornerRadius)
                        .fill(style.backgroundColor.opacity(style.backgroundOpacity))
                )
                .shadow(radius: style.shadowRadius)
        }
    }

    // MARK: Font list

    private let preferredFonts = [
        "Helvetica Neue",
        "SF Pro Display",
        "Arial",
        "Georgia",
        "Avenir",
        "Futura",
        "Trebuchet MS",
        "Times New Roman",
        "Courier New"
    ]
}
