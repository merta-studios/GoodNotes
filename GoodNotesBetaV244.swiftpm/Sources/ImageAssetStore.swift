import CoreGraphics
import Foundation
import UIKit

/// Shared high-performance image store for V85 inserted canvas photos.
/// V197 (#4): imports keep the ORIGINAL pixel size of the file ("alles soll die Original-
/// Qualität der Datei / der Sache haben, nicht runter schlechte Qualität machen"). The long
/// edge is only guarded against pathological inputs (>= 8192 px covers 48 MP photos 1:1).
/// EXIF orientation is normalized once, and cropped renders are cached keyed by
/// (assetID, quantized cropRect) so panning, zooming, and live Lasso transforms stay silky.
final class ImageAssetStore: @unchecked Sendable {
    static let shared = ImageAssetStore()
    private static let maxImportDimension: CGFloat = 8192

    private struct CropKey: Hashable {
        let id: UUID
        let x: Int
        let y: Int
        let w: Int
        let h: Int
    }

    private struct ScaledKey: Hashable {
        let crop: CropKey
        let bucket: Int
    }

    private let lock = NSLock()
    private var originals: [UUID: UIImage] = [:]
    private var croppedCache: [CropKey: UIImage] = [:]
    private var scaledCache: [ScaledKey: CGImage] = [:]
    private let maxCroppedCacheEntries = 64
    private let maxScaledCacheEntries = 96

    /// V190 (#13): Optional lazy disk loader provided by `DocumentLibraryStore` so canvas
    /// images inside saved notebooks decode on-demand without preloading all docs at launch.
    var externalDiskLoader: ((UUID) -> UIImage?)?

    private init() {}

    /// Normalizes orientation and downsamples oversized images to keep memory
    /// and GPU upload cost bounded even for 48 MP photos.
    func register(_ image: UIImage) -> (id: UUID, pixelSize: CGSize) {
        let normalized = Self.normalizeAndDownsample(image, maxDimension: Self.maxImportDimension)
        let id = UUID()
        lock.lock()
        evictCachesIfNeededLocked()
        originals[id] = normalized
        lock.unlock()
        let pixelSize: CGSize
        if let cg = normalized.cgImage {
            pixelSize = CGSize(width: cg.width, height: cg.height)
        } else {
            pixelSize = CGSize(width: max(1, normalized.size.width * normalized.scale),
                               height: max(1, normalized.size.height * normalized.scale))
        }
        return (id, pixelSize)
    }

    /// V98 (#13): Registers a restored image under its persisted `UUID` (if not already cached)
    /// so saved editable Objects containing canvas images survive across app restarts.
    func register(_ image: UIImage, withID id: UUID) {
        lock.lock()
        let exists = originals[id] != nil
        lock.unlock()
        if exists { return }
        let normalized = Self.normalizeAndDownsample(image, maxDimension: Self.maxImportDimension)
        lock.lock()
        if originals[id] == nil {
            evictCachesIfNeededLocked()
            originals[id] = normalized
        }
        lock.unlock()
    }

    /// V197 (#4): byte-budget eviction. Imports now keep their ORIGINAL resolutions, so the old
    /// entry-count guard could no longer bound RAM. Clearing every cache is safe — entries
    /// reload lazily from disk via `externalDiskLoader`.
    private func evictCachesIfNeededLocked() {
        var total = 0
        for (_, img) in originals {
            if let cg = img.cgImage {
                total += cg.width * cg.height * 4
            } else {
                total += Int(img.size.width * img.scale) * Int(img.size.height * img.scale) * 4
            }
        }
        if total > 512 * 1024 * 1024 {
            originals.removeAll(keepingCapacity: true)
            croppedCache.removeAll(keepingCapacity: true)
            scaledCache.removeAll(keepingCapacity: true)
        }
    }

