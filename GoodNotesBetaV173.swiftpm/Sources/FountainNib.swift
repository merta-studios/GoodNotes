import UIKit

// One filled silhouette per stroke. Consecutive oval impressions are joined
// with convex segment hulls; unlike a scalar brush-width projection, this
// retains the actual nib ellipse at ends, on turns, and on Pencil hover.
enum FountainNib {
    /// Canonical reference page width (points) used for zoom-invariant velocity calculations.
    static let referencePageWidth: CGFloat = 768

    /// Classic calligraphic nib slant (~-34°) so downstrokes are rich and cross-strokes stay crisp.
    static let restingNibAngle: CGFloat = -0.59

    @inline(__always)
    static func resolvedAngle(rotates: Bool, roll: CGFloat) -> CGFloat {
        rotates ? (roll + restingNibAngle) : restingNibAngle
    }

    static func widthFactor(force: CGFloat, sensitivity: Int, baseWidthRef: CGFloat = 9.0) -> CGFloat {
        // Real metal fountain pen nibs flex proportionally around the user's chosen mm size:
        // feather-light upstrokes stay crisp (~0.64x–0.84x) and firm downstrokes swell expressively
        // (~1.38x–2.05x) without ballooning thin nibs into bloated blobs.
        let level = CGFloat(max(0, min(4, sensitivity))) / 4.0
        let normalized = min(1, max(0, force) / 0.72)
        let response = pow(normalized, 1.18)
        let wRef = max(0.5, baseWidthRef)
        let sizeScale = max(0.75, min(1.30, pow(6.0 / wRef, 0.25)))
        let base = 1.0 - 0.36 * level
        let gain = (0.28 + 1.05 * level) * sizeScale
        return max(0.32, base + gain * response)
    }

    /// V98 (#2) / V105 (#3) / V106 (#1): Speed-to-force curve where `speedEffect` (0...100%)
    /// controls ONLY the velocity threshold required to thin the stroke — NEVER the maximum
    /// thinning depth (the full calligraphic dynamic range stays constant across all slider values).
    /// - `0%`: Requires 4x faster movement to reach full thinning.
    /// - `50%` (default): Balanced velocity thresholds (`28…460 pt/s`).
    /// - `100%`: Requires 4x slower movement (`7…115 pt/s`) to reach full thinning.
    static func speedForce(velocityRefPtsPerSec velocity: CGFloat, speedEffect: Int = 50) -> CGFloat {
        let effect = CGFloat(max(0, min(100, speedEffect))) / 100.0
        // Geometric speed-threshold scaling centered at 50% (0.25x at 0%, 1.0x at 50%, 4.0x at 100%).
        let speedScale = pow(4.0, (effect - 0.5) * 2.0)
        let minSpeed: CGFloat = 28.0 / speedScale
        let maxSpeed: CGFloat = 460.0 / speedScale
        let t = max(0, min(1, (velocity - minSpeed) / max(1, maxSpeed - minSpeed)))
        let smooth = t * t * (3 - 2 * t)
        let curved = pow(1 - smooth, 1.35)
        // Always retain the full dynamic thinning range (0.03...0.98); only the speed threshold scales.
        return 0.03 + curved * 0.95
    }

    static func speedForce(distance: CGFloat, interval: TimeInterval, speedEffect: Int = 50) -> CGFloat {
        let velocity = distance / max(0.008, CGFloat(interval))
        return speedForce(velocityRefPtsPerSec: velocity, speedEffect: speedEffect)
    }

