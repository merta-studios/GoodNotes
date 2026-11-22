import CoreGraphics
import Foundation

// Fit in PHYSICAL page-width coordinates: x is unchanged and y is scaled by
// the A5 aspect. That keeps circles circular, distances stable across zoom and
// the shape classifier independent of iPad orientation.
enum ShapeRecognition {
    private static let aspect = InkGeometry.pageAspect

    private static func physical(_ p: CGPoint) -> CGPoint {
        CGPoint(x: p.x, y: p.y * aspect)
    }

    private static func pagePoint(_ p: CGPoint) -> CGPoint {
        CGPoint(x: p.x, y: p.y / aspect)
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }

    // Bounded, iterative Ramer–Douglas–Peucker: important turns survive,
    // jitter on straight edges is discarded. No random point selection.
    static func simplify(_ points: [CGPoint], tolerance: CGFloat) -> [CGPoint] {
        guard points.count > 2 else { return points }
        var keep = [Bool](repeating: false, count: points.count)
        keep[0] = true
        keep[points.count - 1] = true
        var stack: [(Int, Int)] = [(0, points.count - 1)]
        var remaining = 64
        while let range = stack.popLast() {
            let first = range.0
            let last = range.1
            if last - first < 2 { continue }
            var farthest: CGFloat = 0
            var index = first
            for i in (first + 1)..<last {
                let d = InkGeometry.distance(points[i], to: points[first], points[last])
                if d > farthest { farthest = d; index = i }
            }
            if farthest > tolerance && remaining > 0 {
                keep[index] = true
                remaining -= 1
                stack.append((first, index))
                stack.append((index, last))
            }
        }
        return points.indices.compactMap { keep[$0] ? points[$0] : nil }
    }

