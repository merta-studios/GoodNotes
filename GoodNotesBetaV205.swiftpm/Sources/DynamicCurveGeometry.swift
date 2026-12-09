import CoreGraphics
import Foundation
import UIKit

/// V97 (#15): Geometry, freehand fitting, orthogonal elbow routing, arrowhead rendering,
/// and smart `.mixed` classification for Dynamic Curves (`.dynamicCurve`) and
/// Dynamic Elbow Curves (`.dynamicElbow`).
enum DynamicCurveGeometry {
    /// Fixed automatic physical corner radius (in page-width units) at every 90° bend
    /// of a Dynamic Elbow Curve — completely independent of the user's corner rounding setting.
    static let elbowAutoCornerRadius: CGFloat = 0.022

    // MARK: - 1. Dynamic Curve (V98 #9: Ultra-Smooth Natural C² Cubic Spline + Detour Boost)

    /// Computes natural C² cubic spline tangents in physical space, then boosts tangents at acute
    /// or tightly peaked interior vertices so the curve sweeps smoothly around a gentle detour
    /// instead of kinking sharply (e.g., two close points with a tall point between them).
    private static func smoothSplineTangents(phys: [CGPoint]) -> [CGPoint] {
        let n = phys.count
        guard n >= 2 else { return Array(repeating: .zero, count: n) }
        if n == 2 {
            let d = CGPoint(x: phys[1].x - phys[0].x, y: phys[1].y - phys[0].y)
            return [d, d]
        }

        func solveNatural1D(_ vals: [CGFloat]) -> [CGFloat] {
            var a = [CGFloat](repeating: 0, count: n)
            var b = [CGFloat](repeating: 4, count: n)
            var c = [CGFloat](repeating: 1, count: n)
            var rhs = [CGFloat](repeating: 0, count: n)
            b[0] = 2; c[0] = 1; rhs[0] = 3 * (vals[1] - vals[0])
            for i in 1..<(n - 1) {
                a[i] = 1; b[i] = 4; c[i] = 1
                rhs[i] = 3 * (vals[i + 1] - vals[i - 1])
            }
            a[n - 1] = 1; b[n - 1] = 2; c[n - 1] = 0
            rhs[n - 1] = 3 * (vals[n - 1] - vals[n - 2])
            for i in 1..<n {
                let w = a[i] / b[i - 1]
                b[i] -= w * c[i - 1]
                rhs[i] -= w * rhs[i - 1]
            }
            var m = [CGFloat](repeating: 0, count: n)
            m[n - 1] = rhs[n - 1] / b[n - 1]
            for i in stride(from: n - 2, through: 0, by: -1) {
                m[i] = (rhs[i] - c[i] * m[i + 1]) / b[i]
            }
            return m
        }

        let mx = solveNatural1D(phys.map { $0.x })
        let my = solveNatural1D(phys.map { $0.y })
        var tangents = (0..<n).map { CGPoint(x: mx[$0], y: my[$0]) }

        var didBoost = false
        for i in 1..<(n - 1) {
            let vinX = phys[i].x - phys[i - 1].x
            let vinY = phys[i].y - phys[i - 1].y
            let voutX = phys[i + 1].x - phys[i].x
            let voutY = phys[i + 1].y - phys[i].y
            let lin = hypot(vinX, vinY)
            let lout = hypot(voutX, voutY)
            guard lin > 1e-5, lout > 1e-5 else { continue }
            let uinX = vinX / lin, uinY = vinY / lin
            let uoutX = voutX / lout, uoutY = voutY / lout
            let dot = max(-1, min(1, uinX * uoutX + uinY * uoutY))
            guard dot < 0.35 else { continue }

            let sharpness = (0.35 - dot) / 1.35
            let tx = tangents[i].x
            let ty = tangents[i].y
            let tlen = hypot(tx, ty)
            let dirX: CGFloat
            let dirY: CGFloat
            if tlen > 1e-5 {
                dirX = tx / tlen
                dirY = ty / tlen
            } else {
                var px = -uinY
                var py = uinX
                let spanX = phys[i + 1].x - phys[i - 1].x
                let spanY = phys[i + 1].y - phys[i - 1].y
                if px * spanX + py * spanY < 0 {
                    px = -px; py = -py
                }
                dirX = px; dirY = py
            }
            let desired = max(tlen, (0.55 + 0.55 * sharpness) * min(lin, lout))
            tangents[i] = CGPoint(x: dirX * desired, y: dirY * desired)
            didBoost = true
        }

        if didBoost {
            tangents[0] = CGPoint(
                x: 1.5 * (phys[1].x - phys[0].x) - 0.5 * tangents[1].x,
                y: 1.5 * (phys[1].y - phys[0].y) - 0.5 * tangents[1].y)
            tangents[n - 1] = CGPoint(
                x: 1.5 * (phys[n - 1].x - phys[n - 2].x) - 0.5 * tangents[n - 2].x,
                y: 1.5 * (phys[n - 1].y - phys[n - 2].y) - 0.5 * tangents[n - 2].y)
        }
        return tangents
    }

    private static func evalCubicHermite(p0: CGPoint, p1: CGPoint,
                                         m0: CGPoint, m1: CGPoint, u: CGFloat) -> CGPoint {
        let u2 = u * u
        let u3 = u2 * u
        let h00 = 2 * u3 - 3 * u2 + 1
        let h10 = u3 - 2 * u2 + u
        let h01 = -2 * u3 + 3 * u2
        let h11 = u3 - u2
        return CGPoint(
            x: h00 * p0.x + h10 * m0.x + h01 * p1.x + h11 * m1.x,
            y: h00 * p0.y + h10 * m0.y + h01 * p1.y + h11 * m1.y)
    }

    /// Samples a smooth C² curve passing strictly through every control point in `controlPoints`.
    static func curvePoints(through controlPoints: [CGPoint], samplesPerSpan: Int = 28) -> [CGPoint] {
        guard controlPoints.count >= 2 else { return controlPoints }
        if controlPoints.count == 2 {
            let a = controlPoints[0], b = controlPoints[1]
            let steps = 48
            return (0...steps).map { i in
                let t = CGFloat(i) / CGFloat(steps)
                return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            }
        }
        let aspect = InkGeometry.pageAspect
        let phys = controlPoints.map { CGPoint(x: $0.x, y: $0.y * aspect) }
        let n = phys.count
        let tangents = smoothSplineTangents(phys: phys)

        var out: [CGPoint] = []
        let steps = max(12, samplesPerSpan)
        out.reserveCapacity((n - 1) * steps + 1)
        for seg in 0..<(n - 1) {
            let p0 = phys[seg], p1 = phys[seg + 1]
            let m0 = tangents[seg], m1 = tangents[seg + 1]
            let endStep = (seg == n - 2) ? steps : (steps - 1)
            for s in 0...endStep {
                let u = CGFloat(s) / CGFloat(steps)
                let pt = evalCubicHermite(p0: p0, p1: p1, m0: m0, m1: m1, u: u)
                out.append(CGPoint(x: pt.x, y: pt.y / aspect))
            }
        }
        return out
    }

    /// Evaluates the midpoint on each span of a `.dynamicCurve` for the paler `+` insertion handles.
    /// Only returns handles whose neighboring control points are sufficiently far apart on screen.
    static func curvePlusHandles(controlPoints: [CGPoint],
                                 paperRect: CGRect,
                                 minScreenSpacing: CGFloat = 54) -> [(insertIndex: Int, point: CGPoint)] {
        guard controlPoints.count >= 2, !paperRect.isEmpty else { return [] }
        let aspect = InkGeometry.pageAspect
        let phys = controlPoints.map { CGPoint(x: $0.x, y: $0.y * aspect) }
        let n = phys.count
        let tangents = smoothSplineTangents(phys: phys)

        var handles: [(insertIndex: Int, point: CGPoint)] = []
        for seg in 0..<(n - 1) {
            let aScreen = CGPoint(x: paperRect.minX + controlPoints[seg].x * paperRect.width,
                                  y: paperRect.minY + controlPoints[seg].y * paperRect.height)
            let bScreen = CGPoint(x: paperRect.minX + controlPoints[seg + 1].x * paperRect.width,
                                  y: paperRect.minY + controlPoints[seg + 1].y * paperRect.height)
            guard hypot(bScreen.x - aScreen.x, bScreen.y - aScreen.y) >= minScreenSpacing else {
                continue
            }
            let midPhys: CGPoint
            if n == 2 {
                midPhys = CGPoint(x: (phys[0].x + phys[1].x) * 0.5,
                                  y: (phys[0].y + phys[1].y) * 0.5)
            } else {
                midPhys = evalCubicHermite(p0: phys[seg], p1: phys[seg + 1],
                                           m0: tangents[seg], m1: tangents[seg + 1], u: 0.5)
            }
            handles.append((insertIndex: seg + 1,
                            point: CGPoint(x: midPhys.x, y: midPhys.y / aspect)))
        }
        return handles
    }

