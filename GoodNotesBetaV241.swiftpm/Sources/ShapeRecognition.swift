import CoreGraphics
import Foundation

// Fit in PHYSICAL page-width coordinates: x is unchanged and y is scaled by
// the A5 aspect. That keeps circles circular, distances stable across zoom and
// the shape classifier independent of iPad orientation.
enum ShapeRecognition {
    private static var aspect: CGFloat { InkGeometry.pageAspect }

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

    private static func signedArea(_ ring: [CGPoint]) -> CGFloat {
        guard ring.count >= 3 else { return 0 }
        var sum: CGFloat = 0
        for i in 0..<ring.count {
            let a = ring[i]
            let b = ring[(i + 1) % ring.count]
            sum += a.x * b.y - b.x * a.y
        }
        return sum * 0.5
    }

    /// Andrew's monotone chain convex hull in O(N log N) for solidity computation.
    private static func convexHull(_ points: [CGPoint]) -> [CGPoint] {
        guard points.count >= 3 else { return points }
        let sorted = points.sorted { a, b in
            a.x != b.x ? a.x < b.x : a.y < b.y
        }
        func cross(_ o: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
            (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x)
        }
        var lower: [CGPoint] = []
        for p in sorted {
            while lower.count >= 2 && cross(lower[lower.count - 2], lower[lower.count - 1], p) <= 0 {
                lower.removeLast()
            }
            lower.append(p)
        }
        var upper: [CGPoint] = []
        for p in sorted.reversed() {
            while upper.count >= 2 && cross(upper[upper.count - 2], upper[upper.count - 1], p) <= 0 {
                upper.removeLast()
            }
            upper.append(p)
        }
        lower.removeLast()
        upper.removeLast()
        return lower + upper
    }

    /// Physical distance from a point to a closed polygon's boundary edges.
    private static func distanceToClosedPolygon(_ p: CGPoint, vertices: [CGPoint]) -> CGFloat {
        let n = vertices.count
        guard n >= 2 else { return .greatestFiniteMagnitude }
        var best = CGFloat.greatestFiniteMagnitude
        for i in 0..<n {
            let d = InkGeometry.distance(p, to: vertices[i], vertices[(i + 1) % n])
            if d < best { best = d }
        }
        return best
    }

    /// Evaluates apples-to-apples physical mean and max distance from uniform samples
    /// to a candidate closed polygon, normalized by stroke diagonal `size`.
    private static func polygonFitError(samples: [CGPoint],
                                        vertices: [CGPoint],
                                        size: CGFloat) -> (mean: CGFloat, max: CGFloat) {
        guard !samples.isEmpty, vertices.count >= 3, size > 0.0001 else {
            return (.greatestFiniteMagnitude, .greatestFiniteMagnitude)
        }
        var sum: CGFloat = 0
        var worst: CGFloat = 0
        for p in samples {
            let d = distanceToClosedPolygon(p, vertices: vertices)
            sum += d
            if d > worst { worst = d }
        }
        return ((sum / CGFloat(samples.count)) / size, worst / size)
    }

    /// Extracts clean non-redundant cyclic polygon vertices from a closed loop,
    /// merging near-coincident vertices and pruning near-collinear interior bends
    /// (including around the start/end seam!).
    private static func cleanClosedPolygonVertices(_ ring: [CGPoint],
                                                   size: CGFloat,
                                                   pageWidth: CGFloat,
                                                   rdpFactor: CGFloat = 0.036,
                                                   minTurnDegrees: CGFloat = 22) -> [CGPoint] {
        guard ring.count >= 4 else { return ring }
        var pivot = 1
        var farthest: CGFloat = 0
        for i in ring.indices {
            let d = distance(ring[i], ring[0])
            if d > farthest { pivot = i; farthest = d }
        }
        let tol = max(2.8 / pageWidth, size * rdpFactor)
        let firstHalf = simplify(Array(ring[0...pivot]), tolerance: tol)
        var backRing = Array(ring[pivot...])
        backRing.append(ring[0])
        let secondHalf = simplify(backRing, tolerance: tol)
        var verts = firstHalf + Array(secondHalf.dropFirst())
        if verts.count >= 2 && distance(verts[0], verts[verts.count - 1]) < max(4.0 / pageWidth, size * 0.04) {
            verts.removeLast()
        }
        // Merge consecutive vertices that are too close together.
        let minEdge = max(5.5 / pageWidth, size * 0.06)
        var merged = true
        while merged && verts.count > 3 {
            merged = false
            for i in 0..<verts.count {
                let next = (i + 1) % verts.count
                if distance(verts[i], verts[next]) < minEdge {
                    let mid = CGPoint(x: (verts[i].x + verts[next].x) * 0.5,
                                      y: (verts[i].y + verts[next].y) * 0.5)
                    verts[i] = mid
                    verts.remove(at: next)
                    merged = true
                    break
                }
            }
        }
        // Iteratively remove near-collinear vertices (cyclic around the entire loop).
        let minTurnRad = minTurnDegrees * .pi / 180
        var pruned = true
        while pruned && verts.count > 3 {
            pruned = false
            var smallestTurn = CGFloat.greatestFiniteMagnitude
            var smallestIdx = -1
            for i in 0..<verts.count {
                let prev = verts[(i - 1 + verts.count) % verts.count]
                let curr = verts[i]
                let next = verts[(i + 1) % verts.count]
                let ax = curr.x - prev.x, ay = curr.y - prev.y
                let bx = next.x - curr.x, by = next.y - curr.y
                guard hypot(ax, ay) > 0.0001, hypot(bx, by) > 0.0001 else { continue }
                let turn = abs(atan2(ax * by - ay * bx, ax * bx + ay * by))
                if turn < smallestTurn {
                    smallestTurn = turn
                    smallestIdx = i
                }
            }
            if smallestIdx >= 0 && smallestTurn < minTurnRad {
                verts.remove(at: smallestIdx)
                pruned = true
            }
        }
        return verts
    }

