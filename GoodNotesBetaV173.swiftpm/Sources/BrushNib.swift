import UIKit

// A union of convex circular sweeps. Unlike the former left/right quadratic
// contour, a stationary loop or a sharp pressure turn cannot self-intersect
// and cut white holes out of the middle of the brush mark.
enum BrushNib {
    /// Converts normalized Apple Pencil force into a brush width multiplier.
    /// Real Apple Pencil writing uses roughly 0.04…0.68 of `maximumPossibleForce`,
    /// so saturating at 0.68 keeps light hairlines delicate while giving medium
    /// and firm presses unmistakable calligraphic swell at high sensitivity.
    static func widthFactor(pressure: CGFloat, sensitivity: Int, baseWidthRef: CGFloat = 9.0) -> CGFloat {
        let level = CGFloat(max(0, min(4, sensitivity))) / 4
        let normalized = min(1, max(0, pressure) / 0.70)
        let response = pow(normalized, 1.24)
        // Balanced size-aware scaling: expressive bristle range from hairline upstrokes
        // (~0.32x–0.66x) to lush downstrokes (~2.2x–3.2x) without bloating thin strokes.
        let wRef = max(0.5, baseWidthRef)
        let sizeScale = max(0.75, min(1.35, pow(7.5 / wRef, 0.26)))
        let base = 1.0 - 0.68 * level
        let gain = (0.45 + 2.45 * level) * sizeScale
        return max(0.24, base + gain * response)
    }

    /// Computes identical pressure- and optional velocity-driven brush widths for both the
    /// live Core Graphics renderer and the committed PencilKit mask so live ink never jumps
    /// on lift and high sensitivity produces a wide dynamic range.
    ///
    /// V104 (#1) / V106 (#1): When `speedPressure == true`, `speedEffect` (0...100%, default 50)
    /// controls ONLY the velocity threshold/span needed to reach thinning — keeping the full
    /// thinning floor (`0.08`) constant across every slider setting:
    /// - `speedPressure == false`: exact legacy gentle attenuation (`threshold = 700`, `span = 3600`, floor `0.82`).
    /// - `speedPressure == true`: constant full thinning depth (`floor = 0.08`), while `0%` requires
    ///   fast movement (`~700 pt/s`, span `~3600`) and `100%` thins at 10x slower movement (`~69 pt/s`, span `~350`).
    static func strokeWidths(points: [CGPoint], samples: [StrokeSample],
                             baseWidth: CGFloat, pageWidth: CGFloat,
                             sensitivity: Int,
                             initialForce: CGFloat? = nil,
                             speedPressure: Bool = false,
                             speedEffect: Int = 50,
                             applyHoverStartRamp: Bool = true) -> [CGFloat] {
        guard !points.isEmpty, points.count == samples.count else { return [] }
        let referenceScale = pageWidth > 0 ? (720 / pageWidth) : 1
        let speedThreshold: CGFloat
        let speedSpan: CGFloat
        let minAttenuation: CGFloat
        if speedPressure {
            let effect = CGFloat(max(0, min(100, speedEffect))) / 100.0
            // 10x speed-threshold range across 0%...100% while keeping full thinning depth constant.
            let speedDivisor: CGFloat = pow(10.0, effect)
            speedThreshold = 700.0 / speedDivisor
            speedSpan = 3600.0 / speedDivisor
            minAttenuation = 0.08
        } else {
            speedThreshold = 700.0
            speedSpan = 3600.0
            minAttenuation = 0.82
        }

        // Precompute cumulative reference-space distance for smooth windowed speed when
        // speed-based width is active (matches FountainNib's zoom-invariant 32 ms window).
        var cumulativeRefDist: [CGFloat] = []
        if speedPressure {
            cumulativeRefDist = [CGFloat](repeating: 0, count: points.count)
            for i in 1..<points.count {
                let d = hypot(points[i].x - points[i - 1].x,
                              points[i].y - points[i - 1].y) * referenceScale
                cumulativeRefDist[i] = cumulativeRefDist[i - 1] + d
            }
        }
        var windowStart = 0

        var widths: [CGFloat] = []
        widths.reserveCapacity(points.count)
        var easedForce: CGFloat = 0
        var previousWidth: CGFloat = 0
        for i in points.indices {
            let rawForce = (i == 0 ? initialForce : nil) ??
                max(0, min(1, CGFloat(samples[i].force)))
            var distance: CGFloat = 0
            var speedAttenuation: CGFloat = 1
            if i > 0 {
                distance = hypot(points[i].x - points[i - 1].x,
                                 points[i].y - points[i - 1].y)
                let referenceSpeed: CGFloat
                if speedPressure {
                    let tNow = samples[i].time
                    while windowStart < i - 1 && (tNow - samples[windowStart].time) > 0.032 {
                        windowStart += 1
                    }
                    let dt = max(0.010, tNow - samples[windowStart].time)
                    let refDist = max(0, cumulativeRefDist[i] - cumulativeRefDist[windowStart])
                    referenceSpeed = refDist / CGFloat(dt)
                } else {
                    let dt = max(0.002, samples[i].time - samples[i - 1].time)
                    referenceSpeed = (distance * referenceScale) / CGFloat(dt)
                }
                speedAttenuation = max(minAttenuation,
                    1.0 - max(0, referenceSpeed - speedThreshold) / max(1, speedSpan))
            }
            let targetForce = rawForce * speedAttenuation
            if i == 0 {
                easedForce = targetForce
            } else {
                // Smooth pressure strictly while moving (distance-gated exponential easing);
                // hold steady during stationary resting jitter (< 0.02 ref-pt).
                let travelRef = distance * referenceScale
                if travelRef >= 0.02 {
                    let baseWidthRef = baseWidth * referenceScale
                    let smoothLength: CGFloat = max(4.0, min(8.0, baseWidthRef * 0.95 + 3.0))
                    let blend = 1.0 - exp(-travelRef / smoothLength)
                    easedForce += (targetForce - easedForce) * blend
                }
            }
            let baseWidthRef = baseWidth * referenceScale
            let desired = max(0.05, baseWidth * widthFactor(
                pressure: easedForce, sensitivity: sensitivity, baseWidthRef: baseWidthRef))
            let width: CGFloat
            if i == 0 {
                width = desired
            } else {
                let maxStep = max(0.01, distance * 0.80)
                width = max(0.05, previousWidth + min(maxStep, max(-maxStep, desired - previousWidth)))
            }
            previousWidth = width
            widths.append(width)
        }
        // V116 (#6) + V173: Cap start at HOVER size and gently taper the bristle exit on
        // real strokes (> ~1.4 nib widths long) so Brush Pen strokes finish with a crisp tail.
        if applyHoverStartRamp && widths.count > 1 {
            let baseWidthRef = baseWidth * referenceScale
            let hoverWidth = max(0.05, baseWidth * widthFactor(pressure: 0, sensitivity: sensitivity, baseWidthRef: baseWidthRef))
            var arc: [CGFloat] = [0]
            arc.reserveCapacity(widths.count)
            for i in 1..<points.count {
                arc.append(arc[i - 1] + hypot(points[i].x - points[i - 1].x,
                                              points[i].y - points[i - 1].y))
            }
            let totalArc = arc.last ?? 0
            let rampLen = max(2.0, min(baseWidth * 1.6, totalArc * 0.42))
            for i in widths.indices where arc[i] < rampLen {
                let p = max(0, min(1, arc[i] / rampLen))
                let eased = p * p * (3 - 2 * p)
                let allowed = hoverWidth + (max(widths[i], hoverWidth) - hoverWidth) * eased
                widths[i] = max(0.05, min(widths[i], allowed))
            }
            let minExitStrokeLen = max(3.0, baseWidth * 1.4)
            if totalArc > minExitStrokeLen {
                let exitLen = max(2.0, min(baseWidth * 1.65, totalArc * 0.24))
                let exitFloor = max(0.05, hoverWidth * 0.72)
                for i in widths.indices {
                    let rem = totalArc - arc[i]
                    guard rem < exitLen else { continue }
                    let p = max(0, min(1, rem / exitLen))
                    let eased = p * p * (3 - 2 * p)
                    let allowed = exitFloor + (max(widths[i], exitFloor) - exitFloor) * eased
                    widths[i] = max(0.05, min(widths[i], allowed))
                }
            }
        }
        return widths
    }