    /// Finds the best span insertion index `1...(controlPoints.count - 1)` when dragging directly
    /// on a `.dynamicCurve` contour at normalized page point `pagePoint`.
    static func nearestCurveInsertionIndex(controlPoints: [CGPoint],
                                           to pagePoint: CGPoint) -> (insertIndex: Int, distance: CGFloat) {
        guard controlPoints.count >= 2 else { return (1, .greatestFiniteMagnitude) }
        let aspect = InkGeometry.pageAspect
        let target = CGPoint(x: pagePoint.x, y: pagePoint.y * aspect)
        let phys = controlPoints.map { CGPoint(x: $0.x, y: $0.y * aspect) }
        let n = phys.count
        let tangents = smoothSplineTangents(phys: phys)

        var bestSeg = 0
        var bestDist = CGFloat.greatestFiniteMagnitude
        let subSteps = 20
        for seg in 0..<(n - 1) {
            var prev = phys[seg]
            for s in 1...subSteps {
                let u = CGFloat(s) / CGFloat(subSteps)
                let curr: CGPoint
                if n == 2 {
                    curr = CGPoint(x: phys[0].x + (phys[1].x - phys[0].x) * u,
                                   y: phys[0].y + (phys[1].y - phys[0].y) * u)
                } else {
                    curr = evalCubicHermite(p0: phys[seg], p1: phys[seg + 1],
                                            m0: tangents[seg], m1: tangents[seg + 1], u: u)
                }
                let d = InkGeometry.distance(target, to: prev, curr)
                if d < bestDist {
                    bestDist = d
                    bestSeg = seg
                }
                prev = curr
            }
        }
        return (bestSeg + 1, bestDist)
    }

    // MARK: - 2. Dynamic Elbow Curve (90° Orthogonal Routing + Automatic Corner Rounding)

    struct ElbowGripInfo {
        let point: CGPoint
        /// `nil` for Start (index 0) and End (last index); otherwise the segment index in `corners`.
        let segmentIndex: Int?
        let isHorizontal: Bool
    }

    /// Samples an orthogonal 90° polyline with fixed automatic corner rounding at every bend.
    static func elbowPoints(corners: [CGPoint]) -> [CGPoint] {
        let clean = sanitizedElbowCorners(corners)
        guard clean.count >= 2 else { return clean }
        let aspect = InkGeometry.pageAspect
        let phys = clean.map { CGPoint(x: $0.x, y: $0.y * aspect) }
        if phys.count == 2 {
            let a = phys[0], b = phys[1]
            let steps = 40
            return (0...steps).map { i in
                let t = CGFloat(i) / CGFloat(steps)
                return CGPoint(x: a.x + (b.x - a.x) * t, y: (a.y + (b.y - a.y) * t) / aspect)
            }
        }

        let n = phys.count
        var starts = [CGPoint](repeating: .zero, count: n)
        var ends = [CGPoint](repeating: .zero, count: n)
        var isRounded = [Bool](repeating: false, count: n)
        for i in 1..<(n - 1) {
            let prev = phys[i - 1], curr = phys[i], next = phys[i + 1]
            let v1x = prev.x - curr.x, v1y = prev.y - curr.y
            let v2x = next.x - curr.x, v2y = next.y - curr.y
            let d1 = hypot(v1x, v1y), d2 = hypot(v2x, v2y)
            guard d1 > 1e-4, d2 > 1e-4 else {
                starts[i] = curr; ends[i] = curr
                continue
            }
            let dot = (v1x * v2x + v1y * v2y) / (d1 * d2)
            // Only round genuine corners (not collinear 180° joints).
            guard abs(dot) < 0.96 else {
                starts[i] = curr; ends[i] = curr
                continue
            }
            let r = min(elbowAutoCornerRadius, min(d1, d2) * 0.44)
            guard r > 1e-4 else {
                starts[i] = curr; ends[i] = curr
                continue
            }
            starts[i] = CGPoint(x: curr.x + (v1x / d1) * r, y: curr.y + (v1y / d1) * r)
            ends[i] = CGPoint(x: curr.x + (v2x / d2) * r, y: curr.y + (v2y / d2) * r)
            isRounded[i] = true
        }

        var physOut: [CGPoint] = []
        physOut.reserveCapacity(n * 18)
        func appendLinear(from a: CGPoint, to b: CGPoint, steps: Int) {
            let d = hypot(b.x - a.x, b.y - a.y)
            guard d > 1e-6 else {
                if physOut.isEmpty { physOut.append(a) }
                return
            }
            let startIdx = physOut.isEmpty ? 0 : 1
            for s in startIdx...steps {
                let t = CGFloat(s) / CGFloat(steps)
                physOut.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            }
        }

        for seg in 0..<(n - 1) {
            let segStart = (seg == 0) ? phys[0] : (isRounded[seg] ? ends[seg] : phys[seg])
            let segEnd = (seg == n - 2) ? phys[n - 1] : (isRounded[seg + 1] ? starts[seg + 1] : phys[seg + 1])
            appendLinear(from: segStart, to: segEnd, steps: 12)
            let cornerIdx = seg + 1
            if cornerIdx < n - 1 && isRounded[cornerIdx] {
                let cStart = starts[cornerIdx]
                let ctrl = phys[cornerIdx]
                let cEnd = ends[cornerIdx]
                let arcSteps = 10
                for s in 1...arcSteps {
                    let t = CGFloat(s) / CGFloat(arcSteps)
                    let u = 1 - t
                    let x = u * u * cStart.x + 2 * u * t * ctrl.x + t * t * cEnd.x
                    let y = u * u * cStart.y + 2 * u * t * ctrl.y + t * t * cEnd.y
                    physOut.append(CGPoint(x: x, y: y))
                }
            }
        }
        return physOut.map { CGPoint(x: $0.x, y: $0.y / aspect) }
    }

    /// Returns all interactive handles for a `.dynamicElbow`:
    /// `[Start, midpoints of each intermediate segment..., End]`.
    static func elbowEditHandles(corners: [CGPoint]) -> [ElbowGripInfo] {
        guard corners.count >= 2 else { return [] }
        var grips: [ElbowGripInfo] = []
        grips.append(ElbowGripInfo(point: corners[0], segmentIndex: nil, isHorizontal: false))
        if corners.count >= 4 {
            for seg in 1..<(corners.count - 2) {
                let a = corners[seg], b = corners[seg + 1]
                let mid = CGPoint(x: (a.x + b.x) * 0.5, y: (a.y + b.y) * 0.5)
                let horizontal = abs(b.y - a.y) * InkGeometry.pageAspect <= abs(b.x - a.x)
                grips.append(ElbowGripInfo(point: mid, segmentIndex: seg, isHorizontal: horizontal))
            }
        }
        grips.append(ElbowGripInfo(point: corners[corners.count - 1], segmentIndex: nil, isHorizontal: false))
        return grips
    }

    /// Removes zero-length duplicates and collinear interior points while preserving orthogonal structure.
    static func sanitizedElbowCorners(_ corners: [CGPoint], collapseCollinear: Bool = false) -> [CGPoint] {
        guard corners.count >= 2 else { return corners }
        let aspect = InkGeometry.pageAspect
        var out: [CGPoint] = [corners[0]]
        for pt in corners.dropFirst() {
            if let last = out.last,
               hypot(pt.x - last.x, (pt.y - last.y) * aspect) < 1e-5 {
                continue
            }
            out.append(pt)
        }
        if out.count < 2 { return [corners[0], corners[corners.count - 1]] }
        if collapseCollinear && out.count >= 3 {
            var simplified: [CGPoint] = [out[0]]
            for i in 1..<(out.count - 1) {
                let a = simplified[simplified.count - 1]
                let b = out[i]
                let c = out[i + 1]
                let sameX = abs(a.x - b.x) < 1e-4 && abs(b.x - c.x) < 1e-4
                let sameY = abs(a.y - b.y) < 1e-4 && abs(b.y - c.y) < 1e-4
                if sameX || sameY { continue }
                simplified.append(b)
            }
            simplified.append(out[out.count - 1])
            out = simplified
        }
        return out
    }

