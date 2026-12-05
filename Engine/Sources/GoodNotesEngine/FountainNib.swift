import UIKit

// One filled silhouette per stroke. Consecutive oval impressions are joined
// with convex segment hulls; unlike a scalar brush-width projection, this
// retains the actual nib ellipse at ends, on turns, and on Pencil hover.
public enum FountainNib {
    /// Canonical reference page width (points) used for zoom-invariant velocity calculations.
    public static let referencePageWidth: CGFloat = 768

    /// Classic calligraphic nib slant (~-34°) so downstrokes are rich and cross-strokes stay crisp.
    public static let restingNibAngle: CGFloat = -0.59

    @inline(__always)
    public static func resolvedAngle(rotates: Bool, roll: CGFloat) -> CGFloat {
        rotates ? (roll + restingNibAngle) : restingNibAngle
    }

    public static func widthFactor(force: CGFloat, sensitivity: Int, baseWidthRef: CGFloat = 9.0) -> CGFloat {
        // V175: Require noticeably less Apple Pencil pressure while keeping the Fountain Pen's
        // expressive elliptical chisel character.
        let level = CGFloat(max(0, min(4, sensitivity))) / 4.0
        let normalized = min(1, max(0, force) / 0.46)
        let response = pow(normalized, 0.78)
        let wRef = max(0.5, baseWidthRef)
        let sizeScale = max(0.75, min(1.32, pow(7.0 / wRef, 0.25)))
        let base = 1.0 - 0.56 * level
        let gain = (0.38 + 1.95 * level) * sizeScale
        return max(0.24, base + gain * response)
    }

    public static func speedForce(velocityRefPtsPerSec velocity: CGFloat, speedEffect: Int = 50) -> CGFloat {
        let speedDivisor: CGFloat = pow(10.0, 0.55)
        let speedThreshold: CGFloat = 700.0 / speedDivisor
        let speedSpan: CGFloat = 3600.0 / speedDivisor
        return max(0.08, 1.0 - max(0, velocity - speedThreshold) / max(1, speedSpan))
    }

    public static func speedForce(distance: CGFloat, interval: TimeInterval, speedEffect: Int = 50) -> CGFloat {
        let velocity = distance / max(0.008, CGFloat(interval))
        return speedForce(velocityRefPtsPerSec: velocity, speedEffect: speedEffect)
    }

    /// V174: Combines Apple Pencil pressure and zoom-invariant 32 ms velocity attenuation
    /// closely matching `BrushNib.strokeWidths`, so speed and pressure feel unified.
    public static func resolvedForces(samples: [StrokeSample],
                               speedPressure: Bool,
                               speedEffect: Int = 50) -> [CGFloat] {
        guard !samples.isEmpty else { return [] }
        let speedThreshold: CGFloat
        let speedSpan: CGFloat
        let minAttenuation: CGFloat
        if speedPressure {
            let speedDivisor: CGFloat = pow(10.0, 0.55)
            speedThreshold = 700.0 / speedDivisor
            speedSpan = 3600.0 / speedDivisor
            minAttenuation = 0.08
        } else {
            speedThreshold = 700.0
            speedSpan = 3600.0
            minAttenuation = 0.82
        }

        let scaleX = referencePageWidth
        let scaleY = referencePageWidth * InkGeometry.pageAspect
        let windowSec: TimeInterval = 0.032
        var cumulativeDist = [CGFloat](repeating: 0, count: samples.count)
        for i in 1..<samples.count {
            let dx = CGFloat(samples[i].x - samples[i - 1].x) * scaleX
            let dy = CGFloat(samples[i].y - samples[i - 1].y) * scaleY
            cumulativeDist[i] = cumulativeDist[i - 1] + hypot(dx, dy)
        }

        var forces = [CGFloat]()
        forces.reserveCapacity(samples.count)
        // Soft start at 0 so touch-down never pops thick before movement develops.
        forces.append(0)
        var windowStart = 0
        for i in 1..<samples.count {
            let rawForce = max(0, min(1, CGFloat(samples[i].force)))
            let tNow = samples[i].time
            while windowStart < i - 1 && (tNow - samples[windowStart].time) > windowSec {
                windowStart += 1
            }
            let dt = max(0.010, tNow - samples[windowStart].time)
            let dist = max(0, cumulativeDist[i] - cumulativeDist[windowStart])
            let refSpeed = dist / CGFloat(dt)
            let speedAttenuation = max(
                minAttenuation,
                1.0 - max(0, refSpeed - speedThreshold) / max(1, speedSpan)
            )
            forces.append(rawForce * speedAttenuation)
        }
        return forces
    }

    public static func sweptPath(points: [CGPoint], forces: [CGFloat], rolls: [CGFloat],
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
    public static func sweptPolygons(points: [CGPoint], forces: [CGFloat], rolls: [CGFloat],
                              baseWidth: CGFloat, pressure: Int, rounding: Int,
                              sharpness: Int, rotates: Bool,
                              taperStart: Bool = true, taperEnd: Bool = true,
                              referenceScale: CGFloat = 1.0) -> [[CGPoint]] {
        guard !points.isEmpty, points.count == forces.count,
              points.count == rolls.count else { return [] }
        let oval = CGFloat(max(0, min(3, rounding))) / 3
        let tip = CGFloat(max(0, min(100, sharpness))) / 100
        let minor: CGFloat = 1 - 0.68 * oval // Round to authentic chisel calligraphic ellipse.
        let minEndTaper: CGFloat = max(0.04, 1.0 - tip * 0.96)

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
        let nominalCapLength = max(2.2, baseWidth * (0.55 + tip * 1.45))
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
    public static func smoothedDiameters(points: [CGPoint], forces: [CGFloat],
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
