import UIKit

// One variable-width silhouette, filled once: translucent overpainting at
// consecutive pressure samples would expose individual bands at its edge.
enum BrushNib {
    static func widthFactor(pressure: CGFloat, sensitivity: Int) -> CGFloat {
        let level = CGFloat(max(0, min(4, sensitivity))) / 4
        let force = max(0, min(1, pressure))
        return 0.30 + (0.65 + 11.9 * level * level) * force
    }

    static func sweptPath(points: [CGPoint], widths: [CGFloat]) -> CGPath {
        let path = CGMutablePath()
        guard points.count >= 2, points.count == widths.count else { return path }
        var left: [CGPoint] = [], right: [CGPoint] = []
        left.reserveCapacity(points.count)
        right.reserveCapacity(points.count)
        for i in points.indices {
            let before = points[max(0, i - 1)]
            let after = points[min(points.count - 1, i + 1)]
            let dx = after.x - before.x, dy = after.y - before.y
            let length = max(0.001, hypot(dx, dy))
            let half = max(0.35, widths[i] / 2)
            let nx = -dy / length * half, ny = dx / length * half
            left.append(CGPoint(x: points[i].x + nx, y: points[i].y + ny))
            right.append(CGPoint(x: points[i].x - nx, y: points[i].y - ny))
        }
        // Build ONE continuous closed contour, including round endcaps.
        path.move(to: left[0])
        for i in 1..<left.count - 1 {
            let mid = CGPoint(x: (left[i].x + left[i + 1].x) / 2,
                              y: (left[i].y + left[i + 1].y) / 2)
            path.addQuadCurve(to: mid, control: left[i])
        }
        path.addQuadCurve(to: left[left.count - 1], control: left[left.count - 1])
        let endAngle = atan2(left.last!.y - points.last!.y,
                             left.last!.x - points.last!.x)
        path.addArc(center: points.last!, radius: max(0.35, widths.last! / 2),
                    startAngle: endAngle, endAngle: endAngle - .pi, clockwise: true)
        let reversed = Array(right.reversed())
        for i in 1..<reversed.count - 1 {
            let mid = CGPoint(x: (reversed[i].x + reversed[i + 1].x) / 2,
                              y: (reversed[i].y + reversed[i + 1].y) / 2)
            path.addQuadCurve(to: mid, control: reversed[i])
        }
        path.addQuadCurve(to: reversed[reversed.count - 1], control: reversed.last!)
        let startAngle = atan2(right[0].y - points[0].y,
                               right[0].x - points[0].x)
        path.addArc(center: points[0], radius: max(0.35, widths[0] / 2),
                    startAngle: startAngle, endAngle: startAngle - .pi, clockwise: true)
        path.closeSubpath()
        return path
    }
}
