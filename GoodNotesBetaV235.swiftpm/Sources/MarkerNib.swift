import UIKit

// One flat, lightly corner-rounded nib for both hover and actual rounded-marker ink.
// Its thin and long dimensions grow with the selected mm width.
// The capsule is horizontal at zero roll; Pencil Pro roll rotates it in the
// page plane. When the device has no roll samples, zero is a stable fallback.
enum MarkerNib {
    static func length(for inkWidth: CGFloat) -> CGFloat { max(5, inkWidth) }
    static func height(for inkWidth: CGFloat) -> CGFloat { length(for: inkWidth) * 0.18 }

    /// V189 (#3): Rounded rectangular marker nib is used for freehand highlighter strokes
    /// and straight `.line` shapes; all other geometric shapes (circle, ellipse, rectangle,
    /// polyline, curve, etc.) automatically use a smooth round highlighter tip.
    static func usesRoundedNib(for stroke: InkStroke) -> Bool {
        guard stroke.tool == .highlighter && stroke.appearance.kind == "rounded" else {
            return false
        }
        guard let shape = stroke.shape else { return true }
        return shape.kind == .line
    }

    /// V189 (#3) / V190 (#3): Aligns a straight rounded-marker line cleanly to `direction + π/2`
    /// (classic broad chisel stroke), OR snaps to `direction` (90° rotated = crisp thin edge)
    /// when `reactToRotation` is enabled and the user intentionally rotated the Pencil Pro
    /// so the thin side runs along the line.
    /// When `lockedThinEdge` is provided (captured when the straight line was first created),
    /// moving/rotating either endpoint NEVER alters or resets the 90° rotation lock!
    static func straightLineRoll(direction: CGFloat,
                                 samples: [StrokeSample],
                                 reactToRotation: Bool,
                                 lockedThinEdge: Bool? = nil) -> CGFloat {
        let broadRoll = direction + .pi / 2
        if let lockedThinEdge {
            guard reactToRotation || lockedThinEdge else { return broadRoll }
            return lockedThinEdge ? direction : broadRoll
        }
        guard reactToRotation else { return broadRoll }
        return detectThinEdge(direction: direction, samples: samples) ? direction : broadRoll
    }

    /// Detects whether the captured Pencil Pro roll samples are deliberately rotated
    /// onto the thin (parallel) edge of a straight line running along `direction`.
    static func detectThinEdge(direction: CGFloat, samples: [StrokeSample]) -> Bool {
        let broadRoll = direction + .pi / 2
        var sumCos: CGFloat = 0
        var sumSin: CGFloat = 0
        var count = 0
        for s in samples where abs(s.roll) > 0.0005 {
            let r = -CGFloat(s.roll) + .pi / 2
            sumCos += cos(2 * r)
            sumSin += sin(2 * r)
            count += 1
        }
        guard count > 0, hypot(sumCos, sumSin) > 1e-4 else { return false }
        let meanRoll = 0.5 * atan2(sumSin, sumCos)
        func modPiDiff(_ a: CGFloat, _ b: CGFloat) -> CGFloat {
            var d = (a - b).truncatingRemainder(dividingBy: .pi)
            if d > .pi / 2 { d -= .pi }
            if d < -.pi / 2 { d += .pi }
            return abs(d)
        }
        let distToThin = modPiDiff(meanRoll, direction)
        let distToBroad = modPiDiff(meanRoll, broadRoll)
        // Require deliberate rotation toward the thin orientation (<= 38° from parallel).
        return distToThin < distToBroad && distToThin <= (38.0 * .pi / 180.0)
    }

    /// V189 (#3): Checks whether a hand-drawn highlighter stroke is at least roughly
    /// straight so "Gerade Linie zeichnen" does not flatten curved loops/circles.
    static func isRoughlyStraightLine(samples: [StrokeSample],
                                      pageWidth: CGFloat,
                                      pageHeight: CGFloat) -> Bool {
        guard samples.count >= 2,
              let first = samples.first,
              let last = samples.last else { return false }
        let w = max(1, pageWidth)
        let h = max(1, pageHeight)
        let x0 = CGFloat(first.x) * w, y0 = CGFloat(first.y) * h
        let x1 = CGFloat(last.x) * w, y1 = CGFloat(last.y) * h
        let dx = x1 - x0, dy = y1 - y0
        let chord = hypot(dx, dy)
        guard chord > 10 else { return false }
        var arcLen: CGFloat = 0
        var maxDev: CGFloat = 0
        var sumDev: CGFloat = 0
        var prevX = x0, prevY = y0
        for i in 1..<samples.count {
            let px = CGFloat(samples[i].x) * w
            let py = CGFloat(samples[i].y) * h
            arcLen += hypot(px - prevX, py - prevY)
            prevX = px; prevY = py
            let dev = abs((px - x0) * dy - (py - y0) * dx) / chord
            if dev > maxDev { maxDev = dev }
            sumDev += dev
        }
        let meanDev = sumDev / CGFloat(max(1, samples.count - 1))
        let maxArcRatio: CGFloat = 1.16
        let maxDevLimit = max(13.0, chord * 0.13)
        let meanDevLimit = max(6.0, chord * 0.06)
        return arcLen <= chord * maxArcRatio && maxDev <= maxDevLimit && meanDev <= meanDevLimit
    }

