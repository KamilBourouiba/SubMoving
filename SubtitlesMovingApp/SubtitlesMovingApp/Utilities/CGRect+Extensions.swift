// CGRect+Extensions.swift
// SubtitlesMovingApp
//
// Geometry helpers used by PlacementEngine and VideoCompositor.

import CoreGraphics
import Foundation

extension CGRect {

    /// Returns the centre of the rect as a CGPoint.
    var centre: CGPoint { CGPoint(x: midX, y: midY) }

    /// Returns true when this rect (expanded by `margin` on each side) intersects `other`.
    func intersectsWithMargin(_ other: CGRect, margin: CGFloat) -> Bool {
        insetBy(dx: -margin, dy: -margin).intersects(other)
    }

    /// Translates this rect by `delta`.
    func translated(by delta: CGVector) -> CGRect {
        offsetBy(dx: delta.dx, dy: delta.dy)
    }

    /// Clamps this rect so that it stays entirely within `bounds`.
    func clamped(to bounds: CGRect) -> CGRect {
        let x = min(max(origin.x, bounds.minX), bounds.maxX - width)
        let y = min(max(origin.y, bounds.minY), bounds.maxY - height)
        return CGRect(x: x, y: y, width: min(width, bounds.width), height: min(height, bounds.height))
    }

    /// Returns a rect scaled uniformly around its centre by `factor`.
    func scaled(by factor: CGFloat) -> CGRect {
        let newW = width  * factor
        let newH = height * factor
        return CGRect(
            x: midX - newW / 2,
            y: midY - newH / 2,
            width: newW,
            height: newH
        )
    }
}

extension CGPoint {
    /// Linear interpolation towards `other` by `t` ∈ [0, 1].
    func lerp(to other: CGPoint, t: CGFloat) -> CGPoint {
        CGPoint(
            x: x + (other.x - x) * t,
            y: y + (other.y - y) * t
        )
    }

    /// Euclidean distance to `other`.
    func distance(to other: CGPoint) -> CGFloat {
        hypot(x - other.x, y - other.y)
    }
}
