import UIKit

// One flat, lightly corner-rounded nib for both hover and actual rounded-marker ink.
// Its thin and long dimensions grow with the selected mm width.
// The capsule is horizontal at zero roll; Pencil Pro roll rotates it in the
// page plane. When the device has no roll samples, zero is a stable fallback.
public enum MarkerNib {
    public static func length(for inkWidth: CGFloat) -> CGFloat { max(5, inkWidth) }
    public static func height(for inkWidth: CGFloat) -> CGFloat { length(for: inkWidth) * 0.18 }

    public static func outline(at center: CGPoint, inkWidth: CGFloat, roll: CGFloat) -> [CGPoint] {
        let halfLength = length(for: inkWidth) / 2
        let halfHeight = height(for: inkWidth) / 2
        let radius = min(halfHeight * 0.88, halfLength * 0.30)
        let cosine = cos(roll), sine = sin(roll)
        // A modest corner fillet makes the zero-roll mark read as an already
        // started rectangle, while the same sweep is used by ink and hover.
        let corners: [(CGFloat, CGFloat, CGFloat)] = [
            (halfLength - radius, -halfHeight + radius, -.pi / 2),
            (halfLength - radius, halfHeight - radius, 0),
            (-halfLength + radius, halfHeight - radius, .pi / 2),
            (-halfLength + radius, -halfHeight + radius, .pi)]
        var outline: [CGPoint] = []
        outline.reserveCapacity(24)
        for (cx, cy, start) in corners {
            for i in 0...5 {
                let angle: CGFloat = start + CGFloat(i) * .pi / 10
                let localX: CGFloat = cx + radius * cos(angle)
                let localY: CGFloat = cy + radius * sin(angle)
                let rotatedX: CGFloat = localX * cosine - localY * sine
                let rotatedY: CGFloat = localX * sine + localY * cosine
                outline.append(CGPoint(x: center.x + rotatedX,
                                       y: center.y + rotatedY))
            }
        }
        return outline
    }

    // Convex hull of two consecutive impressions is their continuous swept
    // footprint; unlike sampling separate translucent stamps it has no gaps,
    // scallops or overlapping opacity. All segments join in ONE filled path.
    public static func sweptPath(points: [CGPoint], inkWidth: CGFloat, rolls: [CGFloat]) -> CGPath {
        sweptPath(points: points, widths: Array(repeating: inkWidth, count: points.count), rolls: rolls)
    }

    public static func sweptPath(points: [CGPoint], widths: [CGFloat], rolls: [CGFloat]) -> CGPath {
        let polygons = sweptPolygons(points: points, widths: widths, rolls: rolls)
        let path = CGMutablePath()
        guard let firstOutline = polygons.first else { return path }
        for polygon in polygons {
            appendOrientedPolygon(polygon, matching: firstOutline, to: path)
        }
        return path
    }

    /// V114: Returns the exact convex polygons forming this rounded highlighter stroke,
    /// shared 1:1 between Metal GPU 4x MSAA stencil tessellation and Core Graphics paths.
    public static func sweptPolygons(points: [CGPoint], inkWidth: CGFloat, rolls: [CGFloat]) -> [[CGPoint]] {
        sweptPolygons(points: points, widths: Array(repeating: inkWidth, count: points.count), rolls: rolls)
    }

    public static func sweptPolygons(points: [CGPoint], widths: [CGFloat], rolls: [CGFloat]) -> [[CGPoint]] {
        guard !points.isEmpty else { return [] }
        let maximumWidth = widths.max() ?? 5
        let minDistance = max(1.5, height(for: maximumWidth) * 0.12)
        let keptIndices = StrokePointDecimator.indices(points, minDistance: minDistance)
        var polygons: [[CGPoint]] = []
        polygons.reserveCapacity(keptIndices.count + 2)
        var previous: [CGPoint] = []
        var firstCap: [CGPoint]?
        var lastCap: [CGPoint]?
        for index in keptIndices {
            let point = points[index]
            let current = outline(at: point,
                                  inkWidth: widths.indices.contains(index) ? widths[index] : 5,
                                  roll: rolls.indices.contains(index) ? rolls[index] : 0)
            let polygon = previous.isEmpty ? current : hull(previous + current)
            if previous.isEmpty {
                firstCap = current
            }
            lastCap = current
            if polygon.count >= 3 { polygons.append(polygon) }
            previous = current
        }
        if let firstCap, firstCap.count >= 3 { polygons.append(firstCap) }
        if let lastCap, lastCap.count >= 3 { polygons.append(lastCap) }
        return polygons
    }

    /// Append a full nib impression as its own subpath with the same winding
    /// as the swept hull. Multiple subpaths in ONE fill do not increase
    /// opacity, and matching winding prevents a nonzero-winding hole at the
    /// ends. Convex hulls drop most of a terminal disc's outline, which made
    /// live Pencil ends look cut off and angular.
    public static func appendOrientedPolygon(_ polygon: [CGPoint],
                                      matching reference: [CGPoint],
                                      to path: CGMutablePath) {
        guard polygon.count >= 3 else { return }
        func area(_ vertices: [CGPoint]) -> CGFloat {
            guard vertices.count >= 3 else { return 0 }
            var sum: CGFloat = 0
            for index in vertices.indices {
                let a = vertices[index]
                let b = vertices[(index + 1) % vertices.count]
                sum += a.x * b.y - b.x * a.y
            }
            return sum
        }
        let ordered = area(polygon) * area(reference) < 0 ?
            Array(polygon.reversed()) : polygon
        path.move(to: ordered[0])
        for vertex in ordered.dropFirst() { path.addLine(to: vertex) }
        path.closeSubpath()
    }

    public static func hull(_ points: [CGPoint]) -> [CGPoint] {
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
