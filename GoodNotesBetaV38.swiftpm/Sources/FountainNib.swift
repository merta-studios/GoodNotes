import UIKit

// One silhouette for the complete fountain stroke. No per-segment overpainting:
// pressure, velocity, oval rotation and cap sharpness are independent inputs.
enum FountainNib {
    static func widthFactor(force: CGFloat, sensitivity: Int) -> CGFloat {
        BrushNib.widthFactor(pressure: force, sensitivity: sensitivity)
    }

    static func speedForce(distance: CGFloat, interval: TimeInterval) -> CGFloat {
        // In page pixels/second: slowly drawn downstrokes deposit more ink.
        let velocity = distance / max(0.004, CGFloat(interval))
        return max(0.08, min(0.9, 0.85 - velocity / 850))
    }

    static func sweptPath(points: [CGPoint], forces: [CGFloat], rolls: [CGFloat],
                          baseWidth: CGFloat, pressure: Int, rounding: Int,
                          sharpness: Int, rotates: Bool) -> CGPath {
        guard points.count > 1, points.count == forces.count,
              points.count == rolls.count else { return CGMutablePath() }
        let oval = CGFloat(max(0, min(3, rounding))) / 3
        let tip = CGFloat(max(0, min(100, sharpness))) / 100
        var lengths: [CGFloat] = [0]
        for i in 1..<points.count {
            lengths.append(lengths[i - 1] + hypot(points[i].x - points[i - 1].x,
                                                   points[i].y - points[i - 1].y))
        }
        let total = lengths[lengths.count - 1]
        let capLength = max(2, baseWidth * (0.6 + tip * 2.4))
        var widths: [CGFloat] = []
        widths.reserveCapacity(points.count)
        for i in points.indices {
            let a = points[max(0, i - 1)], b = points[min(points.count - 1, i + 1)]
            let tangent = atan2(b.y - a.y, b.x - a.x)
            // A circular nib ignores rotation. A wider oval is dramatically
            // anisotropic; only an opted-in Pencil Pro rotates the major axis.
            let axis = rotates && rounding > 0 ? rolls[i] : -.pi / 4
            let angle = axis - tangent
            let minor = 1 - 0.88 * oval
            let projected = sqrt(pow(sin(angle), 2) + pow(minor * cos(angle), 2))
            let edge = min(lengths[i], total - lengths[i])
            let taper = 1 - tip * (1 - min(1, edge / capLength)) * 0.96
            widths.append(max(0.35, baseWidth * widthFactor(force: forces[i], sensitivity: pressure)
                              * projected * taper))
        }
        return BrushNib.sweptPath(points: points, widths: widths)
    }
}
