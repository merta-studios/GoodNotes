import CoreGraphics
import Foundation
import UIKit

// V89 Colored Pencil (Buntstift) grain engine.
// Shared identically by live Core Graphics rendering, frozen live prefixes,
// committed background high-resolution tiles, hover previews, and export so
// there is ZERO visual replacement on lift.
// - Multi-tonal 256x256 high-frequency periodic paper-tooth image masks (0 = full
//   pigment peak, 255 = pure paper valley) with broad continuous tonal slopes so
//   every stroke blends rich intermediate gray/color mid-tones with crisp paper grain
//   instead of binary black/white dots.
// - Paper tooth is locked to the physical page origin & width (`pageFrame`) so
//   particle size stays 100% IDENTICAL across all widths (0.1 mm -> 10+ mm):
//   wider pencils simply uncover MORE sharp fine particles, never blurry blobs.
// - Responsive colored-pencil pressure curve: zero/feather-light pressure already
//   deposits clear, shaded colored-pencil tone; firmer press builds smoothly to
//   rich saturated wax pigment.
enum PencilGrain {
    static let densityLevelCount = 12
    private static let radialMaskResolution = 64
    private static let toothTileResolution = 256

    /// Smooth zero-deadzone colored-pencil pressure curve:
    /// - Zero / very light force (0.00–0.08): clearly visible, shaded pencil line
    /// - Normal writing force (0.15–0.40): classic rich textured colored pencil
    /// - Firm press (0.65–1.00): bold, deep, saturated wax pigment
    /// When tilted for shading (`tilt > 0`), Apple Pencil reports lower raw force
    /// on the side of the tip, so the full-press ceiling scales smoothly with tilt
    /// to make firm pressing while hatching responsive and natural.
    static func pressureStrength(force: CGFloat, tilt: CGFloat = 0, pressureEnabled: Bool = true) -> CGFloat {
        guard pressureEnabled else { return 0.60 }
        let clamped = max(0, min(1, force))
        let clampedTilt = max(0, min(1, tilt))
        let ceiling = 0.82 - 0.34 * clampedTilt
        let normalized = max(0, min(1, clamped / max(0.32, ceiling)))
        return CGFloat(pow(Double(normalized), 1.12))
    }

    /// Smooth tilt ramp (0 upright above ~64°, 1 flat around ~16°) for broad
    /// side-of-lead shading (Schraffieren).
    static func tiltAmount(altitude: CGFloat, tiltEnabled: Bool = true) -> CGFloat {
        guard tiltEnabled else { return 0 }
        let linear = max(0, min(1, (1.12 - altitude) / 0.84))
        return linear * linear * (3 - 2 * linear)
    }

    /// V155: visibility gate — while merely resting on the paper the wax stays
    /// faint; the full pigmentation opens only under a real press ("erst beim
    /// Aufdrücken"). V157: the opening point moves UP (0.10 -> 0.22 start,
    /// 0.45 -> 0.62 full) because a normal drawing stroke still looked too
    /// strong; only a real press now reaches full pigment. Preview and pressed
    /// output stay identical because every surface shares this one gate.
    static func pressureVisibilityGate(_ strength: CGFloat) -> CGFloat {
        let t = max(0, min(1, (strength - 0.02) / 0.56))
        let smooth = t * t * (3 - 2 * t)
        return 0.38 + 0.62 * smooth
    }

    struct StampMetrics {
        let majorRadius: CGFloat
        let minorRadius: CGFloat
        let alpha: CGFloat
        let densityLevel: Int
        let tilt: CGFloat
        let strength: CGFloat
    }

