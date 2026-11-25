import CoreGraphics
import Foundation
import UIKit

/// Shared high-performance image store for V85 inserted canvas photos.
/// Downsamples oversized camera/ProRAW photos on import to <= 2048 px on the
/// longest edge, normalizes EXIF orientation once, and caches cropped renders
/// keyed by (assetID, quantized cropRect) so panning, zooming, and live Lasso
/// transforms stay silky at 120 Hz without repeated decoding or cropping.
final class ImageAssetStore: @unchecked Sendable {
    static let shared = ImageAssetStore()
    private static let maxImportDimension: CGFloat = 2048

    private struct CropKey: Hashable {
        let id: UUID
        let x: Int
        let y: Int
        let w: Int
        let h: Int
    }

    private let lock = NSLock()
    private var originals: [UUID: UIImage] = [:]
    private var croppedCache: [CropKey: UIImage] = [:]
    private let maxCroppedCacheEntries = 64

    private init() {}

    /// Normalizes orientation and downsamples oversized images to keep memory
    /// and GPU upload cost bounded even for 48 MP photos.
    func register(_ image: UIImage) -> (id: UUID, pixelSize: CGSize) {
        let normalized = Self.normalizeAndDownsample(image, maxDimension: Self.maxImportDimension)
        let id = UUID()
        lock.lock()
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

    func fullImage(for id: UUID) -> UIImage? {
        lock.lock()
        let img = originals[id]
        lock.unlock()
        return img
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

    static func clampedCropRect(_ rect: CGRect) -> CGRect {
        let x = max(0, min(0.95, rect.minX))
        let y = max(0, min(0.95, rect.minY))
        let w = max(0.05, min(1 - x, rect.width))
        let h = max(0.05, min(1 - y, rect.height))
        return CGRect(x: x, y: y, width: w, height: h)
    }

    private static func normalizeAndDownsample(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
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

    /// Creates a new image stroke centered near `center` (normalized page space),
    /// shifting minimally inward if it would extend past the page margin.
    static func make(assetID: UUID, pixelSize: CGSize, anchorNormalized: CGPoint,
                     pageFrame: CGRect, canvasRect: CGRect) -> InkStroke {
        let aspect = max(0.15, min(6.5, pixelSize.width / max(1, pixelSize.height)))
        let screenTarget = min(280, max(165, min(canvasRect.width, canvasRect.height) * 0.34))
        let pageW = max(1, pageFrame.width)
        let pageH = max(1, pageFrame.height)
        var screenW: CGFloat
        var screenH: CGFloat
        if aspect >= 1 {
            screenW = screenTarget
            screenH = screenTarget / aspect
        } else {
            screenH = screenTarget
            screenW = screenTarget * aspect
        }
        var normW = screenW / pageW
        var normH = screenH / pageH
        let marginX = max(0.018, min(0.05, 14 / pageW))
        let marginY = max(0.014, min(0.04, 14 / pageH))
        let maxW = max(0.1, 1 - 2 * marginX)
        let maxH = max(0.1, 1 - 2 * marginY)
        if normW > maxW || normH > maxH {
            let fit = min(maxW / max(1e-4, normW), maxH / max(1e-4, normH))
            normW *= fit
            normH *= fit
        }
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
                               isImage: true, imageAssetID: assetID, imageCropRect: nil)
        stroke.setShape(shape)
        return stroke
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
    /// preserving the stroke's on-page center and rotation while matching the
    /// new aspect ratio cleanly.
    static func applyingProcessedImage(_ image: UIImage, to stroke: InkStroke) -> InkStroke {
        let registered = ImageAssetStore.shared.register(image)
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
        let newRatio = max(0.1, min(10.0, registered.pixelSize.width / max(1, registered.pixelSize.height)))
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
        updated.imageAssetID = registered.id
        updated.imageCropRect = nil
        updated.setShape(shape)
        return updated
    }

    /// Draws an image stroke into `ctx` inside `frame` supporting arbitrary
    /// rotation and non-uniform width/height stretching cleanly.
    static func draw(_ stroke: InkStroke, in ctx: CGContext, frame: CGRect) {
        guard stroke.isImage, let assetID = stroke.imageAssetID,
              let image = ImageAssetStore.shared.displayImage(for: assetID, cropRect: stroke.imageCropRect),
              let cgImage = image.cgImage else { return }
        let c = corners(of: stroke).map {
            CGPoint(x: frame.minX + $0.x * frame.width,
                    y: frame.minY + $0.y * frame.height)
        }
        guard c.count == 4 else { return }
        let tl = c[0], tr = c[1], bl = c[3]
        let u = CGPoint(x: tr.x - tl.x, y: tr.y - tl.y)
        let v = CGPoint(x: bl.x - tl.x, y: bl.y - tl.y)
        guard hypot(u.x, u.y) > 0.5, hypot(v.x, v.y) > 0.5 else { return }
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
