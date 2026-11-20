import CoreGraphics
import Foundation
import UIKit

// Coordinates are fractions of the A5 page, independent of the current zoom and screen.
// The model deliberately contains no encoder-to-disk, autosave, import or export yet.
enum DrawingTool: String, Codable {
    case fineliner, eraser
}

// Only preferences (not notebook data) persist between launches.
enum EraserMode: String, CaseIterable, Equatable {
    case standard, precision, stroke

    var title: String {
        switch self {
        case .standard: return "Standard"
        case .precision: return "Präzision"
        case .stroke: return "Strich"
        }
    }

    var iconName: String {
        switch self {
        case .standard: return "EraserStandard"
        case .precision: return "EraserPrecision"
        case .stroke: return "EraserStroke"
        }
    }

    var radiusFactor: CGFloat { self == .precision ? 0.45 : 1 }
}

struct StrokeSample: Codable, Equatable {
    var x: Double
    var y: Double
    var time: TimeInterval       // Seconds since the first sample in this stroke.
    var force: Double            // Normalized force, 0...1.
    var altitude: Double         // Pencil tilt in radians.
    var azimuth: Double          // Pencil direction in radians.

    var point: CGPoint { CGPoint(x: CGFloat(x), y: CGFloat(y)) }
}

enum InkShapeKind: String, Codable { case line, curve, rectangle, circle, polyline }

// All geometry uses normalized page coordinates; points may extend past 0...1.
// A recognized shape keeps editable handles, while its sampled outline is also
// stored in InkStroke so the existing eraser can split it into real fragments.
struct InkShape: Codable, Equatable {
    var kind: InkShapeKind
    var start: CGPoint
    var end: CGPoint
    var middle: CGPoint = .zero
    var corners: [CGPoint] = []
    var draggedCorner: Int = 0
    var vertices: [CGPoint] = []

    // Discrete positions for joining independent shapes. Coordinates can be
    // outside the sheet; the view decides whether an anchor is reachable.
    func anchors() -> [CGPoint] {
        switch kind {
        case .line: return [start, end]
        case .curve: return [start, middle, end]
        case .rectangle: return corners.count == 4 ? corners : [start, end]
        case .circle:
            let r = hypot(end.x - start.x, (end.y - start.y) * InkGeometry.pageAspect)
            let ry = r / InkGeometry.pageAspect
            return [CGPoint(x: start.x + r, y: start.y),
                    CGPoint(x: start.x - r, y: start.y),
                    CGPoint(x: start.x, y: start.y + ry),
                    CGPoint(x: start.x, y: start.y - ry)]
        case .polyline: return vertices
        }
    }

    func points() -> [CGPoint] {
        switch kind {
        case .line:
            let dx: CGFloat = end.x - start.x
            let dy: CGFloat = end.y - start.y
            var outline: [CGPoint] = []
            for index in 0...64 {
                let t: CGFloat = CGFloat(index) / 64
                outline.append(CGPoint(x: start.x + dx * t, y: start.y + dy * t))
            }
            return outline
        case .curve:
            // The curve passes through middle at t=0.5.
            let controlX: CGFloat = 2 * middle.x - (start.x + end.x) / 2
            let controlY: CGFloat = 2 * middle.y - (start.y + end.y) / 2
            var outline: [CGPoint] = []
            for index in 0...64 {
                let t: CGFloat = CGFloat(index) / 64
                let u: CGFloat = 1 - t
                let startWeight: CGFloat = u * u
                let controlWeight: CGFloat = 2 * u * t
                let endWeight: CGFloat = t * t
                let x: CGFloat = startWeight * start.x + controlWeight * controlX + endWeight * end.x
                let y: CGFloat = startWeight * start.y + controlWeight * controlY + endWeight * end.y
                outline.append(CGPoint(x: x, y: y))
            }
            return outline
        case .rectangle:
            let vertices: [CGPoint]
            if corners.count == 4 {
                vertices = corners
            } else {
                vertices = [start, CGPoint(x: end.x, y: start.y), end,
                            CGPoint(x: start.x, y: end.y)]
            }
            var outline: [CGPoint] = []
            for side in 0..<4 {
                let a: CGPoint = vertices[side]
                let b: CGPoint = vertices[(side + 1) % 4]
                let dx: CGFloat = b.x - a.x
                let dy: CGFloat = b.y - a.y
                for index in 0..<24 {
                    let t: CGFloat = CGFloat(index) / 24
                    outline.append(CGPoint(x: a.x + dx * t, y: a.y + dy * t))
                }
            }
            outline.append(vertices[0])
            return outline
        case .polyline:
            guard vertices.count > 1 else { return vertices }
            var outline: [CGPoint] = []
            for side in 0..<(vertices.count - 1) {
                let a = vertices[side], b = vertices[side + 1]
                let dx: CGFloat = b.x - a.x
                let dy: CGFloat = b.y - a.y
                for index in 0..<16 {
                    let t: CGFloat = CGFloat(index) / 16
                    outline.append(CGPoint(x: a.x + dx * t, y: a.y + dy * t))
                }
            }
            outline.append(vertices[vertices.count - 1])
            return outline
        case .circle:
            let dx: CGFloat = end.x - start.x
            let dy: CGFloat = (end.y - start.y) * InkGeometry.pageAspect
            let radius: CGFloat = hypot(dx, dy)
            var outline: [CGPoint] = []
            for index in 0...96 {
                let angle: CGFloat = CGFloat(index) * (2 * CGFloat.pi / 96)
                let x: CGFloat = start.x + radius * cos(angle)
                let y: CGFloat = start.y + radius * sin(angle) / InkGeometry.pageAspect
                outline.append(CGPoint(x: x, y: y))
            }
            return outline
        }
    }
}

