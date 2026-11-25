import CoreGraphics
import Foundation
import UIKit

// Rebuilt V83 Colored Pencil (Buntstift) grain engine.
// Replaces the legacy 190-dot Core Graphics loop with a pre-baked set of
// procedural cold-pressed paper-tooth masks (8 pressure density levels × 4
// phase variants, 64×64 grayscale = 128 KB total). Each stamp performs ONE
// clipped fill instead of hundreds of ellipses, eliminating draw & erase lag
// while producing a realistic faint-at-light-pressure, tilt-hatchable feel.
enum PencilGrain {
    static let densityLevelCount = 8
    static let variantCount = 4
    private static let maskResolution = 64

    /// Nonlinear colored-pencil pressure curve: feather-light strokes stay
    /// genuinely faint so deliberate pressure is required for rich, bold color.
    static func pressureStrength(force: CGFloat, pressureEnabled: Bool = true) -> CGFloat {
        guard pressureEnabled else { return 0.56 }
        let clamped = max(0, min(1, force))
        return CGFloat(pow(Double(clamped), 1.85))
    }

    /// Smooth tilt ramp (0 upright above ~64°, 1 flat around ~16°) for broad
    /// side-of-lead shading (Schraffieren).
    static func tiltAmount(altitude: CGFloat, tiltEnabled: Bool = true) -> CGFloat {
        guard tiltEnabled else { return 0 }
        let linear = max(0, min(1, (1.12 - altitude) / 0.84))
        return linear * linear * (3 - 2 * linear)
    }

    struct StampMetrics {
        let majorRadius: CGFloat
        let minorRadius: CGFloat
        let alpha: CGFloat
        let densityLevel: Int
        let tilt: CGFloat
        let strength: CGFloat
    }

    /// Shared physical colored-pencil response used by live Core Graphics
    /// rendering, hover/settings previews, and committed PencilKit strokes.
    static func stampMetrics(diameter: CGFloat, altitude: CGFloat, force: CGFloat,
                             pressureEnabled: Bool = true,
                             tiltEnabled: Bool = true) -> StampMetrics {
        let strength = pressureStrength(force: force, pressureEnabled: pressureEnabled)
        let tilt = tiltAmount(altitude: altitude, tiltEnabled: tiltEnabled)
        let baseRadius = max(0.45, diameter * 0.5)
        let uprightScale = 0.78 + 0.34 * sqrt(strength)
        let minorRadius = max(0.45, baseRadius * uprightScale * (1.0 + 0.55 * tilt))
        // Tilting stretches the contact patch broadly along the lead's side.
        let majorRadius = max(minorRadius, baseRadius * uprightScale * (1.0 + 4.4 * tilt * tilt))
        // Light pressure is deliberately airy (5%–12%); firm pressure fills in
        // to rich wax; tilting softens single-pass alpha for smooth layering.
        let uprightAlpha = 0.055 + 0.865 * strength
        let alpha = min(0.95, max(0.03, uprightAlpha * (1.0 - 0.52 * tilt)))
        let toothFill = max(0, min(1, strength * (1.0 - 0.32 * tilt)))
        let level = min(densityLevelCount - 1,
                        max(0, Int((toothFill * CGFloat(densityLevelCount - 1)).rounded())))
        return StampMetrics(majorRadius: majorRadius, minorRadius: minorRadius,
                            alpha: alpha, densityLevel: level, tilt: tilt, strength: strength)
    }

    static func seed(x: CGFloat, y: CGFloat, sequence: Int) -> UInt64 {
        let clampedX = x.isFinite ? max(-1_000_000, min(1_000_000, x)) : 0
        let clampedY = y.isFinite ? max(-1_000_000, min(1_000_000, y)) : 0
        let qx = UInt64(bitPattern: Int64((clampedX * 10000).rounded()))
        let qy = UInt64(bitPattern: Int64((clampedY * 10000).rounded()))
        return qx &* 0x9E3779B97F4A7C15 ^ qy &* 0xBF58476D1CE4E5B9 ^
            UInt64(bitPattern: Int64(sequence)) &* 0x94D049BB133111EB
    }

