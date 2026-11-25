import UIKit

// A reproducible colored-pencil deposit. One algorithm draws hover, live ink,
// settings preview, and committed PencilKit stipple masks: no random calls
// from draw(_:) and no stored page data are necessary. The sample's pose and
// pressure determine the density, translucency and the ellipse of tiny grains
// at the instant the Pencil passes each location.
enum PencilGrain {
    struct Grain {
        let x: CGFloat
        let y: CGFloat
        let radius: CGFloat
        let alpha: CGFloat
    }

    static func seed(x: CGFloat, y: CGFloat, sequence: Int) -> UInt64 {
        let px = UInt64(bitPattern: Int64((x * 65536).rounded()))
        let py = UInt64(bitPattern: Int64((y * 65536).rounded()))
        return (px &* 0x9e3779b97f4a7c15) ^
               (py &* 0xbf58476d1ce4e5b9) ^
               (UInt64(sequence) &* 0x94d049bb133111eb) ^ 0x78a35e3c6d9124bf
    }

    static func estimatedCount(diameter: CGFloat, altitude: CGFloat,
                               force: CGFloat, previewQuality: Bool = false,
                               densityScale: CGFloat = 1) -> Int {
        let pressure = max(0, min(1, force))
        let tilt = max(0, min(1, 1 - altitude / (.pi / 2)))
        let footprint = previewQuality ? max(2, diameter) : max(0.6, diameter)
        let uprightSmall = 0.14 + 0.86 * min(1, pow(max(0.5, diameter) / 7, 1.4))
        let pressureFactor = uprightSmall + (1 - uprightSmall) * tilt
        let density: CGFloat = (3 + 16 * pow(pressure, 1.6)) * pressureFactor
        let tiltFactor: CGFloat = 1 + 0.55 * tilt
        let widePressed = max(0, min(1, (footprint - 5) / 11)) * pow(pressure, 1.4)
        let baseCount: Int = previewQuality ? min(180, max(6, Int(
            (18 + 15 * pressure) * pow(footprint / 3, 2) * (1 + 0.25 * tilt)))) :
            min(190, max(1, Int(density * pow(footprint / 4.2, 1.35) * tiltFactor *
                            (1 + 1.7 * widePressed))))
        return max(1, Int((CGFloat(baseCount) * max(0.1, min(1, densityScale))).rounded()))
    }

    @discardableResult
    static func emit(at center: CGPoint, diameter: CGFloat,
                     altitude: CGFloat, azimuth: CGFloat, force: CGFloat,
                     seed initial: UInt64, opacity: CGFloat = 1,
                     previewQuality: Bool = false, particleScale: CGFloat = 1,
                     densityScale: CGFloat = 1,
                     _ body: (Grain) -> Void) -> Int {
        let pressure = max(0, min(1, force))
        let tilt = max(0, min(1, 1 - altitude / (.pi / 2)))
        // Width changes the footprint/count, not individual grain thickness.
        // A tilt also orients short graphite fibers along the Pencil axis.
        let radius = previewQuality ? max(1.8, diameter * 0.90) :
            max(0.5, diameter * 0.58)
        // Keep each cloud centered at the actual tip, including the first and
        // last stamp. Hatching comes from grain orientation, not a footprint
        // stretched along the path beyond its endpoints.
        // Tilt spreads small ROUND grains in a narrow hatch along the nib
        // azimuth; the cloud must not become a broad blurry ellipse.
        let major = radius * (1 + 2.4 * tilt)
        let minor = radius * (0.64 - 0.20 * tilt)
        // A larger footprint needs proportional AREA coverage. The old nearly
        // constant count packed tiny tips dark and left wide tips washed out.
        // Pressure changes density and opacity independently of selected mm.
        let footprint = previewQuality ? max(2, diameter) : max(0.6, diameter)
        // This is executed for every stamp on every frame. Bounded work is
        // essential: the previous 180 grains × hundreds of points × redraws
        // made drawing lag even on a recent iPad.
        let uprightSmall = 0.14 + 0.86 * min(1, pow(max(0.5, diameter) / 7, 1.4))
        let pressureFactor = uprightSmall + (1 - uprightSmall) * tilt
        let density: CGFloat = (3 + 16 * pow(pressure, 1.6)) * pressureFactor
        let tiltFactor: CGFloat = 1 + 0.55 * tilt
        let widePressed = max(0, min(1, (footprint - 5) / 11)) * pow(pressure, 1.4)
        let baseCount: Int = previewQuality ? min(180, max(6, Int(
            (18 + 15 * pressure) * pow(footprint / 3, 2) * (1 + 0.25 * tilt)))) :
            min(190, max(1, Int(density * pow(footprint / 4.2, 1.35) * tiltFactor *
                            (1 + 1.7 * widePressed))))
        let count = max(1, Int((CGFloat(baseCount) * max(0.1, min(1, densityScale))).rounded()))
        let c = cos(azimuth), s = sin(azimuth)
        var state = initial
        func random() -> CGFloat {
            state &+= 0x9e3779b97f4a7c15
            var value = state
            value = (value ^ (value >> 30)) &* 0xbf58476d1ce4e5b9
            value = (value ^ (value >> 27)) &* 0x94d049bb133111eb
            value ^= value >> 31
            return CGFloat(Double(value >> 11) / 9007199254740992.0)
        }
        let smallUpright = pressureFactor
        for _ in 0..<count {
            let angle = random() * 2 * CGFloat.pi
            let distance = sqrt(random())
            let u = cos(angle) * distance * major
            let v = sin(angle) * distance * minor
            let x = center.x + u * c - v * s
            let y = center.y + u * s + v * c
            let dot: CGFloat = previewQuality ? (0.48 + random() * 0.45) * max(0.4, particleScale) :
                0.34 * max(0.4, particleScale) * (0.7 + random() * 0.6)
            let alpha = previewQuality ?
                (0.11 + random() * 0.21) * (0.30 + 0.8 * pressure) :
                (0.16 + random() * 0.23) * (0.24 + 0.8 * pow(pressure, 1.5))
            let grainAlpha = alpha * opacity * smallUpright * (1 + tilt * pressure * 0.24)
            // Tilt spreads ROUND grains along the Pencil azimuth; it must not
            // elongate individual grains or simply smear the existing dots.
            body(Grain(x: x, y: y, radius: dot, alpha: grainAlpha))
        }
        return count
    }

    @discardableResult
    static func draw(in ctx: CGContext, at center: CGPoint, diameter: CGFloat,
                     altitude: CGFloat, azimuth: CGFloat, force: CGFloat,
                     seed initial: UInt64, opacity: CGFloat = 1,
                     previewQuality: Bool = false, particleScale: CGFloat = 1,
                     densityScale: CGFloat = 1) -> Int {
        emit(at: center, diameter: diameter, altitude: altitude, azimuth: azimuth,
             force: force, seed: initial, opacity: opacity,
             previewQuality: previewQuality, particleScale: particleScale,
             densityScale: densityScale) { grain in
            ctx.setAlpha(grain.alpha)
            ctx.fillEllipse(in: CGRect(x: grain.x - grain.radius,
                                       y: grain.y - grain.radius,
                                       width: 2 * grain.radius,
                                       height: 2 * grain.radius))
        }
    }
}