    private static func rectangle(_ points: [CGPoint], candidates: [CGPoint],
                                  size: CGFloat, pageWidth: CGFloat, end: CGPoint) -> InkShape? {
        var bestError = CGFloat.greatestFiniteMagnitude
        var fitted: [CGPoint] = []
        var bestAngle: CGFloat = 0
        // Fit all four sides in physical page coordinates, including rotated rectangles.
        // Search physical orientations in three-degree steps. A fitted side
        // must not collapse to 0° just because one RDP edge is slightly shaky.
        for degree in stride(from: 0, through: 87, by: 3) {
            let angle = CGFloat(degree) * .pi / 180
            let ux = cos(angle), uy = sin(angle)
            let vx = -uy, vy = ux
            var loU = CGFloat.greatestFiniteMagnitude, hiU = -CGFloat.greatestFiniteMagnitude
            var loV = CGFloat.greatestFiniteMagnitude, hiV = -CGFloat.greatestFiniteMagnitude
            for p in points {
                let u = p.x * ux + p.y * uy
                let v = p.x * vx + p.y * vy
                loU = min(loU, u); hiU = max(hiU, u)
                loV = min(loV, v); hiV = max(hiV, v)
            }
            let spanU = hiU - loU, spanV = hiV - loV
            if min(spanU, spanV) < size * 0.13 { continue }
            let edgeTolerance = max(6 / pageWidth, size * 0.055)
            var counts = [Int](repeating: 0, count: 4)
            var error: CGFloat = 0
            for p in points {
                let u = p.x * ux + p.y * uy
                let v = p.x * vx + p.y * vy
                let lowU = abs(u - loU), highU = abs(u - hiU)
                let lowV = abs(v - loV), highV = abs(v - hiV)
                error += min(min(lowU, highU), min(lowV, highV))
                // Mid-sections must be populated on ALL four edges. A
                // triangle touches three sides at most; its missing fourth
                // side must not be invented as a random rectangle corner.
                if lowV < edgeTolerance && u > loU + spanU * 0.2 && u < hiU - spanU * 0.2 { counts[0] += 1 }
                if highV < edgeTolerance && u > loU + spanU * 0.2 && u < hiU - spanU * 0.2 { counts[1] += 1 }
                if lowU < edgeTolerance && v > loV + spanV * 0.2 && v < hiV - spanV * 0.2 { counts[2] += 1 }
                if highU < edgeTolerance && v > loV + spanV * 0.2 && v < hiV - spanV * 0.2 { counts[3] += 1 }
            }
            let minimumSupport = max(1, points.count / 48)
            if counts.contains(where: { $0 < minimumSupport }) { continue }
            // Require a single traversal of each edge in cyclic order. A
            // custom closed shape can accumulate support on all four bounds
            // without actually being a four-sided figure.
            var edges: [Int] = []
            for p in points {
                let u = p.x * ux + p.y * uy
                let v = p.x * vx + p.y * vy
                let distances = [abs(v - loV), abs(u - hiU), abs(v - hiV), abs(u - loU)]
                guard let nearest = distances.indices.min(by: { distances[$0] < distances[$1] }),
                      distances[nearest] < edgeTolerance * 1.5 else { continue }
                if edges.last != nearest { edges.append(nearest) }
            }
            if edges.count > 1 && edges.first == edges.last { edges.removeLast() }
            guard edges.count == 4, Set(edges).count == 4,
                  (0..<4).allSatisfy({ (edges[($0 + 1) % 4] - edges[$0] + 4) % 4 == 1 }) ||
                  (0..<4).allSatisfy({ (edges[$0] - edges[($0 + 1) % 4] + 4) % 4 == 1 }) else { continue }
            error /= CGFloat(points.count)
            // Almost axis-aligned quadrilaterals should prefer exact axes.
            let snapBias: CGFloat = min(angle, abs(.pi / 2 - angle)) < 5 * .pi / 180 ? 0.002 : 0
            if error - snapBias < bestError {
                bestError = error - snapBias
                bestAngle = angle
                let cornersUV = [CGPoint(x: loU, y: loV), CGPoint(x: hiU, y: loV),
                                 CGPoint(x: hiU, y: hiV), CGPoint(x: loU, y: hiV)]
                fitted = cornersUV.map { uv in
                    CGPoint(x: uv.x * ux + uv.y * vx,
                            y: uv.x * uy + uv.y * vy)
                }
            }
        }
        guard fitted.count == 4,
              bestError < max(5 / pageWidth, size * 0.038) else { return nil }
        // A barely tilted quadrilateral is truly axis-aligned, not merely
        // classified as straight while retaining a three-degree rotation.
        let straight = bestAngle < 5 * .pi / 180 ||
            abs(bestAngle - .pi / 2) < 5 * .pi / 180
        if straight {
            let x0 = points.map(\.x).min()!, x1 = points.map(\.x).max()!
            let y0 = points.map(\.y).min()!, y1 = points.map(\.y).max()!
            fitted = [CGPoint(x: x0, y: y0), CGPoint(x: x1, y: y0),
                      CGPoint(x: x1, y: y1), CGPoint(x: x0, y: y1)]
        }
        let corners = fitted.map { pagePoint($0) }
        let physicalEnd = physical(end)
        var handle = 0, nearest = CGFloat.greatestFiniteMagnitude
        for i in 0..<4 {
            let d = distance(physical(corners[i]), physicalEnd)
            if d < nearest { nearest = d; handle = i }
        }
        return InkShape(kind: .rectangle, start: corners[(handle + 2) % 4],
                        end: corners[handle], corners: corners, draggedCorner: handle)
    }

    private static func quadratic(_ points: [CGPoint]) -> (middle: CGPoint, error: CGFloat) {
        let start = points[0], end = points[points.count - 1]
        var distances: [CGFloat] = [0]
        for i in 1..<points.count {
            distances.append(distances[i - 1] + distance(points[i], points[i - 1]))
        }
        let total = max(0.00001, distances[distances.count - 1])
        var sum: CGFloat = 0, cx: CGFloat = 0, cy: CGFloat = 0
        for i in points.indices {
            let t = distances[i] / total, u = 1 - t, weight = 2 * t * u
            sum += weight * weight
            cx += weight * (points[i].x - u*u*start.x - t*t*end.x)
            cy += weight * (points[i].y - u*u*start.y - t*t*end.y)
        }
        let control = CGPoint(x: cx / max(0.00001, sum), y: cy / max(0.00001, sum))
        var error: CGFloat = 0
        for i in points.indices {
            let t = distances[i] / total, u = 1 - t
            let x = u*u*start.x + 2*u*t*control.x + t*t*end.x
            let y = u*u*start.y + 2*u*t*control.y + t*t*end.y
            error += distance(points[i], CGPoint(x: x, y: y))
        }
        let middle = CGPoint(x: (start.x + end.x) / 4 + control.x / 2,
                             y: (start.y + end.y) / 4 + control.y / 2)
        return (pagePoint(middle), error / CGFloat(points.count))
    }