    /// Builds a default orthogonal 3-segment Z/S connector (or 1-segment straight line if aligned)
    /// between `start` and `end`, matching the classic diagram connector geometry.
    static func defaultElbowCorners(from start: CGPoint, to end: CGPoint,
                                    preferHorizontalMiddle: Bool = true) -> [CGPoint] {
        let aspect = InkGeometry.pageAspect
        let dx = abs(end.x - start.x)
        let dy = abs(end.y - start.y) * aspect
        if dx < 0.008 {
            let x = (start.x + end.x) * 0.5
            return [CGPoint(x: x, y: start.y), CGPoint(x: x, y: end.y)]
        }
        if dy < 0.008 {
            let y = (start.y + end.y) * 0.5
            return [CGPoint(x: start.x, y: y), CGPoint(x: end.x, y: y)]
        }
        if preferHorizontalMiddle {
            // Vertical -> Horizontal (with center grip!) -> Vertical
            let midY = (start.y + end.y) * 0.5
            return [
                start,
                CGPoint(x: start.x, y: midY),
                CGPoint(x: end.x, y: midY),
                end
            ]
        } else {
            // Horizontal -> Vertical (with center grip!) -> Horizontal
            let midX = (start.x + end.x) * 0.5
            return [
                start,
                CGPoint(x: midX, y: start.y),
                CGPoint(x: midX, y: end.y),
                end
            ]
        }
    }

    /// V98 (#10): Collapses redundant interior corners/grips left behind after snapping a grip or
    /// endpoint onto a shared axis/height, ALWAYS preserving the Start and End endpoints.
    static func collapseRedundantElbowCorners(_ corners: [CGPoint],
                                              tolerance: CGFloat = 0.005) -> [CGPoint] {
        guard corners.count >= 2 else { return corners }
        let aspect = InkGeometry.pageAspect
        let start = corners[0]
        let end = corners[corners.count - 1]
        var pts = corners
        var changed = true
        var guardPasses = 0
        while changed && pts.count >= 3 && guardPasses < 16 {
            changed = false
            guardPasses += 1
            // Pass 1: Remove interior vertices that collapsed onto an adjacent vertex (keep Start & End).
            var dedup: [CGPoint] = [pts[0]]
            for i in 1..<(pts.count - 1) {
                let prev = dedup[dedup.count - 1]
                let curr = pts[i]
                if hypot(curr.x - prev.x, (curr.y - prev.y) * aspect) < tolerance {
                    changed = true
                    continue
                }
                dedup.append(curr)
            }
            // Drop trailing interior vertices sitting right on top of the preserved End point.
            while dedup.count >= 2 {
                let last = dedup[dedup.count - 1]
                if hypot(end.x - last.x, (end.y - last.y) * aspect) < tolerance {
                    dedup.removeLast()
                    changed = true
                } else {
                    break
                }
            }
            dedup.append(end)
            pts = dedup

            // Pass 2: Remove interior vertices collinear with their neighbors on X or Y
            // (this also cleans up 180° backtracks created when a grip snaps past a parallel segment).
            if pts.count >= 3 {
                var simplified: [CGPoint] = [pts[0]]
                for i in 1..<(pts.count - 1) {
                    let a = simplified[simplified.count - 1]
                    let b = pts[i]
                    let c = pts[i + 1]
                    let sameX = abs(a.x - b.x) < tolerance && abs(b.x - c.x) < tolerance
                    let sameY = abs(a.y - b.y) * aspect < tolerance && abs(b.y - c.y) * aspect < tolerance
                    if sameX || sameY {
                        changed = true
                        continue
                    }
                    simplified.append(b)
                }
                simplified.append(pts[pts.count - 1])
                pts = simplified
            }
        }
        if pts.count < 2 { return [start, end] }
        pts[0] = start
        pts[pts.count - 1] = end
        return pts
    }

    /// Moves Start (`isEnd == false`) or End (`isEnd == true`) of a `.dynamicElbow` cleanly
    /// while preserving strict 90° orthogonality of all attached segments, snapping smoothly
    /// onto aligned corner/endpoint axes when within `snapThreshold`.
    static func moveElbowEndpoint(corners: [CGPoint], isEnd: Bool, to target: CGPoint,
                                  snapThreshold: CGFloat = 0.015) -> [CGPoint] {
        guard corners.count >= 2 else { return corners }
        let aspect = InkGeometry.pageAspect
        var c = corners
        if c.count == 2 {
            // Straight 1-segment line: if dragged off-axis, promote smoothly to a 3-segment elbow.
            let wasHorizontal = abs(c[1].y - c[0].y) * aspect <= abs(c[1].x - c[0].x)
            let start = isEnd ? c[0] : target
            let end = isEnd ? target : c[1]
            let perpOffset = wasHorizontal
                ? abs(end.y - start.y) * aspect
                : abs(end.x - start.x)
            if perpOffset < max(0.012, snapThreshold) {
                return wasHorizontal
                    ? [CGPoint(x: start.x, y: isEnd ? start.y : target.y),
                       CGPoint(x: end.x, y: isEnd ? start.y : target.y)]
                    : [CGPoint(x: isEnd ? start.x : target.x, y: start.y),
                       CGPoint(x: isEnd ? start.x : target.x, y: end.y)]
            }
            return defaultElbowCorners(from: start, to: end, preferHorizontalMiddle: !wasHorizontal)
        }

        // V98 (#10): Snap dragged endpoint cleanly onto aligned corner/endpoint axes.
        var snappedTarget = target
        if snapThreshold > 0 {
            let n = c.count
            let skipIndices: Set<Int> = isEnd ? [n - 1, n - 2] : [0, 1]
            var bestXDist = snapThreshold
            var bestYDist = snapThreshold
            var bestX: CGFloat?
            var bestY: CGFloat?
            for idx in 0..<n where !skipIndices.contains(idx) {
                let dx = abs(target.x - c[idx].x)
                if dx <= bestXDist { bestXDist = dx; bestX = c[idx].x }
                let dy = abs(target.y - c[idx].y) * aspect
                if dy <= bestYDist { bestYDist = dy; bestY = c[idx].y }
            }
            if let bx = bestX { snappedTarget.x = bx }
            if let by = bestY { snappedTarget.y = by }
        }

        if !isEnd {
            let firstHorizontal = abs(c[1].y - c[0].y) * aspect <= abs(c[1].x - c[0].x)
            c[0] = snappedTarget
            if firstHorizontal {
                c[1].y = snappedTarget.y
            } else {
                c[1].x = snappedTarget.x
            }
        } else {
            let n = c.count
            let lastHorizontal = abs(c[n - 1].y - c[n - 2].y) * aspect <= abs(c[n - 1].x - c[n - 2].x)
            c[n - 1] = snappedTarget
            if lastHorizontal {
                c[n - 2].y = snappedTarget.y
            } else {
                c[n - 2].x = snappedTarget.x
            }
        }
        return c
    }

    /// Moves an intermediate orthogonal segment perpendicular to its axis so adjacent segments
    /// extend/shorten cleanly to stay 90°-connected, snapping to Start/End/parallel segments
    /// within `snapThreshold` (redundant corners/grips are auto-removed on release).
    static func moveElbowSegmentGrip(corners: [CGPoint], segmentIndex: Int, to target: CGPoint,
                                     snapThreshold: CGFloat = 0.015) -> [CGPoint] {
        guard segmentIndex >= 1, segmentIndex < corners.count - 2 else { return corners }
        let aspect = InkGeometry.pageAspect
        var c = corners
        let a = c[segmentIndex], b = c[segmentIndex + 1]
        let isHorizontal = abs(b.y - a.y) * aspect <= abs(b.x - a.x)
        if isHorizontal {
            var y = target.y
            if snapThreshold > 0 {
                var bestDist = snapThreshold
                var bestY: CGFloat?
                for idx in 0..<c.count where idx != segmentIndex && idx != segmentIndex + 1 {
                    let dy = abs(target.y - c[idx].y) * aspect
                    if dy <= bestDist { bestDist = dy; bestY = c[idx].y }
                }
                if let by = bestY { y = by }
            }
            c[segmentIndex].y = y
            c[segmentIndex + 1].y = y
        } else {
            var x = target.x
            if snapThreshold > 0 {
                var bestDist = snapThreshold
                var bestX: CGFloat?
                for idx in 0..<c.count where idx != segmentIndex && idx != segmentIndex + 1 {
                    let dx = abs(target.x - c[idx].x)
                    if dx <= bestDist { bestDist = dx; bestX = c[idx].x }
                }
                if let bx = bestX { x = bx }
            }
            c[segmentIndex].x = x
            c[segmentIndex + 1].x = x
        }
        return c
    }

