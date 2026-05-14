// SubtitleStyle.swift
// SubtitlesMovingApp
//
// Visual styling parameters for subtitle rendering and compositing.

import CoreGraphics
import Foundation
import SwiftUI

/// All visual parameters that control how subtitles are drawn.
struct SubtitleStyle: Codable, Equatable, Sendable {

    // MARK: Typography

    var fontName: String
    var fontSize: CGFloat
    var isBold: Bool
    var isItalic: Bool

    // MARK: Colours (stored as hex strings for Codable support)

    var textColorHex: String
    var backgroundColorHex: String
    var outlineColorHex: String

    // MARK: Geometry

    /// Background corner radius in points.
    var cornerRadius: CGFloat
    /// Background horizontal padding.
    var paddingH: CGFloat
    /// Background vertical padding.
    var paddingV: CGFloat
    /// Outline width in points.
    var outlineWidth: CGFloat
    /// Drop-shadow radius (0 = disabled).
    var shadowRadius: CGFloat
    /// Opacity of the background pill [0–1].
    var backgroundOpacity: CGFloat

    // MARK: Defaults

    static let `default` = SubtitleStyle(
        fontName: "Helvetica Neue",
        fontSize: 22,
        isBold: true,
        isItalic: false,
        textColorHex: "#FFFFFF",
        backgroundColorHex: "#000000",
        outlineColorHex: "#000000",
        cornerRadius: 6,
        paddingH: 12,
        paddingV: 6,
        outlineWidth: 1.5,
        shadowRadius: 3,
        backgroundOpacity: 0.65
    )

    // MARK: SwiftUI helpers

    var textColor: Color { Color(hex: textColorHex) ?? .white }
    var backgroundColor: Color { Color(hex: backgroundColorHex) ?? .black }
    var outlineColor: Color { Color(hex: outlineColorHex) ?? .black }

    var resolvedFont: Font {
        var descriptor = Font.custom(fontName, size: fontSize)
        if isBold { descriptor = descriptor.bold() }
        if isItalic { descriptor = descriptor.italic() }
        return descriptor
    }
}

// MARK: - Color hex helpers

extension Color {
    init?(hex: String) {
        var hex = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if hex.hasPrefix("#") { hex.removeFirst() }
        guard hex.count == 6, let value = UInt64(hex, radix: 16) else { return nil }
        let r = Double((value >> 16) & 0xFF) / 255
        let g = Double((value >> 8) & 0xFF) / 255
        let b = Double(value & 0xFF) / 255
        self.init(red: r, green: g, blue: b)
    }

    var hexString: String {
        guard let components = NSColor(self).usingColorSpace(.sRGB)?.cgColor.components,
              components.count >= 3 else { return "#FFFFFF" }
        let r = Int(components[0] * 255)
        let g = Int(components[1] * 255)
        let b = Int(components[2] * 255)
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}
