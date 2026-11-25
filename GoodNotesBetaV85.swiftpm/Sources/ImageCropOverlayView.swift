import UIKit

/// V85 (#22): Custom in-app interactive image crop overlay hosted inside
/// `NotebookView` below `hoverOverlay` so the Apple Pencil shadow remains visible.
/// Works non-destructively in normalized [0...1] image coordinates.
final class ImageCropOverlayView: UIView {
    private let sourceImage: UIImage
    private var cropRect: CGRect // normalized 0...1
    var onApply: ((CGRect) -> Void)?
    var onCancel: (() -> Void)?

    private let backdropView = UIView()
    private let cardView = UIView()
    private let cardBlur = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterial))
    private let cardTint = UIView()
    private let titleLabel = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let resetButton = UIButton(type: .system)
    private let doneButton = UIButton(type: .system)
    private let stageView = UIView()
    private let imageView = UIImageView()
    private let cropChrome = CropFrameView()

    private enum DragMode {
        case none, move, topLeft, topRight, bottomRight, bottomLeft, top, bottom, left, right
    }
    private var dragMode: DragMode = .none
    private var dragStartPoint: CGPoint = .zero
    private var dragStartCrop: CGRect = .zero
    private let minCropSize: CGFloat = 0.06

    init(image: UIImage, initialCropRect: CGRect?) {
        self.sourceImage = image
        self.cropRect = ImageAssetStore.clampedCropRect(
            initialCropRect ?? CGRect(x: 0, y: 0, width: 1, height: 1))
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false

        backdropView.backgroundColor = UIColor.black.withAlphaComponent(0.52)
        let tap = UITapGestureRecognizer(target: self, action: #selector(backdropTapped))
        backdropView.addGestureRecognizer(tap)
        addSubview(backdropView)

        cardView.backgroundColor = .clear
        cardView.layer.cornerRadius = 26
        cardView.layer.borderWidth = 1
        cardView.layer.borderColor = UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor.white.withAlphaComponent(0.22)
                : UIColor.black.withAlphaComponent(0.14)
        }.cgColor
        cardView.layer.shadowColor = UIColor.black.cgColor
        cardView.layer.shadowOpacity = 0.28
        cardView.layer.shadowRadius = 28
        cardView.layer.shadowOffset = CGSize(width: 0, height: 12)
        addSubview(cardView)

        cardBlur.layer.cornerRadius = 26
        cardBlur.clipsToBounds = true
        cardView.addSubview(cardBlur)

        cardTint.backgroundColor = UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(white: 0.12, alpha: 0.48)
                : UIColor(white: 0.50, alpha: 0.26)
        }
        cardTint.isUserInteractionEnabled = false
        cardBlur.contentView.addSubview(cardTint)

        titleLabel.text = "Bild zuschneiden"
        titleLabel.font = AppTheme.futuraDemi(19)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        cardBlur.contentView.addSubview(titleLabel)

        closeButton.addTarget(self, action: #selector(cancelPressed), for: .touchUpInside)
        cardBlur.contentView.addSubview(closeButton)

        configureButton(resetButton, title: "Zurücksetzen", primary: false)
        resetButton.addTarget(self, action: #selector(resetPressed), for: .touchUpInside)
        cardBlur.contentView.addSubview(resetButton)

        configureButton(doneButton, title: "Fertig", primary: true)
        doneButton.addTarget(self, action: #selector(donePressed), for: .touchUpInside)
        cardBlur.contentView.addSubview(doneButton)

        stageView.backgroundColor = .clear
        stageView.isUserInteractionEnabled = true
        cardBlur.contentView.addSubview(stageView)

        imageView.image = sourceImage
        imageView.contentMode = .scaleToFill
        imageView.isUserInteractionEnabled = false
        stageView.addSubview(imageView)

        cropChrome.isUserInteractionEnabled = false
        stageView.addSubview(cropChrome)
        updateResetState()
    }

    required init?(coder: NSCoder) { fatalError("Use init(image:initialCropRect:)") }

    private func configureButton(_ button: UIButton, title: String, primary: Bool) {
        var config = UIButton.Configuration.filled()
        config.title = title
        config.cornerStyle = .capsule
        if primary {
            config.baseBackgroundColor = UIColor(red: 0.17, green: 0.56, blue: 0.38, alpha: 1)
            config.baseForegroundColor = .white
        } else {
            config.baseBackgroundColor = UIColor { trait in
                trait.userInterfaceStyle == .dark ? UIColor(white: 0.22, alpha: 1) : .white
            }
            config.baseForegroundColor = AppTheme.ink
        }
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var attrs = incoming
            attrs.font = AppTheme.futuraDemi(15)
            return attrs
        }
        button.configuration = config
    }

    private func updateResetState() {
        let isFull = cropRect.minX <= 0.001 && cropRect.minY <= 0.001 &&
            cropRect.maxX >= 0.999 && cropRect.maxY >= 0.999
        resetButton.isEnabled = !isFull
        resetButton.alpha = isFull ? 0.42 : 1
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdropView.frame = bounds
        let marginX: CGFloat = max(24, min(64, bounds.width * 0.07))
        let marginY: CGFloat = max(28, min(64, bounds.height * 0.08))
        let cardW = min(780, max(320, bounds.width - marginX * 2))
        let cardH = min(680, max(340, bounds.height - marginY * 2))
        cardView.frame = CGRect(x: (bounds.width - cardW) / 2,
                                y: (bounds.height - cardH) / 2,
                                width: cardW, height: cardH)
        cardBlur.frame = cardView.bounds
        cardTint.frame = cardBlur.bounds
        closeButton.frame = CGRect(x: cardW - 60, y: 12, width: 46, height: 46)
        titleLabel.frame = CGRect(x: 64, y: 16, width: cardW - 128, height: 36)

        let btnW: CGFloat = min(170, (cardW - 56) / 2)
        let totalW = btnW * 2 + 14
        let startX = (cardW - totalW) / 2
        resetButton.frame = CGRect(x: startX, y: cardH - 60, width: btnW, height: 44)
        doneButton.frame = CGRect(x: startX + btnW + 14, y: cardH - 60, width: btnW, height: 44)

        stageView.frame = CGRect(x: 24, y: 66, width: cardW - 48, height: max(120, cardH - 144))
        let imgW = max(1, sourceImage.size.width)
        let imgH = max(1, sourceImage.size.height)
        let pad: CGFloat = 14
        let availW = max(40, stageView.bounds.width - pad * 2)
        let availH = max(40, stageView.bounds.height - pad * 2)
        let fit = min(availW / imgW, availH / imgH)
        let drawW = imgW * fit
        let drawH = imgH * fit
        imageView.frame = CGRect(
            x: (stageView.bounds.width - drawW) / 2,
            y: (stageView.bounds.height - drawH) / 2,
            width: drawW, height: drawH
        )
        cropChrome.frame = stageView.bounds
        updateCropChrome()
    }

    private func cropFrameInStage() -> CGRect {
        let imgF = imageView.frame
        return CGRect(
            x: imgF.minX + cropRect.minX * imgF.width,
            y: imgF.minY + cropRect.minY * imgF.height,
            width: cropRect.width * imgF.width,
            height: cropRect.height * imgF.height
        )
    }

    private func updateCropChrome() {
        cropChrome.imageFrame = imageView.frame
        cropChrome.cropFrame = cropFrameInStage()
    }

    // MARK: Interactive Crop Dragging (Apple Pencil + Finger)
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        let p = touch.location(in: stageView)
        guard stageView.bounds.contains(p) else { return }
        let rect = cropFrameInStage()
        let hit: CGFloat = 28
        let corners: [(DragMode, CGPoint)] = [
            (.topLeft, CGPoint(x: rect.minX, y: rect.minY)),
            (.topRight, CGPoint(x: rect.maxX, y: rect.minY)),
            (.bottomRight, CGPoint(x: rect.maxX, y: rect.maxY)),
            (.bottomLeft, CGPoint(x: rect.minX, y: rect.maxY))
        ]
        dragMode = .none
        if let best = corners.min(by: { hypot($0.1.x - p.x, $0.1.y - p.y) < hypot($1.1.x - p.x, $1.1.y - p.y) }),
           hypot(best.1.x - p.x, best.1.y - p.y) <= hit {
            dragMode = best.0
        } else if abs(p.y - rect.minY) <= hit && p.x >= rect.minX - hit && p.x <= rect.maxX + hit {
            dragMode = .top
        } else if abs(p.y - rect.maxY) <= hit && p.x >= rect.minX - hit && p.x <= rect.maxX + hit {
            dragMode = .bottom
        } else if abs(p.x - rect.minX) <= hit && p.y >= rect.minY - hit && p.y <= rect.maxY + hit {
            dragMode = .left
        } else if abs(p.x - rect.maxX) <= hit && p.y >= rect.minY - hit && p.y <= rect.maxY + hit {
            dragMode = .right
        } else if rect.contains(p) {
            dragMode = .move
        }
        dragStartPoint = p
        dragStartCrop = cropRect
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard dragMode != .none, let touch = touches.first else { return }
        let p = touch.location(in: stageView)
        let imgF = imageView.frame
        guard imgF.width > 1, imgF.height > 1 else { return }
        let dx = (p.x - dragStartPoint.x) / imgF.width
        let dy = (p.y - dragStartPoint.y) / imgF.height
        var minX = dragStartCrop.minX
        var maxX = dragStartCrop.maxX
        var minY = dragStartCrop.minY
        var maxY = dragStartCrop.maxY
        switch dragMode {
        case .none: return
        case .move:
            let w = dragStartCrop.width, h = dragStartCrop.height
            minX = max(0, min(1 - w, minX + dx))
            minY = max(0, min(1 - h, minY + dy))
            maxX = minX + w
            maxY = minY + h
        case .topLeft:
            minX = max(0, min(maxX - minCropSize, minX + dx))
            minY = max(0, min(maxY - minCropSize, minY + dy))
        case .topRight:
            maxX = min(1, max(minX + minCropSize, maxX + dx))
            minY = max(0, min(maxY - minCropSize, minY + dy))
        case .bottomRight:
            maxX = min(1, max(minX + minCropSize, maxX + dx))
            maxY = min(1, max(minY + minCropSize, maxY + dy))
        case .bottomLeft:
            minX = max(0, min(maxX - minCropSize, minX + dx))
            maxY = min(1, max(minY + minCropSize, maxY + dy))
        case .top:
            minY = max(0, min(maxY - minCropSize, minY + dy))
        case .bottom:
            maxY = min(1, max(minY + minCropSize, maxY + dy))
        case .left:
            minX = max(0, min(maxX - minCropSize, minX + dx))
        case .right:
            maxX = min(1, max(minX + minCropSize, maxX + dx))
        }
        cropRect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        updateCropChrome()
        updateResetState()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { dragMode = .none }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { dragMode = .none }

    @objc private func backdropTapped() { onCancel?() }
    @objc private func cancelPressed() { onCancel?() }
    @objc private func resetPressed() {
        cropRect = CGRect(x: 0, y: 0, width: 1, height: 1)
        updateCropChrome()
        updateResetState()
    }
    @objc private func donePressed() {
        onApply?(ImageAssetStore.clampedCropRect(cropRect))
    }
}

