import UIKit

/// Keeps the endpoints while dropping points whose visual displacement is
/// below the nib-width-dependent antialiasing tolerance.
enum StrokePointDecimator {
    static func indices(_ points: [CGPoint], minDistance: CGFloat) -> [Int] {
        guard points.count > 2 else { return Array(points.indices) }
        var kept = [0]
        kept.reserveCapacity(points.count)
        for index in 1..<points.count {
            let previous = points[kept[kept.count - 1]]
            let point = points[index]
            if index == points.count - 1 ||
               hypot(point.x - previous.x, point.y - previous.y) >= minDistance {
                kept.append(index)
            }
        }
        return kept
    }
}

// A narrow, tall oval Pencil footprint. One swept silhouette gives the tape
// a continuous opaque ribbon; the shadow is exactly the SAME path translated.
enum TapeNib {
    static func outline(at center: CGPoint, height: CGFloat, roll: CGFloat) -> [CGPoint] {
        let halfHeight = max(4, height * 0.5)
        let halfWidth = max(1.0, halfHeight * 0.095)
        let c = cos(roll), s = sin(roll)
        var outline: [CGPoint] = []
        outline.reserveCapacity(24)
        for index in 0..<24 {
            let angle: CGFloat = CGFloat(index) * 2 * .pi / 24
            let x: CGFloat = halfWidth * cos(angle)
            let y: CGFloat = halfHeight * sin(angle)
            let rotatedX: CGFloat = x * c - y * s
            let rotatedY: CGFloat = x * s + y * c
            outline.append(CGPoint(x: center.x + rotatedX,
                                   y: center.y + rotatedY))
        }
        return outline
    }

    static func stabilizedRolls(_ rolls: [CGFloat]) -> [CGFloat] {
        guard let first = rolls.first else { return [] }
        var eased = first
        var result: [CGFloat] = []
        result.reserveCapacity(rolls.count)
        for roll in rolls {
            // Unwrap around 2π before low-pass filtering: a rotating Pencil
            // must not jump between +π and -π, or wobble at every sample.
            eased += atan2(sin(roll - eased), cos(roll - eased)) * 0.09
            result.append(eased)
        }
        return result
    }

    static func sweptPath(points: [CGPoint], height: CGFloat, rolls: [CGFloat]) -> CGPath {
        let polygons = sweptPolygons(points: points, height: height, rolls: rolls)
        let path = CGMutablePath()
        guard let firstOutline = polygons.first else { return path }
        for polygon in polygons {
            MarkerNib.appendOrientedPolygon(polygon, matching: firstOutline, to: path)
        }
        return path
    }

    /// V114: Returns the exact convex polygons forming this tape stroke,
    /// shared 1:1 between Metal GPU tessellation and Core Graphics paths.
    static func sweptPolygons(points: [CGPoint], height: CGFloat, rolls: [CGFloat]) -> [[CGPoint]] {
        guard !points.isEmpty else { return [] }
        let minDistance = max(1.5, height * 0.12)
        let keptIndices = StrokePointDecimator.indices(points, minDistance: minDistance)
        var polygons: [[CGPoint]] = []
        polygons.reserveCapacity(keptIndices.count + 2)
        var previous: [CGPoint] = []
        var firstCap: [CGPoint]?
        var lastCap: [CGPoint]?
        for index in keptIndices {
            let point = points[index]
            let current = outline(at: point, height: height,
                                  roll: rolls.indices.contains(index) ? rolls[index] : 0)
            let polygon = previous.isEmpty ? current : MarkerNib.hull(previous + current)
            if previous.isEmpty {
                firstCap = current
            }
            lastCap = current
            if polygon.count >= 3 { polygons.append(polygon) }
            previous = current
        }
        // V117: The end caps are DELIBERATELY not appended to `polygons` any more.
        // Consumers build a quad strip between CONSECUTIVE polygons; with the caps at the
        // array's end the last strip section connected the tape's END back to its START,
        // which drew a translucent shadow bridge between both ends. `polygons.first`
        // already contains the full first outline and `polygons.last` the full last one,
        // so the ends stay closed without a separate cap entry.
        _ = firstCap
        _ = lastCap
        return polygons
    }
}
