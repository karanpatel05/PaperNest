import CoreGraphics
import Foundation
import PaperTackCore
import PencilKit
#if canImport(UIKit)
import UIKit
typealias InkPlatformColor = UIColor
#else
import AppKit
typealias InkPlatformColor = NSColor
#endif

/// Converts between PencilKit strokes, in the canvas's view points, and
/// stored `InkStroke`s, in source points. `sourceToView` is the page's
/// `PageGeometry.sourceToPage` followed by the scale it is displayed at, so
/// ink follows crop and rotation like everything else on the page.
struct InkConversion {
    let sourceToView: CGAffineTransform

    var viewToSource: CGAffineTransform { sourceToView.inverted() }

    /// View points per source point. Rotations by quarter turns keep lengths,
    /// so the determinant gives the uniform scale.
    var scale: CGFloat { Self.uniformScale(sourceToView) }

    /// Spacing of the points sampled along a PencilKit stroke, in view points.
    static let sampleSpacing: CGFloat = 1.5

    /// One stored stroke per visible part of the PencilKit stroke: a stroke
    /// split by the pixel eraser becomes several. Fully erased: none.
    func inkStrokes(from stroke: PKStroke) -> [InkStroke] {
        let tool: InkStroke.Tool = stroke.ink.inkType == .marker ? .highlighter : .pen
        let color = Self.rgba(stroke.ink.color)
        let toSource = stroke.transform.concatenating(viewToSource)
        let widthToSource = Self.uniformScale(stroke.transform) / scale
        return stroke.maskedPathRanges.compactMap { range in
            let samples = Array(stroke.path.interpolatedPoints(in: range, by: .distance(Self.sampleSpacing)))
            guard !samples.isEmpty else { return nil }
            let fountain = stroke.ink.inkType == .fountainPen
            let widths = samples.indices.map { index -> Double in
                let sample = samples[index]
                guard fountain else { return Double(max(sample.size.width, 0.1) * widthToSource) }
                let before = samples[max(index - 1, 0)].location, after = samples[min(index + 1, samples.count - 1)].location
                let across = Self.nibWidth(size: sample.size, azimuth: sample.azimuth,
                                           travel: CGVector(dx: after.x - before.x, dy: after.y - before.y))
                return Double(max(across, 0.1) * widthToSource)
            }
            let nominal = widths.max() ?? 1
            let points = zip(samples, widths).map { sample, width in
                let at = sample.location.applying(toSource)
                return InkPoint(x: at.x, y: at.y, widthScale: width / nominal, time: sample.timeOffset)
            }
            return InkStroke(tool: tool, color: color, width: nominal, points: points)
        }
    }

    /// A PencilKit stroke showing `ink`, tagged with `seed` so the canvas can
    /// recognize it later (`PKStroke.id` needs iOS 27).
    /// The narrowest a saved stroke is drawn in the canvas, in view points.
    ///
    /// PencilKit draws a stroke whose points are under about 2.5 points
    /// across faintly and broken, and under 2 not at all (measured on iOS
    /// 26.5 and 27.0, 2026-11-23). Fine writing on a phone's page, and writing
    /// done in the zoom window's magnified strip, is narrower than that once
    /// shown at page size, and vanished whenever a pen was in hand. The page
    /// picture and every export still draw it at its saved width.
    static let minimumPencilKitSize: CGFloat = 3

    func pkStroke(from ink: InkStroke, seed: UInt32) -> PKStroke {
        let points = ink.points.map { point in
            let width = max(CGFloat(ink.width(at: point)) * scale, Self.minimumPencilKitSize)
            return PKStrokePoint(location: CGPoint(x: point.x, y: point.y).applying(sourceToView), timeOffset: point.time,
                                 size: CGSize(width: width, height: width), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        // Tape hides what is under it, so it is drawn as opaque ink rather
        // than see-through marker.
        let type: PKInk.InkType = ink.tool == .highlighter && !ink.drawsAsTape ? .marker : .pen
        var color = ink.color
        if ink.drawsAsTape { color.alpha = 1 }
        return PKStroke(ink: PKInk(type, color: Self.color(color)), path: PKStrokePath(controlPoints: points, creationDate: Date()),
                        randomSeed: seed)
    }

    /// How wide a fountain-pen nib draws when it travels in a direction.
    ///
    /// The nib is an ellipse `size` across, turned to `azimuth`. A stored
    /// stroke has one width per point, so what is kept is the nib's extent
    /// across the direction of travel — thin when it moves along its own
    /// edge, full when it moves across it. That is the calligraphy, and it is
    /// all of the nib that a width can hold.
    static func nibWidth(size: CGSize, azimuth: CGFloat, travel: CGVector) -> CGFloat {
        let length = hypot(travel.dx, travel.dy)
        guard length > 0.0001 else { return max(size.width, size.height) }
        // The unit normal to the direction of travel, in the nib's own axes.
        let nx = -travel.dy / length, ny = travel.dx / length
        let along = nx * cos(azimuth) + ny * sin(azimuth)
        let across = -nx * sin(azimuth) + ny * cos(azimuth)
        return sqrt(pow(size.width * along, 2) + pow(size.height * across, 2))
    }

    static func uniformScale(_ t: CGAffineTransform) -> CGFloat {
        sqrt(abs(t.a * t.d - t.b * t.c))
    }

    static func rgba(_ color: InkPlatformColor) -> RGBAColor {
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let converted = color.cgColor.converted(to: sRGB, intent: .defaultIntent, options: nil),
              let c = converted.components, c.count >= 4 else { return .black }
        return RGBAColor(red: Double(c[0]), green: Double(c[1]), blue: Double(c[2]), alpha: Double(c[3]))
    }

    static func color(_ rgba: RGBAColor) -> InkPlatformColor {
        let cg = CGColor(srgbRed: rgba.red, green: rgba.green, blue: rgba.blue, alpha: rgba.alpha)
        #if canImport(UIKit)
        return UIColor(cgColor: cg)
        #else
        return NSColor(cgColor: cg) ?? .black
        #endif
    }
}