    // Pre-baked 64×64 DeviceGray clip masks (white = pigment, black = paper
    // valley). Computed once on first pencil use (< 2 ms) and reused forever.
    private static let toothMasks: [[CGImage]] = {
        let size = maskResolution
        let colorSpace = CGColorSpaceCreateDeviceGray()
        let bitmapInfo = CGImageAlphaInfo.none.rawValue
        var levels: [[CGImage]] = []
        levels.reserveCapacity(densityLevelCount)

        @inline(__always)
        func hash2D(_ ix: Int, _ iy: Int, _ s: UInt32) -> Double {
            let hx = UInt32(truncatingIfNeeded: ix) &* 374761393
            let hy = UInt32(truncatingIfNeeded: iy) &* 668265263
            var n = (hx &+ hy) ^ s
            n = (n ^ (n >> 13)) &* 1274126177
            n = n ^ (n >> 16)
            return Double(n & 0xFFFF) / 65535.0
        }

        func valueNoise(_ x: Double, _ y: Double, _ s: UInt32) -> Double {
            let ix = Int(floor(x)), iy = Int(floor(y))
            let fx = x - Double(ix), fy = y - Double(iy)
            let ux = fx * fx * (3 - 2 * fx)
            let uy = fy * fy * (3 - 2 * fy)
            let a = hash2D(ix, iy, s)
            let b = hash2D(ix + 1, iy, s)
            let c = hash2D(ix, iy + 1, s)
            let d = hash2D(ix + 1, iy + 1, s)
            return (a + (b - a) * ux) * (1 - uy) + (c + (d - c) * ux) * uy
        }

        for level in 0..<densityLevelCount {
            let t = Double(level) / Double(max(1, densityLevelCount - 1))
            // High threshold at light pressure catches only paper tooth peaks;
            // low threshold at heavy pressure fills into the valleys.
            let threshold = 0.62 - 0.50 * pow(t, 0.78)
            let softness = 0.24 + 0.10 * t
            var variants: [CGImage] = []
            variants.reserveCapacity(variantCount)
            for variant in 0..<variantCount {
                var pixels = [UInt8](repeating: 0, count: size * size)
                let seedA = UInt32(truncatingIfNeeded: variant) &* 2654435761 &+ 0xA511E9B3
                let seedB = seedA ^ 0x63D83595
                let seedC = seedA ^ 0x1B873593
                let offsetX = Double(variant) * 17.3
                let offsetY = Double(variant) * 29.1
                let center = Double(size - 1) * 0.5

                for py in 0..<size {
                    let ny = (Double(py) - center) / center
                    for px in 0..<size {
                        let nx = (Double(px) - center) / center
                        let radial = hypot(nx, ny)
                        if radial >= 1.0 { continue }
                        let falloff = 1.0 - radial * radial
                        let edge = falloff * falloff
                        // Three octaves of cold-pressed paper tooth grain.
                        let gx = Double(px) + offsetX
                        let gy = Double(py) + offsetY
                        let coarse = valueNoise(gx * 0.14, gy * 0.14, seedA)
                        let medium = valueNoise(gx * 0.34, gy * 0.34, seedB)
                        let fine = valueNoise(gx * 0.78, gy * 0.78, seedC)
                        let tooth = coarse * 0.44 + medium * 0.36 + fine * 0.20
                        let peak = max(0.0, min(1.0, (tooth - threshold) / softness))
                        // Blend tooth coverage with solid core at high pressure.
                        let coverage = (peak * (0.85 - 0.35 * t) + (0.15 + 0.35 * t)) * edge
                        let value = max(0.0, min(1.0, coverage))
                        pixels[py * size + px] = UInt8((value * 255.0).rounded())
                    }
                }
                let data = Data(pixels) as CFData
                if let provider = CGDataProvider(data: data),
                   let image = CGImage(width: size, height: size,
                                       bitsPerComponent: 8, bitsPerPixel: 8,
                                       bytesPerRow: size, space: colorSpace,
                                       bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                                       provider: provider, decode: nil,
                                       shouldInterpolate: true,
                                       intent: .defaultIntent) {
                    variants.append(image)
                }
            }
            levels.append(variants)
        }
        return levels
    }()

    /// Draws one colored-pencil dab using a cached paper-tooth clip mask.
    /// Returns 1 (single mask blit) for diagnostics parity.
    @discardableResult
    static func draw(in ctx: CGContext, at center: CGPoint, diameter: CGFloat,
                     altitude: CGFloat, azimuth: CGFloat, force: CGFloat,
                     seed: UInt64, opacity: CGFloat = 1, previewQuality: Bool = false,
                     particleScale: CGFloat = 1, densityScale: CGFloat = 1,
                     pressureEnabled: Bool = true, tiltEnabled: Bool = true) -> Int {
        guard opacity > 0.002 else { return 0 }
        let metrics = stampMetrics(diameter: diameter, altitude: altitude, force: force,
                                   pressureEnabled: pressureEnabled, tiltEnabled: tiltEnabled)
        let levelMasks = toothMasks[metrics.densityLevel]
        guard !levelMasks.isEmpty else { return 0 }
        let variantIndex = Int(seed % UInt64(levelMasks.count))
        let mask = levelMasks[variantIndex]
        // Subtle deterministic angular jitter prevents visible stamp repetition
        // on upright strokes while keeping tilted hatching aligned to azimuth.
        let jitter = (CGFloat((seed >> 8) & 0xFF) / 255.0 - 0.5) * (1.0 - metrics.tilt * 0.85) * 0.7
        let angle = azimuth + .pi / 2 + jitter
        let dabAlpha = min(0.95, max(0.015, metrics.alpha * opacity *
                                     (previewQuality ? 0.92 : 1.0) *
                                     min(1.0, max(0.45, densityScale))))
        let rect = CGRect(x: -metrics.majorRadius, y: -metrics.minorRadius,
                          width: metrics.majorRadius * 2, height: metrics.minorRadius * 2)
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: angle)
        ctx.clip(to: rect, mask: mask)
        ctx.setAlpha(dabAlpha)
        ctx.fill(rect)
        ctx.restoreGState()
        return 1
    }

    /// Optimal spacing between consecutive live pencil stamps so strokes stay
    /// velvety continuous without ever wasting draw calls on tiny micro-steps.
    static func stampStep(diameter: CGFloat, altitude: CGFloat,
                          tiltEnabled: Bool = true) -> CGFloat {
        let metrics = stampMetrics(diameter: diameter, altitude: altitude, force: 0.5,
                                   pressureEnabled: false, tiltEnabled: tiltEnabled)
        return max(1.6, min(metrics.minorRadius * 0.55, max(2.2, diameter * 0.35)))
    }
}
