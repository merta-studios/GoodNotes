import UIKit

// A union of convex circular sweeps. Unlike the former left/right quadratic
// contour, a stationary loop or a sharp pressure turn cannot self-intersect
// and cut white holes out of the middle of the brush mark.
enum BrushNib {
    static func widthFactor(pressure: CGFloat, sensitivity: Int) -> CGFloat {
        let level = CGFloat(max(0, min(4, sensitivity))) / 4
        let force = max(0, min(1, pressure))
        // The selected millimetre width is the real brush body; pressure is
        // added on top. Multiplying a tiny base by a huge gain was what made
        // isolated spots balloon and made the smallest setting unusable.
        return 1.0 + (1.2 + 4.8 * level) * force
    }

    static func sweptPath(points: [CGPoint], widths: [CGFloat]) -> CGPath {
        let path = CGMutablePath()
        guard !points.isEmpty, points.count == widths.count else { return path }
        var previous: [CGPoint] = []
        var firstOutline: [CGPoint]?
        var firstCap: [CGPoint]?
        var lastCap: [CGPoint]?
        for i in points.indices {
            let radius = max(0.35, widths[i] / 2)
            var disc: [CGPoint] = []
            disc.reserveCapacity(20)
            for n in 0..<20 {
                let a = CGFloat(n) * .pi / 10
                disc.append(CGPoint(x: points[i].x + radius * cos(a),
                                    y: points[i].y + radius * sin(a)))
            }
            let hull = previous.isEmpty ? disc : MarkerNib.hull(previous + disc)
            if previous.isEmpty {
                firstOutline = hull
                firstCap = disc
            }
            lastCap = disc
            if let first = hull.first {
                path.move(to: first)
                for vertex in hull.dropFirst() { path.addLine(to: vertex) }
                path.closeSubpath()
            }
            previous = disc
        }
        if let firstOutline, let firstCap, let lastCap {
            MarkerNib.appendOrientedPolygon(firstCap, matching: firstOutline, to: path)
            MarkerNib.appendOrientedPolygon(lastCap, matching: firstOutline, to: path)
        }
        return path
    }
}