    /// Shared physical colored-pencil response used identically by live
    /// rendering, committed tiles, hover/settings previews, and fallback projection.
    static func stampMetrics(diameter: CGFloat, altitude: CGFloat, force: CGFloat,
                             pressureEnabled: Bool = true,
                             tiltEnabled: Bool = true) -> StampMetrics {
        // V155: the tilt oval uses the RAW tilt ramp — exactly the formula the
        // hover preview stamps with, so preview and every render surface share
        // one shape (the V154 pressure-gated tilt made drawn lines rounder than
        // their preview and was reverted on user report).
        let tilt = tiltAmount(altitude: altitude, tiltEnabled: tiltEnabled)
        let strength = pressureStrength(force: force, tilt: tilt, pressureEnabled: pressureEnabled)
        let baseRadius = max(0.55, diameter * 0.50)
        // Subtle width breath with pressure; wide leads stay crisp without halo bloat.
        let uprightScale = 0.86 + 0.28 * sqrt(strength)
        let minorRadius = max(0.55, baseRadius * uprightScale * (1.0 + 0.38 * tilt))
        let majorRadius = max(minorRadius, baseRadius * uprightScale * (1.0 + 3.8 * tilt * tilt))
        // V89: Stronger, clearly visible floor even at zero/light touch (~0.26 -> ~0.96).
        // V116 (#4): Higher floor & flatter ramp keep light passes visible, so the
        // grain pattern stays continuous rather than breaking into isolated spots.
        // V155: the visibility gate keeps a light touch faint; the wax only opens
        // up under a real press (gate == 1 at preview/press force).
        // V167: Keep light/zero-pressure baseline untouched (`heavyPress == 0` for
        // strength <= 0.45) while letting firm pressure build full opaque wax even
        // when tilted.
        let heavyT = max(0, min(1, (strength - 0.45) / 0.55))
        let heavyPress = heavyT * heavyT * (3 - 2 * heavyT)
        let uprightAlpha = 0.36 + (0.60 + 0.04 * heavyPress) * pow(strength, 0.62)
        let tiltAttenuation = 0.30 * (1.0 - 0.78 * heavyPress)
        let maxAlpha: CGFloat = 0.96 + 0.04 * heavyPress
        let alpha = min(maxAlpha, max(0.18, uprightAlpha * (1.0 - tiltAttenuation * tilt)))
            * pressureVisibilityGate(strength)
        // V159 (P7): thin leads show MORE open paper between the wax
        // particles — the same direction as the Metal shader's thin-lead
        // wax floor. The hover preview (and every CG grain surface) reads
        // like a dense Vertigo line on thin Buntstifts otherwise, which is
        // exactly the reported "Hover-Vorschau weicht vom Zeichnen ab" /
        // "zu wenig Freiraum zwischen den Partikeln bei dünnen Stiften".
        // `densityLevel` only feeds the CG tooth masks — the Metal path uses
        // the shader's own lead-width floor, so this cannot double-apply.
        // Same reference scale as the Metal shader: the Buntstift range is
        // 0.1-2.0 mm (0.49-9.73 canonical units); thin leads open up, leads
        // >= ~1.5 mm are untouched.
        let thinLead = max(0, min(1, (7.0 - diameter) / 5.5))
        let thinBoost = 1.0 - 0.16 * thinLead
        let toothFill = max(0, min(1, (0.52 + 0.48 * pow(strength, 0.72)) * (1.0 - 0.12 * tilt) * thinBoost))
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

    private static func makeImageMask(width: Int, height: Int, bytes: [UInt8],
                                      interpolate: Bool = true) -> CGImage? {
        guard bytes.count == width * height,
              let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(maskWidth: width, height: height,
                       bitsPerComponent: 8, bitsPerPixel: 8,
                       bytesPerRow: width, provider: provider,
                       decode: nil, shouldInterpolate: interpolate)
    }

    // Crisp-edged elliptical lead silhouette (0 = full core, 255 = transparent).
    // Holds a solid plateau out to r = 0.76 with a tight taper to 1.0 so thick
    // pencils look like real sharp-grained wax leads instead of blurry airbrushes.
    private static let crispRadialMask: CGImage? = {
        let size = radialMaskResolution
        var bytes = [UInt8](repeating: 255, count: size * size)
        let center = Double(size - 1) * 0.5
        for py in 0..<size {
            let ny = (Double(py) - center) / center
            for px in 0..<size {
                let nx = (Double(px) - center) / center
                let radial = hypot(nx, ny)
                if radial >= 1.0 { continue }
                let coverage: Double
                if radial <= 0.76 {
                    coverage = 1.0
                } else {
                    let t = (radial - 0.76) / 0.24
                    let smooth = 1.0 - t * t * (3.0 - 2.0 * t)
                    coverage = max(0.0, min(1.0, smooth))
                }
                bytes[py * size + px] = UInt8(255 - Int((coverage * 255.0).rounded()))
            }
        }
        return makeImageMask(width: size, height: size, bytes: bytes, interpolate: true)
    }()

    // Seamless periodic 256x256 razor-crisp cold-pressed paper-tooth masks
    // (0 = sharp pigment peak, 255 = pure white paper valley). High-frequency
    // micro-peaks dominate with steep thresholding (`softness = 0.055`) so every
    // particle stays crisp at both tiny and large diameters.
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

        // Precompute deterministic high-frequency tooth heightfield + softer
        // paper-fiber shading map so strokes render genuine continuous mid-tone
        // shades alongside crisp micro-grain rather than binary black/white dots.
        var field = [Double](repeating: 0, count: size * size)
        var fiber = [Double](repeating: 0, count: size * size)
        for py in 0..<size {
            for px in 0..<size {
                let weave = periodicNoise(px, py, period: 32, seed: 0xA511E9B3)
                let grain = periodicNoise(px, py, period: 64, seed: 0x63D83595)
                let fine = periodicNoise(px, py, period: 128, seed: 0x1B873593)
                let micro = hashPeriodic(px, py, size, 0x9E3779B9)
                field[py * size + px] = weave * 0.16 + grain * 0.28 + fine * 0.32 + micro * 0.24
                fiber[py * size + px] = weave * 0.42 + grain * 0.58
            }
        }

        for level in 0..<densityLevelCount {
            let t = Double(level) / Double(max(1, densityLevelCount - 1))
            // Broad continuous tonal ramp across paper heightfield so every
            // pressure level shows rich shaded mid-tones (light gray -> deep tone)
            // mixed smoothly with crisp paper grain and subtle bright paper pores.
            // V116: Denser wax coverage (lower threshold, higher mid-tone floor)
            // so lines no longer look like torn tape with sparse particles.
            let threshold = 0.36 - 0.30 * pow(t, 0.82)
            let softness = 0.44 + 0.14 * t
            var bytes = [UInt8](repeating: 255, count: size * size)
            for idx in 0..<(size * size) {
                let tooth = field[idx]
                let ramp = max(0.0, min(1.0, (tooth - threshold) / softness))
                let tonal = pow(ramp, 0.85)
                let fiberMod = 0.72 + 0.28 * fiber[idx]
                let coverage = max(0.0, min(1.0, tonal * (0.74 + 0.26 * t) * fiberMod))
                bytes[idx] = UInt8(255 - Int((coverage * 255.0).rounded()))
            }
            if let image = makeImageMask(width: size, height: size, bytes: bytes, interpolate: true) {
                masks.append(image)
            }
        }
        return masks
    }()

