import UIKit

// A reproducible colored-pencil deposit. One algorithm draws both hover and
// ink: no random calls from draw(_:) and no stored page data are necessary.
// The sample's pose and pressure determine the density, translucency and the
// ellipse of tiny grains at the instant the Pencil passes each location.
enum PencilGrain {
    static func seed(x: CGFloat, y: CGFloat, sequence: Int) -> UInt64 {
        let px = UInt64(bitPattern: Int64((x * 65536).rounded()))
        let py = UInt64(bitPattern: Int64((y * 65536).rounded()))
        return (px &* 0x9e3779b97f4a7c15) ^
               (py &* 0xbf58476d1ce4e5b9) ^
               (UInt64(sequence) &* 0x94d049bb133111eb) ^ 0x78a35e3c6d9124bf
    }

    static func draw(in ctx: CGContext, at center: CGPoint, diameter: CGFloat,
                     altitude: CGFloat, azimuth: CGFloat, force: CGFloat,
                     seed initial: UInt64, opacity: CGFloat = 1,
                     previewQuality: Bool = false) {
        let pressure = max(0, min(1, force))
        let tilt = max(0, min(1, 1 - altitude / (.pi / 2)))
        // Upright: a CIRCLE, never a hatch. Tilt lengthens only the major
        // axis, and width changes the footprint/count, NOT dot diameter.
        let radius = previewQuality ? max(1.8, diameter * 0.90) :
            max(0.5, diameter * 0.58)
        // Inclination creates a broad, softly populated graphite footprint;
        // the grains remain round. Hatching comes from repeated strokes, not
        // a line-shaped single dot stretched along the tangent.
        let major = radius * (previewQuality ? 1 + 3.0 * tilt : 1 + 2.4 * tilt)
        let minor = radius * (previewQuality ? 1 - 0.37 * tilt : 1 - 0.22 * tilt)
        // A larger footprint needs proportional AREA coverage. The old nearly
        // constant count packed tiny tips dark and left wide tips washed out.
        // Pressure changes density and opacity independently of selected mm.
        let footprint = previewQuality ? max(2, diameter) : max(0.6, diameter)
        // This is executed for every stamp on every frame. Bounded work is
        // essential: the previous 180 grains × hundreds of points × redraws
        // made drawing lag even on a recent iPad.
        let density: CGFloat = 9 + 18 * pressure
        let tiltFactor: CGFloat = 1 - 0.22 * tilt
        let count: Int = previewQuality ? min(180, max(6, Int(
            (18 + 30 * pressure) * pow(footprint / 3, 2) * (1 + 0.7 * tilt)))) :
            min(145, max(1, Int(density * pow(footprint / 3.1, 2.2) * tiltFactor)))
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
        for _ in 0..<count {
            let angle = random() * 2 * CGFloat.pi
            let distance = sqrt(random())
            let u = cos(angle) * distance * major
            let v = sin(angle) * distance * minor
            let x = center.x + u * c - v * s
            let y = center.y + u * s + v * c
            let dot: CGFloat = previewQuality ? 0.48 + random() * 0.45 :
                max(0.28, min(0.85, diameter * 0.17)) * (0.7 + random() * 0.6)
            let alpha = previewQuality ?
                (0.11 + random() * 0.21) * (0.20 + 1.65 * pressure) :
                (0.17 + random() * 0.28) * (0.30 + 1.3 * pressure)
            ctx.setAlpha(alpha * opacity)
            if previewQuality && tilt > 0.16 {
                // Preserve the already-approved Bar 3, thickness and main
                // window previews byte-for-byte; only paper ink uses grains.
                let along = dot * (0.8 + 2.4 * tilt)
                let across = dot * (1 - 0.45 * tilt)
                ctx.beginPath()
                ctx.move(to: CGPoint(x: x - c * along - s * across,
                                     y: y - s * along + c * across))
                ctx.addLine(to: CGPoint(x: x + c * along - s * across,
                                        y: y + s * along + c * across))
                ctx.addLine(to: CGPoint(x: x + c * along + s * across,
                                        y: y + s * along - c * across))
                ctx.addLine(to: CGPoint(x: x - c * along + s * across,
                                        y: y - s * along - c * across))
                ctx.closePath()
                ctx.fillPath()
            } else {
                ctx.fillEllipse(in: CGRect(x: x - dot, y: y - dot,
                                           width: 2 * dot, height: 2 * dot))
            }
        }
    }
}
