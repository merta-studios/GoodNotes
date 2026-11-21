import UIKit

// A narrow, tall oval Pencil footprint. One swept silhouette gives the tape
// a continuous opaque ribbon; the shadow is exactly the SAME path translated.
enum TapeNib {
    static func outline(at center: CGPoint, height: CGFloat, roll: CGFloat) -> [CGPoint] {
        let halfHeight = max(4, height * 0.5)
        let halfWidth = max(1.0, halfHeight * 0.095)
        let c = cos(roll), s = sin(roll)
        return (0..<24).map { index in
            let angle = CGFloat(index) * 2 * .pi / 24
            let x = halfWidth * cos(angle), y = halfHeight * sin(angle)
            return CGPoint(x: center.x + x * c - y * s,
                           y: center.y + x * s + y * c)
        }
    }

    static func sweptPath(points: [CGPoint], height: CGFloat, rolls: [CGFloat]) -> CGPath {
        let path = CGMutablePath()
        var previous: [CGPoint] = []
        for (index, point) in points.enumerated() {
            let current = outline(at: point, height: height,
                                  roll: rolls.indices.contains(index) ? rolls[index] : 0)
            let polygon = previous.isEmpty ? current : MarkerNib.hull(previous + current)
            if let first = polygon.first {
                path.move(to: first)
                for vertex in polygon.dropFirst() { path.addLine(to: vertex) }
                path.closeSubpath()
            }
            previous = current
        }
        return path
    }
}