    /// Finds the maximum-area inscribed triangle on a uniformly resampled closed loop
    /// and refines its 3 vertices locally, then evaluates exact physical boundary error.
    /// Reliable even when a hand-drawn triangle has slightly rounded corners or overdrawn seam.
    private static func fitTriangle(_ uniform: [CGPoint],
                                    size: CGFloat) -> (vertices: [CGPoint], meanErr: CGFloat, maxErr: CGFloat)? {
        let n = uniform.count
        guard n >= 12 else { return nil }
        // Subsample to ~36 points for exact O(k^3) maximum-area inscribed triangle search (~7k ops, <0.1ms).
        let sub = resampleUniform(uniform, count: 36)
        let m = sub.count
        var bestArea: CGFloat = 0
        var bestI = 0, bestJ = 1, bestK = 2
        for i in 0..<(m - 2) {
            let a = sub[i]
            for j in (i + 1)..<(m - 1) {
                let b = sub[j]
                let abx = b.x - a.x, aby = b.y - a.y
                for k in (j + 1)..<m {
                    let c = sub[k]
                    let area = abs(abx * (c.y - a.y) - aby * (c.x - a.x)) * 0.5
                    if area > bestArea {
                        bestArea = area
                        bestI = i; bestJ = j; bestK = k
                    }
                }
            }
        }
        guard bestArea > size * size * 0.03 else { return nil }
        let triVerts = [sub[bestI], sub[bestJ], sub[bestK]]
        // Reject degenerate needle triangles whose shortest edge is tiny.
        let e0 = distance(triVerts[0], triVerts[1])
        let e1 = distance(triVerts[1], triVerts[2])
        let e2 = distance(triVerts[2], triVerts[0])
        guard min(e0, min(e1, e2)) > size * 0.14 else { return nil }
        let err = polygonFitError(samples: uniform, vertices: triVerts, size: size)
        return (triVerts, err.mean, err.max)
    }

    private struct RectangleFitResult {
        let shape: InkShape
        let meanErr: CGFloat
        let maxErr: CGFloat
        let areaFill: CGFloat
        let avgCornerRatio: CGFloat
        let maxCornerRatio: CGFloat
    }

