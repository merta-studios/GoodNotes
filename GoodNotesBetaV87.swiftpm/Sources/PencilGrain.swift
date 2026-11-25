import CoreGraphics
import Foundation
import UIKit

// V87 Colored Pencil (Buntstift) grain engine.
// Uses true 8-bit Core Graphics image masks (CGImage(maskWidth:...) — 0 = full
// pigment, 255 = transparent paper valley) so live drawing is 100% visible in
// every CGContext without RGBA CGContextClipToMask rejection.
// Paper tooth is tiled at a CONSTANT physical grain scale in page-locked
// coordinates inside a smooth radial dab mask, so large widths show the EXACT
// same crisp fine particles as small widths — just with more particles, never
// stretched or blurry.
enum PencilGrain {
    static let densityLevelCount = 8
    private static let radialMaskResolution = 64
    private static let toothTileResolution = 128

    /// Responsive colored-pencil pressure curve: whisper-light touch stays airy
    /// and delicate, normal writing force (0.12–0.30) is immediately legible
    /// while drawing live, and firm pressure builds rich saturated pigment.
    static func pressureStrength(force: CGFloat, pressureEnabled: Bool = true) -> CGFloat {
        guard pressureEnabled else { return 0.48 }
        let clamped = max(0, min(1, force))
        let normalized = max(0, min(1, (clamped - 0.02) / 0.72))
        return CGFloat(pow(Double(normalized), 1.55))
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
        let baseRadius = max(0.6, diameter * 0.52)
        let uprightScale = 0.84 + 0.32 * sqrt(strength)
        let minorRadius = max(0.6, baseRadius * uprightScale * (1.0 + 0.45 * tilt))
        // Tilting broadens the contact patch along the lead's side without blurring particles.
        let majorRadius = max(minorRadius, baseRadius * uprightScale * (1.0 + 4.0 * tilt * tilt))
        let uprightAlpha = 0.22 + 0.74 * strength
        let alpha = min(0.95, max(0.10, uprightAlpha * (1.0 - 0.36 * tilt)))
        let toothFill = max(0, min(1, strength * (1.0 - 0.22 * tilt)))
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

    private static func makeImageMask(width: Int, height: Int, bytes: [UInt8]) -> CGImage? {
        guard bytes.count == width * height,
              let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(maskWidth: width, height: height,
                       bitsPerComponent: 8, bitsPerPixel: 8,
                       bytesPerRow: width, provider: provider,
                       decode: nil, shouldInterpolate: true)
    }

    // Smooth radial elliptical silhouette mask (0 = opaque center, 255 = clear edge).
    // Contains zero grain, so scaling to any diameter never stretches or blurs particles.
    private static let softRadialMask: CGImage? = {
        let size = radialMaskResolution
        var bytes = [UInt8](repeating: 255, count: size * size)
        let center = Double(size - 1) * 0.5
        for py in 0..<size {
            let ny = (Double(py) - center) / center
            for px in 0..<size {
                let nx = (Double(px) - center) / center
                let radial = hypot(nx, ny)
                if radial >= 1.0 { continue }
                let falloff = 1.0 - radial * radial
                let coverage = max(0.0, min(1.0, pow(falloff, 1.15)))
                bytes[py * size + px] = UInt8(255 - Int((coverage * 255.0).rounded()))
            }
        }
        return makeImageMask(width: size, height: size, bytes: bytes)
    }()

    // Seamless periodic 128×128 cold-pressed paper-tooth image masks (0 = crisp
    // pigment peak, 255 = transparent paper valley). Tiled at fixed physical
    // paper scale across any width so thick strokes simply contain MORE crisp
    // small particles rather than magnified blurry ones.
    private static let seamlessToothMasks: [CGImage] = {
        let size = toothTileResolution
        var masks: [CGImage] = []
        masks.reserveCapacity(densityLevelCount)

        @inline(__always)
        func hashPeriodic(_ ix: Int, _ iy: Int, _ period: Int, _ s: UInt32) -> Double {
            let wx = ((ix % period) + period) % period
            let wy = ((iy % period) + period) % period
            let hx = UInt32(truncatingIfNeeded: wx) &* 374761393
            let hy = UInt32(truncatingIfNeeded: wy) &* 668265263
            var n = (hx &+ hy) ^ s
            n = (n ^ (n >> 13)) &* 1274126177
            n = n ^ (n >> 16)
            return Double(n & 0xFFFF) / 65535.0
        }

        func periodicNoise(_ px: Int, _ py: Int, period: Int, seed: UInt32) -> Double {
            let x = Double(px) * Double(period) / Double(size)
            let y = Double(py) * Double(period) / Double(size)
            let ix = Int(floor(x)), iy = Int(floor(y))
            let fx = x - Double(ix), fy = y - Double(iy)
            let ux = fx * fx * (3 - 2 * fx)
            let uy = fy * fy * (3 - 2 * fy)
            let a = hashPeriodic(ix, iy, period, seed)
            let b = hashPeriodic(ix + 1, iy, period, seed)
            let c = hashPeriodic(ix, iy + 1, period, seed)
            let d = hashPeriodic(ix + 1, iy + 1, period, seed)
            return (a + (b - a) * ux) * (1 - uy) + (c + (d - c) * ux) * uy
        }

        for level in 0..<densityLevelCount {
            let t = Double(level) / Double(max(1, densityLevelCount - 1))
            // High crisp threshold at light pressure -> airy dry speckles on paper peaks.
            // Lower threshold at firm pressure -> rich filled valleys while staying textured.
            let threshold = 0.56 - 0.44 * pow(t, 0.75)
            let softness = 0.14 + 0.08 * t
            var bytes = [UInt8](repeating: 255, count: size * size)
            for py in 0..<size {
                for px in 0..<size {
                    let coarse = periodicNoise(px, py, period: 16, seed: 0xA511E9B3)
                    let medium = periodicNoise(px, py, period: 32, seed: 0x63D83595)
                    let fine = periodicNoise(px, py, period: 64, seed: 0x1B873593)
                    let micro = hashPeriodic(px, py, size, 0x9E3779B9)
                    let tooth = coarse * 0.22 + medium * 0.28 + fine * 0.28 + micro * 0.22
                    let peak = max(0.0, min(1.0, (tooth - threshold) / softness))
                    let coreFill = 0.06 + 0.42 * t * t
                    let coverage = max(0.0, min(1.0, peak * (1.0 - coreFill) + coreFill * peak.squareRoot()))
                    bytes[py * size + px] = UInt8(255 - Int((coverage * 255.0).rounded()))
                }
            }
            if let image = makeImageMask(width: size, height: size, bytes: bytes) {
                masks.append(image)
            }
        }
        return masks
    }()

    /// Draws one colored-pencil dab with fixed-scale crisp paper tooth tiled in
    /// page-locked coordinates inside a soft elliptical silhouette.
    @discardableResult
    static func draw(in ctx: CGContext, at center: CGPoint, diameter: CGFloat,
                     altitude: CGFloat, azimuth: CGFloat, force: CGFloat,
                     seed: UInt64, opacity: CGFloat = 1, previewQuality: Bool = false,
                     particleScale: CGFloat = 1, densityScale: CGFloat = 1,
                     pressureEnabled: Bool = true, tiltEnabled: Bool = true) -> Int {
        guard center.x.isFinite, center.y.isFinite, diameter.isFinite,
              opacity > 0.002,
              let radialMask = softRadialMask,
              !seamlessToothMasks.isEmpty else { return 0 }
        let metrics = stampMetrics(diameter: diameter, altitude: altitude, force: force,
                                   pressureEnabled: pressureEnabled, tiltEnabled: tiltEnabled)
        let toothMask = seamlessToothMasks[min(metrics.densityLevel, seamlessToothMasks.count - 1)]
        let jitter = (CGFloat((seed >> 8) & 0xFF) / 255.0 - 0.5) * (1.0 - metrics.tilt * 0.85) * 0.7
        let angle = azimuth + .pi / 2 + jitter
        let dabAlpha = min(0.96, max(0.06, metrics.alpha * opacity *
                                     (previewQuality ? 1.0 : 0.90) *
                                     min(1.0, max(0.55, densityScale))))
        let dabRect = CGRect(x: -metrics.majorRadius, y: -metrics.minorRadius,
                             width: metrics.majorRadius * 2, height: metrics.minorRadius * 2)
        // Constant physical paper-tooth tile size scaled ONLY by viewport zoom
        // (`particleScale`), NEVER by pencil diameter — thick pencils show more
        // crisp particles of the exact same size instead of blurry stretched grain.
        let zoomScale = max(0.35, particleScale)
        let tileSize = max(8.0, 18.0 * zoomScale)
        let halfExtent = max(metrics.majorRadius, metrics.minorRadius)
        let minTX = Int(floor((center.x - halfExtent) / tileSize))
        let maxTX = min(minTX + 7, Int(floor((center.x + halfExtent) / tileSize)))
        let minTY = Int(floor((center.y - halfExtent) / tileSize))
        let maxTY = min(minTY + 7, Int(floor((center.y + halfExtent) / tileSize)))

        ctx.saveGState()
        ctx.setAlpha(dabAlpha)
        // 1. Clip to rotated soft elliptical contact patch.
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: angle)
        ctx.clip(to: dabRect, mask: radialMask)
        // 2. Return to page-locked coordinates so the paper grain stays fixed on the sheet.
        ctx.rotate(by: -angle)
        ctx.translateBy(x: -center.x, y: -center.y)
        var drawnTiles = 0
        for ty in minTY...maxTY {
            for tx in minTX...maxTX {
                let tileRect = CGRect(x: CGFloat(tx) * tileSize,
                                      y: CGFloat(ty) * tileSize,
                                      width: tileSize, height: tileSize)
                ctx.draw(toothMask, in: tileRect)
                drawnTiles += 1
            }
        }
        ctx.restoreGState()
        return max(1, drawnTiles)
    }

    /// Optimal spacing between consecutive live pencil stamps so strokes stay
    /// continuous with crisp visible paper tooth.
    static func stampStep(diameter: CGFloat, altitude: CGFloat,
                          tiltEnabled: Bool = true) -> CGFloat {
        let metrics = stampMetrics(diameter: diameter, altitude: altitude, force: 0.5,
                                   pressureEnabled: false, tiltEnabled: tiltEnabled)
        return max(1.4, min(metrics.minorRadius * 0.55, max(2.0, diameter * 0.36)))
    }
}
