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
                     seed initial: UInt64, opacity: CGFloat = 1) {
        let pressure = max(0, min(1, force))
        let tilt = max(0, min(1, 1 - altitude / (.pi / 2)))
        // Upright: a CIRCLE, never a hatch. Tilt lengthens only the major
        // axis, and width changes the footprint/count, NOT dot diameter.
        let radius = max(2.5, diameter * 0.68)
        let major = radius * (1 + 1.05 * tilt)
        let minor = radius * (1 - 0.13 * tilt)
        let baseCount: CGFloat = 22 + diameter * 1.7 + 24 * pressure
        let tiltFactor: CGFloat = 1 + 0.22 * tilt
        let count: Int = min(110, Int(baseCount * tiltFactor))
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
            let dot: CGFloat = 0.48 + random() * 0.45
            let alpha = (0.13 + random() * 0.38) * (0.48 + 0.52 * pressure)
            ctx.setAlpha(alpha * opacity)
            ctx.fillEllipse(in: CGRect(x: x - dot, y: y - dot,
                                       width: 2 * dot, height: 2 * dot))
        }
    }
}