    // V172: Seamless periodic soft-blotch wax masks for wide crayon strokes (GROß)
    // in CG / passive page thumbnail rendering, matching the Metal `crayon_fragment` wax blobs.
    private static let seamlessBlotchMasks: [CGImage] = {
        let size = toothTileResolution
        var masks: [CGImage] = []
        masks.reserveCapacity(densityLevelCount)

        @inline(__always)
        func hashCell(_ ix: Int, _ iy: Int, _ period: Int, _ s: UInt32) -> (Double, Double, Double, Double) {
            let wx = ((ix % period) + period) % period
            let wy = ((iy % period) + period) % period
            var h1 = (UInt32(truncatingIfNeeded: wx) &* 374761393) &+ (UInt32(truncatingIfNeeded: wy) &* 668265263) ^ s
            h1 = (h1 ^ (h1 >> 13)) &* 1274126177
            h1 = h1 ^ (h1 >> 16)
            var h2 = h1 &* 2246822519 &+ 3266489917
            h2 = (h2 ^ (h2 >> 15)) &* 668265263
            var h3 = h2 &* 374761393 &+ 1274126177
            h3 = (h3 ^ (h3 >> 13)) &* 2246822519
            var h4 = h3 &* 668265263 &+ 982451653
            h4 = (h4 ^ (h4 >> 16))
            return (
                Double(h1 & 0xFFFF) / 65535.0,
                Double(h2 & 0xFFFF) / 65535.0,
                Double(h3 & 0xFFFF) / 65535.0,
                Double(h4 & 0xFFFF) / 65535.0
            )
        }

        var accumBase = [Double](repeating: 0, count: size * size)
        let layers: [(period: Int, seed: UInt32, weight: Double)] = [
            (6, 0xA511E9B3, 1.0),
            (8, 0x63D83595, 0.85)
        ]
        for layer in layers {
            let period = layer.period
            let cellSize = Double(size) / Double(period)
            for py in 0..<size {
                let fyCoord = (Double(py) + 0.5) / cellSize
                let cy0 = Int(floor(fyCoord))
                for px in 0..<size {
                    let fxCoord = (Double(px) + 0.5) / cellSize
                    let cx0 = Int(floor(fxCoord))
                    var localAccum = 0.0
                    for dy in -1...1 {
                        for dx in -1...1 {
                            let cx = cx0 + dx
                            let cy = cy0 + dy
                            let (jx, jy, jr, jd) = hashCell(cx, cy, period, layer.seed)
                            if jd < 0.14 { continue }
                            let centerX = Double(cx) + 0.15 + jx * 0.70
                            let centerY = Double(cy) + 0.15 + jy * 0.70
                            let dist = hypot(fxCoord - centerX, fyCoord - centerY)
                            let radius = 0.36 + jr * 0.28
                            if dist < radius {
                                let t = max(0.0, min(1.0, (dist - radius * 0.48) / max(0.001, radius * 0.52)))
                                let smooth = t * t * (3.0 - 2.0 * t)
                                let blob = 1.0 - smooth
                                let density = (0.45 + jd * 0.40) * layer.weight
                                let alpha = min(0.92, blob * density)
                                localAccum = 1.0 - (1.0 - localAccum) * (1.0 - alpha)
                            }
                        }
                    }
                    let idx = py * size + px
                    accumBase[idx] = 1.0 - (1.0 - accumBase[idx]) * (1.0 - localAccum)
                }
            }
        }

        for level in 0..<densityLevelCount {
            let t = Double(level) / Double(max(1, densityLevelCount - 1))
            let scale = 0.62 + 0.38 * t
            var bytes = [UInt8](repeating: 255, count: size * size)
            for idx in 0..<(size * size) {
                let cov = max(0.0, min(0.98, accumBase[idx] * scale))
                bytes[idx] = UInt8(255 - Int((cov * 255.0).rounded()))
            }
            if let image = makeImageMask(width: size, height: size, bytes: bytes, interpolate: true) {
                masks.append(image)
            }
        }
        return masks
    }()

