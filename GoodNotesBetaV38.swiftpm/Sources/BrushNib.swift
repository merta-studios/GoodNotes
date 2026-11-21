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
        // Pressure can jump between closely spaced Pencil samples. Refine the
        // silhouette in space before constructing its two quadratic edges:
        // this is still ONE fill, never visible overlapping fragments.
        var samples: [CGPoint] = []
        var diameters: [CGFloat] = []
        samples.reserveCapacity(points.count * 3)
        diameters.reserveCapacity(points.count * 3)
        for i in 0..<(points.count - 1) {
            let a = points[i], b = points[i + 1]
            let distance = hypot(b.x - a.x, b.y - a.y)
            let steps = min(5, max(1, Int(ceil(distance / max(1, min(widths[i], widths[i + 1]) * 0.5)))))
            let firstWidth = i == 0 ? widths[i] :
                (widths[i - 1] + 2 * widths[i] + widths[i + 1]) / 4
            let nextWidth = i + 2 < widths.count ?
                (widths[i] + 2 * widths[i + 1] + widths[i + 2]) / 4 : widths[i + 1]
            for step in 0..<steps {
                let t = CGFloat(step) / CGFloat(steps)
                let blend = t * t * (3 - 2 * t)
                samples.append(CGPoint(x: a.x + (b.x - a.x) * t,
                                       y: a.y + (b.y - a.y) * t))
                diameters.append(firstWidth + (nextWidth - firstWidth) * blend)
            }
        }
        samples.append(points[points.count - 1])
        diameters.append(widths[widths.count - 1])
        var left: [CGPoint] = [], right: [CGPoint] = []
        left.reserveCapacity(samples.count)
        right.reserveCapacity(samples.count)
        for i in samples.indices {
            let before = samples[max(0, i - 1)]
            let after = samples[min(samples.count - 1, i + 1)]
            let dx = after.x - before.x, dy = after.y - before.y
            let length = max(0.001, hypot(dx, dy))
            let half = max(0.35, diameters[i] / 2)
            let nx = -dy / length * half, ny = dx / length * half
            left.append(CGPoint(x: samples[i].x + nx, y: samples[i].y + ny))
            right.append(CGPoint(x: samples[i].x - nx, y: samples[i].y - ny))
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
