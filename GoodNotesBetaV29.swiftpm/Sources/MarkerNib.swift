import UIKit

// One flat, maximally rounded nib for both hover and actual marker ink.
// The thin dimension and the long dimension grow with the selected mm width.
// The capsule is horizontal at zero roll; Pencil Pro roll rotates it in the
// page plane. When the device has no roll samples, zero is a stable fallback.
enum MarkerNib {
    static func length(for inkWidth: CGFloat) -> CGFloat { max(5, inkWidth) }
    static func height(for inkWidth: CGFloat) -> CGFloat { length(for: inkWidth) * 0.18 }

    static func outline(at center: CGPoint, inkWidth: CGFloat, roll: CGFloat) -> [CGPoint] {
        let radius = height(for: inkWidth) / 2
        let halfCenters = (length(for: inkWidth) - 2 * radius) / 2
        let cosine = cos(roll), sine = sin(roll)
        // Samples on both semicircular ends, including the two long straight
        // edges. The convex sweep between adjacent outlines cannot leave a
        // round center with unrelated rectangular end caps.
        let right = (0...10).map { index in
            let angle: CGFloat = -CGFloat.pi / 2 + CGFloat(index) * CGFloat.pi / 10
            return CGPoint(x: halfCenters + radius * cos(angle), y: radius * sin(angle))
        }
        let left = (0...10).map { index in
            let angle: CGFloat = CGFloat.pi / 2 + CGFloat(index) * CGFloat.pi / 10
            return CGPoint(x: -halfCenters + radius * cos(angle), y: radius * sin(angle))
        }
        return (right + left).map { p in
            CGPoint(x: center.x + p.x * cosine - p.y * sine,
                    y: center.y + p.x * sine + p.y * cosine)
        }
    }

    // Convex hull of two consecutive impressions is their continuous swept
    // footprint; unlike sampling separate translucent stamps it has no gaps,
    // scallops or overlapping opacity. All segments join in ONE filled path.
    static func sweptPath(points: [CGPoint], inkWidth: CGFloat, rolls: [CGFloat]) -> CGPath {
        let path = CGMutablePath()
        var previous: [CGPoint] = []
        for (index, point) in points.enumerated() {
            let current = outline(at: point, inkWidth: inkWidth,
                                  roll: rolls.indices.contains(index) ? rolls[index] : 0)
            let polygon = previous.isEmpty ? current : hull(previous + current)
            if let first = polygon.first {
                path.move(to: first)
                for vertex in polygon.dropFirst() { path.addLine(to: vertex) }
                path.closeSubpath()
            }
            previous = current
        }
        return path
    }

    private static func hull(_ points: [CGPoint]) -> [CGPoint] {
        let sorted = points.sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
        func turn(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> CGFloat {
            (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
        }
        var lower: [CGPoint] = [], upper: [CGPoint] = []
        for point in sorted {
            while lower.count >= 2 && turn(lower[lower.count - 2], lower[lower.count - 1], point) <= 0 {
                lower.removeLast()
            }
            lower.append(point)
        }
        for point in sorted.reversed() {
            while upper.count >= 2 && turn(upper[upper.count - 2], upper[upper.count - 1], point) <= 0 {
                upper.removeLast()
            }
            upper.append(point)
        }
        return Array(lower.dropLast()) + Array(upper.dropLast())
    }
}
