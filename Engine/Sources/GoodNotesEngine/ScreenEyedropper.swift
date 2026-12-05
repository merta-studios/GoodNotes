import UIKit

// A frozen image of the visible window is sampled at native POINT coordinates.
// The overlay is installed only after capture; it never samples its own loupe.
public final class ScreenEyedropper: UIView {
    public var onFinish: ((UIColor) -> Void)?
    private let pixels: CGImage
    private let resolution: CGFloat
    private let loupe = UIView()
    private let preview = UIView()
    private let zoom = UIImageView()
    private var picked: UIColor = .black

    public init(window: UIWindow) {
        let format = UIGraphicsImageRendererFormat()
        format.scale = window.screen.scale
        format.opaque = true
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { context in
            window.layer.render(in: context.cgContext)
        }
        pixels = image.cgImage!
        resolution = image.scale
        super.init(frame: window.bounds)
        backgroundColor = UIColor.black.withAlphaComponent(0.12)
        isUserInteractionEnabled = true // block every other control while sampling
        zoom.contentMode = .scaleAspectFill
        zoom.clipsToBounds = true
        loupe.addSubview(zoom)
        loupe.layer.cornerRadius = 110
        loupe.layer.borderColor = UIColor.systemGray3.cgColor
        loupe.layer.borderWidth = 2
        loupe.clipsToBounds = true
        addSubview(loupe)
        preview.layer.cornerRadius = 7
        preview.layer.borderWidth = 2
        preview.layer.borderColor = UIColor.systemGray.cgColor
        addSubview(preview)
        window.addSubview(self)
    }
    public required init?(coder: NSCoder) { fatalError("Use init(window:)") }

    public func move(to location: CGPoint) {
        let x = min(pixels.width - 1, max(0, Int(location.x * resolution)))
        let y = min(pixels.height - 1, max(0, Int(location.y * resolution)))
        let space = CGColorSpaceCreateDeviceRGB()
        var rgba: [UInt8] = [0, 0, 0, 0]
        rgba.withUnsafeMutableBytes { bytes in
            if let context = CGContext(data: bytes.baseAddress, width: 1, height: 1,
                                       bitsPerComponent: 8, bytesPerRow: 4, space: space,
                                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                context.translateBy(x: -CGFloat(x), y: -CGFloat(pixels.height - 1 - y))
                context.draw(pixels, in: CGRect(x: 0, y: 0,
                    width: pixels.width, height: pixels.height))
            }
        }
        // Quartz drawing has a bottom-left origin; flip y in the draw above.
        picked = UIColor(red: CGFloat(rgba[0]) / 255, green: CGFloat(rgba[1]) / 255,
                         blue: CGFloat(rgba[2]) / 255, alpha: 1)
        let center = CGPoint(x: min(bounds.width - 115, max(115, location.x)),
                             y: min(bounds.height - 115, max(115, location.y)))
        loupe.frame = CGRect(x: center.x - 110, y: center.y - 110, width: 220, height: 220)
        zoom.frame = loupe.bounds
        let box = CGRect(x: max(0, x - 27), y: max(0, y - 27), width: 54, height: 54)
        if let crop = pixels.cropping(to: box) {
            zoom.image = UIImage(cgImage: crop, scale: resolution, orientation: .up)
        }
        preview.frame = CGRect(x: center.x - 18, y: center.y - 18, width: 36, height: 36)
        preview.backgroundColor = picked
        bringSubviewToFront(preview)
    }
    public func finish() {
        removeFromSuperview()
        onFinish?(picked)
    }
}
