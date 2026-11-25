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
              bestError < max(5.5 / pageWidth, size * 0.042) else { return nil }
        // Almost axis-aligned quadrilaterals snap cleanly to exact 90° axes.
        let straight = bestAngle < 9 * .pi / 180 ||
            abs(bestAngle - .pi / 2) < 9 * .pi / 180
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

    /// Fits an arbitrarily oriented ellipse or circle in physical page space
    /// using 2×2 covariance principal axes (PCA), snapping near-orthogonal
    /// orientations within ±9° to exact horizontal/vertical axes.
    private static func fitOrientedOval(_ points: [CGPoint]) -> (shape: InkShape, error: CGFloat)? {
        guard points.count >= 10 else { return nil }
        var meanX: CGFloat = 0, meanY: CGFloat = 0
        for p in points { meanX += p.x; meanY += p.y }
        meanX /= CGFloat(points.count)
        meanY /= CGFloat(points.count)
        var cxx: CGFloat = 0, cyy: CGFloat = 0, cxy: CGFloat = 0
        for p in points {
            let dx = p.x - meanX, dy = p.y - meanY
            cxx += dx * dx
            cyy += dy * dy
            cxy += dx * dy
        }
        var theta: CGFloat = 0.5 * atan2(2 * cxy, cxx - cyy)
        let quarter = CGFloat.pi / 2
        let nearestAxis = (theta / quarter).rounded() * quarter
        if abs(atan2(sin(theta - nearestAxis), cos(theta - nearestAxis))) < 9 * .pi / 180 {
            theta = nearestAxis
        }
        let ux = cos(theta), uy = sin(theta)
        let vx = -uy, vy = ux
        var loU = CGFloat.greatestFiniteMagnitude, hiU = -CGFloat.greatestFiniteMagnitude
        var loV = CGFloat.greatestFiniteMagnitude, hiV = -CGFloat.greatestFiniteMagnitude
        for p in points {
            let u = (p.x - meanX) * ux + (p.y - meanY) * uy
            let v = (p.x - meanX) * vx + (p.y - meanY) * vy
            loU = min(loU, u); hiU = max(hiU, u)
            loV = min(loV, v); hiV = max(hiV, v)
        }
        let rx = (hiU - loU) / 2
        let ry = (hiV - loV) / 2
        guard rx > 0.001, ry > 0.001 else { return nil }
        let midU = (loU + hiU) / 2, midV = (loV + hiV) / 2
        let centerPhys = CGPoint(x: meanX + midU * ux + midV * vx,
                                 y: meanY + midU * uy + midV * vy)
        var radialError: CGFloat = 0
        for p in points {
            let dx = p.x - centerPhys.x, dy = p.y - centerPhys.y
            let u = (dx * ux + dy * uy) / rx
            let v = (dx * vx + dy * vy) / ry
            radialError += abs(hypot(u, v) - 1)
        }
        radialError /= CGFloat(points.count)
        let aspectRatio = max(rx, ry) / min(rx, ry)
        let centerPage = pagePoint(centerPhys)
        if aspectRatio < 1.16 {
            let radius = (rx + ry) / 2
            let circle = InkShape(kind: .circle, start: centerPage,
                                  end: CGPoint(x: centerPage.x + radius, y: centerPage.y))
            return (circle, radialError)
        }
        let ellipse = InkShape(kind: .ellipse, start: centerPage,
                               end: CGPoint(x: centerPage.x + rx,
                                            y: centerPage.y + ry / aspect),
                               rotation: theta)
        return (ellipse, radialError)
    }

    /// Snaps recognized Draw & Hold lines, rectangles, ovals, and individual
    /// polyline segments to exact 90° horizontal/vertical angles when close.
    static func snapRightAngles(_ shape: InkShape,
                                thresholdDegrees: CGFloat = 8) -> InkShape {
        let threshold = thresholdDegrees * .pi / 180
        let quarter = CGFloat.pi / 2
        var result = shape
        switch shape.kind {
        case .line:
            let dx = shape.end.x - shape.start.x
            let dy = (shape.end.y - shape.start.y) * aspect
            let length = hypot(dx, dy)
            guard length > 0.0005 else { return shape }
            let angle = atan2(dy, dx)
            let step = Int((angle / quarter).rounded())
            let snapped = CGFloat(step) * quarter
            if abs(atan2(sin(angle - snapped), cos(angle - snapped))) <= threshold {
                if abs(step) % 2 == 0 {
                    result.end = CGPoint(x: shape.end.x, y: shape.start.y)
                } else {
                    result.end = CGPoint(x: shape.start.x, y: shape.end.y)
                }
            }
            return result
        case .rectangle:
            let corners = shape.normalizedCorners()
            guard corners.count == 4 else { return shape }
            let dx = corners[1].x - corners[0].x
            let dy = (corners[1].y - corners[0].y) * aspect
            guard hypot(dx, dy) > 0.0005 else { return shape }
            let angle = atan2(dy, dx)
            let snapped = (angle / quarter).rounded() * quarter
            let delta = atan2(sin(snapped - angle), cos(snapped - angle))
            guard abs(delta) <= threshold * 1.15 else { return shape }
            let cx = corners.reduce(CGFloat(0)) { $0 + $1.x } / 4
            let cy = corners.reduce(CGFloat(0)) { $0 + $1.y } / 4
            let c = cos(delta), s = sin(delta)
            let rotated = corners.map { p -> CGPoint in
                let ox = p.x - cx, oy = (p.y - cy) * aspect
                return CGPoint(x: cx + ox * c - oy * s,
                               y: cy + (ox * s + oy * c) / aspect)
            }
            result.corners = rotated
            let handle = (0..<4).contains(shape.draggedCorner) ? shape.draggedCorner : 2
            result.start = rotated[(handle + 2) % 4]
            result.end = rotated[handle]
            return result
        case .ellipse:
            let snapped = (shape.rotation / quarter).rounded() * quarter
            let delta = abs(atan2(sin(shape.rotation - snapped), cos(shape.rotation - snapped)))
            if delta <= threshold * 1.15 {
                result.rotation = snapped
            }
            return result
        case .polyline:
            guard shape.vertices.count >= 2 else { return shape }
            var verts = shape.vertices
            let isClosed = shape.isClosed
            let segmentCount = verts.count - 1
            for i in 0..<segmentCount {
                // Keep the closing vertex anchored to verts[0] on closed loops.
                if isClosed && i == segmentCount - 1 { continue }
                let a = verts[i], b = verts[i + 1]
                let dx = b.x - a.x
                let dy = (b.y - a.y) * aspect
                guard hypot(dx, dy) > 0.008 else { continue }
                let angle = atan2(dy, dx)
                let step = Int((angle / quarter).rounded())
                let snapped = CGFloat(step) * quarter
                if abs(atan2(sin(angle - snapped), cos(angle - snapped))) <= threshold {
                    if abs(step) % 2 == 0 {
                        verts[i + 1] = CGPoint(x: b.x, y: a.y)
                    } else {
                        verts[i + 1] = CGPoint(x: a.x, y: b.y)
                    }
                }
            }
            if isClosed && verts.count >= 4 {
                verts[verts.count - 1] = verts[0]
            }
            result.vertices = verts
            result.start = verts[0]
            result.end = verts[verts.count - 1]
            return result
        case .curve, .circle:
            return shape
        }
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
            let corners = ShapeChains.strongCorners(candidate.map { pagePoint($0) },
                                                    pageWidth: pageWidth)
            let ovalFit = fitOrientedOval(points)
            let rectFit = candidate.count >= 3 ?
                rectangle(points, candidates: candidate, size: size,
                          pageWidth: pageWidth, end: end) : nil
            // Triangle: three strong corners forming a closed loop wins over
            // noisy ellipse/rectangle fits.
            if corners.count == 4,
               distance(physical(corners[0]), physical(corners[3])) < 18 / pageWidth,
               (ovalFit?.error ?? 1) > 0.085 {
                return InkShape(kind: .polyline, start: corners[0], end: corners[0],
                                vertices: [corners[0], corners[1], corners[2], corners[0]])
            }
            // Prefer rectangle when the stroke clearly traces 4 crisp edges
            // (4–5 strong corners), and prefer circle/oriented oval when the
            // contour is smoothly curved (low radial error).
            if let rectFit, corners.count <= 6, (ovalFit?.error ?? 1) >= 0.075 {
                return rectFit
            }
            if let ovalFit, candidate.count >= 5, ovalFit.error < 0.135 {
                return ovalFit.shape
            }
            if let rectFit {
                return rectFit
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