    static func recognize(_ samples: [StrokeSample], pageWidth: CGFloat) -> InkShape? {
        guard samples.count >= 2, pageWidth > 0 else { return nil }
        // Reject duplicates so a stationary hold doesn't create phantom turns.
        var points: [CGPoint] = []
        let step = max(1, samples.count / 512)
        for i in stride(from: 0, to: samples.count, by: step) {
            let p = physical(samples[i].point)
            if let previous = points.last, distance(p, previous) < 0.7 / pageWidth { continue }
            points.append(p)
        }
        let final = physical(samples[samples.count - 1].point)
        if let previous = points.last, distance(previous, final) > 0.7 / pageWidth {
            points.append(final)
        }
        guard points.count >= 2 else { return nil }
        var minX = CGFloat.greatestFiniteMagnitude, maxX = -CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude, maxY = -CGFloat.greatestFiniteMagnitude
        for p in points {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        let size = hypot(maxX - minX, maxY - minY)
        guard size * pageWidth >= 12 else { return nil }
        let start = pagePoint(points[0]), end = pagePoint(points[points.count - 1])
        let closed = points.count >= 10 && min(maxX - minX, maxY - minY) * pageWidth > 16 &&
                     distance(points[0], points[points.count - 1]) < size * 0.33
        let tolerance = max(2.5 / pageWidth, size * 0.018)
        if closed {
            let center = CGPoint(x: (minX + maxX) / 2, y: (minY + maxY) / 2)
            var ring = points
            ring.append(points[0])
            var pivot = 1
            var farthest: CGFloat = 0
            for i in points.indices {
                let d = distance(points[i], points[0])
                if d > farthest { pivot = i; farthest = d }
            }
            let firstHalf = simplify(Array(points[0...pivot]), tolerance: tolerance)
            let secondHalf = simplify(Array(ring[pivot...]), tolerance: tolerance)
            let candidate = firstHalf + Array(secondHalf.dropFirst())
            // A smooth near-closed oval/circle has low NORMALIZED radial error.
            // Test this BEFORE rectangle support: noisy circles can populate
            // all four fitted edges and were being misclassified as squares.
            let rx = (maxX - minX) / 2, ry = (maxY - minY) / 2
            let normalizedError = points.reduce(CGFloat.zero) { sum, p in
                let r = hypot((p.x - center.x) / rx, (p.y - center.y) / ry)
                return sum + abs(r - 1)
            } / CGFloat(points.count)
            let aspectRatio = max(rx, ry) / max(0.00001, min(rx, ry))
            if candidate.count >= 6 && normalizedError < 0.15 {
                let centerPage = pagePoint(center)
                if aspectRatio < 1.18 {
                    let radius = (rx + ry) / 2
                    return InkShape(kind: .circle, start: centerPage,
                                    end: CGPoint(x: centerPage.x + radius, y: centerPage.y))
                }
                // A near-circular oval stays a circle; only visibly elongated
                // closed outlines become ellipses in physical page units.
                if aspectRatio >= 1.18 {
                    return InkShape(kind: .ellipse, start: centerPage,
                        end: CGPoint(x: centerPage.x + rx,
                                     y: centerPage.y + ry / aspect))
                }
            }
            // Triangle: exactly three strong direction changes and a real
            // closed fourth vertex, regardless of which corner began the pen.
            let corners = ShapeChains.strongCorners(candidate.map { pagePoint($0) },
                                                    pageWidth: pageWidth)
            if corners.count == 4,
               distance(physical(corners[0]), physical(corners[3])) < 18 / pageWidth {
                return InkShape(kind: .polyline, start: corners[0], end: corners[0],
                                vertices: [corners[0], corners[1], corners[2], corners[0]])
            }
            if candidate.count >= 3,
               let fitted = rectangle(points, candidates: candidate, size: size,
                                      pageWidth: pageWidth, end: end) {
                return fitted
            }
            let simplified = candidate.map { pagePoint($0) }
            return InkShape(kind: .polyline, start: start, end: end, vertices: simplified)
        }

        // Estimate the chord from several samples at each end; one shaky
        // endpoint must not turn an almost straight stroke into a polyline.
        let window = max(1, min(12, points.count / 10))
        var firstMean = CGPoint.zero, lastMean = CGPoint.zero
        for i in 0..<window {
            firstMean.x += points[i].x; firstMean.y += points[i].y
            lastMean.x += points[points.count - 1 - i].x
            lastMean.y += points[points.count - 1 - i].y
        }
        firstMean.x /= CGFloat(window); firstMean.y /= CGFloat(window)
        lastMean.x /= CGFloat(window); lastMean.y /= CGFloat(window)
        let dx = lastMean.x - firstMean.x, dy = lastMean.y - firstMean.y
        let baseline = max(0.00001, hypot(dx, dy))
        var lineError: CGFloat = 0, maxLineError: CGFloat = 0
        var backwards: CGFloat = 0
        var previousProjection: CGFloat?
        for p in points {
            let px = p.x - firstMean.x, py = p.y - firstMean.y
            let deviation = abs(px * dy - py * dx) / baseline
            lineError += deviation
            maxLineError = max(maxLineError, deviation)
            let projection = (px * dx + py * dy) / baseline
            if let previousProjection, previousProjection - projection > size * 0.04 {
                backwards += previousProjection - projection
            }
            previousProjection = projection
        }
        lineError /= CGFloat(points.count)
        let simplified = simplify(points, tolerance: tolerance)
        var hardCorner = false
        if simplified.count > 2 {
            for i in 1..<(simplified.count - 1) {
                let a = simplified[i - 1], b = simplified[i], c = simplified[i + 1]
                let ax = b.x - a.x, ay = b.y - a.y
                let bx = c.x - b.x, by = c.y - b.y
                if min(hypot(ax, ay), hypot(bx, by)) < size * 0.1 { continue }
                let angle = atan2(ax * by - ay * bx, ax * bx + ay * by)
                if abs(angle) > 0.6 { hardCorner = true; break }
            }
        }
        // A gentle bow (or low-frequency Pencil tremor) is still one line.
        // Backtracking, strong kinks and substantial arcs remain polylines/
        // curves. Test the maximum deviation as well as the mean so sparse
        // sharp corners cannot be hidden by many nearly straight samples.
        if baseline > size * 0.65 && backwards < size * 0.12 && !hardCorner &&
           lineError < max(3 / pageWidth, size * 0.06) &&
           maxLineError < max(6 / pageWidth, size * 0.12) {
            return InkShape(kind: .line, start: start, end: end)
        }
        var hasSharpTurn = false
        var previousTurn = 0
        var changesDirection = false
        if simplified.count >= 3 {
            for i in 1..<(simplified.count - 1) {
                let a = simplified[i - 1], b = simplified[i], c = simplified[i + 1]
                let ax = b.x - a.x, ay = b.y - a.y
                let bx = c.x - b.x, by = c.y - b.y
                let cross = ax * by - ay * bx
                let dot = ax * bx + ay * by
                let angle = atan2(cross, dot)
                if abs(angle) > 0.6 { hasSharpTurn = true }
                if abs(angle) > 0.55 {
                    let direction = angle > 0 ? 1 : -1
                    if previousTurn != 0 && direction != previousTurn { changesDirection = true }
                    previousTurn = direction
                }
            }
        }
        let fit = quadratic(points)
        let sharpSingleCorner = hasSharpTurn && simplified.count <= 4 &&
            fit.error > 3 / pageWidth
        if !changesDirection && !sharpSingleCorner && simplified.count <= 18 &&
           fit.error < max(5 / pageWidth, size * 0.08) {
            return InkShape(kind: .curve, start: start, end: end, middle: fit.middle)
        }
        return InkShape(kind: .polyline, start: start, end: end,
                        vertices: simplified.map { pagePoint($0) })
    }
}