    /// V96 (#9) / V97 (#3) / V98 (#2) / V105 (#3): Single canonical force resolver shared by live drawing,
    /// Core Graphics rasterization, and PencilKit projection so width never diverges by zoom level.
    static func resolvedForces(samples: [StrokeSample],
                               speedPressure: Bool,
                               speedEffect: Int = 50) -> [CGFloat] {
        guard !samples.isEmpty else { return [] }
        if !speedPressure {
            return samples.map { max(0, min(1, CGFloat($0.force))) }
        }
        let scaleX = referencePageWidth
        let scaleY = referencePageWidth * InkGeometry.pageAspect
        let windowSec: TimeInterval = 0.032
        var forces = [CGFloat]()
        forces.reserveCapacity(samples.count)
        // Start at a balanced neutral baseline so touch-down doesn't pop before velocity develops.
        var smoothed: CGFloat = 0.42
        forces.append(smoothed)
        var cumulativeDist = [CGFloat](repeating: 0, count: samples.count)
        for i in 1..<samples.count {
            let dx = CGFloat(samples[i].x - samples[i - 1].x) * scaleX
            let dy = CGFloat(samples[i].y - samples[i - 1].y) * scaleY
            cumulativeDist[i] = cumulativeDist[i - 1] + hypot(dx, dy)
        }
        var windowStart = 0
        for i in 1..<samples.count {
            let tNow = samples[i].time
            while windowStart < i - 1 && (tNow - samples[windowStart].time) > windowSec {
                windowStart += 1
            }
            let dt = max(0.010, tNow - samples[windowStart].time)
            let dist = max(0, cumulativeDist[i] - cumulativeDist[windowStart])
            let target = speedForce(velocityRefPtsPerSec: dist / CGFloat(dt), speedEffect: speedEffect)
            smoothed += (target - smoothed) * 0.36
            forces.append(smoothed)
        }
        return forces
    }

    static func sweptPath(points: [CGPoint], forces: [CGFloat], rolls: [CGFloat],
                          baseWidth: CGFloat, pressure: Int, rounding: Int,
                          sharpness: Int, rotates: Bool,
                          taperStart: Bool = true, taperEnd: Bool = true,
                          referenceScale: CGFloat = 1.0) -> CGPath {
        let polygons = sweptPolygons(points: points, forces: forces, rolls: rolls,
                                     baseWidth: baseWidth, pressure: pressure,
                                     rounding: rounding, sharpness: sharpness,
                                     rotates: rotates, taperStart: taperStart,
                                     taperEnd: taperEnd, referenceScale: referenceScale)
        let path = CGMutablePath()
        guard let firstOutline = polygons.first else { return path }
        for polygon in polygons {
            MarkerNib.appendOrientedPolygon(polygon, matching: firstOutline, to: path)
        }
        return path
    }