private final class CropFrameView: UIView {
    var imageFrame: CGRect = .zero { didSet { setNeedsDisplay() } }
    var cropFrame: CGRect = .zero { didSet { setNeedsDisplay() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), !imageFrame.isEmpty, !cropFrame.isEmpty else { return }
        // Dimmed mask over cropped-out areas of the photo.
        let maskPath = CGMutablePath()
        maskPath.addRect(imageFrame)
        maskPath.addRect(cropFrame)
        ctx.saveGState()
        ctx.addPath(maskPath)
        ctx.setFillColor(UIColor.black.withAlphaComponent(0.56).cgColor)
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()

        // Rule-of-thirds interior guide grid.
        ctx.saveGState()
        ctx.setStrokeColor(UIColor.white.withAlphaComponent(0.45).cgColor)
        ctx.setLineWidth(1)
        for i in 1...2 {
            let x = cropFrame.minX + cropFrame.width * CGFloat(i) / 3
            let y = cropFrame.minY + cropFrame.height * CGFloat(i) / 3
            ctx.move(to: CGPoint(x: x, y: cropFrame.minY))
            ctx.addLine(to: CGPoint(x: x, y: cropFrame.maxY))
            ctx.move(to: CGPoint(x: cropFrame.minX, y: y))
            ctx.addLine(to: CGPoint(x: cropFrame.maxX, y: y))
        }
        ctx.strokePath()

        // Crisp white crop outline.
        ctx.setStrokeColor(UIColor.white.cgColor)
        ctx.setLineWidth(1.8)
        ctx.stroke(cropFrame)

        // Bold L-shaped corner handles + edge mid-bars.
        let arm: CGFloat = min(22, min(cropFrame.width, cropFrame.height) * 0.35)
        ctx.setStrokeColor(UIColor.white.cgColor)
        ctx.setLineWidth(4)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        let x0 = cropFrame.minX, x1 = cropFrame.maxX
        let y0 = cropFrame.minY, y1 = cropFrame.maxY
        // Top-left
        ctx.move(to: CGPoint(x: x0, y: y0 + arm)); ctx.addLine(to: CGPoint(x: x0, y: y0)); ctx.addLine(to: CGPoint(x: x0 + arm, y: y0))
        // Top-right
        ctx.move(to: CGPoint(x: x1 - arm, y: y0)); ctx.addLine(to: CGPoint(x: x1, y: y0)); ctx.addLine(to: CGPoint(x: x1, y: y0 + arm))
        // Bottom-right
        ctx.move(to: CGPoint(x: x1, y: y1 - arm)); ctx.addLine(to: CGPoint(x: x1, y: y1)); ctx.addLine(to: CGPoint(x: x1 - arm, y: y1))
        // Bottom-left
        ctx.move(to: CGPoint(x: x0 + arm, y: y1)); ctx.addLine(to: CGPoint(x: x0, y: y1)); ctx.addLine(to: CGPoint(x: x0, y: y1 - arm))
        // Side mid-bars
        let bar: CGFloat = min(14, min(cropFrame.width, cropFrame.height) * 0.22)
        if bar > 4 {
            ctx.move(to: CGPoint(x: cropFrame.midX - bar, y: y0)); ctx.addLine(to: CGPoint(x: cropFrame.midX + bar, y: y0))
            ctx.move(to: CGPoint(x: cropFrame.midX - bar, y: y1)); ctx.addLine(to: CGPoint(x: cropFrame.midX + bar, y: y1))
            ctx.move(to: CGPoint(x: x0, y: cropFrame.midY - bar)); ctx.addLine(to: CGPoint(x: x0, y: cropFrame.midY + bar))
            ctx.move(to: CGPoint(x: x1, y: cropFrame.midY - bar)); ctx.addLine(to: CGPoint(x: x1, y: cropFrame.midY + bar))
        }
        ctx.strokePath()
        ctx.restoreGState()
    }
}