    /// Splits the segment nearest to `pagePoint` to insert a brand-new draggable orthogonal grip,
    /// returning the updated corner list and the handle index of the newly created grip.
    static func insertElbowGrip(corners: [CGPoint],
                                at pagePoint: CGPoint,
                                maxDistance: CGFloat = .greatestFiniteMagnitude) -> (corners: [CGPoint], gripIndex: Int)? {
        guard corners.count >= 2 else { return nil }
        let aspect = InkGeometry.pageAspect
        let target = CGPoint(x: pagePoint.x, y: pagePoint.y * aspect)

        // Find nearest segment
        var bestSeg = 0
        var bestDist = CGFloat.greatestFiniteMagnitude
        for i in 0..<(corners.count - 1) {
            let a = CGPoint(x: corners[i].x, y: corners[i].y * aspect)
            let b = CGPoint(x: corners[i + 1].x, y: corners[i + 1].y * aspect)
            let d = InkGeometry.distance(target, to: a, b)
            if d < bestDist { bestDist = d; bestSeg = i }
        }
        guard bestDist <= maxDistance else { return nil }

        // 2-vertex straight segment -> promote directly into 3-segment Z-connector with 1 center grip!
        if corners.count == 2 {
            let a = corners[0], b = corners[1]
            let isHorizontal = abs(b.y - a.y) * aspect <= abs(b.x - a.x)
            let expanded: [CGPoint]
            if isHorizontal {
                // Split horizontal line into H -> V (grip at pagePoint.x) -> H? No:
                // dragging vertically off a horizontal line creates V -> H -> V? Keep start/end fixed:
                // Insert a horizontal jog in the middle: a -> (m1, a.y) -> (m1, py) -> (m2, py) -> (m2, b.y) -> b
                // Better yet: single step H -> V -> H requires endpoints at different Y, so for a straight
                // horizontal line A -> B, dragging at P makes a clean U-step with a horizontal grip at P!
                let spanX = b.x - a.x
                let leftX = a.x + spanX * 0.25
                let rightX = a.x + spanX * 0.75
                expanded = [
                    a,
                    CGPoint(x: leftX, y: a.y),
                    CGPoint(x: leftX, y: pagePoint.y),
                    CGPoint(x: rightX, y: pagePoint.y),
                    CGPoint(x: rightX, y: b.y),
                    b
                ]
                return (expanded, 2) // Horizontal middle segment grip (segmentIndex = 2)
            } else {
                let spanY = b.y - a.y
                let topY = a.y + spanY * 0.25
                let botY = a.y + spanY * 0.75
                expanded = [
                    a,
                    CGPoint(x: a.x, y: topY),
                    CGPoint(x: pagePoint.x, y: topY),
                    CGPoint(x: pagePoint.x, y: botY),
                    CGPoint(x: b.x, y: botY),
                    b
                ]
                return (expanded, 2) // Vertical middle segment grip (segmentIndex = 2)
            }
        }

        let a = corners[bestSeg], b = corners[bestSeg + 1]
        let isHorizontal = abs(b.y - a.y) * aspect <= abs(b.x - a.x)
        var next = corners
        if isHorizontal {
            // Split horizontal segment (a -> b) into H -> V -> H by inserting two corners at x = splitX.
            // Because segment bestSeg + 1 is vertical (if bestSeg < n-2), we actually get a brand new
            // vertical movable segment at x = splitX AND two independent horizontal heights!
            let minX = min(a.x, b.x), maxX = max(a.x, b.x)
            let clampedX = max(minX + (maxX - minX) * 0.15,
                               min(maxX - (maxX - minX) * 0.15, pagePoint.x))
            let midY = a.y
            let jogY = pagePoint.y
            let pMid1 = CGPoint(x: clampedX, y: midY)
            let pMid2 = CGPoint(x: clampedX, y: jogY)
            if bestSeg < corners.count - 2 {
                // Segment bestSeg + 1 is vertical at x = b.x, so shifting b.y to jogY keeps orthogonality!
                next[bestSeg + 1].y = jogY
                next.insert(contentsOf: [pMid1, pMid2], at: bestSeg + 1)
                // Segment bestSeg + 2 is the new horizontal segment (pMid2 -> b') -> gripIndex = bestSeg + 2
                return (next, bestSeg + 2)
            } else {
                // Last segment touching end: keep end fixed, shift bestSeg corner (`a.y`) instead!
                next[bestSeg].y = jogY
                next.insert(contentsOf: [CGPoint(x: clampedX, y: jogY), CGPoint(x: clampedX, y: midY)],
                            at: bestSeg + 1)
                return (next, bestSeg)
            }
        } else {
            // Split vertical segment (a -> b) into V -> H -> V at y = clampedY.
            let minY = min(a.y, b.y), maxY = max(a.y, b.y)
            let clampedY = max(minY + (maxY - minY) * 0.15,
                               min(maxY - (maxY - minY) * 0.15, pagePoint.y))
            let midX = a.x
            let jogX = pagePoint.x
            let pMid1 = CGPoint(x: midX, y: clampedY)
            let pMid2 = CGPoint(x: jogX, y: clampedY)
            if bestSeg < corners.count - 2 {
                next[bestSeg + 1].x = jogX
                next.insert(contentsOf: [pMid1, pMid2], at: bestSeg + 1)
                return (next, bestSeg + 2)
            } else {
                next[bestSeg].x = jogX
                next.insert(contentsOf: [CGPoint(x: jogX, y: clampedY), CGPoint(x: midX, y: clampedY)],
                            at: bestSeg + 1)
                return (next, bestSeg)
            }
        }
    }

    /// Removes an intermediate grip from a `.dynamicElbow` while keeping start & end fixed and
    /// all remaining segments orthogonal (90°). Returns `nil` if the grip cannot be removed.
    static func removeElbowGrip(corners: [CGPoint], gripIndex: Int) -> [CGPoint]? {
        let grips = elbowEditHandles(corners: corners)
        guard grips.indices.contains(gripIndex),
              let segIdx = grips[gripIndex].segmentIndex else { return nil }
        guard corners.count >= 4 else { return nil }
        let aspect = InkGeometry.pageAspect

        if corners.count == 4 {
            // Classic 3-segment Z/S path with 1 middle grip -> collapse cleanly to 2-segment L
            // (or straight 1-segment line if endpoints already align!).
            let start = corners[0], end = corners[3]
            if abs(start.x - end.x) < 0.008 || abs(start.y - end.y) * aspect < 0.008 {
                return [start, end]
            }
            let firstHorizontal = abs(corners[1].y - corners[0].y) * aspect <= abs(corners[1].x - corners[0].x)
            let bend = firstHorizontal
                ? CGPoint(x: end.x, y: start.y)
                : CGPoint(x: start.x, y: end.y)
            return [start, bend, end]
        }

        // Collapse segment `segIdx` (connecting corners[segIdx] -> corners[segIdx + 1])
        // by snapping its axis coordinate onto the preceding or following parallel segment.
        var c = corners
        let a = c[segIdx], b = c[segIdx + 1]
        let isHorizontal = abs(b.y - a.y) * aspect <= abs(b.x - a.x)
        if segIdx >= 2 {
            // Merge `segIdx` into the parallel segment `segIdx - 2` by moving its coordinate
            // to corners[segIdx - 1] and deleting corners[segIdx - 1] & corners[segIdx].
            if isHorizontal {
                c[segIdx + 1].y = c[segIdx - 1].y
            } else {
                c[segIdx + 1].x = c[segIdx - 1].x
            }
            c.removeSubrange((segIdx - 1)...segIdx)
        } else {
            // segIdx == 1, corners.count >= 5 -> merge into `segIdx + 2`
            if isHorizontal {
                c[segIdx].y = c[segIdx + 2].y
            } else {
                c[segIdx].x = c[segIdx + 2].x
            }
            c.removeSubrange((segIdx + 1)...(segIdx + 2))
        }
        return sanitizedElbowCorners(c, collapseCollinear: true)
    }

    // MARK: - 3. Freehand Fitting & Smart `.mixed` Forms Classification

    /// Converts a freehand stroke into a smooth `.dynamicCurve` with simplified control points.
    /// V205 (#32): physical stroke width in page-normalized x-units, so fitting
    /// tolerances grow with the ink the stroke actually covers (a thick marker hides
    /// deviation a hairline shows).
    private static func widthSlack(_ strokeWidthMM: CGFloat) -> CGFloat {
        max(0, strokeWidthMM) / max(1, InkGeometry.pageWidthMM)
    }