struct InkStroke: Codable, Identifiable, Equatable {
    var id = UUID()
    var tool: DrawingTool = .fineliner
    var samples: [StrokeSample]
    var shape: InkShape? = nil

    mutating func setShape(_ newShape: InkShape) {
        let template = samples.first ?? StrokeSample(x: 0, y: 0, time: 0, force: 0,
                                                       altitude: 0, azimuth: 0)
        shape = newShape
        samples = newShape.points().enumerated().map { index, point in
            var sample = template
            sample.x = Double(point.x)
            sample.y = Double(point.y)
            sample.time = Double(index) / 96
            return sample
        }
    }
}

struct NotebookPage: Codable {
    // A5 is 148 × 210 mm. Coordinates in samples are normalized to this page.
    var widthMillimeters: Double = 148
    var heightMillimeters: Double = 210
    var strokes: [InkStroke] = []
}

// Kept separate from the view so erasing can split a stroke rather than delete
// every line that happens to intersect the eraser.
enum InkGeometry {
    // Radius measured in page-width units, so the eraser footprint is round
    // on a 148:210 page instead of an ellipse in screen coordinates.
    static let eraserRadius: CGFloat = 0.028
    static let pageAspect: CGFloat = 210 / 148

    static func distance(_ point: CGPoint, to a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return hypot(point.x - a.x, point.y - a.y) }
        let projection: CGFloat = (point.x - a.x) * dx + (point.y - a.y) * dy
        let t: CGFloat = max(0, min(1, projection / lengthSquared))
        let nearestX: CGFloat = a.x + t * dx
        let nearestY: CGFloat = a.y + t * dy
        return hypot(point.x - nearestX, point.y - nearestY)
    }

    // Stroke mode removes the whole source stroke on the first contact.
    // Fragment IDs from a prior standard erase are separate strokes already.
    static func eraseWholeStrokes(_ strokes: [InkStroke], at point: CGPoint,
                                  radius: CGFloat) -> [InkStroke] {
        let center = CGPoint(x: point.x, y: point.y * pageAspect)
        return strokes.filter { stroke in
            for (index, sample) in stroke.samples.enumerated() {
                let current = CGPoint(x: CGFloat(sample.x),
                                      y: CGFloat(sample.y) * pageAspect)
                if hypot(center.x - current.x, center.y - current.y) <= radius {
                    return false
                }
                if index > 0 {
                    let previous = stroke.samples[index - 1].point
                    let segmentStart = CGPoint(x: previous.x, y: previous.y * pageAspect)
                    if distance(center, to: segmentStart, current) <= radius {
                        return false
                    }
                }
            }
            return true
        }
    }

    static func erase(_ strokes: [InkStroke], at point: CGPoint, radius: CGFloat = eraserRadius) -> [InkStroke] {
        let physicalPoint = CGPoint(x: point.x, y: point.y * pageAspect)
        let atRightEdge: Bool = abs(physicalPoint.x - 1) <= radius
        let atLeftEdge: Bool = abs(physicalPoint.x) <= radius
        let atBottomEdge: Bool = abs(physicalPoint.y - pageAspect) <= radius
        let atTopEdge: Bool = abs(physicalPoint.y) <= radius
        var result: [InkStroke] = []
        for stroke in strokes {
            var fragment: [StrokeSample] = []
            var fragments: [[StrokeSample]] = []
            var hit = false
            for (index, sample) in stroke.samples.enumerated() {
                let p = CGPoint(x: CGFloat(sample.x), y: CGFloat(sample.y) * pageAspect)
                let near = hypot(physicalPoint.x - p.x, physicalPoint.y - p.y) <= radius
                let previous = index > 0 ? stroke.samples[index - 1].point : .zero
                let physicalPrevious = CGPoint(x: previous.x, y: previous.y * pageAspect)
                let crossing = index > 0 && distance(physicalPoint, to: physicalPrevious, p) <= radius
                if near || crossing {
                    hit = true
                    if !fragment.isEmpty {
                        fragments.append(fragment)
                        fragment.removeAll(keepingCapacity: true)
                    }
                } else {
                    fragment.append(sample)
                }
            }
            if !hit { result.append(stroke); continue }
            if !fragment.isEmpty { fragments.append(fragment) }
            for piece in fragments {
                // When an eraser crosses a paper edge, also remove the tail
                // running BEHIND that same edge. Never silently keep invisible
                // remnants just outside the page that reappear after panning.
                var kept = piece
                if hit {
                    kept = piece.filter { sample -> Bool in
                        let x: CGFloat = CGFloat(sample.x)
                        let y: CGFloat = CGFloat(sample.y) * pageAspect
                        if atRightEdge && x > 1 { return false }
                        if atLeftEdge && x < 0 { return false }
                        if atBottomEdge && y > pageAspect { return false }
                        if atTopEdge && y < 0 { return false }
                        return true
                    }
                }
                if !kept.isEmpty { result.append(InkStroke(samples: kept)) }
            }
        }
        return result
    }
}