    /// V114: Returns the exact convex polygons forming this fountain pen stroke,
    /// shared 1:1 between Metal GPU triangle-fan tessellation and Core Graphics paths.
    static func sweptPolygons(points: [CGPoint], forces: [CGFloat], rolls: [CGFloat],
                              baseWidth: CGFloat, pressure: Int, rounding: Int,
                              sharpness: Int, rotates: Bool,
                              taperStart: Bool = true, taperEnd: Bool = true,
                              referenceScale: CGFloat = 1.0) -> [[CGPoint]] {
        guard !points.isEmpty, points.count == forces.count,
              points.count == rolls.count else { return [] }
        let oval = CGFloat(max(0, min(3, rounding))) / 3
        let tip = CGFloat(max(0, min(100, sharpness))) / 100
        let minor: CGFloat = 1 - 0.68 * oval // Round to authentic chisel calligraphic ellipse.
        let minEndTaper: CGFloat = max(0.32, 1.0 - tip * 0.62)

        if points.count == 1 {
            let initialTaper: CGFloat = taperStart ? minEndTaper : 1.0
            let baseWidthRef = baseWidth * referenceScale
            let diameter = baseWidth * widthFactor(force: forces[0], sensitivity: pressure, baseWidthRef: baseWidthRef) * initialTaper
            let radius = max(0.35, diameter) / 2
            let angle = resolvedAngle(rotates: rotates, roll: rolls[0])
            let c = cos(angle), s = sin(angle)
            var poly: [CGPoint] = []
            poly.reserveCapacity(24)
            for step in 0..<24 {
                let phase = CGFloat(step) * .pi / 12
                let x = radius * cos(phase), y = radius * minor * sin(phase)
                poly.append(CGPoint(x: points[0].x + x * c - y * s,
                                    y: points[0].y + x * s + y * c))
            }
            return [poly]
        }
        var length: [CGFloat] = [0]
        length.reserveCapacity(points.count)
        for i in 1..<points.count {
            length.append(length[i - 1] + hypot(points[i].x - points[i - 1].x,
                                                 points[i].y - points[i - 1].y))
        }
        let total = length[length.count - 1]
        let nominalCapLength = max(1.8, baseWidth * (0.45 + tip * 0.95))
        let effectiveCapLength = taperEnd
            ? min(nominalCapLength, max(1.5, total * 0.35))
            : nominalCapLength
        var polygons: [[CGPoint]] = []
        polygons.reserveCapacity(points.count + 2)
        var previous: [CGPoint] = []
        var firstCap: [CGPoint]?
        var lastCap: [CGPoint]?
        let diameters = smoothedDiameters(points: points, forces: forces,
                                          baseWidth: baseWidth, pressure: pressure,
                                          referenceScale: referenceScale)
        for i in points.indices {
            let diameter = diameters[i]
            let taper: CGFloat
            if taperStart || taperEnd {
                var factor: CGFloat = 1.0
                if taperStart {
                    let p = max(0, min(1, length[i] / max(0.5, effectiveCapLength)))
                    let startFactor = minEndTaper + (1.0 - minEndTaper) * pow(p, 0.72)
                    factor = min(factor, startFactor)
                }
                if taperEnd {
                    let p = max(0, min(1, (total - length[i]) / max(0.5, effectiveCapLength)))
                    let endFactor = minEndTaper + (1.0 - minEndTaper) * pow(p, 0.72)
                    factor = min(factor, endFactor)
                }
                taper = factor
            } else {
                taper = 1
            }
            let major = max(0.35, diameter * taper) / 2
            let angle = resolvedAngle(rotates: rotates, roll: rolls[i])
            let c = cos(angle), s = sin(angle)
            var current: [CGPoint] = []
            current.reserveCapacity(24)
            for step in 0..<24 {
                let phase = CGFloat(step) * .pi / 12
                let x = major * cos(phase), y = major * minor * sin(phase)
                current.append(CGPoint(x: points[i].x + x * c - y * s,
                                       y: points[i].y + x * s + y * c))
            }
            let polygon = previous.isEmpty ? current : MarkerNib.hull(previous + current)
            if previous.isEmpty {
                firstCap = current
            }
            lastCap = current
            if polygon.count >= 3 {
                polygons.append(polygon)
            }
            previous = current
        }
        if let firstCap, firstCap.count >= 3 { polygons.append(firstCap) }
        if let lastCap, lastCap.count >= 3 { polygons.append(lastCap) }
        return polygons
    }

    /// Balanced distance-gated pressure smoothing shared 1:1 by Core Graphics and Metal:
    /// pressure adapts smoothly while drawing along the stroke and holds steady while
    /// stationary so resting or pausing never causes sudden width jumps.
    static func smoothedDiameters(points: [CGPoint], forces: [CGFloat],
                                  baseWidth: CGFloat, pressure: Int,
                                  referenceScale: CGFloat = 1.0) -> [CGFloat] {
        guard !points.isEmpty, points.count == forces.count else { return [] }
        var diameters: [CGFloat] = []
        diameters.reserveCapacity(points.count)
        var easedForce = max(0, min(1, forces[0]))
        let baseWidthRef = baseWidth * referenceScale
        var previousDiameter = baseWidth * widthFactor(force: easedForce, sensitivity: pressure, baseWidthRef: baseWidthRef)
        for i in points.indices {
            let targetForce = max(0, min(1, forces[i]))
            let travel = i == 0 ? 0 : hypot(points[i].x - points[i - 1].x,
                                            points[i].y - points[i - 1].y)
            if i > 0 {
                let travelRef = travel * referenceScale
                if travelRef >= 0.02 {
                    let smoothLength: CGFloat = max(3.5, min(7.0, baseWidthRef * 0.9 + 2.8))
                    let blend = 1.0 - exp(-travelRef / smoothLength)
                    easedForce += (targetForce - easedForce) * blend
                }
            }
            let desired = baseWidth * widthFactor(force: easedForce, sensitivity: pressure, baseWidthRef: baseWidthRef)
            let pressureStep = max(0.01, travel * 0.80)
            let diameter = i == 0 ? desired :
                max(previousDiameter - pressureStep,
                    min(previousDiameter + pressureStep, desired))
            previousDiameter = diameter
            diameters.append(diameter)
        }
        return diameters
    }
}