    static func fitDynamicCurve(samples: [StrokeSample],
                                startArrow: FormsArrowheadStyle = .none,
                                endArrow: FormsArrowheadStyle = .none,
                                strokeWidthMM: CGFloat = 0) -> InkShape? {
        guard samples.count >= 2 else { return nil }
        let aspect = InkGeometry.pageAspect
        let pts = samples.map(\.point)
        let totalLen = polylineLength(pts)
        guard totalLen >= 0.014 else { return nil } // Ignore simple taps / micro-dots
        let wSlack = widthSlack(strokeWidthMM)

        // Check if essentially a straight line -> 2 clean control points!
        // V205 (#32): tighter base (was 0.008 / chord*0.055) so a gently curved stroke
        // is not converted to a straight line too early; thick strokes get their slack back.
        let first = pts[0], last = pts[pts.count - 1]
        let chord = hypot(last.x - first.x, (last.y - first.y) * aspect)
        let maxDev = maxDeviationFromSegment(pts, a: first, b: last)
        if chord > 0.012 && maxDev < max(0.006, chord * 0.045) + wSlack * 0.6
            && totalLen < chord * 1.15 {
            return InkShape(kind: .dynamicCurve, start: first, end: last,
                            vertices: [first, last],
                            startArrowhead: startArrow, endArrowhead: endArrow)
        }

        // Simplify with adaptive RDP tolerance so natural bends stay smooth with clean handle count.
        // V205 (#32): tolerance now scales with the stroke width (+0.5 × width slack).
        var tol: CGFloat = max(0.011, min(0.028, totalLen * 0.032)) + wSlack * 0.5
        var simplified = rdpSimplify(pts, tolerance: tol)
        // Ensure we never end up with too many cluttered handles (cap gracefully at 12)
        while simplified.count > 12 && tol < 0.12 {
            tol *= 1.32
            simplified = rdpSimplify(pts, tolerance: tol)
        }
        // If curved arc collapsed down to 2 points despite real curvature, re-insert peak deviation point!
        if simplified.count == 2 && maxDev >= 0.008 {
            if let peak = farthestPointFromSegment(pts, a: first, b: last) {
                simplified = [first, peak, last]
            }
        }
        guard simplified.count >= 2 else { return nil }
        return InkShape(kind: .dynamicCurve,
                        start: simplified[0],
                        end: simplified[simplified.count - 1],
                        vertices: simplified,
                        startArrowhead: startArrow,
                        endArrowhead: endArrow)
    }

    /// Converts a freehand stroke into a `.dynamicElbow` (90°-only orthogonal connector).
    static func fitDynamicElbow(samples: [StrokeSample],
                                startArrow: FormsArrowheadStyle = .none,
                                endArrow: FormsArrowheadStyle = .none,
                                strokeWidthMM: CGFloat = 0) -> InkShape? {
        guard samples.count >= 2 else { return nil }
        let aspect = InkGeometry.pageAspect
        let pts = samples.map(\.point)
        let totalLen = polylineLength(pts)
        guard totalLen >= 0.014 else { return nil } // Ignore simple taps
        let wSlack = widthSlack(strokeWidthMM)

        let first = pts[0], last = pts[pts.count - 1]
        let dx = abs(last.x - first.x)
        let dy = abs(last.y - first.y) * aspect
        let chord = hypot(dx, dy)
        let maxDev = maxDeviationFromSegment(pts, a: first, b: last)

        // 1. Nearly straight stroke:
        // V205 (#32): tighter base (was 0.014 / chord*0.09) — "Einrasten nicht zu früh";
        // thick strokes get their visibility slack back via wSlack.
        if chord > 0.012 && maxDev < max(0.010, chord * 0.07) + wSlack * 0.6
            && totalLen < chord * 1.18 {
            let angle = atan2(dy, dx)
            // Within 16° of horizontal or vertical -> clean straight orthogonal line
            if angle < 16 * .pi / 180 {
                let midY = (first.y + last.y) * 0.5
                let corners = [CGPoint(x: first.x, y: midY), CGPoint(x: last.x, y: midY)]
                return InkShape(kind: .dynamicElbow, start: corners[0], end: corners[1],
                                vertices: corners,
                                startArrowhead: startArrow, endArrowhead: endArrow)
            } else if angle > 74 * .pi / 180 {
                let midX = (first.x + last.x) * 0.5
                let corners = [CGPoint(x: midX, y: first.y), CGPoint(x: midX, y: last.y)]
                return InkShape(kind: .dynamicElbow, start: corners[0], end: corners[1],
                                vertices: corners,
                                startArrowhead: startArrow, endArrowhead: endArrow)
            } else {
                // Diagonal line -> classic 3-segment Z-connector with 1 movable center grip!
                let preferHMiddle = dx >= dy
                let corners = defaultElbowCorners(from: first, to: last,
                                                  preferHorizontalMiddle: preferHMiddle)
                return InkShape(kind: .dynamicElbow, start: corners[0], end: corners[corners.count - 1],
                                vertices: corners,
                                startArrowhead: startArrow, endArrowhead: endArrow)
            }
        }

        // 2. Multi-segment stroke: extract dominant H/V segments via RDP and orthogonalize!
        // V205 (#32): slightly tighter base + width-dependent slack.
        let simplified = rdpSimplify(pts,
            tolerance: max(0.011, min(0.030, totalLen * 0.040)) + wSlack * 0.5)
        guard simplified.count >= 2 else { return nil }
        var corners: [CGPoint] = [simplified[0]]
        var lastWasHorizontal: Bool? = nil

        for i in 1..<simplified.count {
            let prev = corners[corners.count - 1]
            let target = simplified[i]
            let segDx = abs(target.x - prev.x)
            let segDy = abs(target.y - prev.y) * aspect
            guard max(segDx, segDy) > 0.008 else { continue }
            let horiz: Bool
            if let prevH = lastWasHorizontal {
                // Prefer alternating H/V when segment has substantial motion in the perpendicular axis
                if prevH {
                    horiz = segDx > segDy * 2.2
                } else {
                    horiz = segDx * 2.2 > segDy
                }
            } else {
                horiz = segDx >= segDy
            }
            if horiz {
                let nextPt = CGPoint(x: target.x, y: prev.y)
                if lastWasHorizontal == true && corners.count >= 2 {
                    corners[corners.count - 1] = nextPt
                } else {
                    corners.append(nextPt)
                }
                lastWasHorizontal = true
            } else {
                let nextPt = CGPoint(x: prev.x, y: target.y)
                if lastWasHorizontal == false && corners.count >= 2 {
                    corners[corners.count - 1] = nextPt
                } else {
                    corners.append(nextPt)
                }
                lastWasHorizontal = false
            }
        }

        // Connect cleanly to the exact end point orthogonally
        if let prev = corners.last {
            let remDx = abs(last.x - prev.x)
            let remDy = abs(last.y - prev.y) * aspect
            if remDx > 0.004 && remDy > 0.004 {
                if lastWasHorizontal == true {
                    corners.append(CGPoint(x: last.x, y: prev.y))
                    corners.append(last)
                } else {
                    corners.append(CGPoint(x: prev.x, y: last.y))
                    corners.append(last)
                }
            } else if remDx > 0.004 {
                if lastWasHorizontal == true && corners.count >= 2 {
                    corners[corners.count - 1] = CGPoint(x: last.x, y: prev.y)
                } else {
                    corners.append(CGPoint(x: last.x, y: prev.y))
                }
            } else if remDy > 0.004 {
                if lastWasHorizontal == false && corners.count >= 2 {
                    corners[corners.count - 1] = CGPoint(x: prev.x, y: last.y)
                } else {
                    corners.append(CGPoint(x: prev.x, y: last.y))
                }
            }
        }

        corners = sanitizedElbowCorners(corners, collapseCollinear: true)
        // V200 (#40): a 2-point "elbow" from a wobbly freehand stroke rendered as a plain line and
        // lost the orthogonal character the user intended. Reject the degenerate result so the
        // caller falls back to a Dynamic Curve instead of a fake straight connector.
        if corners.count == 2 {
            let ddx = abs(corners[1].x - corners[0].x)
            let ddy = abs(corners[1].y - corners[0].y) * aspect
            if min(ddx, ddy) > 0.012 { return nil }
        }
        guard corners.count >= 2 else { return nil }
        return InkShape(kind: .dynamicElbow,
                        start: corners[0],
                        end: corners[corners.count - 1],
                        vertices: corners,
                        startArrowhead: startArrow,
                        endArrowhead: endArrow)
    }