    private static func rectangle(_ uniform: [CGPoint],
                                  polyArea: CGFloat,
                                  size: CGFloat, pageWidth: CGFloat, end: CGPoint) -> RectangleFitResult? {
        var bestScore = CGFloat.greatestFiniteMagnitude
        var bestMeanErr = CGFloat.greatestFiniteMagnitude
        var bestMaxErr = CGFloat.greatestFiniteMagnitude
        var bestAreaFill: CGFloat = 0
        var bestAvgCornerRatio: CGFloat = 1
        var bestMaxCornerRatio: CGFloat = 1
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
            let minSpan = min(spanU, spanV)
            if minSpan < size * 0.09 { return }

            // V100 (#2): Area fill ratio discriminates rectangles (~0.95) from ovals (~0.785),
            // triangles (~0.50), and irregular polygons cleanly!
            let obbArea = spanU * spanV
            let areaFill = polyArea / max(1e-7, obbArea)
            if areaFill < 0.83 || areaFill > 1.15 { return }

            let edgeTolerance = max(6.5 / pageWidth, size * 0.072)
            var counts = [Int](repeating: 0, count: 4)
            var errorSum: CGFloat = 0
            var worstError: CGFloat = 0
            // Track closest stroke distance to EACH of the 4 OBB corners!
            // Ovals stay > ~0.146*minSpan away from all 4 corners; triangles miss at least 1 corner!
            var cornerDists = [CGFloat](repeating: .greatestFiniteMagnitude, count: 4)
            let cornerUV = [
                CGPoint(x: loU, y: loV), CGPoint(x: hiU, y: loV),
                CGPoint(x: hiU, y: hiV), CGPoint(x: loU, y: hiV)
            ]
            for p in uniform {
                let u = p.x * ux + p.y * uy
                let v = p.x * vx + p.y * vy
                let lowU = abs(u - loU), highU = abs(u - hiU)
                let lowV = abs(v - loV), highV = abs(v - hiV)
                let d = min(min(lowU, highU), min(lowV, highV))
                errorSum += d
                if d > worstError { worstError = d }
                if lowV < edgeTolerance && u > loU + spanU * 0.16 && u < hiU - spanU * 0.16 { counts[0] += 1 }
                if highV < edgeTolerance && u > loU + spanU * 0.16 && u < hiU - spanU * 0.16 { counts[1] += 1 }
                if lowU < edgeTolerance && v > loV + spanV * 0.16 && v < hiV - spanV * 0.16 { counts[2] += 1 }
                if highU < edgeTolerance && v > loV + spanV * 0.16 && v < hiV - spanV * 0.16 { counts[3] += 1 }
                for ci in 0..<4 {
                    let cd = hypot(u - cornerUV[ci].x, v - cornerUV[ci].y)
                    if cd < cornerDists[ci] { cornerDists[ci] = cd }
                }
            }
            let minimumSupport = max(3, uniform.count / 28)
            if counts.contains(where: { $0 < minimumSupport }) { return }

            let avgCornerRatio = (cornerDists[0] + cornerDists[1] + cornerDists[2] + cornerDists[3]) / (4 * minSpan)
            let maxCornerRatio = cornerDists.max()! / minSpan
            // Reject ovals, triangles, pentagons/hexagons whose stroke stays far from OBB corners.
            if maxCornerRatio > 0.25 || avgCornerRatio > 0.175 { return }

            // Debounced cyclic edge traversal: all 4 edges visited in cyclic order.
            var runs: [(edge: Int, count: Int)] = []
            for p in uniform {
                let u = p.x * ux + p.y * uy
                let v = p.x * vx + p.y * vy
                let distances = [abs(v - loV), abs(u - hiU), abs(v - hiV), abs(u - loU)]
                guard let nearest = distances.indices.min(by: { distances[$0] < distances[$1] }),
                      distances[nearest] < edgeTolerance * 1.55 else { continue }
                if let last = runs.last, last.edge == nearest {
                    runs[runs.count - 1].count += 1
                } else {
                    runs.append((nearest, 1))
                }
            }
            let minRun = max(2, uniform.count / 30)
            var edges: [Int] = []
            for run in runs where run.count >= minRun {
                if edges.last != run.edge { edges.append(run.edge) }
            }
            if edges.count > 1 && edges.first == edges.last { edges.removeLast() }
            guard edges.count == 4, Set(edges).count == 4,
                  (0..<4).allSatisfy({ (edges[($0 + 1) % 4] - edges[$0] + 4) % 4 == 1 }) ||
                  (0..<4).allSatisfy({ (edges[$0] - edges[($0 + 1) % 4] + 4) % 4 == 1 }) else { return }

            let meanErr = (errorSum / CGFloat(uniform.count)) / size
            let maxErr = worstError / size
            let snapBias: CGFloat = min(angle, abs(.pi / 2 - angle)) < 6 * .pi / 180 ? 0.0025 : 0
            let score = meanErr + avgCornerRatio * 0.08 - snapBias
            if score < bestScore {
                bestScore = score
                bestMeanErr = meanErr
                bestMaxErr = maxErr
                bestAreaFill = areaFill
                bestAvgCornerRatio = avgCornerRatio
                bestMaxCornerRatio = maxCornerRatio
                bestAngle = angle
                fitted = cornerUV.map { uv in
                    CGPoint(x: uv.x * ux + uv.y * vx,
                            y: uv.x * uy + uv.y * vy)
                }
            }
        }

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
              bestMeanErr < max(7.0 / (pageWidth * max(0.001, size)), 0.056),
              bestMaxErr < max(16.0 / (pageWidth * max(0.001, size)), 0.145) else { return nil }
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
        return RectangleFitResult(shape: shape,
                                  meanErr: bestMeanErr,
                                  maxErr: bestMaxErr,
                                  areaFill: bestAreaFill,
                                  avgCornerRatio: bestAvgCornerRatio,
                                  maxCornerRatio: bestMaxCornerRatio)
    }

    private struct OvalFitResult {
        let shape: InkShape
        let radialError: CGFloat
        let physMeanErr: CGFloat
        let physMaxErr: CGFloat
        let areaRatio: CGFloat
    }

    /// Fits an arbitrarily oriented ellipse or circle in physical page space
    /// using arc-length-resampled PCA refined over nearby angles, snapping
    /// near-orthogonal orientations within ±8° to exact horizontal/vertical axes.
    /// Returns BOTH normalized radial error and true physical boundary distance error
    /// (in identical `distance / size` units as Rectangle & Polygon fits!).
    private static func fitOrientedOval(_ uniform: [CGPoint],
                                        polyArea: CGFloat,
                                        size: CGFloat) -> OvalFitResult? {
        guard uniform.count >= 12, size > 0.0001 else { return nil }
        let points = uniform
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

        func evaluateOval(at theta: CGFloat) -> (center: CGPoint, rx: CGFloat, ry: CGFloat,
                                                 radialErr: CGFloat, physMean: CGFloat, physMax: CGFloat)? {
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
            var physSum: CGFloat = 0
            var physMax: CGFloat = 0
            var quadrants = 0
            for p in points {
                let dx = p.x - centerPhys.x, dy = p.y - centerPhys.y
                let pu = dx * ux + dy * uy
                let pv = dx * vx + dy * vy
                let nu = pu / rx
                let nv = pv / ry
                let normR = hypot(nu, nv)
                radialError += abs(normR - 1)
                // First-order exact Euclidean distance to ellipse boundary along radial direction:
                let physD: CGFloat
                if normR > 0.0001 {
                    let bx = (pu / normR), by = (pv / normR)
                    // Normal vector on ellipse at (bx, by) is (bx/rx^2, by/ry^2)
                    let nx = bx / (rx * rx), ny = by / (ry * ry)
                    let nLen = max(1e-7, hypot(nx, ny))
                    let dotDiff = abs((pu - bx) * nx + (pv - by) * ny) / nLen
                    physD = min(hypot(pu - bx, pv - by), dotDiff)
                } else {
                    physD = min(rx, ry)
                }
                physSum += physD
                if physD > physMax { physMax = physD }
                let q = (nu >= 0 ? 0 : 1) + (nv >= 0 ? 0 : 2)
                quadrants |= (1 << q)
            }
            // Genuine closed circle/oval covers all 4 quadrants around its center.
            guard quadrants == 0b1111 else { return nil }
            let count = CGFloat(points.count)
            return (centerPhys, rx, ry, radialError / count, (physSum / count) / size, physMax / size)
        }

        var bestTheta = pcaTheta
        guard var best = evaluateOval(at: pcaTheta) else { return nil }
        for offset in stride(from: -18, through: 18, by: 3) where offset != 0 {
            let candidateTheta = pcaTheta + CGFloat(offset) * .pi / 180
            if let candidate = evaluateOval(at: candidateTheta), candidate.physMean < best.physMean {
                best = candidate
                bestTheta = candidateTheta
            }
        }
        let quarter = CGFloat.pi / 2
        let nearestAxis = (bestTheta / quarter).rounded() * quarter
        if abs(atan2(sin(bestTheta - nearestAxis), cos(bestTheta - nearestAxis))) < 8 * .pi / 180,
           let axisAligned = evaluateOval(at: nearestAxis),
           axisAligned.physMean <= best.physMean + 0.006 {
            best = axisAligned
            bestTheta = nearestAxis
        }
        let ovalArea = CGFloat.pi * best.rx * best.ry
        let areaRatio = polyArea / max(1e-7, ovalArea)
        guard areaRatio >= 0.78 && areaRatio <= 1.24,
              best.radialErr < 0.21,
              best.physMean < 0.056 else { return nil }

        let aspectRatio = max(best.rx, best.ry) / min(best.rx, best.ry)
        let centerPage = pagePoint(best.center)
        let shape: InkShape
        if aspectRatio <= 1.22 {
            let radius = (best.rx + best.ry) / 2
            shape = InkShape(kind: .circle, start: centerPage,
                             end: CGPoint(x: centerPage.x + radius, y: centerPage.y))
        } else {
            shape = InkShape(kind: .ellipse, start: centerPage,
                             end: CGPoint(x: centerPage.x + best.rx,
                                          y: centerPage.y + best.ry / aspect),
                             rotation: bestTheta)
        }
        return OvalFitResult(shape: shape,
                             radialError: best.radialErr,
                             physMeanErr: best.physMean,
                             physMaxErr: best.physMax,
                             areaRatio: areaRatio)
    }

    /// Snaps recognized Draw & Hold lines, rectangles, ovals, and individual
    /// polyline segments to exact 90° horizontal/vertical angles when close.
    static func snapRightAngles(_ shape: InkShape,
                                thresholdDegrees: CGFloat = 8,
                                pageWidth: CGFloat = 720,
                                maxEndpointSnapPoints: CGFloat = 11.5) -> InkShape {
        // V188 (#10): Snap based on physical endpoint distance to the snapped axis/ray
        // rather than a raw angle alone so long lines don't snap far more aggressively
        // than short lines! Cap angular fallback at `thresholdDegrees` for tiny strokes.
        let maxAngle = thresholdDegrees * .pi / 180
        let safePageW = max(120, pageWidth)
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
            let delta = abs(atan2(sin(angle - snapped), cos(angle - snapped)))
            let perpDistPt = length * sin(delta) * safePageW
            if perpDistPt <= maxEndpointSnapPoints && delta <= maxAngle {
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
            let edgeLen = hypot(dx, dy)
            guard edgeLen > 0.0005 else { return shape }
            let angle = atan2(dy, dx)
            let snapped = (angle / quarter).rounded() * quarter
            let delta = atan2(sin(snapped - angle), cos(snapped - angle))
            let perpDistPt = edgeLen * sin(abs(delta)) * safePageW
            guard perpDistPt <= maxEndpointSnapPoints * 1.25 && abs(delta) <= maxAngle * 1.15 else { return shape }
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
            let radius = max(0.01, max(abs(shape.end.x - shape.start.x),
                                       abs(shape.end.y - shape.start.y) * aspect) * 0.5)
            let arcDistPt = radius * sin(delta) * safePageW
            if arcDistPt <= maxEndpointSnapPoints * 1.25 && delta <= maxAngle * 1.15 {
                result.rotation = snapped
            }
            return result
        case .polyline:
            guard shape.vertices.count >= 2 else { return shape }
            var verts = shape.vertices
            let isClosed = shape.isClosed
            let segmentCount = verts.count - 1
            // V242 (#3e): Remember the open end gap — the 90° snap must never
            // pull an open end ONTO the start (false closed form when a corner
            // point and the start point lie close together).
            let wasOpenPolyline = !isClosed
            let origEndStartDist: CGFloat = (wasOpenPolyline && verts.count >= 2)
                ? hypot(verts[verts.count - 1].x - verts[0].x,
                        (verts[verts.count - 1].y - verts[0].y) * aspect)
                : 0
            for i in 0..<segmentCount {
                // Keep the closing vertex anchored to verts[0] on closed loops.
                if isClosed && i == segmentCount - 1 { continue }
                let a = verts[i], b = verts[i + 1]
                let dx = b.x - a.x
                let dy = (b.y - a.y) * aspect
                let segLen = hypot(dx, dy)
                guard segLen > 0.008 else { continue }
                let angle = atan2(dy, dx)
                let step = Int((angle / quarter).rounded())
                let snapped = CGFloat(step) * quarter
                let delta = abs(atan2(sin(angle - snapped), cos(angle - snapped)))
                let perpDistPt = segLen * sin(delta) * safePageW
                if perpDistPt <= maxEndpointSnapPoints && delta <= maxAngle {
                    let candidate: CGPoint = abs(step) % 2 == 0
                        ? CGPoint(x: b.x, y: a.y)
                        : CGPoint(x: a.x, y: b.y)
                    let closesFalsely = wasOpenPolyline && i == segmentCount - 1 &&
                        hypot(candidate.x - verts[0].x,
                              (candidate.y - verts[0].y) * aspect) < 0.0036 &&
                        origEndStartDist >= 0.0036
                    if !closesFalsely {
                        verts[i + 1] = candidate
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


    // MARK: - V242 (#3d/#3e): Unified segmentation pipeline.
    // Both Draw&Hold and the Draw Shape tool (incl. live preview) run through
    // this ONE pipeline: uniform arc-length resampling → corner detection →
    // per-span straight/Bézier classification (splitting into TWO Béziers
    // when one cannot fit) → assembly. This keeps recognition identical
    // everywhere and ends the old separate heuristics per tool.

    private static func polylineLength(_ pts: [CGPoint]) -> CGFloat {
        var total: CGFloat = 0
        for i in 1..<pts.count { total += distance(pts[i], pts[i - 1]) }
        return total
    }

    /// Uniform resample (2–5 pt spacing, 24–220 points) so hand speed and
    /// jitter distribution cannot bias corners or fits.
    private static func structureResample(_ points: [CGPoint], pageWidth: CGFloat) -> [CGPoint] {
        guard points.count >= 2 else { return points }
        let total = polylineLength(points)
        guard total > 0.00001 else { return points }
        let spacingPt = min(5.0, max(2.0, total * pageWidth * 0.004))
        let count = max(24, min(220, Int((total * pageWidth / spacingPt).rounded())))
        return resampleUniform(points, count: count)
    }

    /// Total signed turning angle walking the polyline (rad). A genuine loop
    /// sums to ≈ ±2π; open strokes stay well below that.
    private static func signedWindingAngle(_ u: [CGPoint]) -> CGFloat {
        guard u.count >= 3 else { return 0 }
        var sum: CGFloat = 0
        for i in 1..<(u.count - 1) {
            let ax = u[i].x - u[i - 1].x, ay = u[i].y - u[i - 1].y
            let bx = u[i + 1].x - u[i].x, by = u[i + 1].y - u[i].y
            if hypot(ax, ay) < 1e-7 || hypot(bx, by) < 1e-7 { continue }
            sum += atan2(ax * by - ay * bx, ax * bx + ay * by)
        }
        return sum
    }

    /// V242 (#3e): The final approach must head INTO the start point (or pass
    /// through it) — a nearby 90° corner point must never close an open form.
    private static func strokeApproachesStart(_ u: [CGPoint], passDist: CGFloat) -> Bool {
        guard u.count >= 4 else { return false }
        let n = u.count
        var minTail = CGFloat.greatestFiniteMagnitude
        let tailStart = max(0, Int(CGFloat(n) * 0.7))
        for i in tailStart..<n { minTail = min(minTail, distance(u[i], u[0])) }
        let passedStart = minTail <= passDist * 1.2
        let tailK = max(2, min(8, n / 18))
        let a = u[n - 1 - tailK], b = u[n - 1]
        let tx = b.x - a.x, ty = b.y - a.y
        let sx = u[0].x - b.x, sy = u[0].y - b.y
        let tl = hypot(tx, ty), sl = hypot(sx, sy)
        if tl < 1e-6 || sl < 1e-6 { return passedStart }
        let dot = (tx * sx + ty * sy) / (tl * sl)
        return dot > -0.25 || passedStart
    }

    /// Corner indices (incl. endpoints) via turning angle over an adaptive
    /// chord window (±k samples). Local maxima ≥ ~24° win.
    private static func cornerIndices(_ u: [CGPoint]) -> [Int] {
        let n = u.count
        guard n >= 5 else { return [0, max(0, n - 1)] }
        let k = max(2, min(7, n / 22))
        var turns = [CGFloat](repeating: 0, count: n)
        for i in 0..<n {
            let a = u[max(0, i - k)], b = u[i], c = u[min(n - 1, i + k)]
            let ax = b.x - a.x, ay = b.y - a.y
            let bx = c.x - b.x, by = c.y - b.y
            turns[i] = (hypot(ax, ay) < 1e-7 || hypot(bx, by) < 1e-7)
                ? 0 : abs(atan2(ax * by - ay * bx, ax * bx + ay * by))
        }
        let minTurn: CGFloat = 0.42 // ~24°
        var result: [Int] = [0]
        var i = 1
        while i < n - 1 {
            if turns[i] >= minTurn {
                var best = i
                var j = max(1, i - k)
                let jEnd = min(n - 2, i + k)
                while j <= jEnd {
                    if turns[j] > turns[best] { best = j }
                    j += 1
                }
                if turns[best] >= minTurn, best > result[result.count - 1] {
                    result.append(best)
                }
                i = best + k
            } else {
                i += 1
            }
        }
        if result[result.count - 1] != n - 1 { result.append(n - 1) }
        return result
    }

    private static func quadPoint(_ s: CGPoint, _ c: CGPoint, _ e: CGPoint, _ t: CGFloat) -> CGPoint {
        let u = 1 - t
        return CGPoint(x: u * u * s.x + 2 * u * t * c.x + t * t * e.x,
                       y: u * u * s.y + 2 * u * t * c.y + t * t * e.y)
    }

    /// Least-squares quadratic Bézier fit (arc-length t). Errors in physical
    /// units; `worst` = index of max error (split candidate).
    private static func fitQuadraticLSQ(_ pts: [CGPoint]) -> (control: CGPoint, mean: CGFloat, max: CGFloat, worst: Int) {
        let start = pts[0], end = pts[pts.count - 1]
        var distances: [CGFloat] = [0]
        distances.reserveCapacity(pts.count)
        for i in 1..<pts.count {
            distances.append(distances[i - 1] + distance(pts[i], pts[i - 1]))
        }
        let total = max(0.00001, distances[distances.count - 1])
        var sum: CGFloat = 0, cx: CGFloat = 0, cy: CGFloat = 0
        for i in pts.indices {
            let t = distances[i] / total, u = 1 - t, w = 2 * t * u
            sum += w * w
            cx += w * (pts[i].x - u * u * start.x - t * t * end.x)
            cy += w * (pts[i].y - u * u * start.y - t * t * end.y)
        }
        let control = CGPoint(x: cx / max(0.00001, sum), y: cy / max(0.00001, sum))
        var mean: CGFloat = 0, mx: CGFloat = 0, worst = 0
        for i in pts.indices {
            let t = distances[i] / total
            let d = distance(pts[i], quadPoint(start, control, end, t))
            mean += d
            if d > mx { mx = d; worst = i }
        }
        return (control, mean / CGFloat(pts.count), mx, worst)
    }

    /// Straight test in pt; end-trim retries forgive rounded hand corners at
    /// span boundaries (classification only — assembly keeps the node).
    private static func isStraightSpan(_ pts: [CGPoint], pageWidth: CGFloat) -> Bool {
        let n = pts.count
        guard n >= 3 else { return true }
        let totalLenPt = polylineLength(pts) * pageWidth
        let maxCap = max(2.6, totalLenPt * 0.055)
        let meanCap = max(1.3, totalLenPt * 0.022)
        for trimFraction in [0.0, 0.08, 0.16] {
            let trim = Int(CGFloat(n - 1) * trimFraction)
            let lo = trim, hi = n - 1 - trim
            guard hi - lo >= 2 else { continue }
            let a = pts[lo], b = pts[hi]
            let dx = b.x - a.x, dy = b.y - a.y
            let len = hypot(dx, dy)
            guard len > 1e-7 else { continue }
            var sum: CGFloat = 0, mx: CGFloat = 0
            for i in lo...hi {
                let d = abs((pts[i].x - a.x) * dy - (pts[i].y - a.y) * dx) / len * pageWidth
                sum += d
                mx = max(mx, d)
            }
            if mx <= maxCap && sum / CGFloat(hi - lo + 1) <= meanCap { return true }
        }
        return false
    }

    private enum SpanKind { case straight, curved }
    private struct SpanFit {
        var kind: SpanKind
        var startIndex: Int
        var endIndex: Int
        var control: CGPoint = .zero
    }

    private static func classifySpan(_ u: [CGPoint], _ a: Int, _ b: Int,
                                     pageWidth: CGFloat, depth: Int) -> [SpanFit] {
        let pts = Array(u[a...b])
        guard pts.count >= 3 else {
            return [SpanFit(kind: .straight, startIndex: a, endIndex: b)]
        }
        if isStraightSpan(pts, pageWidth: pageWidth) {
            return [SpanFit(kind: .straight, startIndex: a, endIndex: b)]
        }
        let fit = fitQuadraticLSQ(pts)
        let spanPt = polylineLength(pts) * pageWidth
        let meanCap = max(2.4, spanPt * 0.05)
        let maxCap = max(6.0, spanPt * 0.12)
        if fit.mean * pageWidth <= meanCap && fit.max * pageWidth <= maxCap {
            return [SpanFit(kind: .curved, startIndex: a, endIndex: b, control: fit.control)]
        }
        // V242 (#3d): One Bézier cannot make this bend (e.g. an S) — split at
        // the worst point and fit TWO Béziers (recursive, depth ≤ 2).
        if depth < 2 {
            let split = a + fit.worst
            if split > a + 1 && split < b - 1 {
                return classifySpan(u, a, split, pageWidth: pageWidth, depth: depth + 1)
                     + classifySpan(u, split, b, pageWidth: pageWidth, depth: depth + 1)
            }
        }
        return [SpanFit(kind: .curved, startIndex: a, endIndex: b, control: fit.control)]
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
        let rawEndDist = distance(points[0], points[points.count - 1])
        // V191 (#2): ONLY produce a closed/filled shape when the stroke ends DIRECTLY on
        // the start point (<= 2.6 pt, capped at 3.5% of shape size) — never beside it!
        let maxCloseDist = min(size * 0.035, 2.6 / pageWidth)
        let trimmed = rawEndDist <= maxCloseDist
            ? trimClosedOvershoot(points, size: size)
            : points
        let closureDist = distance(trimmed[0], trimmed[trimmed.count - 1])
        // V242 (#3d/#3e): Uniform structure points for the unified pipeline +
        // winding/approach gates so near-miss corners never close a form.
        let structurePoints = structureResample(points, pageWidth: pageWidth)
        let windingAngle = signedWindingAngle(structurePoints)
        let approachesStart = strokeApproachesStart(structurePoints, passDist: maxCloseDist)
        let closed = trimmed.count >= 8 && min(maxX - minX, maxY - minY) * pageWidth > 14 &&
                     pathLength > size * 1.65 &&
                     rawEndDist <= maxCloseDist &&
                     closureDist <= maxCloseDist &&
                     approachesStart && abs(windingAngle) >= 4.4
        let tolerance = max(2.5 / pageWidth, size * 0.018)
        if closed {
            // V100 (#2): Scale-invariant physical geometry classifier:
            // compares Solidity (convexity), Triangle fit, Custom N-gon fit,
            // Oriented Rectangle fit (with 4-corner proximity & area fill ratio),
            // and Oriented Circle/Ellipse fit in IDENTICAL physical boundary error units!
            var closedLoop = trimmed
            if distance(closedLoop[0], closedLoop[closedLoop.count - 1]) > 0.0005 {
                closedLoop.append(closedLoop[0])
            }
            let uniform = resampleUniform(closedLoop, count: 96)
            let polyArea = abs(signedArea(uniform))
            let hull = convexHull(uniform)
            let hullArea = abs(signedArea(hull))
            let solidity: CGFloat = hullArea > 1e-7 ? min(1, polyArea / hullArea) : 1

            // Helper to emit a cleanly closed `.polyline` from physical vertices.
            func closedPolyline(_ physVerts: [CGPoint]) -> InkShape {
                var pageVerts = physVerts.map { pagePoint($0) }
                if let firstV = pageVerts.first,
                   let lastV = pageVerts.last,
                   distance(physical(firstV), physical(lastV)) > 0.0005 {
                    pageVerts.append(firstV)
                }
                let s = pageVerts.first ?? start
                return InkShape(kind: .polyline, start: s, end: s, vertices: pageVerts)
            }

            // 1. Concave custom shapes (stars, arrows, L-shapes, crosses, hearts, crescents):
            // NEVER force concave shapes into rectangles or ovals!
            if solidity < 0.865 {
                let concaveVerts = cleanClosedPolygonVertices(
                    trimmed, size: size, pageWidth: pageWidth,
                    rdpFactor: 0.025, minTurnDegrees: 18)
                if concaveVerts.count >= 3 {
                    return closedPolyline(concaveVerts)
                }
            }

            // 2. Evaluate all candidate convex models in identical `distance / size` units.
            let rectFit = solidity >= 0.88
                ? rectangle(uniform, polyArea: polyArea, size: size, pageWidth: pageWidth, end: end)
                : nil
            let ovalFit = solidity >= 0.88
                ? fitOrientedOval(uniform, polyArea: polyArea, size: size)
                : nil
            let triFit = fitTriangle(uniform, size: size)
            let polyVerts = cleanClosedPolygonVertices(
                trimmed, size: size, pageWidth: pageWidth,
                rdpFactor: 0.036, minTurnDegrees: 24)
            let polyErr = polyVerts.count >= 3
                ? polygonFitError(samples: uniform, vertices: polyVerts, size: size)
                : (mean: CGFloat.greatestFiniteMagnitude, max: CGFloat.greatestFiniteMagnitude)

            // 3. Triangle check: a genuine triangle fits 3 straight edges tightly and beats
            //    any oval or rectangle approximation decisively (even with rounded hand corners).
            if let triFit {
                let ovalErr = ovalFit?.physMeanErr ?? .greatestFiniteMagnitude
                let rectErr = rectFit?.meanErr ?? .greatestFiniteMagnitude
                let triArea = abs(signedArea(triFit.vertices))
                let triSolidity = hullArea > 1e-7 ? triArea / hullArea : 1
                if triFit.meanErr < max(5.5 / (pageWidth * max(0.001, size)), 0.046),
                   triFit.maxErr < max(15.0 / (pageWidth * max(0.001, size)), 0.135),
                   triSolidity > 0.72,
                   triFit.meanErr < ovalErr * 0.90,
                   triFit.meanErr < rectErr * 1.05 {
                    return closedPolyline(triFit.vertices)
                }
            }

            // 4. Custom convex N-gon (pentagon, hexagon, house, octagon) or non-rectangular
            //    quadrilateral (trapezoid, kite, diamond) whose sharp polygon beats both oval & rect.
            if polyVerts.count >= 5 {
                let ovalErr = ovalFit?.physMeanErr ?? .greatestFiniteMagnitude
                let rectErr = rectFit?.meanErr ?? .greatestFiniteMagnitude
                // Count how many vertices have genuinely crisp polygon corners (>= 30°).
                var crispCorners = 0
                for i in 0..<polyVerts.count {
                    let prev = polyVerts[(i - 1 + polyVerts.count) % polyVerts.count]
                    let curr = polyVerts[i]
                    let next = polyVerts[(i + 1) % polyVerts.count]
                    let ax = curr.x - prev.x, ay = curr.y - prev.y
                    let bx = next.x - curr.x, by = next.y - curr.y
                    let turn = abs(atan2(ax * by - ay * bx, ax * bx + ay * by))
                    if turn >= 30 * .pi / 180 { crispCorners += 1 }
                }
                if crispCorners >= 4,
                   polyErr.mean < 0.036,
                   polyErr.mean < ovalErr * 0.68,
                   (rectFit == nil || polyErr.mean < rectErr * 0.68) {
                    return closedPolyline(polyVerts)
                }
            } else if polyVerts.count == 4, rectFit == nil {
                // Non-rectangular 4-sided shape (trapezoid / parallelogram / diamond / kite):
                // check if it fits 4 straight sides far better than an oval!
                let ovalErr = ovalFit?.physMeanErr ?? .greatestFiniteMagnitude
                if polyErr.mean < 0.036, polyErr.mean < ovalErr * 0.74 {
                    return closedPolyline(polyVerts)
                }
            }

            // 5. Direct Rectangle vs Oriented Oval/Circle showdown using physical distance,
            //    area-fill ratio (rect ~0.95 vs oval ~0.785), and 4-corner coverage.
            if let rectFit, let ovalFit {
                let rectScore = rectFit.meanErr
                    + max(0, 0.89 - rectFit.areaFill) * 0.18
                    + max(0, rectFit.avgCornerRatio - 0.10) * 0.25
                let ovalScore = ovalFit.physMeanErr
                    + abs(rectFit.areaFill - 0.785) * 0.14
                return rectScore <= ovalScore ? rectFit.shape : ovalFit.shape
            }
            if let rectFit {
                return rectFit.shape
            }
            if let ovalFit {
                return ovalFit.shape
            }

            // 6. Clean closed custom polygon fallback (never collapses into an arbitrary rect/oval).
            if polyVerts.count >= 3 {
                return closedPolyline(polyVerts)
            }
            let fallbackVerts = cleanClosedPolygonVertices(
                trimmed, size: size, pageWidth: pageWidth,
                rdpFactor: 0.022, minTurnDegrees: 14)
            return closedPolyline(fallbackVerts.isEmpty ? trimmed : fallbackVerts)
        }


        // V242 (#3d): OPEN path — unified segmentation (corners → per-span
        // straight/Bézier classification with two-Bézier splits → assembly).
        let u = structurePoints
        let corners = cornerIndices(u)
        var spans: [SpanFit] = []
        for ci in 0..<(corners.count - 1) {
            spans.append(contentsOf: classifySpan(u, corners[ci], corners[ci + 1],
                                                  pageWidth: pageWidth, depth: 0))
        }
        guard !spans.isEmpty else { return nil }
        if spans.allSatisfy({ $0.kind == .straight }) {
            var verts: [CGPoint] = []
            for span in spans {
                if verts.isEmpty { verts.append(pagePoint(u[span.startIndex])) }
                verts.append(pagePoint(u[span.endIndex]))
            }
            // Drop near-collinear interior vertices (false corners).
            if verts.count > 2 {
                var cleaned: [CGPoint] = [verts[0]]
                for i in 1..<(verts.count - 1) {
                    let p0 = cleaned[cleaned.count - 1], p1 = verts[i], p2 = verts[i + 1]
                    let ax = p1.x - p0.x, ay = (p1.y - p0.y) * aspect
                    let bx = p2.x - p1.x, by = (p2.y - p1.y) * aspect
                    let turn = abs(atan2(ax * by - ay * bx, ax * bx + ay * by))
                    if turn >= 0.18 { cleaned.append(p1) }
                }
                cleaned.append(verts[verts.count - 1])
                verts = cleaned
            }
            if verts.count == 2 {
                return InkShape(kind: .line, start: verts[0], end: verts[1])
            }
            if verts.count >= 3 {
                return InkShape(kind: .polyline, start: verts[0],
                                end: verts[verts.count - 1], vertices: verts)
            }
            return nil
        }
        if spans.count == 1, let only = spans.first, only.kind == .curved {
            let s = u[only.startIndex], e = u[only.endIndex]
            return InkShape(kind: .curve, start: pagePoint(s), end: pagePoint(e),
                            middle: pagePoint(quadPoint(s, only.control, e, 0.5)))
        }
        // Mixed spans / multiple curves: dense-fit sampling as Dynamic Curve
        // (one smooth object, editable like the Forms dynamic curves).
        var curveSamples: [CGPoint] = []
        for span in spans {
            let s = u[span.startIndex], e = u[span.endIndex]
            if curveSamples.isEmpty { curveSamples.append(pagePoint(s)) }
            switch span.kind {
            case .straight:
                curveSamples.append(pagePoint(e))
            case .curved:
                let slice = Array(u[span.startIndex...span.endIndex])
                let steps = max(2, min(40, Int((polylineLength(slice) * pageWidth / 3.5).rounded())))
                for step in 1...steps {
                    let t = CGFloat(step) / CGFloat(steps)
                    curveSamples.append(pagePoint(quadPoint(s, span.control, e, t)))
                }
            }
        }
        guard curveSamples.count >= 2 else { return nil }
        return InkShape(kind: .dynamicCurve, start: curveSamples[0],
                        end: curveSamples[curveSamples.count - 1],
                        vertices: curveSamples)

    }
}