    static func outline(at center: CGPoint, inkWidth: CGFloat, roll: CGFloat) -> [CGPoint] {
        let halfLength = length(for: inkWidth) / 2
        let halfHeight = height(for: inkWidth) / 2
        let radius = min(halfHeight * 0.88, halfLength * 0.30)
        let cosine = cos(roll), sine = sin(roll)
        // A modest corner fillet makes the zero-roll mark read as an already
        // started rectangle, while the same sweep is used by ink and hover.
        let corners: [(CGFloat, CGFloat, CGFloat)] = [
            (halfLength - radius, -halfHeight + radius, -.pi / 2),
            (halfLength - radius, halfHeight - radius, 0),
            (-halfLength + radius, halfHeight - radius, .pi / 2),
            (-halfLength + radius, -halfHeight + radius, .pi)]
        var outline: [CGPoint] = []
        outline.reserveCapacity(24)
        for (cx, cy, start) in corners {
            for i in 0...5 {
                let angle: CGFloat = start + CGFloat(i) * .pi / 10
                let localX: CGFloat = cx + radius * cos(angle)
                let localY: CGFloat = cy + radius * sin(angle)
                let rotatedX: CGFloat = localX * cosine - localY * sine
                let rotatedY: CGFloat = localX * sine + localY * cosine
                outline.append(CGPoint(x: center.x + rotatedX,
                                       y: center.y + rotatedY))
            }
        }
        return outline
    }

    // Convex hull of two consecutive impressions is their continuous swept
    // footprint; unlike sampling separate translucent stamps it has no gaps,
    // scallops or overlapping opacity. All segments join in ONE filled path.
    static func sweptPath(points: [CGPoint], inkWidth: CGFloat, rolls: [CGFloat]) -> CGPath {
        sweptPath(points: points, widths: Array(repeating: inkWidth, count: points.count), rolls: rolls)
    }

    static func sweptPath(points: [CGPoint], widths: [CGFloat], rolls: [CGFloat]) -> CGPath {
        let polygons = sweptPolygons(points: points, widths: widths, rolls: rolls)
        let path = CGMutablePath()
        guard let firstOutline = polygons.first else { return path }
        for polygon in polygons {
            appendOrientedPolygon(polygon, matching: firstOutline, to: path)
        }
        return path
    }

    /// V114: Returns the exact convex polygons forming this rounded highlighter stroke,
    /// shared 1:1 between Metal GPU 4x MSAA stencil tessellation and Core Graphics paths.
    static func sweptPolygons(points: [CGPoint], inkWidth: CGFloat, rolls: [CGFloat]) -> [[CGPoint]] {
        sweptPolygons(points: points, widths: Array(repeating: inkWidth, count: points.count), rolls: rolls)
    }

    static func sweptPolygons(points: [CGPoint], widths: [CGFloat], rolls: [CGFloat]) -> [[CGPoint]] {
        guard !points.isEmpty else { return [] }
        let maximumWidth = widths.max() ?? 5
        let minDistance = max(1.5, height(for: maximumWidth) * 0.12)
        let keptIndices = StrokePointDecimator.indices(points, minDistance: minDistance)
        var polygons: [[CGPoint]] = []
        polygons.reserveCapacity(keptIndices.count + 2)
        var previous: [CGPoint] = []
        var firstCap: [CGPoint]?
        var lastCap: [CGPoint]?
        for index in keptIndices {
            let point = points[index]
            let current = outline(at: point,
                                  inkWidth: widths.indices.contains(index) ? widths[index] : 5,
                                  roll: rolls.indices.contains(index) ? rolls[index] : 0)
            let polygon = previous.isEmpty ? current : hull(previous + current)
            if previous.isEmpty {
                firstCap = current
            }
            lastCap = current
            if polygon.count >= 3 { polygons.append(polygon) }
            previous = current
        }
        if let firstCap, firstCap.count >= 3 { polygons.append(firstCap) }
        if let lastCap, lastCap.count >= 3 { polygons.append(lastCap) }
        return polygons
    }

    /// Append a full nib impression as its own subpath with the same winding
    /// as the swept hull. Multiple subpaths in ONE fill do not increase
    /// opacity, and matching winding prevents a nonzero-winding hole at the
    /// ends. Convex hulls drop most of a terminal disc's outline, which made
    /// live Pencil ends look cut off and angular.
    static func appendOrientedPolygon(_ polygon: [CGPoint],
                                      matching reference: [CGPoint],
                                      to path: CGMutablePath) {
        guard polygon.count >= 3 else { return }
        func area(_ vertices: [CGPoint]) -> CGFloat {
            guard vertices.count >= 3 else { return 0 }
            var sum: CGFloat = 0
            for index in vertices.indices {
                let a = vertices[index]
                let b = vertices[(index + 1) % vertices.count]
                sum += a.x * b.y - b.x * a.y
            }
            return sum
        }
        let ordered = area(polygon) * area(reference) < 0 ?
            Array(polygon.reversed()) : polygon
        path.move(to: ordered[0])
        for vertex in ordered.dropFirst() { path.addLine(to: vertex) }
        path.closeSubpath()
    }

    static func hull(_ points: [CGPoint]) -> [CGPoint] {
        let sorted = points.sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
        func turn(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> CGFloat {
            (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
        }
        var lower: [CGPoint] = [], upper: [CGPoint] = []
        for point in sorted {
            while lower.count >= 2 && turn(lower[lower.count - 2], lower[lower.count - 1], point) <= 0 {
                lower.removeLast()
            }
            lower.append(point)
        }
        for point in sorted.reversed() {
            while upper.count >= 2 && turn(upper[upper.count - 2], upper[upper.count - 1], point) <= 0 {
                upper.removeLast()
            }
            upper.append(point)
        }
        return Array(lower.dropLast()) + Array(upper.dropLast())
    }
}
