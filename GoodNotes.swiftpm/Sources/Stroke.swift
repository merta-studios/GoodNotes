import CoreGraphics
import Foundation
import UIKit

// Coordinates are fractions of the A5 page, independent of the current zoom and screen.
// The model deliberately contains no encoder-to-disk, autosave, import or export yet.
enum DrawingTool: String, Codable {
    case fineliner, eraser
}

struct StrokeSample: Codable {
    var x: Double
    var y: Double
    var time: TimeInterval       // Seconds since the first sample in this stroke.
    var force: Double            // Normalized force, 0...1.
    var altitude: Double         // Pencil tilt in radians.
    var azimuth: Double          // Pencil direction in radians.

    var point: CGPoint { CGPoint(x: CGFloat(x), y: CGFloat(y)) }
}

struct InkStroke: Codable, Identifiable {
    var id = UUID()
    var tool: DrawingTool = .fineliner
    var samples: [StrokeSample]
}

struct NotebookPage: Codable {
    // A5 is 148 × 210 mm. Coordinates in samples are normalized to this page.
    let widthMillimeters: Double = 148
    let heightMillimeters: Double = 210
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
        let t = max(0, min(1, ((point.x - a.x) * dx + (point.y - a.y) * dy) / lengthSquared))
        return hypot(point.x - a.x - t * dx, point.y - a.y - t * dy)
    }

    static func erase(_ strokes: [InkStroke], at point: CGPoint, radius: CGFloat = eraserRadius) -> [InkStroke] {
        let physicalPoint = CGPoint(x: point.x, y: point.y * pageAspect)
        var result: [InkStroke] = []
        for stroke in strokes {
            var fragment: [StrokeSample] = []
            for (index, sample) in stroke.samples.enumerated() {
                let p = CGPoint(x: CGFloat(sample.x), y: CGFloat(sample.y) * pageAspect)
                let near = hypot(physicalPoint.x - p.x, physicalPoint.y - p.y) <= radius
                let previous = index > 0 ? stroke.samples[index - 1].point : .zero
                let physicalPrevious = CGPoint(x: previous.x, y: previous.y * pageAspect)
                let crossing = index > 0 && distance(physicalPoint, to: physicalPrevious, p) <= radius
                if near || crossing {
                    if !fragment.isEmpty {
                        result.append(InkStroke(samples: fragment))
                        fragment.removeAll(keepingCapacity: true)
                    }
                } else {
                    fragment.append(sample)
                }
            }
            if !fragment.isEmpty { result.append(InkStroke(samples: fragment)) }
        }
        return result
    }
}
