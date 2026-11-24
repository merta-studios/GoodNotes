import CoreGraphics

// Centerline coverage, not a one-pixel boundary collision. Uses physical page
// aspect so horizontal and vertical strokes count equal physical lengths.
enum SelectionCoverage {
    static func fraction(points: [CGPoint], aspect: CGFloat,
                         contains: (CGPoint) -> Bool) -> CGFloat {
        if points.count == 1 { return contains(points[0]) ? 1 : 0 }
        var total: CGFloat = 0
        var inside: CGFloat = 0
        for (a, b) in zip(points, points.dropFirst()) {
            let length = hypot(b.x - a.x, (b.y - a.y) * aspect)
            guard length > 0 else { continue }
            total += length
            for part in 0..<8 {
                let t = (CGFloat(part) + 0.5) / 8
                let sample = CGPoint(x: a.x + (b.x - a.x) * t,
                                     y: a.y + (b.y - a.y) * t)
                if contains(sample) { inside += length / 8 }
            }
        }
        return total > 0 ? inside / total : 0
    }
}