    /// V97 (#15) / V101 (#2): Smart `.mixed` ("Beides") Forms classifier:
    /// - Closed geometric shape candidates -> exact Draw Shape logic (with rounding)
    /// - Open orthogonal L/Z/U/staircase strokes with distinct ~90° bends -> `.dynamicElbow`
    /// - Straight lines & curved open strokes -> `.dynamicCurve` (NEVER composite open `.polyline`)
    static func classifyMixedFormsStroke(
        samples: [StrokeSample],
        pageWidth: CGFloat,
        rounding: CGFloat,
        startArrow: FormsArrowheadStyle,
        endArrow: FormsArrowheadStyle,
        strokeWidthMM: CGFloat = 0
    ) -> InkShape? {
        guard samples.count >= 2 else { return nil }
        let pts = samples.map(\.point)
        let totalLen = polylineLength(pts)
        guard totalLen >= 0.014 else { return nil }

        // 1. Check Draw Shape recognition first for CLOSED geometric shapes ONLY
        // (rectangle, circle, ellipse, triangle, closed custom polygon).
        if let recognized = ShapeRecognition.recognize(samples, pageWidth: pageWidth) {
            switch recognized.kind {
            case .rectangle, .circle, .ellipse:
                var s = recognized
                if s.supportsCornerRounding { s.cornerRounding = rounding }
                return s
            case .polyline where recognized.isClosed:
                var s = recognized
                if s.supportsCornerRounding { s.cornerRounding = rounding }
                return s
            case .line:
                return InkShape(kind: .dynamicCurve,
                                start: recognized.start, end: recognized.end,
                                vertices: [recognized.start, recognized.end],
                                startArrowhead: startArrow, endArrowhead: endArrow)
            case .dynamicCurve, .dynamicElbow:
                return recognized
            case .curve, .polyline:
                break // Fall through to open-stroke Elbow vs. Dynamic Curve analysis below.
            }
        }

        // 2. V101 (#2): Strong Dynamic Elbow recognition in `.mixed` ("Beides") mode!
        // Recognize L-shapes, Z-shapes, U-shapes, and multi-bend orthogonal strokes whenever
        // the stroke clearly has >= 1 sharp ~90° turn between near-orthogonal H/V legs and
        // hugs the orthogonalized elbow path closely (smooth curves/arcs stay `.dynamicCurve`).
        if let elbowCandidate = detectStrongMixedDynamicElbow(
            samples: samples,
            totalLen: totalLen,
            startArrow: startArrow,
            endArrow: endArrow,
            strokeWidthMM: strokeWidthMM
        ) {
            return elbowCandidate
        }

        // 3. Open stroke fallback: Dynamic Curve (never composite open polyline).
        return fitDynamicCurve(samples: samples,
                               startArrow: startArrow, endArrow: endArrow,
                               strokeWidthMM: strokeWidthMM)
    }

    /// V102 (#2): Strict physical-space orthogonal elbow detector for `.mixed` ("Beides") mode.
    /// Smooth arcs, quarter-circles, C-curves, S-curves, Beziers, and diagonal V/polylines stay
    /// `.dynamicCurve`; ONLY deliberate horizontal/vertical straight-legged connectors with crisp
    /// localized ~90° corners (L, Z, U, staircase) become `.dynamicElbow`.
    private static func detectStrongMixedDynamicElbow(
        samples: [StrokeSample],
        totalLen: CGFloat,
        startArrow: FormsArrowheadStyle,
        endArrow: FormsArrowheadStyle,
        strokeWidthMM: CGFloat = 0
    ) -> InkShape? {
        guard samples.count >= 6 else { return nil }
        let aspect = InkGeometry.pageAspect
        // V205 (#32): width slack shared by the fit gates below.
        let wSlack = widthSlack(strokeWidthMM) * 0.6

        // 1. Convert to physical-aspect space and resample uniformly into 64 points.
        let rawPhys: [CGPoint] = samples.map { CGPoint(x: $0.x, y: $0.y * aspect) }
        var cumLen: [CGFloat] = [0]
        cumLen.reserveCapacity(rawPhys.count)
        for i in 1..<rawPhys.count {
            cumLen.append(cumLen[i - 1] + hypot(rawPhys[i].x - rawPhys[i - 1].x,
                                                rawPhys[i].y - rawPhys[i - 1].y))
        }
        let physTotal = cumLen.last ?? 0
        guard physTotal >= 0.04 else { return nil }

        let resampleCount = 64
        var physPts: [CGPoint] = []
        physPts.reserveCapacity(resampleCount)
        var segIdx = 0
        for k in 0..<resampleCount {
            let target = physTotal * CGFloat(k) / CGFloat(resampleCount - 1)
            while segIdx < cumLen.count - 2 && cumLen[segIdx + 1] < target {
                segIdx += 1
            }
            let span = max(1e-6, cumLen[segIdx + 1] - cumLen[segIdx])
            let f = (target - cumLen[segIdx]) / span
            let a = rawPhys[segIdx]
            let b = rawPhys[segIdx + 1]
            physPts.append(CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f))
        }

        // 2. Reject straight / nearly straight strokes (must remain straight Dynamic Curve).
        guard let first = physPts.first, let last = physPts.last else { return nil }
        let chord = hypot(last.x - first.x, last.y - first.y)
        var maxChordDev: CGFloat = 0
        for p in physPts {
            maxChordDev = max(maxChordDev, InkGeometry.distance(p, to: first, last))
        }
        guard maxChordDev >= max(0.020, chord * 0.12) else { return nil }

        // 3. Simplify in physical space and require 2..7 crisp legs strictly near H or V (<= 17°).
        // V205 (#32): width-dependent slack on the simplification tolerance.
        let rdpTol = max(0.012, min(0.025, physTotal * 0.04)) + wSlack * 0.5
        let simplified = rdpSimplifyPhysical(physPts, tolerance: rdpTol)
        guard simplified.count >= 3 && simplified.count <= 8 else { return nil }

        let maxAxisDeviationRad: CGFloat = 17.0 * .pi / 180.0
        var legs: [(a: CGPoint, b: CGPoint, horiz: Bool, len: CGFloat)] = []
        legs.reserveCapacity(simplified.count - 1)
        for i in 0..<(simplified.count - 1) {
            let a = simplified[i]
            let b = simplified[i + 1]
            let dx = abs(b.x - a.x)
            let dy = abs(b.y - a.y)
            let segLen = hypot(dx, dy)
            guard segLen >= max(0.020, physTotal * 0.10) else { return nil }
            let angle = atan2(dy, dx)
            let nearH = angle <= maxAxisDeviationRad
            let nearV = abs(angle - .pi * 0.5) <= maxAxisDeviationRad
            guard nearH || nearV else { return nil }
            legs.append((a, b, nearH, segLen))
        }
        guard legs.count >= 2 else { return nil }

        // 4. Every consecutive pair of legs MUST strictly alternate horizontal <-> vertical.
        for i in 0..<(legs.count - 1) {
            guard legs[i].horiz != legs[i + 1].horiz else { return nil }
        }

        // 5. Build the UNROUNDED sharp orthogonal reference polyline in physical space.
        var ortho: [CGPoint] = [simplified[0]]
        ortho.reserveCapacity(legs.count + 1)
        for i in 0..<legs.count {
            let leg = legs[i]
            if i < legs.count - 1 {
                let nextLeg = legs[i + 1]
                if leg.horiz {
                    ortho.append(CGPoint(x: (nextLeg.a.x + nextLeg.b.x) * 0.5,
                                         y: (leg.a.y + leg.b.y) * 0.5))
                } else {
                    ortho.append(CGPoint(x: (leg.a.x + leg.b.x) * 0.5,
                                         y: (nextLeg.a.y + nextLeg.b.y) * 0.5))
                }
            } else {
                let prev = ortho[ortho.count - 1]
                if leg.horiz {
                    ortho.append(CGPoint(x: leg.b.x, y: prev.y))
                } else {
                    ortho.append(CGPoint(x: prev.x, y: leg.b.y))
                }
            }
        }
        if legs[0].horiz {
            ortho[0] = CGPoint(x: simplified[0].x, y: ortho[1].y)
        } else {
            ortho[0] = CGPoint(x: ortho[1].x, y: simplified[0].y)
        }

        // 6. Measure tight fit against the UNROUNDED sharp orthogonal segments (NEVER rounded!).
        var sumDist: CGFloat = 0
        var maxDist: CGFloat = 0
        for p in physPts {
            var best = CGFloat.greatestFiniteMagnitude
            for j in 0..<(ortho.count - 1) {
                best = min(best, InkGeometry.distance(p, to: ortho[j], ortho[j + 1]))
            }
            sumDist += best
            if best > maxDist { maxDist = best }
        }
        let meanDist = sumDist / CGFloat(physPts.count)
        // V205 (#32): hug tolerances grow with the physical stroke width.
        let maxAllowedMean = max(0.009, min(0.015, physTotal * 0.024)) + wSlack * 0.5
        let maxAllowedPeak = max(0.022, min(0.040, physTotal * 0.072)) + wSlack * 0.7
        guard meanDist <= maxAllowedMean && maxDist <= maxAllowedPeak else { return nil }