    func fullImage(for id: UUID) -> UIImage? {
        lock.lock()
        let cached = originals[id]
        let loader = externalDiskLoader
        lock.unlock()
        if let cached { return cached }
        if let loaded = loader?(id) {
        lock.lock()
        if originals[id] == nil {
            // Keep memory bounded when browsing many heavy multi-page documents.
            evictCachesIfNeededLocked()
            originals[id] = loaded
        }
            let result = originals[id] ?? loaded
            lock.unlock()
            return result
        }
        return nil
    }

    func displayImage(for id: UUID, cropRect: CGRect?) -> UIImage? {
        guard let original = fullImage(for: id) else { return nil }
        guard let rawCrop = cropRect else { return original }
        let clamped = Self.clampedCropRect(rawCrop)
        if clamped.minX <= 0.001 && clamped.minY <= 0.001 &&
           clamped.maxX >= 0.999 && clamped.maxY >= 0.999 {
            return original
        }
        let key = CropKey(
            id: id,
            x: Int((clamped.minX * 10_000).rounded()),
            y: Int((clamped.minY * 10_000).rounded()),
            w: Int((clamped.width * 10_000).rounded()),
            h: Int((clamped.height * 10_000).rounded())
        )
        lock.lock()
        if let cached = croppedCache[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        guard let cg = original.cgImage else { return original }
        let pw = CGFloat(cg.width)
        let ph = CGFloat(cg.height)
        let pixelRect = CGRect(
            x: max(0, min(pw - 1, (clamped.minX * pw).rounded())),
            y: max(0, min(ph - 1, (clamped.minY * ph).rounded())),
            width: max(1, (clamped.width * pw).rounded()),
            height: max(1, (clamped.height * ph).rounded())
        ).intersection(CGRect(x: 0, y: 0, width: pw, height: ph))
        guard !pixelRect.isNull, !pixelRect.isEmpty,
              let croppedCG = cg.cropping(to: pixelRect) else { return original }
        let result = UIImage(cgImage: croppedCG, scale: 1, orientation: .up)
        lock.lock()
        if croppedCache.count >= maxCroppedCacheEntries {
            croppedCache.removeAll(keepingCapacity: true)
        }
        croppedCache[key] = result
        lock.unlock()
        return result
    }

    /// Returns a pre-downsampled `CGImage` sized cleanly to the target render
    /// pixel edge (`256 / 512 / 1024 / 2048` buckets) so pages with dozens of
    /// inserted photos render smoothly without repeated multi-megapixel CPU scaling (V88 #7).
    func scaledDisplayCGImage(for id: UUID, cropRect: CGRect?,
                              targetPixelEdge: CGFloat) -> CGImage? {
        guard let base = displayImage(for: id, cropRect: cropRect),
              let cg = base.cgImage else { return nil }
        let longest = max(cg.width, cg.height)
        let bucket: Int
        if targetPixelEdge <= 256 { bucket = 256 }
        else if targetPixelEdge <= 512 { bucket = 512 }
        else if targetPixelEdge <= 1024 { bucket = 1024 }
        // V227 (#6): Auch die 2048-Stufe wirklich herunterrechnen (wie bei den
        // Seitenhintergrund-Imports). Vorher fiel jeder größere Wunsch auf das
        // volle Original (bis 4096+ px) zurück → riesige synchrone Texture-Uploads
        // und Cache-Evictionen = sichtbares Ruckeln beim Blättern mit eigenen Bildern.
        else if targetPixelEdge <= 2048 { bucket = 2048 }
        else { return cg }
        guard longest > bucket + 32 else { return cg }

        let clamped = Self.clampedCropRect(cropRect ?? CGRect(x: 0, y: 0, width: 1, height: 1))
        let cKey = CropKey(
            id: id,
            x: Int((clamped.minX * 10_000).rounded()),
            y: Int((clamped.minY * 10_000).rounded()),
            w: Int((clamped.width * 10_000).rounded()),
            h: Int((clamped.height * 10_000).rounded())
        )
        let key = ScaledKey(crop: cKey, bucket: bucket)
        lock.lock()
        if let cached = scaledCache[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let ratio = CGFloat(bucket) / CGFloat(longest)
        let w = max(1, Int((CGFloat(cg.width) * ratio).rounded()))
        let h = max(1, Int((CGFloat(cg.height) * ratio).rounded()))
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue |
            CGBitmapInfo.byteOrder32Little.rawValue
        guard let ctx = CGContext(data: nil, width: w, height: h,
                                  bitsPerComponent: 8, bytesPerRow: 0,
                                  space: colorSpace, bitmapInfo: bitmapInfo) else {
            return cg
        }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let scaled = ctx.makeImage() else { return cg }
        lock.lock()
        if scaledCache.count >= maxScaledCacheEntries {
            scaledCache.removeAll(keepingCapacity: true)
        }
        scaledCache[key] = scaled
        lock.unlock()
        return scaled
    }

    static func clampedCropRect(_ rect: CGRect) -> CGRect {
        let x = max(0, min(0.95, rect.minX))
        let y = max(0, min(0.95, rect.minY))
        let w = max(0.05, min(1 - x, rect.width))
        let h = max(0.05, min(1 - y, rect.height))
        return CGRect(x: x, y: y, width: w, height: h)
    }

    // V198 (#1): internal — `PageTemplateImageCache` reuses this for right-sized fallback decodes.
    static func normalizeAndDownsample(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let baseW: CGFloat
        let baseH: CGFloat
        if let cg = image.cgImage {
            let rotated = image.imageOrientation == .left || image.imageOrientation == .right ||
                image.imageOrientation == .leftMirrored || image.imageOrientation == .rightMirrored
            baseW = CGFloat(rotated ? cg.height : cg.width)
            baseH = CGFloat(rotated ? cg.width : cg.height)
        } else {
            baseW = max(1, image.size.width * image.scale)
            baseH = max(1, image.size.height * image.scale)
        }
        let longest = max(baseW, baseH)
        let needsResize = longest > maxDimension
        let needsOrientationFix = image.imageOrientation != .up || image.cgImage == nil
        if !needsResize && !needsOrientationFix, let cg = image.cgImage {
            return UIImage(cgImage: cg, scale: 1, orientation: .up)
        }
        let ratio = needsResize ? (maxDimension / max(1, longest)) : 1
        let targetSize = CGSize(width: max(1, (baseW * ratio).rounded()),
                                height: max(1, (baseH * ratio).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let rendered = UIGraphicsImageRenderer(size: targetSize, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        return rendered
    }
}

/// Geometry & Core Graphics rendering helpers for canvas image strokes.
enum ImageGeometry {
    /// Returns the image's four ordered normalized page corners [TL, TR, BR, BL].
    static func corners(of stroke: InkStroke) -> [CGPoint] {
        if let shape = stroke.shape {
            let c = shape.normalizedCorners()
            if c.count == 4 { return c }
        }
        let rect = SelectionGeometry.bounds(of: [stroke]) ??
            CGRect(x: 0.35, y: 0.35, width: 0.3, height: 0.2)
        return [
            CGPoint(x: rect.minX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.maxY)
        ]
    }

    /// Physical rotation angle (radians) of the image's top edge (`TL -> TR`) in `frame`.
    static func rotationAngle(of stroke: InkStroke, in frame: CGRect) -> CGFloat {
        let c = corners(of: stroke)
        let p0 = CGPoint(x: frame.minX + c[0].x * frame.width,
                         y: frame.minY + c[0].y * frame.height)
        let p1 = CGPoint(x: frame.minX + c[1].x * frame.width,
                         y: frame.minY + c[1].y * frame.height)
        return atan2(p1.y - p0.y, p1.x - p0.x)
    }

    /// Creates a new image stroke centered near `center` (normalized page space),
    /// shifting minimally inward if it would extend past the page margin.
    static func make(assetID: UUID, pixelSize: CGSize, anchorNormalized: CGPoint,
                     pageFrame: CGRect, canvasRect: CGRect) -> InkStroke {
        // V189 (#13): Never clamp image aspect ratio to an arbitrary [0.15, 6.5] band —
        // ultra-wide or ultra-tall images must keep their exact pixel aspect ratio.
        let safeW = max(1.0, pixelSize.width)
        let safeH = max(1.0, pixelSize.height)
        let aspect = safeW / safeH
        let baseTarget = min(280, max(165, min(canvasRect.width, canvasRect.height) * 0.34))
        let pageW = max(1, pageFrame.width)
        let pageH = max(1, pageFrame.height)
        let marginX = max(0.018, min(0.05, 14 / pageW))
        let marginY = max(0.014, min(0.04, 14 / pageH))
        let maxScreenW = max(24, (1 - 2 * marginX) * pageW)
        let maxScreenH = max(24, (1 - 2 * marginY) * pageH)
        var screenW: CGFloat
        var screenH: CGFloat
        if aspect >= 1 {
            screenW = baseTarget
            screenH = screenW / aspect
            // Give panoramic / long thin banners more initial width so they remain legible,
            // strictly preserving exact `aspect`.
            let comfortableMinH: CGFloat = 56
            if screenH < comfortableMinH {
                let expandedW = min(maxScreenW, min(canvasRect.width * 0.76, comfortableMinH * aspect))
                if expandedW > screenW {
                    screenW = expandedW
                    screenH = screenW / aspect
                }
            }
        } else {
            screenH = baseTarget
            screenW = screenH * aspect
            let comfortableMinW: CGFloat = 56
            if screenW < comfortableMinW {
                let expandedH = min(maxScreenH, min(canvasRect.height * 0.72, comfortableMinW / aspect))
                if expandedH > screenH {
                    screenH = expandedH
                    screenW = screenH * aspect
                }
            }
        }
        if screenW > maxScreenW || screenH > maxScreenH {
            let fit = min(maxScreenW / max(1e-4, screenW), maxScreenH / max(1e-4, screenH))
            screenW *= fit
            screenH *= fit
        }
        let normW = screenW / pageW
        let normH = screenH / pageH
        var minX = anchorNormalized.x - normW / 2
        var minY = anchorNormalized.y - normH / 2
        if minX < marginX { minX = marginX }
        if minX + normW > 1 - marginX { minX = 1 - marginX - normW }
        if minY < marginY { minY = marginY }
        if minY + normH > 1 - marginY { minY = 1 - marginY - normH }
        let tl = CGPoint(x: minX, y: minY)
        let tr = CGPoint(x: minX + normW, y: minY)
        let br = CGPoint(x: minX + normW, y: minY + normH)
        let bl = CGPoint(x: minX, y: minY + normH)
        let shape = InkShape(kind: .rectangle, start: tl, end: br, corners: [tl, tr, br, bl])
        var stroke = InkStroke(tool: .drawShape, samples: [], shape: shape,
                               appearance: InkAppearance(color: "1D1B1C", widthMM: 0.4, kind: "shape"),
                               isImage: true, imageAssetID: assetID,
                               originalImageAssetID: assetID, imageCropRect: nil)
        stroke.setShape(shape)
        return stroke
    }

    /// Returns true if the image has been cropped (Standard) or processed
    /// (3D / Freihand / Chroma Key) away from its stored untouched original (V88 #4).
    static func isModifiedFromOriginal(_ stroke: InkStroke) -> Bool {
        guard stroke.isImage else { return false }
        if let crop = stroke.imageCropRect {
            let clamped = ImageAssetStore.clampedCropRect(crop)
            if clamped.minX > 0.001 || clamped.minY > 0.001 ||
               clamped.maxX < 0.999 || clamped.maxY < 0.999 {
                return true
            }
        }
        if let orig = stroke.originalImageAssetID, let current = stroke.imageAssetID,
           orig != current {
            return true
        }
        return false
    }

    /// Restores the untouched original image asset and full uncropped bounds,
    /// preserving the stroke's on-page center and rotation (V88 #4).
    static func restoringOriginal(for stroke: InkStroke) -> InkStroke {
        guard stroke.isImage,
              let origID = stroke.originalImageAssetID ?? stroke.imageAssetID,
              let origImage = ImageAssetStore.shared.fullImage(for: origID) else {
            return stroke
        }
        if origID == stroke.imageAssetID {
            var restored = applyingCrop(CGRect(x: 0, y: 0, width: 1, height: 1), to: stroke)
            restored.imageCropRect = nil
            restored.originalImageAssetID = origID
            return restored
        }
        let pixelSize: CGSize
        if let cg = origImage.cgImage {
            pixelSize = CGSize(width: cg.width, height: cg.height)
        } else {
            pixelSize = CGSize(width: max(1, origImage.size.width * origImage.scale),
                               height: max(1, origImage.size.height * origImage.scale))
        }
        var updated = replacingAsset(origID, pixelSize: pixelSize, on: stroke)
        updated.originalImageAssetID = origID
        updated.imageCropRect = nil
        return updated
    }

    /// Updates an image stroke's crop rect while preserving the exact on-page
    /// position & orientation of the remaining visible image region!
    static func applyingCrop(_ newCrop: CGRect, to stroke: InkStroke) -> InkStroke {
        let oldCrop = ImageAssetStore.clampedCropRect(
            stroke.imageCropRect ?? CGRect(x: 0, y: 0, width: 1, height: 1))
        let clampedNew = ImageAssetStore.clampedCropRect(newCrop)
        let c = corners(of: stroke)
        let tl = c[0], tr = c[1], bl = c[3]
        // Express new crop corners in the old crop's local [0..1] UV coordinates.
        let u0 = (clampedNew.minX - oldCrop.minX) / max(1e-5, oldCrop.width)
        let u1 = (clampedNew.maxX - oldCrop.minX) / max(1e-5, oldCrop.width)
        let v0 = (clampedNew.minY - oldCrop.minY) / max(1e-5, oldCrop.height)
        let v1 = (clampedNew.maxY - oldCrop.minY) / max(1e-5, oldCrop.height)
        func mapUV(_ u: CGFloat, _ v: CGFloat) -> CGPoint {
            // Affine parallelogram mapping from TL + u*(TR-TL) + v*(BL-TL).
            CGPoint(
                x: tl.x + u * (tr.x - tl.x) + v * (bl.x - tl.x),
                y: tl.y + u * (tr.y - tl.y) + v * (bl.y - tl.y)
            )
        }
        let nTL = mapUV(u0, v0)
        let nTR = mapUV(u1, v0)
        let nBR = mapUV(u1, v1)
        let nBL = mapUV(u0, v1)
        let shape = InkShape(kind: .rectangle, start: nTL, end: nBR,
                             corners: [nTL, nTR, nBR, nBL])
        var updated = stroke
        let isFull = clampedNew.minX <= 0.001 && clampedNew.minY <= 0.001 &&
            clampedNew.maxX >= 0.999 && clampedNew.maxY >= 0.999
        updated.imageCropRect = isFull ? nil : clampedNew
        updated.setShape(shape)
        return updated
    }

    /// V87 (#16): Replaces the image stroke's bitmap with a processed result
    /// (3D perspective-corrected scan, Freihand cutout, or Chroma Key output),
    /// preserving the stroke's on-page center, rotation, AND untouched `originalImageAssetID`!
    static func applyingProcessedImage(_ image: UIImage, to stroke: InkStroke) -> InkStroke {
        let registered = ImageAssetStore.shared.register(image)
        var updated = replacingAsset(registered.id, pixelSize: registered.pixelSize, on: stroke)
        updated.originalImageAssetID = stroke.originalImageAssetID ?? stroke.imageAssetID
        updated.imageCropRect = nil
        return updated
    }

    private static func replacingAsset(_ assetID: UUID, pixelSize: CGSize,
                                       on stroke: InkStroke) -> InkStroke {
        let c = corners(of: stroke)
        let aspect = InkGeometry.pageAspect
        let center = CGPoint(
            x: c.reduce(0) { $0 + $1.x } / CGFloat(max(1, c.count)),
            y: c.reduce(0) { $0 + $1.y } / CGFloat(max(1, c.count))
        )
        let uX = c[1].x - c[0].x
        let uY = (c[1].y - c[0].y) * aspect
        let vX = c[3].x - c[0].x
        let vY = (c[3].y - c[0].y) * aspect
        let oldW = max(0.02, hypot(uX, uY))
        let oldH = max(0.02, hypot(vX, vY))
        let ux = uX / oldW, uy = uY / oldW
        let vx = vX / oldH, vy = vY / oldH
        let newRatio = max(1e-4, pixelSize.width / max(1, pixelSize.height))
        let area = oldW * oldH
        var newW = sqrt(area * newRatio)
        var newH = newW / newRatio
        let maxSide = max(oldW, oldH) * 1.35
        if max(newW, newH) > maxSide {
            let s = maxSide / max(newW, newH)
            newW *= s; newH *= s
        }
        let hw = newW * 0.5, hh = newH * 0.5
        func pt(_ du: CGFloat, _ dv: CGFloat) -> CGPoint {
            let px = du * ux + dv * vx
            let py = du * uy + dv * vy
            return CGPoint(x: center.x + px, y: center.y + py / aspect)
        }
        let nTL = pt(-hw, -hh)
        let nTR = pt(hw, -hh)
        let nBR = pt(hw, hh)
        let nBL = pt(-hw, hh)
        let shape = InkShape(kind: .rectangle, start: nTL, end: nBR,
                             corners: [nTL, nTR, nBR, nBL])
        var updated = stroke
        updated.imageAssetID = assetID
        updated.imageCropRect = nil
        updated.setShape(shape)
        return updated
    }

    /// Draws an image stroke into `ctx` inside `frame` supporting arbitrary
    /// rotation and non-uniform width/height stretching cleanly, using a
    /// pre-downsampled display bitmap sized to the rendered context scale (V88 #7).
    static func draw(_ stroke: InkStroke, in ctx: CGContext, frame: CGRect, forExport: Bool = false) {
        guard stroke.isImage, let assetID = stroke.imageAssetID else { return }
        let c = corners(of: stroke).map {
            CGPoint(x: frame.minX + $0.x * frame.width,
                    y: frame.minY + $0.y * frame.height)
        }
        guard c.count == 4 else { return }
        let tl = c[0], tr = c[1], bl = c[3]
        let u = CGPoint(x: tr.x - tl.x, y: tr.y - tl.y)
        let v = CGPoint(x: bl.x - tl.x, y: bl.y - tl.y)
        let drawW = hypot(u.x, u.y)
        let drawH = hypot(v.x, v.y)
        guard drawW > 0.5, drawH > 0.5 else { return }

        let resolvedCG: CGImage?
        if forExport {
            // V191 (#4c): Always use full-resolution source bitmap during PDF/image export.
            resolvedCG = ImageAssetStore.shared.displayImage(for: assetID, cropRect: stroke.imageCropRect)?.cgImage
        } else {
            // Estimate rendered pixel edge from the current CTM scale so we fetch an
            // appropriately crisp mipmap bucket without resampling 2048px images on tiny draws.
            let ctm = ctx.ctm
            let ctmScale = max(1.0, max(hypot(ctm.a, ctm.b), hypot(ctm.c, ctm.d)))
            let targetPixelEdge = max(drawW, drawH) * ctmScale * 1.15
            resolvedCG = ImageAssetStore.shared.scaledDisplayCGImage(
                for: assetID, cropRect: stroke.imageCropRect, targetPixelEdge: targetPixelEdge
            )
        }
        guard let cgImage = resolvedCG else { return }

        // Affine transform mapping unit square [0,1]x[0,1] -> parallelogram (TL, TR, BR, BL)
        // with flipped Y for CGContext.draw(_:in:) so the image draws upright!
        let transform = CGAffineTransform(
            a: u.x, b: u.y,
            c: -v.x, d: -v.y,
            tx: tl.x + v.x, ty: tl.y + v.y
        )
        ctx.saveGState()
        ctx.interpolationQuality = .high
        ctx.concatenate(transform)
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        ctx.restoreGState()
    }
}