    /// Draws one colored-pencil dab with fixed-size crisp paper tooth tiled in
    /// page-locked coordinates inside a crisp elliptical contact patch.
    @discardableResult
    static func draw(in ctx: CGContext, at center: CGPoint, diameter: CGFloat,
                     altitude: CGFloat, azimuth: CGFloat, force: CGFloat,
                     seed: UInt64, opacity: CGFloat = 1, previewQuality: Bool = false,
                     particleScale: CGFloat = 1, densityScale: CGFloat = 1,
                     pressureEnabled: Bool = true, tiltEnabled: Bool = true,
                     pageFrame: CGRect? = nil) -> Int {
        guard center.x.isFinite, center.y.isFinite, diameter.isFinite,
              opacity > 0.002,
              let radialMask = crispRadialMask,
              !seamlessToothMasks.isEmpty else { return 0 }
        let metrics = stampMetrics(diameter: diameter, altitude: altitude, force: force,
                                   pressureEnabled: pressureEnabled, tiltEnabled: tiltEnabled)
        let refWidth = max(1.0, pageFrame?.width ?? 720.0)
        let canonicalDiameter = diameter * (720.0 / refWidth)
        let useBlotchMask = canonicalDiameter >= 5.2 && !seamlessBlotchMasks.isEmpty
        let maskSource = useBlotchMask ? seamlessBlotchMasks : seamlessToothMasks
        let toothMask = maskSource[min(metrics.densityLevel, maskSource.count - 1)]
        let jitter = (CGFloat((seed >> 8) & 0xFF) / 255.0 - 0.5) * (1.0 - metrics.tilt * 0.85) * 0.45
        // V91 (#1): Align tilted contact ellipse along the Apple Pencil's azimuth
        // shaft directly (previously rotated 90° off by `+ .pi / 2`).
        let angle = azimuth + jitter
        let dabAlpha = min(0.96, max(0.03, metrics.alpha * opacity *
                                     (previewQuality ? 1.0 : 0.88) *
                                     min(1.0, max(0.55, densityScale))))
        let dabRect = CGRect(x: -metrics.majorRadius, y: -metrics.minorRadius,
                             width: metrics.majorRadius * 2, height: metrics.minorRadius * 2)

        // Lock physical paper tooth to the sheet's origin & width (`pageFrame`)
        // so live drawing, frozen prefix, committed high-res tiles, and wide vs
        // narrow strokes all share the EXACT same fine particle size & phase.
        let originX = pageFrame?.minX ?? 0
        let originY = pageFrame?.minY ?? 0
        let tileSize: CGFloat
        if let pf = pageFrame, pf.width > 1 {
            tileSize = max(6.0, pf.width * 0.028)
        } else {
            tileSize = max(8.0, 20.0 * max(0.35, particleScale))
        }

        let halfExtent = max(metrics.majorRadius, metrics.minorRadius)
        let minTX = Int(floor((center.x - halfExtent - originX) / tileSize))
        let maxTX = min(minTX + 8, Int(floor((center.x + halfExtent - originX) / tileSize)))
        let minTY = Int(floor((center.y - halfExtent - originY) / tileSize))
        let maxTY = min(minTY + 8, Int(floor((center.y + halfExtent - originY) / tileSize)))

        ctx.saveGState()
        ctx.setAlpha(dabAlpha)
        // 1. Clip to rotated crisp elliptical contact patch.
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: angle)
        ctx.clip(to: dabRect, mask: radialMask)
        // 2. Return to page-locked coordinates so grain stays fixed on the paper.
        ctx.rotate(by: -angle)
        ctx.translateBy(x: -center.x, y: -center.y)
        var drawnTiles = 0
        for ty in minTY...maxTY {
            for tx in minTX...maxTX {
                let tileRect = CGRect(x: originX + CGFloat(tx) * tileSize,
                                      y: originY + CGFloat(ty) * tileSize,
                                      width: tileSize, height: tileSize)
                ctx.draw(toothMask, in: tileRect)
                drawnTiles += 1
            }
        }
        ctx.restoreGState()
        return max(1, drawnTiles)
    }

    /// Optimal spacing between consecutive pencil stamps: scales cleanly with
    /// minorRadius so small and large widths get the EXACT same overlap density
    /// (preventing large widths from over-accumulating into blurry smudges).
    static func stampStep(diameter: CGFloat, altitude: CGFloat,
                          tiltEnabled: Bool = true) -> CGFloat {
        let metrics = stampMetrics(diameter: diameter, altitude: altitude, force: 0.5,
                                   pressureEnabled: false, tiltEnabled: tiltEnabled)
        // V116 (#4): Denser stamp spacing (was 0.52) so consecutive dabs overlap
        // enough to read as one continuous wax line instead of separate particles.
        return max(0.9, metrics.minorRadius * 0.40)
    }

    /// Thread-safe full-stroke colored-pencil renderer shared by live canvas,
    /// committed background high-resolution tiles (`PencilKitProjectionView`),
    /// Sticky Notes, Lasso snapshots, and export.
    static func drawStroke(_ stroke: InkStroke, in ctx: CGContext,
                           pageFrame frame: CGRect,
                           opacity: CGFloat = 1,
                           previewQuality: Bool = false,
                           densityScale: CGFloat = 1,
                           pointDetailScale: Double = 1) {
        let samples = stroke.samples
        guard !samples.isEmpty, frame.width > 0, frame.height > 0 else { return }
        let appearance = stroke.appearance
        let color = PenPalette.color(appearance.color)
        let mm = max(0.1, appearance.widthMM)
        // V151 (#4): physical mm against the active page width, not fixed A5.
        let width = max(0.05, CGFloat(mm) / max(1.0, InkGeometry.pageWidthMM) * frame.width)

        let baseStep = max(1, samples.count / 240)
        let stepStride = max(1, Int(ceil(Double(baseStep) / max(0.25, pointDetailScale))))
        var sourceIndices = Array(stride(from: 0, to: samples.count, by: stepStride))
        if let last = samples.indices.last, sourceIndices.last != last { sourceIndices.append(last) }

        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setFillColor(color.cgColor)
        ctx.setStrokeColor(color.cgColor)

        var softenedForce = CGFloat(samples[sourceIndices[0]].force)
        for index in sourceIndices.indices {
            let end = samples[sourceIndices[index]]
            let start = samples[sourceIndices[max(0, index - 1)]]
            let previous = CGPoint(x: frame.minX + CGFloat(start.x) * frame.width,
                                   y: frame.minY + CGFloat(start.y) * frame.height)
            let current = CGPoint(x: frame.minX + CGFloat(end.x) * frame.width,
                                  y: frame.minY + CGFloat(end.y) * frame.height)
            let dist = index == 0 ? CGFloat(0) : hypot(current.x - previous.x, current.y - previous.y)
            let endAlt = appearance.pencilTilt ? CGFloat(end.altitude) : (.pi / 2)
            let step = stampStep(diameter: width, altitude: endAlt,
                                 tiltEnabled: appearance.pencilTilt)
            let subdivisions = index == 0 ? 0 : min(12, max(1, Int(ceil(dist / step))))
            for part in (index == 0 ? 0 : 1)...subdivisions {
                let fraction = index == 0 ? CGFloat(0) : CGFloat(part) / CGFloat(subdivisions)
                let center = CGPoint(x: previous.x + (current.x - previous.x) * fraction,
                                     y: previous.y + (current.y - previous.y) * fraction)
                let nx = CGFloat(start.x) + (CGFloat(end.x) - CGFloat(start.x)) * fraction
                let ny = CGFloat(start.y) + (CGFloat(end.y) - CGFloat(start.y)) * fraction
                let rawForce = CGFloat(start.force) + (CGFloat(end.force) - CGFloat(start.force)) * fraction
                softenedForce += (rawForce - softenedForce) * 0.35
                let altitude = CGFloat(start.altitude) +
                    (CGFloat(end.altitude) - CGFloat(start.altitude)) * fraction
                let angleDelta = CGFloat(end.azimuth - start.azimuth)
                let shortestTurn = atan2(sin(angleDelta), cos(angleDelta))
                let azimuth = CGFloat(start.azimuth) + shortestTurn * fraction
                _ = draw(in: ctx, at: center, diameter: width,
                         altitude: appearance.pencilTilt ? altitude : .pi / 2,
                         azimuth: azimuth,
                         force: appearance.pencilPressure ? softenedForce : 0.65,
                         seed: seed(x: nx, y: ny, sequence: index * 11 + part),
                         opacity: opacity, previewQuality: previewQuality,
                         densityScale: densityScale,
                         pressureEnabled: appearance.pencilPressure,
                         tiltEnabled: appearance.pencilTilt,
                         pageFrame: frame)
            }
        }
    }
}