        // 7. KEY CORNER SHARPNESS CHECK: The actual drawn stroke MUST approach close to
        //    every sharp unrounded 90° corner vertex (smooth arcs/Beziers miss by ~0.30*R!).
        var cornerIndices: [Int] = [0]
        cornerIndices.reserveCapacity(ortho.count)
        for k in 1..<(ortho.count - 1) {
            let corner = ortho[k]
            let prevLen = hypot(corner.x - ortho[k - 1].x, corner.y - ortho[k - 1].y)
            let nextLen = hypot(ortho[k + 1].x - corner.x, ortho[k + 1].y - corner.y)
            let shortLeg = min(prevLen, nextLen)
            var minCornerDist = CGFloat.greatestFiniteMagnitude
            var bestIdx = 0
            for (idx, p) in physPts.enumerated() {
                let d = hypot(p.x - corner.x, p.y - corner.y)
                if d < minCornerDist {
                    minCornerDist = d
                    bestIdx = idx
                }
            }
            let cornerLimit = min(0.024, shortLeg * 0.20) + wSlack * 0.5
            guard minCornerDist <= cornerLimit else { return nil }
            cornerIndices.append(bestIdx)
        }
        cornerIndices.append(physPts.count - 1)

        // 8. KEY LEG STRAIGHTNESS CHECK: The middle 60% of every leg must be genuinely straight.
        for legIdx in 0..<(cornerIndices.count - 1) {
            let i0 = cornerIndices[legIdx]
            let i1 = cornerIndices[legIdx + 1]
            let span = i1 - i0
            guard span >= 4 else { return nil }
            let m0 = i0 + max(1, Int(CGFloat(span) * 0.20))
            let m1 = i1 - max(1, Int(CGFloat(span) * 0.20))
            if m1 > m0 + 1 {
                let legStart = physPts[m0]
                let legEnd = physPts[m1]
                let midLen = hypot(legEnd.x - legStart.x, legEnd.y - legStart.y)
                if midLen > 1e-4 {
                    var midMaxDev: CGFloat = 0
                    for idx in m0...m1 {
                        midMaxDev = max(midMaxDev, InkGeometry.distance(physPts[idx], to: legStart, legEnd))
                    }
                    // V205 (#32): straightness budget = ratio + absolute width slack.
                    guard midMaxDev <= 0.065 * midLen + wSlack else { return nil }
                }
            }
        }