    static func sweptPath(points: [CGPoint], widths: [CGFloat]) -> CGPath {
        let polygons = sweptPolygons(points: points, widths: widths)
        let path = CGMutablePath()
        guard let firstOutline = polygons.first else { return path }
        for polygon in polygons {
            MarkerNib.appendOrientedPolygon(polygon, matching: firstOutline, to: path)
        }
        return path
    }

    /// V114: Returns the exact convex polygons forming this brush stroke,
    /// shared 1:1 between Metal GPU triangle-fan tessellation and Core Graphics paths.
    /// V116: Start/end taper (like FountainNib) so the first sample never pops
    /// thick at max pressure/thickness; hover stamp and stroke start match.
    static func sweptPolygons(points: [CGPoint], widths: [CGFloat]) -> [[CGPoint]] {
        guard !points.isEmpty, points.count == widths.count else { return [] }
        // V116: The start/end width profile already lives in `strokeWidths`
        // (shared with Metal `buildBrushRibbon`), so no second taper here.
        var polygons: [[CGPoint]] = []
        polygons.reserveCapacity(points.count + 2)
        var previous: [CGPoint] = []
        var firstCap: [CGPoint]?
        var lastCap: [CGPoint]?
        for i in points.indices {
            let radius = max(0.35, widths[i] / 2)
            var disc: [CGPoint] = []
            disc.reserveCapacity(20)
            for n in 0..<20 {
                let a = CGFloat(n) * .pi / 10
                disc.append(CGPoint(x: points[i].x + radius * cos(a),
                                    y: points[i].y + radius * sin(a)))
            }
            let hull = previous.isEmpty ? disc : MarkerNib.hull(previous + disc)
            if previous.isEmpty {
                firstCap = disc
            }
            lastCap = disc
            if hull.count >= 3 { polygons.append(hull) }
            previous = disc
        }
        if let firstCap, firstCap.count >= 3 { polygons.append(firstCap) }
        if let lastCap, lastCap.count >= 3 { polygons.append(lastCap) }
        return polygons
    }
}
