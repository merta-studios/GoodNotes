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

    /// Arc-length resamples a polyline into evenly spaced points so speed
    /// variations or seam pauses never bias oval PCA or rectangle edge fits.
    private static func resampleUniform(_ points: [CGPoint], count: Int) -> [CGPoint] {
        guard points.count >= 2, count >= 2 else { return points }
        var cumulative: [CGFloat] = [0]
        cumulative.reserveCapacity(points.count)
        for i in 1..<points.count {
            cumulative.append(cumulative[i - 1] + distance(points[i], points[i - 1]))
        }
        let total = cumulative[cumulative.count - 1]
        guard total > 0.00001 else { return points }
        var result: [CGPoint] = []
        result.reserveCapacity(count)
        var cursor = 0
        for step in 0..<count {
            let target = total * CGFloat(step) / CGFloat(count - 1)
            while cursor + 1 < cumulative.count && cumulative[cursor + 1] < target {
                cursor += 1
            }
            let next = min(points.count - 1, cursor + 1)
            let span = max(0.000001, cumulative[next] - cumulative[cursor])
            let t = min(1, max(0, (target - cumulative[cursor]) / span))
            let a = points[cursor], b = points[next]
            result.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
        }
        return result
    }

    /// Trims any overdrawn seam tail on a closed loop so overshooting the
    /// starting point never distorts circle, oval, or rectangle fits.
    private static func trimClosedOvershoot(_ points: [CGPoint], size: CGFloat) -> [CGPoint] {
        guard points.count >= 14 else { return points }
        let start = points[0]
        let searchStart = max(8, Int(CGFloat(points.count) * 0.62))
        var bestIndex = points.count - 1
        var bestDistance = distance(points[bestIndex], start)
        for i in searchStart..<points.count {
            let d = distance(points[i], start)
            if d < bestDistance {
                bestDistance = d
                bestIndex = i
            }
        }
        guard bestIndex < points.count - 2, bestDistance < size * 0.25 else { return points }
        return Array(points[0...bestIndex])
    }

    private static func rectangle(_ points: [CGPoint], candidates: [CGPoint],
                                  size: CGFloat, pageWidth: CGFloat, end: CGPoint) -> (shape: InkShape, error: CGFloat)? {
        let uniform = resampleUniform(points, count: min(96, max(48, points.count)))
        var bestScore = CGFloat.greatestFiniteMagnitude
        var bestRawError = CGFloat.greatestFiniteMagnitude
        var fitted: [CGPoint] = []
        var bestAngle: CGFloat = 0

        func evaluate(angle: CGFloat) {
            let ux = cos(angle), uy = sin(angle)
            let vx = -uy, vy = ux
            var loU = CGFloat.greatestFiniteMagnitude, hiU = -CGFloat.greatestFiniteMagnitude
            var loV = CGFloat.greatestFiniteMagnitude, hiV = -CGFloat.greatestFiniteMagnitude
            for p in uniform {
                let u = p.x * ux + p.y * uy
                let v = p.x * vx + p.y * vy
                loU = min(loU, u); hiU = max(hiU, u)
                loV = min(loV, v); hiV = max(hiV, v)
            }
            let spanU = hiU - loU, spanV = hiV - loV
            if min(spanU, spanV) < size * 0.09 { return }
            let edgeTolerance = max(7.5 / pageWidth, size * 0.088)
            var counts = [Int](repeating: 0, count: 4)
            var error: CGFloat = 0
            for p in uniform {
                let u = p.x * ux + p.y * uy
                let v = p.x * vx + p.y * vy
                let lowU = abs(u - loU), highU = abs(u - hiU)
                let lowV = abs(v - loV), highV = abs(v - hiV)
                error += min(min(lowU, highU), min(lowV, highV))
                // Mid-sections must be populated on ALL four edges. A
                // triangle touches three sides at most; its missing fourth
                // side must not be invented as a random rectangle corner.
                if lowV < edgeTolerance && u > loU + spanU * 0.18 && u < hiU - spanU * 0.18 { counts[0] += 1 }
                if highV < edgeTolerance && u > loU + spanU * 0.18 && u < hiU - spanU * 0.18 { counts[1] += 1 }
                if lowU < edgeTolerance && v > loV + spanV * 0.18 && v < hiV - spanV * 0.18 { counts[2] += 1 }
                if highU < edgeTolerance && v > loV + spanV * 0.18 && v < hiV - spanV * 0.18 { counts[3] += 1 }
            }
            let minimumSupport = max(2, uniform.count / 36)
            if counts.contains(where: { $0 < minimumSupport }) { return }
            // Debounced cyclic edge traversal: hand-drawn corners often bounce
            // 1–2 samples between adjacent sides; require sustained runs so
            // genuine rotated rectangles are never rejected by corner jitter.
            var runs: [(edge: Int, count: Int)] = []
            for p in uniform {
                let u = p.x * ux + p.y * uy
                let v = p.x * vx + p.y * vy
                let distances = [abs(v - loV), abs(u - hiU), abs(v - hiV), abs(u - loU)]
                guard let nearest = distances.indices.min(by: { distances[$0] < distances[$1] }),
                      distances[nearest] < edgeTolerance * 1.65 else { continue }
                if let last = runs.last, last.edge == nearest {
                    runs[runs.count - 1].count += 1
                } else {
                    runs.append((nearest, 1))
                }
            }
            let minRun = max(2, uniform.count / 32)
            var edges: [Int] = []
            for run in runs where run.count >= minRun {
                if edges.last != run.edge { edges.append(run.edge) }
            }
            if edges.count > 1 && edges.first == edges.last { edges.removeLast() }
            guard edges.count == 4, Set(edges).count == 4,
                  (0..<4).allSatisfy({ (edges[($0 + 1) % 4] - edges[$0] + 4) % 4 == 1 }) ||
                  (0..<4).allSatisfy({ (edges[$0] - edges[($0 + 1) % 4] + 4) % 4 == 1 }) else { return }
            error /= CGFloat(uniform.count)
            // Almost axis-aligned quadrilaterals should prefer exact axes.
            let snapBias: CGFloat = min(angle, abs(.pi / 2 - angle)) < 5 * .pi / 180 ? 0.002 : 0
            if error - snapBias < bestScore {
                bestScore = error - snapBias
                bestRawError = error
                bestAngle = angle
                let cornersUV = [CGPoint(x: loU, y: loV), CGPoint(x: hiU, y: loV),
                                 CGPoint(x: hiU, y: hiV), CGPoint(x: loU, y: hiV)]
                fitted = cornersUV.map { uv in
                    CGPoint(x: uv.x * ux + uv.y * vx,
                            y: uv.x * uy + uv.y * vy)
                }
            }
        }

        // Coarse 3° scan across all orientations followed by 1° refinement around
        // the best orientation so rotated rectangles align cleanly to any angle.
        for degree in stride(from: 0, through: 87, by: 3) {
            evaluate(angle: CGFloat(degree) * .pi / 180)
        }
        if !fitted.isEmpty {
            let centerDeg = Int((bestAngle * 180 / .pi).rounded())
            for delta in -3...3 {
                let deg = ((centerDeg + delta) % 90 + 90) % 90
                evaluate(angle: CGFloat(deg) * .pi / 180)
            }
        }
        guard fitted.count == 4,
              bestRawError < max(8.5 / pageWidth, size * 0.075) else { return nil }
        // Almost axis-aligned quadrilaterals snap cleanly to exact 90° axes.
        let straight = bestAngle < 8 * .pi / 180 ||
            abs(bestAngle - .pi / 2) < 8 * .pi / 180
        if straight {
            let x0 = uniform.map(\.x).min()!, x1 = uniform.map(\.x).max()!
            let y0 = uniform.map(\.y).min()!, y1 = uniform.map(\.y).max()!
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
        let shape = InkShape(kind: .rectangle, start: corners[(handle + 2) % 4],
                             end: corners[handle], corners: corners, draggedCorner: handle)
        return (shape, bestRawError / max(0.0001, size))
    }

    /// Fits an arbitrarily oriented ellipse or circle in physical page space
    /// using arc-length-resampled PCA refined over nearby angles, snapping
    /// near-orthogonal orientations within ±8° to exact horizontal/vertical axes.
    private static func fitOrientedOval(_ rawPoints: [CGPoint]) -> (shape: InkShape, error: CGFloat)? {
        guard rawPoints.count >= 8 else { return nil }
        let points = resampleUniform(rawPoints, count: 64)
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
        let pcaTheta: CGFloat = 0.5 * atan2(2 * cxy, cxx - cyy)

        func evaluateOval(at theta: CGFloat) -> (center: CGPoint, rx: CGFloat, ry: CGFloat, error: CGFloat)? {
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
            var quadrants = 0
            for p in points {
                let dx = p.x - centerPhys.x, dy = p.y - centerPhys.y
                let u = (dx * ux + dy * uy) / rx
                let v = (dx * vx + dy * vy) / ry
                radialError += abs(hypot(u, v) - 1)
                let q = (u >= 0 ? 0 : 1) + (v >= 0 ? 0 : 2)
                quadrants |= (1 << q)
            }
            // Genuine closed circle/oval covers all 4 quadrants around its center.
            guard quadrants == 0b1111 else { return nil }
            radialError /= CGFloat(points.count)
            return (centerPhys, rx, ry, radialError)
        }

        var bestTheta = pcaTheta
        guard var best = evaluateOval(at: pcaTheta) else { return nil }
        for offset in stride(from: -15, through: 15, by: 3) where offset != 0 {
            let candidateTheta = pcaTheta + CGFloat(offset) * .pi / 180
            if let candidate = evaluateOval(at: candidateTheta), candidate.error < best.error {
                best = candidate
                bestTheta = candidateTheta
            }
        }
        let quarter = CGFloat.pi / 2
        let nearestAxis = (bestTheta / quarter).rounded() * quarter
        if abs(atan2(sin(bestTheta - nearestAxis), cos(bestTheta - nearestAxis))) < 8 * .pi / 180,
           let axisAligned = evaluateOval(at: nearestAxis),
           axisAligned.error <= best.error + 0.015 {
            best = axisAligned
            bestTheta = nearestAxis
        }
        let aspectRatio = max(best.rx, best.ry) / min(best.rx, best.ry)
        let centerPage = pagePoint(best.center)
        if aspectRatio < 1.18 {
            let radius = (best.rx + best.ry) / 2
            let circle = InkShape(kind: .circle, start: centerPage,
                                  end: CGPoint(x: centerPage.x + radius, y: centerPage.y))
            return (circle, best.error)
        }
        let ellipse = InkShape(kind: .ellipse, start: centerPage,
                               end: CGPoint(x: centerPage.x + best.rx,
                                            y: centerPage.y + best.ry / aspect),
                               rotation: bestTheta)
        return (ellipse, best.error)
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
        case .curve, .circle, .dynamicCurve, .dynamicElbow:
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
        var pathLength: CGFloat = 0
        for i in 1..<points.count { pathLength += distance(points[i], points[i - 1]) }
        let trimmed = trimClosedOvershoot(points, size: size)
        let closureDist = distance(trimmed[0], trimmed[trimmed.count - 1])
        let closed = trimmed.count >= 8 && min(maxX - minX, maxY - minY) * pageWidth > 14 &&
                     pathLength > size * 1.65 &&
                     closureDist < size * 0.44
        let tolerance = max(2.5 / pageWidth, size * 0.018)
        if closed {
            var ring = trimmed
            ring.append(trimmed[0])
            var pivot = 1
            var farthest: CGFloat = 0
            for i in trimmed.indices {
                let d = distance(trimmed[i], trimmed[0])
                if d > farthest { pivot = i; farthest = d }
            }
            let firstHalf = simplify(Array(trimmed[0...pivot]), tolerance: tolerance)
            let secondHalf = simplify(Array(ring[pivot...]), tolerance: tolerance)
            let candidate = firstHalf + Array(secondHalf.dropFirst())
            let corners = ShapeChains.strongCorners(candidate.map { pagePoint($0) },
                                                    pageWidth: pageWidth)
            let ovalFit = fitOrientedOval(trimmed)
            let rectFit = candidate.count >= 3 ?
                rectangle(trimmed, candidates: candidate, size: size,
                          pageWidth: pageWidth, end: end) : nil
            // Triangle: three strong corners forming a closed loop wins over
            // noisy ellipse/rectangle fits.
            if corners.count == 4,
               distance(physical(corners[0]), physical(corners[3])) < 20 / pageWidth,
               (ovalFit?.error ?? 1) > 0.11 {
                return InkShape(kind: .polyline, start: corners[0], end: corners[0],
                                vertices: [corners[0], corners[1], corners[2], corners[0]])
            }
            // Compare rectangle vs oriented oval directly:
            // V99 (#3): Do NOT reject rectangles via `corners.count <= 6` — natural hand-drawn
            // rectangles with slightly rounded corners produce 7–10 `strongCorners` bends while
            // `rectangle(...)` has already verified 4 contiguous cyclic sides and tight edge fit.
            if let rectFit, let ovalFit {
                if rectFit.error * 2.0 < ovalFit.error {
                    return rectFit.shape
                }
                if ovalFit.error < 0.21 {
                    return ovalFit.shape
                }
                return rectFit.shape
            }
            if let rectFit {
                return rectFit.shape
            }
            if let ovalFit, ovalFit.error < 0.22 {
                return ovalFit.shape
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