        // Confirmed intentional orthogonal connector — build the Dynamic Elbow!
        guard let elbow = fitDynamicElbow(samples: samples,
                                          startArrow: startArrow,
                                          endArrow: endArrow,
                                          strokeWidthMM: strokeWidthMM),
              elbow.vertices.count >= 3 else { return nil }
        return elbow
    }

    private static func rdpSimplifyPhysical(_ pts: [CGPoint], tolerance: CGFloat) -> [CGPoint] {
        guard pts.count >= 3 else { return pts }
        let a = pts[0]
        let b = pts[pts.count - 1]
        var bestIdx = 0
        var bestDist: CGFloat = -1
        for i in 1..<(pts.count - 1) {
            let d = InkGeometry.distance(pts[i], to: a, b)
            if d > bestDist {
                bestDist = d
                bestIdx = i
            }
        }
        if bestDist > tolerance {
            let left = rdpSimplifyPhysical(Array(pts[0...bestIdx]), tolerance: tolerance)
            let right = rdpSimplifyPhysical(Array(pts[bestIdx..<pts.count]), tolerance: tolerance)
            return Array(left.dropLast()) + right
        }
        return [a, b]
    }

    private static func areSegmentsOrthogonal(_ vertices: [CGPoint], toleranceDegrees: CGFloat) -> Bool {
        guard vertices.count >= 2 else { return false }
        let aspect = InkGeometry.pageAspect
        let tolRad = toleranceDegrees * .pi / 180
        var validSegments = 0
        for i in 0..<(vertices.count - 1) {
            let dx = abs(vertices[i + 1].x - vertices[i].x)
            let dy = abs(vertices[i + 1].y - vertices[i].y) * aspect
            guard hypot(dx, dy) > 0.008 else { continue }
            validSegments += 1
            let angle = atan2(dy, dx)
            let nearH = angle <= tolRad
            let nearV = abs(angle - .pi * 0.5) <= tolRad
            if !nearH && !nearV { return false }
        }
        return validSegments >= 1
    }

    // MARK: - 4. Eraser Splitting for Dynamic Curves & Dynamic Elbows

    static func degradedDynamicShapes(from segment: [StrokeSample],
                                      originalShape: InkShape) -> [InkShape] {
        guard segment.count >= 2,
              let first = segment.first?.point,
              let last = segment.last?.point else { return [] }
        let aspect = InkGeometry.pageAspect
        let len = polylineLength(segment.map(\.point))
        guard len > 0.004 else { return [] }

        // Preserve start/end arrowheads only on pieces still anchored to original start/end.
        let keepsStart = hypot(first.x - originalShape.start.x,
                               (first.y - originalShape.start.y) * aspect) < 0.012
        let keepsEnd = hypot(last.x - originalShape.end.x,
                             (last.y - originalShape.end.y) * aspect) < 0.012
        let startArrow: FormsArrowheadStyle = keepsStart ? originalShape.startArrowhead : .none
        let endArrow: FormsArrowheadStyle = keepsEnd ? originalShape.endArrowhead : .none

        switch originalShape.kind {
        case .dynamicCurve:
            if let fitted = fitDynamicCurve(samples: segment,
                                            startArrow: startArrow,
                                            endArrow: endArrow) {
                return [fitted]
            }
            return [InkShape(kind: .dynamicCurve, start: first, end: last,
                             vertices: [first, last],
                             startArrowhead: startArrow, endArrowhead: endArrow)]
        case .dynamicElbow:
            if let fitted = fitDynamicElbow(samples: segment,
                                            startArrow: startArrow,
                                            endArrow: endArrow) {
                return [fitted]
            }
            return [InkShape(kind: .dynamicElbow, start: first, end: last,
                             vertices: [first, last],
                             startArrowhead: startArrow, endArrowhead: endArrow)]
        default:
            return []
        }
    }

    // MARK: - 5. Arrowhead Core Graphics Rendering (Shared Live + Committed + Print)

    /// Returns start and end tangent unit vectors pointing OUTWARD along the tips, plus
    /// line-trimmed copy of `points` so filled triangles have crisp tips with no line-cap protrusion.
    static func trimmedStrokePoints(_ points: [CGPoint],
                                    lineWidth: CGFloat,
                                    startStyle: FormsArrowheadStyle,
                                    endStyle: FormsArrowheadStyle) -> [CGPoint] {
        guard points.count >= 2,
              startStyle == .filled || endStyle == .filled else { return points }
        // V188 (#12): Scale shaft trim strictly with `headLen` (no 4.0 pt floor!) so dynamic
        // curves & corner elbows below 0.2 mm ALWAYS stay seamlessly connected to filled arrowheads.
        let headLen = max(1.6, lineWidth * 3.15)
        let trim = headLen * 0.58
        var pts = points
        if startStyle == .filled {
            pts = trimLeading(pts, by: trim)
        }
        if endStyle == .filled {
            pts = trimLeading(pts.reversed(), by: trim).reversed()
        }
        return pts.count >= 2 ? pts : points
    }

    private static func trimLeading(_ pts: [CGPoint], by distance: CGFloat) -> [CGPoint] {
        guard pts.count >= 2 else { return pts }
        var remaining = distance
        var idx = 0
        while idx < pts.count - 1 {
            let a = pts[idx], b = pts[idx + 1]
            let d = hypot(b.x - a.x, b.y - a.y)
            if d > remaining && d > 1e-4 {
                let t = remaining / d
                let newFirst = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
                return [newFirst] + Array(pts[(idx + 1)...])
            }
            remaining -= d
            idx += 1
        }
        return pts
    }

    /// Draws start and/or end arrowheads onto `ctx` in screen/canvas pixel coordinates.
    static func drawArrowheads(in ctx: CGContext,
                               points: [CGPoint],
                               lineWidth: CGFloat,
                               color: UIColor,
                               startStyle: FormsArrowheadStyle,
                               endStyle: FormsArrowheadStyle) {
        guard points.count >= 2,
              startStyle != .none || endStyle != .none else { return }

        // V187 (#22): Slightly smaller arrowheads overall and remove the 9.0 pt clamp
        // so arrowheads scale down faithfully below 0.25 mm on curves and elbows.
        let headLen = max(1.6, lineWidth * 3.15)
        let headHalfW = max(0.95, lineWidth * 1.78)

        func tipDirection(fromEnd: Bool) -> (tip: CGPoint, dir: CGPoint)? {
            let tip = fromEnd ? points[points.count - 1] : points[0]
            let lookbackTarget = max(1.2, headLen * 0.75)
            var ref = fromEnd ? points[points.count - 2] : points[1]
            var acc: CGFloat = 0
            if fromEnd {
                for i in stride(from: points.count - 1, through: 1, by: -1) {
                    let a = points[i], b = points[i - 1]
                    acc += hypot(b.x - a.x, b.y - a.y)
                    ref = b
                    if acc >= lookbackTarget { break }
                }
            } else {
                for i in 0..<(points.count - 1) {
                    let a = points[i], b = points[i + 1]
                    acc += hypot(b.x - a.x, b.y - a.y)
                    ref = b
                    if acc >= lookbackTarget { break }
                }
            }
            let vx = tip.x - ref.x
            let vy = tip.y - ref.y
            let len = hypot(vx, vy)
            guard len > 1e-4 else { return nil }
            return (tip, CGPoint(x: vx / len, y: vy / len))
        }

        func drawOne(tip: CGPoint, dir: CGPoint, style: FormsArrowheadStyle) {
            let backX = tip.x - dir.x * headLen
            let backY = tip.y - dir.y * headLen
            let perpX = -dir.y
            let perpY = dir.x
            let wing1 = CGPoint(x: backX + perpX * headHalfW, y: backY + perpY * headHalfW)
            let wing2 = CGPoint(x: backX - perpX * headHalfW, y: backY - perpY * headHalfW)

            ctx.saveGState()
            ctx.setLineDash(phase: 0, lengths: [])
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            switch style {
            case .none:
                break
            case .open:
                ctx.setStrokeColor(color.cgColor)
                ctx.setLineWidth(max(0.35, lineWidth))
                ctx.move(to: wing1)
                ctx.addLine(to: tip)
                ctx.addLine(to: wing2)
                ctx.strokePath()
            case .filled:
                ctx.setFillColor(color.cgColor)
                ctx.setStrokeColor(color.cgColor)
                ctx.setLineWidth(max(0.25, lineWidth * 0.40))
                ctx.move(to: tip)
                ctx.addLine(to: wing1)
                ctx.addLine(to: wing2)
                ctx.closePath()
                ctx.drawPath(using: .fillStroke)
            }
            ctx.restoreGState()
        }

        if startStyle != .none, let info = tipDirection(fromEnd: false) {
            drawOne(tip: info.tip, dir: info.dir, style: startStyle)
        }
        if endStyle != .none, let info = tipDirection(fromEnd: true) {
            drawOne(tip: info.tip, dir: info.dir, style: endStyle)
        }
    }

    // MARK: - 6. Dynamic Endpoint Snapping (Endpoints + Image Borders + Shape & Curve Edges)

    /// Snaps a dynamic curve/elbow start or end point to:
    /// 1. Endpoints of other open shapes (lines, curves, polylines, dynamic curves/elbows)
    /// 2. Edges/borders of images, geometric shapes, and other dynamic curves/elbows.
    /// Returns the snapped normalized page coordinate, or `nil` if nothing is within `radius`.
    static func snapEndpoint(for point: CGPoint,
                             excluding strokeID: UUID,
                             in strokes: [InkStroke],
                             paperWidth: CGFloat,
                             screenTolerance: CGFloat = 14) -> CGPoint? {
        guard paperWidth > 1 else { return nil }
        let aspect = InkGeometry.pageAspect
        let tol = screenTolerance / paperWidth
        let target = CGPoint(x: point.x, y: point.y * aspect)

        // Priority 1: Exact endpoints of open shapes (strongest magnetic attraction)
        var bestAnchor: CGPoint?
        var bestAnchorDist = tol
        for other in strokes where other.id != strokeID && !other.isNote && !other.isText && !other.isImage {
            guard let shape = other.shape, shape.kind.supportsShapeSnapping else { continue }
            for anchor in shape.anchors() {
                let d = hypot(anchor.x - target.x, anchor.y * aspect - target.y)
                if d < bestAnchorDist {
                    bestAnchorDist = d
                    bestAnchor = anchor
                }
            }
        }
        if let bestAnchor { return bestAnchor }

        // Priority 2: Borders/edges of Images, Geometric Shapes, and other Dynamic Curves/Elbows
        var bestEdge: CGPoint?
        var bestEdgeDist = tol
        for other in strokes where other.id != strokeID && !other.isNote && !other.isText {
            let outline: [CGPoint]
            if other.isImage {
                let corners = ImageGeometry.corners(of: other)
                guard corners.count == 4 else { continue }
                outline = corners + [corners[0]]
            } else if let shape = other.shape {
                outline = shape.points()
            } else {
                continue
            }
            guard outline.count >= 2 else { continue }
            for i in 0..<(outline.count - 1) {
                let a = CGPoint(x: outline[i].x, y: outline[i].y * aspect)
                let b = CGPoint(x: outline[i + 1].x, y: outline[i + 1].y * aspect)
                let nearest = nearestPointOnSegment(target, a: a, b: b)
                let d = hypot(nearest.x - target.x, nearest.y - target.y)
                if d < bestEdgeDist {
                    bestEdgeDist = d
                    bestEdge = CGPoint(x: nearest.x, y: nearest.y / aspect)
                }
            }
        }
        return bestEdge
    }

    // MARK: - Private Geometry Helpers

    private static func nearestPointOnSegment(_ p: CGPoint, a: CGPoint, b: CGPoint) -> CGPoint {
        let dx = b.x - a.x, dy = b.y - a.y
        let lenSq = dx * dx + dy * dy
        guard lenSq > 1e-12 else { return a }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq))
        return CGPoint(x: a.x + t * dx, y: a.y + t * dy)
    }

    private static func polylineLength(_ pts: [CGPoint]) -> CGFloat {
        guard pts.count >= 2 else { return 0 }
        let aspect = InkGeometry.pageAspect
        var sum: CGFloat = 0
        for i in 1..<pts.count {
            sum += hypot(pts[i].x - pts[i - 1].x, (pts[i].y - pts[i - 1].y) * aspect)
        }
        return sum
    }

    private static func maxDeviationFromSegment(_ pts: [CGPoint], a: CGPoint, b: CGPoint) -> CGFloat {
        let aspect = InkGeometry.pageAspect
        let pa = CGPoint(x: a.x, y: a.y * aspect)
        let pb = CGPoint(x: b.x, y: b.y * aspect)
        var best: CGFloat = 0
        for p in pts {
            let d = InkGeometry.distance(CGPoint(x: p.x, y: p.y * aspect), to: pa, pb)
            if d > best { best = d }
        }
        return best
    }

    private static func farthestPointFromSegment(_ pts: [CGPoint], a: CGPoint, b: CGPoint) -> CGPoint? {
        guard pts.count >= 3 else { return nil }
        let aspect = InkGeometry.pageAspect
        let pa = CGPoint(x: a.x, y: a.y * aspect)
        let pb = CGPoint(x: b.x, y: b.y * aspect)
        var best: CGFloat = -1
        var bestPt: CGPoint?
        for p in pts.dropFirst().dropLast() {
            let d = InkGeometry.distance(CGPoint(x: p.x, y: p.y * aspect), to: pa, pb)
            if d > best { best = d; bestPt = p }
        }
        return bestPt
    }

    private static func rdpSimplify(_ pts: [CGPoint], tolerance: CGFloat) -> [CGPoint] {
        guard pts.count > 2 else { return pts }
        let aspect = InkGeometry.pageAspect
        var kept: Set<Int> = [0, pts.count - 1]
        var stack = [(0, pts.count - 1)]
        while let (start, end) = stack.popLast() {
            guard end > start + 1 else { continue }
            let pa = CGPoint(x: pts[start].x, y: pts[start].y * aspect)
            let pb = CGPoint(x: pts[end].x, y: pts[end].y * aspect)
            var farthest = start
            var maxD: CGFloat = 0
            for i in (start + 1)..<end {
                let d = InkGeometry.distance(CGPoint(x: pts[i].x, y: pts[i].y * aspect), to: pa, pb)
                if d > maxD { maxD = d; farthest = i }
            }
            if maxD > tolerance {
                kept.insert(farthest)
                stack.append((start, farthest))
                stack.append((farthest, end))
            }
        }
        return kept.sorted().map { pts[$0] }
    }
}
