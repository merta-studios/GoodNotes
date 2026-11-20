import CoreGraphics
import Foundation

// Deliberately small, deterministic QuickShape classifier. The fit is measured
// in physical page units so a circle remains circular on an A5 sheet.
enum ShapeRecognition {
    static func recognize(_ samples: [StrokeSample], pageWidth: CGFloat) -> InkShape? {
        guard samples.count >= 2 else { return nil }
        let points = samples.map(\.point)
        let aspect = InkGeometry.pageAspect
        let minX = points.map(\.x).min()!, maxX = points.map(\.x).max()!
        let minY = points.map(\.y).min()!, maxY = points.map(\.y).max()!
        let width = maxX - minX, height = (maxY - minY) * aspect
        let size = hypot(width, height)
        guard size * pageWidth >= 12 else { return nil }
        let start = points[0], end = points[points.count - 1]
        let center = CGPoint(x: (minX + maxX) / 2, y: (minY + maxY) / 2)
        let closed = points.count >= 10 && min(width, height) * pageWidth >= 12 &&
            hypot(end.x - start.x, (end.y - start.y) * aspect) < size * 0.24
        if closed {
            let radius = (width + height) / 4
            let radialError = points.reduce(CGFloat.zero) { error, p in
                error + abs(hypot(p.x - center.x, (p.y - center.y) * aspect) - radius)
            } / CGFloat(points.count)
            let boxError = points.reduce(CGFloat.zero) { error, p in
                let horizontal = min(abs(p.y - minY), abs(maxY - p.y)) * aspect
                let vertical = min(abs(p.x - minX), abs(maxX - p.x))
                return error + min(horizontal, vertical)
            } / CGFloat(points.count)
            // Four strong changes in direction yield the actual four corners,
            // including rotated/skewed quadrilaterals (not only bounding boxes).
            let n = points.count - 1 // closing sample repeats the first point
            let step = max(1, n / 20)
            let ranked = (0..<n).map { i -> (Int, CGFloat) in
                let before = points[(i - step + n) % n], after = points[(i + step) % n]
                let a = CGPoint(x: points[i].x - before.x,
                                y: (points[i].y - before.y) * aspect)
                let b = CGPoint(x: after.x - points[i].x,
                                y: (after.y - points[i].y) * aspect)
                let score = 1 - (a.x*b.x + a.y*b.y) /
                    max(0.000001, hypot(a.x, a.y) * hypot(b.x, b.y))
                return (i, score)
            }.sorted { $0.1 > $1.1 }
            var cornerIndices: [Int] = []
            for (index, score) in ranked where score > 0.35 {
                guard cornerIndices.allSatisfy({ other in
                    let gap = abs(index - other)
                    return min(gap, n - gap) >= max(2, n / 9)
                }) else { continue }
                cornerIndices.append(index)
                if cornerIndices.count == 4 { break }
            }
            if cornerIndices.count != 4 && (radialError < radius * 0.13 ||
                                            radialError < boxError * 1.25) {
                return InkShape(kind: .circle, start: center,
                                end: CGPoint(x: center.x + radius, y: center.y))
            }
            let vertices = cornerIndices.count == 4
                ? cornerIndices.sorted().map { points[$0] }
                : [CGPoint(x: minX, y: minY), CGPoint(x: maxX, y: minY),
                   CGPoint(x: maxX, y: maxY), CGPoint(x: minX, y: maxY)]
            let handle = vertices.indices.min { a, b in
                hypot(vertices[a].x - end.x, (vertices[a].y - end.y) * aspect) <
                hypot(vertices[b].x - end.x, (vertices[b].y - end.y) * aspect)
            } ?? 2
            return InkShape(kind: .rectangle, start: vertices[(handle + 2) % 4],
                            end: vertices[handle], corners: vertices, draggedCorner: handle)
        }
        let dx = end.x - start.x, dy = (end.y - start.y) * aspect
        let baseline = max(0.00001, hypot(dx, dy))
        let lineError = points.reduce(CGFloat.zero) { error, p in
            let px = p.x - start.x, py = (p.y - start.y) * aspect
            return error + abs(px * dy - py * dx) / baseline
        } / CGFloat(points.count)
        if lineError < size * 0.055 {
            return InkShape(kind: .line, start: start, end: end)
        }
        // Least-squares fit of the quadratic control point, parameterized by
        // traveled distance instead of sampling frequency. The stored middle
        // point lies ON the fitted Bézier at t=0.5.
        var distances: [CGFloat] = [0]
        for i in 1..<points.count {
            distances.append(distances[i - 1] + hypot(points[i].x - points[i-1].x,
                                                        (points[i].y - points[i-1].y) * aspect))
        }
        let total = max(0.00001, distances[distances.count - 1])
        var weightSum: CGFloat = 0, controlX: CGFloat = 0, controlY: CGFloat = 0
        for i in points.indices {
            let t = distances[i] / total, u = 1 - t, weight = 2 * t * u
            weightSum += weight * weight
            controlX += weight * (points[i].x - u*u*start.x - t*t*end.x)
            controlY += weight * (points[i].y - u*u*start.y - t*t*end.y)
        }
        let control = CGPoint(x: controlX / max(0.00001, weightSum),
                              y: controlY / max(0.00001, weightSum))
        let middle = CGPoint(x: (start.x + end.x) / 4 + control.x / 2,
                             y: (start.y + end.y) / 4 + control.y / 2)
        return InkShape(kind: .curve, start: start, end: end, middle: middle)
    }
}
