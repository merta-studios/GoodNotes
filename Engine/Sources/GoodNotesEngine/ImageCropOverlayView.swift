import CoreImage
import UIKit

/// V87 (#15, #16): Interactive in-app image crop & cutout overlay hosted inside
/// `NotebookView` below `hoverOverlay` so the Apple Pencil shadow stays visible.
/// Features yellow crop handles (#15) and 4 side-by-side modes at the top (#16):
/// - Standard: Non-destructive rectangular crop
/// - 3D: 4 freely draggable corner handles + CIPerspectiveCorrection scan warp
/// - Freihand: Freehand Apple Pencil/finger cutout with transparent PNG output
/// - Chroma Key: Tap-to-sample color removal with live checkerboard preview & tolerance slider
public final class ImageCropOverlayView: UIView {
    public enum CropResult {
        case standardRect(CGRect)
        case processedImage(UIImage)
    }

    public enum CropMode: Int, CaseIterable {
        case standard = 0
        case perspective3D = 1
        case freehand = 2
        case chromaKey = 3

        public var title: String {
            switch self {
            case .standard: return "Standard"
            case .perspective3D: return "3D"
            case .freehand: return "Freihand"
            case .chromaKey: return "Chroma Key"
            }
        }
    }

    public static let handleYellow = UIColor(red: 1.0, green: 0.80, blue: 0.0, alpha: 1.0)

    private var sourceImage: UIImage
    private var previewSourceImage: UIImage
    private let originalImage: UIImage
    private let displayQuarterTurns: Int
    private var wasPreviouslyModifiedFromOriginal: Bool
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private var cropRect: CGRect // normalized 0...1 (Standard mode)
    private var quadCorners: [CGPoint] // [TL, TR, BR, BL] normalized 0...1 (3D mode)
    private var freehandPoints: [CGPoint] = [] // normalized 0...1 (Freihand mode)
    private var freehandClosed = false
    private var chromaSampleRGB: (r: CGFloat, g: CGFloat, b: CGFloat)? = nil
    private var chromaSamplePoint: CGPoint? = nil // normalized 0...1
    private var chromaTolerance: CGFloat = 0.22
    private var activeMode: CropMode = .standard

    public var onFinish: ((CropResult) -> Void)?
    public var onRestoreOriginal: (() -> Void)?
    public var onCancel: (() -> Void)?

    private let backdropView = UIView()
    private let cardView = UIView()
    private let cardBlur = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterial))
    private let cardTint = UIView()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let modeBarContainer = UIView()
    private var modeButtons: [UIButton] = []
    private let restoreOriginalButton = UIButton(type: .system)
    private let resetButton = UIButton(type: .system)
    private let doneButton = UIButton(type: .system)
    private let stageView = UIView()
    private let checkerboardView = CheckerboardBackdropView()
    private let imageView = UIImageView()
    private let cropChrome = CropFrameView()

    // Mode-specific helper / Chroma Key toolbar
    private let helperBar = UIView()
    private let helperLabel = UILabel()
    private let chromaSwatch = UIView()
    private let chromaSlider = UISlider()
    private let chromaValueLabel = UILabel()

    private enum DragMode {
        case none, move, topLeft, topRight, bottomRight, bottomLeft, top, bottom, left, right
        case quadCorner(Int)
        case freehandDraw
    }
    private var dragMode: DragMode = .none
    private var dragStartPoint: CGPoint = .zero
    private var dragStartCrop: CGRect = .zero
    private let minCropSize: CGFloat = 0.06

    public init(image: UIImage, originalImage: UIImage? = nil,
         initialCropRect: CGRect?, hasBeenModified: Bool = false,
         displayQuarterTurns: Int = 0) {
        let turns = ((displayQuarterTurns % 4) + 4) % 4
        self.displayQuarterTurns = turns
        let orientedSource = Self.rotatedImage(image, quarterTurns: turns)
        let orientedOriginal = Self.rotatedImage(originalImage ?? image, quarterTurns: turns)
        self.sourceImage = orientedSource
        self.originalImage = orientedOriginal
        self.wasPreviouslyModifiedFromOriginal = hasBeenModified
        self.previewSourceImage = Self.makePreviewImage(orientedSource, maxDimension: 720)
        let baseInitial = ImageAssetStore.clampedCropRect(
            initialCropRect ?? CGRect(x: 0, y: 0, width: 1, height: 1))
        let initial = ImageAssetStore.clampedCropRect(
            Self.transformNormalizedRect(baseInitial, quarterTurns: turns))
        self.cropRect = initial
        self.quadCorners = Self.defaultQuad(from: initial)
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false

        // V110 (#5): Unified dimmed backdrop — tapping outside does NOT dismiss centered modals.
        backdropView.backgroundColor = UIColor.black.withAlphaComponent(0.46)
        backdropView.isUserInteractionEnabled = true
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
                ? UIColor(white: 0.12, alpha: 0.50)
                : UIColor(white: 0.50, alpha: 0.26)
        }
        cardTint.isUserInteractionEnabled = false
        cardBlur.contentView.addSubview(cardTint)

        // Top 4-mode side-by-side switcher (#16)
        modeBarContainer.backgroundColor = UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor.white.withAlphaComponent(0.10)
                : UIColor.black.withAlphaComponent(0.08)
        }
        modeBarContainer.layer.cornerRadius = 18
        modeBarContainer.clipsToBounds = true
        cardBlur.contentView.addSubview(modeBarContainer)

        for mode in CropMode.allCases {
            let button = UIButton(type: .system)
            button.tag = mode.rawValue
            button.setTitle(mode.title, for: .normal)
            button.titleLabel?.font = AppTheme.futuraDemi(13.5)
            button.titleLabel?.adjustsFontSizeToFitWidth = true
            button.titleLabel?.minimumScaleFactor = 0.8
            button.layer.cornerRadius = 15
            button.clipsToBounds = true
            button.addTarget(self, action: #selector(modeButtonTapped(_:)), for: .touchUpInside)
            modeBarContainer.addSubview(button)
            modeButtons.append(button)
        }

        closeButton.addTarget(self, action: #selector(cancelPressed), for: .touchUpInside)
        cardBlur.contentView.addSubview(closeButton)

        configureButton(restoreOriginalButton, title: "Original wiederherstellen", primary: false)
        restoreOriginalButton.addTarget(self, action: #selector(restoreOriginalPressed), for: .touchUpInside)
        cardBlur.contentView.addSubview(restoreOriginalButton)

        configureButton(resetButton, title: "Zurücksetzen", primary: false)
        resetButton.addTarget(self, action: #selector(resetPressed), for: .touchUpInside)
        cardBlur.contentView.addSubview(resetButton)

        configureButton(doneButton, title: "Fertig", primary: true)
        doneButton.addTarget(self, action: #selector(donePressed), for: .touchUpInside)
        cardBlur.contentView.addSubview(doneButton)

        stageView.backgroundColor = .clear
        stageView.isUserInteractionEnabled = true
        cardBlur.contentView.addSubview(stageView)

        checkerboardView.isHidden = true
        checkerboardView.isUserInteractionEnabled = false
        stageView.addSubview(checkerboardView)

        imageView.image = sourceImage
        imageView.contentMode = .scaleToFill
        imageView.isUserInteractionEnabled = false
        stageView.addSubview(imageView)

        cropChrome.isUserInteractionEnabled = false
        stageView.addSubview(cropChrome)

        // Helper & Chroma Key controls bar
        helperBar.backgroundColor = .clear
        cardBlur.contentView.addSubview(helperBar)

        helperLabel.font = UIFont.systemFont(ofSize: 12.5, weight: .medium)
        helperLabel.textColor = AppTheme.ink.withAlphaComponent(0.82)
        helperLabel.textAlignment = .center
        helperLabel.numberOfLines = 1
        helperBar.addSubview(helperLabel)

        chromaSwatch.layer.cornerRadius = 12
        chromaSwatch.layer.borderWidth = 2
        chromaSwatch.layer.borderColor = Self.handleYellow.cgColor
        chromaSwatch.backgroundColor = .clear
        chromaSwatch.isHidden = true
        helperBar.addSubview(chromaSwatch)

        chromaSlider.minimumValue = 0.04
        chromaSlider.maximumValue = 0.55
        chromaSlider.value = Float(chromaTolerance)
        chromaSlider.minimumTrackTintColor = Self.handleYellow
        chromaSlider.addTarget(self, action: #selector(chromaSliderChanged(_:)), for: .valueChanged)
        chromaSlider.isHidden = true
        helperBar.addSubview(chromaSlider)

        chromaValueLabel.font = AppTheme.futuraDemi(12)
        chromaValueLabel.textColor = AppTheme.ink
        chromaValueLabel.textAlignment = .right
        chromaValueLabel.isHidden = true
        helperBar.addSubview(chromaValueLabel)

        updateModeButtonsUI()
        updateModeControlsVisibility()
        updateActionButtonsState()
    }

    public required init?(coder: NSCoder) { fatalError("Use init(image:initialCropRect:)") }

    private static func defaultQuad(from rect: CGRect) -> [CGPoint] {
        [
            CGPoint(x: rect.minX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.maxY),
        ]
    }

    private static func makePreviewImage(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let w = max(1, image.size.width * image.scale)
        let h = max(1, image.size.height * image.scale)
        let longest = max(w, h)
        guard longest > maxDimension else { return image }
        let ratio = maxDimension / longest
        let size = CGSize(width: max(1, (w * ratio).rounded()),
                          height: max(1, (h * ratio).rounded()))
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = false
        return UIGraphicsImageRenderer(size: size, format: fmt).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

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

    @objc private func modeButtonTapped(_ sender: UIButton) {
        guard let mode = CropMode(rawValue: sender.tag), mode != activeMode else { return }
        activeMode = mode
        dragMode = .none
        updateModeButtonsUI()
        updateModeControlsVisibility()
        updateDisplayedImage()
        updateCropChrome()
        updateActionButtonsState()
        setNeedsLayout()
    }

    private func updateModeButtonsUI() {
        for button in modeButtons {
            let selected = button.tag == activeMode.rawValue
            UIView.animate(withDuration: 0.16) {
                button.backgroundColor = selected ? Self.handleYellow : .clear
                button.setTitleColor(selected ? UIColor.black : AppTheme.ink, for: .normal)
            }
        }
    }

    private func updateModeControlsVisibility() {
        checkerboardView.isHidden = (activeMode != .chromaKey)
        switch activeMode {
        case .standard:
            helperLabel.isHidden = true
            chromaSwatch.isHidden = true
            chromaSlider.isHidden = true
            chromaValueLabel.isHidden = true
        case .perspective3D:
            helperLabel.isHidden = false
            helperLabel.text = "Ziehe die 4 gelben Eckpunkte auf die Ecken deines Dokuments"
            chromaSwatch.isHidden = true
            chromaSlider.isHidden = true
            chromaValueLabel.isHidden = true
        case .freehand:
            helperLabel.isHidden = false
            helperLabel.text = freehandPoints.count >= 3
                ? "Bereich markiert – Fertig tippen oder neu umfahren"
                : "Umfahre den Bereich, den du ausschneiden möchtest"
            chromaSwatch.isHidden = true
            chromaSlider.isHidden = true
            chromaValueLabel.isHidden = true
        case .chromaKey:
            let hasColor = chromaSampleRGB != nil
            helperLabel.isHidden = hasColor
            helperLabel.text = "Tippe auf eine Farbe im Bild, um sie transparent zu machen"
            chromaSwatch.isHidden = !hasColor
            chromaSlider.isHidden = !hasColor
            chromaValueLabel.isHidden = !hasColor
            chromaValueLabel.text = "\(Int((chromaTolerance * 100).rounded()))%"
        }
    }

    private func updateActionButtonsState() {
        let isCropFull = cropRect.minX <= 0.001 && cropRect.minY <= 0.001 &&
            cropRect.maxX >= 0.999 && cropRect.maxY >= 0.999
        let fullQuad = Self.defaultQuad(from: CGRect(x: 0, y: 0, width: 1, height: 1))
        let isQuadDefault = zip(quadCorners, fullQuad).allSatisfy { hypot($0.x - $1.x, $0.y - $1.y) < 0.002 }

        let canReset: Bool
        let canFinish: Bool
        switch activeMode {
        case .standard:
            canReset = !isCropFull
            canFinish = true
        case .perspective3D:
            canReset = !isQuadDefault
            canFinish = true
        case .freehand:
            canReset = !freehandPoints.isEmpty
            canFinish = freehandPoints.count >= 3
        case .chromaKey:
            canReset = chromaSampleRGB != nil
            canFinish = chromaSampleRGB != nil
        }
        // V89: Strictly enabled ONLY when the image was already modified from its
        // original (local unapplied crop changes use "Zurücksetzen").
        let canRestoreOriginal = wasPreviouslyModifiedFromOriginal
        restoreOriginalButton.isEnabled = canRestoreOriginal
        restoreOriginalButton.alpha = canRestoreOriginal ? 1 : 0.42
        resetButton.isEnabled = canReset
        resetButton.alpha = canReset ? 1 : 0.42
        doneButton.isEnabled = canFinish
        doneButton.alpha = canFinish ? 1 : 0.45
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        backdropView.frame = bounds
        let marginX: CGFloat = max(20, min(58, bounds.width * 0.06))
        let marginY: CGFloat = max(22, min(54, bounds.height * 0.07))
        let cardW = min(820, max(340, bounds.width - marginX * 2))
        let cardH = min(710, max(380, bounds.height - marginY * 2))
        cardView.frame = CGRect(x: (bounds.width - cardW) / 2,
                                y: (bounds.height - cardH) / 2,
                                width: cardW, height: cardH)
        cardBlur.frame = cardView.bounds
        cardTint.frame = cardBlur.bounds
        closeButton.frame = CGRect(x: cardW - 58, y: 12, width: 44, height: 44)

        // Side-by-side 4-mode bar centered at the top (#16)
        let maxBarW = max(220, cardW - 132)
        let barW = min(460, maxBarW)
        modeBarContainer.frame = CGRect(x: max(16, (cardW - barW) / 2), y: 16, width: barW, height: 36)
        let innerPad: CGFloat = 3
        let count = max(1, modeButtons.count)
        let segW = (modeBarContainer.bounds.width - innerPad * 2) / CGFloat(count)
        for (idx, button) in modeButtons.enumerated() {
            button.frame = CGRect(x: innerPad + CGFloat(idx) * segW,
                                  y: innerPad,
                                  width: segW,
                                  height: modeBarContainer.bounds.height - innerPad * 2)
        }

        let gap: CGFloat = 10
        let maxFooterW = cardW - 36
        let restoreW = min(226, max(168, maxFooterW * 0.42))
        let resetW = min(156, max(112, maxFooterW * 0.28))
        let doneW = min(140, max(96, maxFooterW - restoreW - resetW - gap * 2))
        let totalW = restoreW + resetW + doneW + gap * 2
        let startX = (cardW - totalW) / 2
        restoreOriginalButton.frame = CGRect(x: startX, y: cardH - 58, width: restoreW, height: 42)
        resetButton.frame = CGRect(x: startX + restoreW + gap, y: cardH - 58, width: resetW, height: 42)
        doneButton.frame = CGRect(x: startX + restoreW + resetW + gap * 2, y: cardH - 58, width: doneW, height: 42)

        let helperHeight: CGFloat = activeMode == .standard ? 0 : 38
        helperBar.frame = CGRect(x: 24, y: cardH - 64 - helperHeight,
                                 width: cardW - 48, height: helperHeight)
        helperLabel.frame = helperBar.bounds
        if activeMode == .chromaKey && chromaSampleRGB != nil {
            let barW = min(380, helperBar.bounds.width)
            let bx = (helperBar.bounds.width - barW) / 2
            chromaSwatch.frame = CGRect(x: bx, y: (helperHeight - 24) / 2, width: 24, height: 24)
            chromaValueLabel.frame = CGRect(x: bx + barW - 42, y: 0, width: 42, height: helperHeight)
            chromaSlider.frame = CGRect(x: bx + 36, y: 0, width: max(80, barW - 86), height: helperHeight)
        }

        let stageTop: CGFloat = 66
        let stageBottom = cardH - 68 - helperHeight
        stageView.frame = CGRect(x: 24, y: stageTop, width: cardW - 48,
                                 height: max(120, stageBottom - stageTop))
        let imgW = max(1, sourceImage.size.width)
        let imgH = max(1, sourceImage.size.height)
        let pad: CGFloat = 18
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
        checkerboardView.frame = imageView.frame
        cropChrome.frame = stageView.bounds
        updateCropChrome()
    }

    private func stagePoint(forNormalized p: CGPoint) -> CGPoint {
        let imgF = imageView.frame
        return CGPoint(x: imgF.minX + p.x * imgF.width,
                       y: imgF.minY + p.y * imgF.height)
    }

    private func normalizedPoint(forStage p: CGPoint) -> CGPoint {
        let imgF = imageView.frame
        guard imgF.width > 1, imgF.height > 1 else { return CGPoint(x: 0.5, y: 0.5) }
        return CGPoint(
            x: max(0, min(1, (p.x - imgF.minX) / imgF.width)),
            y: max(0, min(1, (p.y - imgF.minY) / imgF.height))
        )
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
        cropChrome.mode = activeMode
        cropChrome.imageFrame = imageView.frame
        cropChrome.cropFrame = cropFrameInStage()
        cropChrome.quadPoints = quadCorners.map(stagePoint(forNormalized:))
        cropChrome.freehandPoints = freehandPoints.map(stagePoint(forNormalized:))
        cropChrome.freehandClosed = freehandClosed
        cropChrome.chromaMarker = chromaSamplePoint.map(stagePoint(forNormalized:))
        if let rgb = chromaSampleRGB {
            cropChrome.chromaColor = UIColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1)
        } else {
            cropChrome.chromaColor = nil
        }
        if case .quadCorner(let idx) = dragMode {
            cropChrome.activeQuadIndex = idx
        } else {
            cropChrome.activeQuadIndex = nil
        }
        cropChrome.setNeedsDisplay()
    }

    private func updateDisplayedImage() {
        if activeMode == .chromaKey, let rgb = chromaSampleRGB {
            imageView.image = applyChromaKey(to: previewSourceImage,
                                             targetRGB: rgb,
                                             tolerance: chromaTolerance) ?? previewSourceImage
        } else {
            imageView.image = sourceImage
        }
    }

    // MARK: Interactive Gestures (Apple Pencil + Finger)
    public override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        let p = touch.location(in: stageView)
        guard stageView.bounds.contains(p) else { return }

        switch activeMode {
        case .standard:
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

        case .perspective3D:
            let stagePts = quadCorners.map(stagePoint(forNormalized:))
            var bestIdx: Int?
            var bestDist: CGFloat = 40
            for (idx, pt) in stagePts.enumerated() {
                let d = hypot(pt.x - p.x, pt.y - p.y)
                if d < bestDist { bestDist = d; bestIdx = idx }
            }
            if let idx = bestIdx {
                dragMode = .quadCorner(idx)
                dragStartPoint = p
                updateCropChrome()
            } else {
                dragMode = .none
            }

        case .freehand:
            guard imageView.frame.insetBy(dx: -16, dy: -16).contains(p) else { return }
            dragMode = .freehandDraw
            freehandClosed = false
            freehandPoints = [normalizedPoint(forStage: p)]
            updateCropChrome()
            updateActionButtonsState()

        case .chromaKey:
            guard imageView.frame.contains(p) else { return }
            sampleChromaColor(atStagePoint: p)
        }
    }

    public override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        let p = touch.location(in: stageView)

        if activeMode == .chromaKey {
            if imageView.frame.contains(p) {
                sampleChromaColor(atStagePoint: p)
            }
            return
        }

        switch dragMode {
        case .none:
            return
        case .quadCorner(let idx):
            var candidate = quadCorners
            candidate[idx] = normalizedPoint(forStage: p)
            if Self.isValidConvexQuad(candidate) {
                quadCorners = candidate
                updateCropChrome()
                updateActionButtonsState()
            }
        case .freehandDraw:
            let np = normalizedPoint(forStage: p)
            if let last = freehandPoints.last,
               hypot(np.x - last.x, np.y - last.y) < 0.005 {
                return
            }
            freehandPoints.append(np)
            updateCropChrome()
            updateActionButtonsState()
        default:
            let imgF = imageView.frame
            guard imgF.width > 1, imgF.height > 1 else { return }
            let dx = (p.x - dragStartPoint.x) / imgF.width
            let dy = (p.y - dragStartPoint.y) / imgF.height
            var minX = dragStartCrop.minX
            var maxX = dragStartCrop.maxX
            var minY = dragStartCrop.minY
            var maxY = dragStartCrop.maxY
            switch dragMode {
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
            default:
                break
            }
            cropRect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            updateCropChrome()
            updateActionButtonsState()
        }
    }

    public override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if case .freehandDraw = dragMode {
            freehandClosed = freehandPoints.count >= 3
            updateModeControlsVisibility()
            updateActionButtonsState()
        }
        dragMode = .none
        updateCropChrome()
    }

    public override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        dragMode = .none
        updateCropChrome()
    }

    private static func isValidConvexQuad(_ pts: [CGPoint]) -> Bool {
        guard pts.count == 4 else { return false }
        var sign: CGFloat = 0
        for i in 0..<4 {
            let a = pts[i], b = pts[(i + 1) % 4], c = pts[(i + 2) % 4]
            let cross = (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x)
            if abs(cross) < 0.0005 { return false }
            if sign == 0 { sign = cross }
            else if sign * cross < 0 { return false }
        }
        return true
    }

    // MARK: Chroma Key Sampling & Live Filtering
    private func sampleChromaColor(atStagePoint p: CGPoint) {
        let np = normalizedPoint(forStage: p)
        guard let rgb = Self.sampleRGB(in: sourceImage, normalizedPoint: np) else { return }
        chromaSamplePoint = np
        chromaSampleRGB = rgb
        chromaSwatch.backgroundColor = UIColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1)
        updateModeControlsVisibility()
        updateDisplayedImage()
        updateCropChrome()
        updateActionButtonsState()
        setNeedsLayout()
    }

    @objc private func chromaSliderChanged(_ sender: UISlider) {
        chromaTolerance = CGFloat(sender.value)
        chromaValueLabel.text = "\(Int((chromaTolerance * 100).rounded()))%"
        updateDisplayedImage()
    }

    private static func sampleRGB(in image: UIImage,
                                  normalizedPoint: CGPoint) -> (r: CGFloat, g: CGFloat, b: CGFloat)? {
        guard let cg = image.cgImage else { return nil }
        let px = max(0, min(cg.width - 1, Int((normalizedPoint.x * CGFloat(cg.width)).rounded())))
        let py = max(0, min(cg.height - 1, Int((normalizedPoint.y * CGFloat(cg.height)).rounded())))
        var rgba: [UInt8] = [0, 0, 0, 0]
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: &rgba, width: 1, height: 1,
                                  bitsPerComponent: 8, bytesPerRow: 4,
                                  space: colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        ctx.draw(cg, in: CGRect(x: -CGFloat(px), y: -CGFloat(cg.height - 1 - py),
                                width: CGFloat(cg.width), height: CGFloat(cg.height)))
        let a = max(1, CGFloat(rgba[3]))
        return (
            r: min(1, CGFloat(rgba[0]) / a),
            g: min(1, CGFloat(rgba[1]) / a),
            b: min(1, CGFloat(rgba[2]) / a)
        )
    }

    private func applyChromaKey(to image: UIImage,
                                targetRGB: (r: CGFloat, g: CGFloat, b: CGFloat),
                                tolerance: CGFloat) -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        let ciInput = CIImage(cgImage: cg)
        let size = 32
        var cube = [Float](repeating: 0, count: size * size * size * 4)
        let tr = Float(targetRGB.r), tg = Float(targetRGB.g), tb = Float(targetRGB.b)
        let tol = Float(tolerance)
        let inner: Float = max(0.015, tol * 0.72)
        let outer: Float = max(inner + 0.04, tol * 1.18)
        var offset = 0
        for bIdx in 0..<size {
            let b = Float(bIdx) / Float(size - 1)
            for gIdx in 0..<size {
                let g = Float(gIdx) / Float(size - 1)
                for rIdx in 0..<size {
                    let r = Float(rIdx) / Float(size - 1)
                    let dr = r - tr, dg = g - tg, db = b - tb
                    // Perceptual Euclidean color distance normalized to [0...1]
                    let dist = sqrt(0.30 * dr * dr + 0.59 * dg * dg + 0.11 * db * db)
                    let alpha: Float
                    if dist <= inner {
                        alpha = 0
                    } else if dist >= outer {
                        alpha = 1
                    } else {
                        let t = (dist - inner) / (outer - inner)
                        alpha = t * t * (3 - 2 * t)
                    }
                    cube[offset] = r * alpha
                    cube[offset + 1] = g * alpha
                    cube[offset + 2] = b * alpha
                    cube[offset + 3] = alpha
                    offset += 4
                }
            }
        }
        let cubeData = cube.withUnsafeBufferPointer { Data(buffer: $0) }
        guard let filter = CIFilter(name: "CIColorCube") else { return nil }
        filter.setValue(ciInput, forKey: kCIInputImageKey)
        filter.setValue(size, forKey: "inputCubeDimension")
        filter.setValue(cubeData, forKey: "inputCubeData")
        guard let output = filter.outputImage,
              let outCG = ciContext.createCGImage(output, from: ciInput.extent) else {
            return nil
        }
        return UIImage(cgImage: outCG, scale: 1, orientation: .up)
    }

    // MARK: 3D Perspective Correction & Freihand Cutout Rendering
    private func renderPerspectiveCorrectedImage() -> UIImage? {
        guard let cg = sourceImage.cgImage, quadCorners.count == 4 else { return nil }
        let ciInput = CIImage(cgImage: cg)
        let w = ciInput.extent.width
        let h = ciInput.extent.height
        // Core Image uses bottom-left origin: yCI = (1 - yNorm) * height.
        func ciVec(_ norm: CGPoint) -> CIVector {
            CIVector(x: norm.x * w, y: (1 - norm.y) * h)
        }
        guard let filter = CIFilter(name: "CIPerspectiveCorrection") else { return nil }
        filter.setValue(ciInput, forKey: kCIInputImageKey)
        filter.setValue(ciVec(quadCorners[0]), forKey: "inputTopLeft")
        filter.setValue(ciVec(quadCorners[1]), forKey: "inputTopRight")
        filter.setValue(ciVec(quadCorners[2]), forKey: "inputBottomRight")
        filter.setValue(ciVec(quadCorners[3]), forKey: "inputBottomLeft")
        guard let output = filter.outputImage,
              !output.extent.isEmpty,
              let outCG = ciContext.createCGImage(output, from: output.extent) else {
            return nil
        }
        return UIImage(cgImage: outCG, scale: 1, orientation: .up)
    }

    private func renderFreehandCutoutImage() -> UIImage? {
        guard freehandPoints.count >= 3, let cg = sourceImage.cgImage else { return nil }
        let imgW = CGFloat(cg.width)
        let imgH = CGFloat(cg.height)
        let pixelPts = freehandPoints.map { CGPoint(x: $0.x * imgW, y: $0.y * imgH) }
        var minX = pixelPts[0].x, maxX = pixelPts[0].x
        var minY = pixelPts[0].y, maxY = pixelPts[0].y
        for pt in pixelPts.dropFirst() {
            minX = min(minX, pt.x); maxX = max(maxX, pt.x)
            minY = min(minY, pt.y); maxY = max(maxY, pt.y)
        }
        let tightRect = CGRect(x: floor(minX), y: floor(minY),
                               width: ceil(maxX - minX), height: ceil(maxY - minY))
            .intersection(CGRect(x: 0, y: 0, width: imgW, height: imgH))
        guard tightRect.width >= 4, tightRect.height >= 4 else { return nil }
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = false
        return UIGraphicsImageRenderer(size: tightRect.size, format: fmt).image { renderer in
            let ctx = renderer.cgContext
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)
            let path = CGMutablePath()
            path.move(to: CGPoint(x: pixelPts[0].x - tightRect.minX,
                                  y: pixelPts[0].y - tightRect.minY))
            for pt in pixelPts.dropFirst() {
                path.addLine(to: CGPoint(x: pt.x - tightRect.minX,
                                         y: pt.y - tightRect.minY))
            }
            path.closeSubpath()
            ctx.addPath(path)
            ctx.clip()
            sourceImage.draw(in: CGRect(x: -tightRect.minX, y: -tightRect.minY,
                                        width: imgW, height: imgH))
        }
    }

    // MARK: Actions
    @objc private func cancelPressed() { onCancel?() }

    @objc private func restoreOriginalPressed() {
        sourceImage = originalImage
        previewSourceImage = Self.makePreviewImage(originalImage, maxDimension: 720)
        wasPreviouslyModifiedFromOriginal = false
        cropRect = CGRect(x: 0, y: 0, width: 1, height: 1)
        quadCorners = Self.defaultQuad(from: cropRect)
        freehandPoints.removeAll()
        freehandClosed = false
        chromaSampleRGB = nil
        chromaSamplePoint = nil
        chromaTolerance = 0.22
        chromaSlider.value = Float(chromaTolerance)
        onRestoreOriginal?()
        updateModeControlsVisibility()
        updateDisplayedImage()
        updateCropChrome()
        updateActionButtonsState()
        setNeedsLayout()
    }

    @objc private func resetPressed() {
        switch activeMode {
        case .standard:
            cropRect = CGRect(x: 0, y: 0, width: 1, height: 1)
        case .perspective3D:
            quadCorners = Self.defaultQuad(from: CGRect(x: 0, y: 0, width: 1, height: 1))
        case .freehand:
            freehandPoints.removeAll()
            freehandClosed = false
        case .chromaKey:
            chromaSampleRGB = nil
            chromaSamplePoint = nil
            chromaTolerance = 0.22
            chromaSlider.value = Float(chromaTolerance)
            updateDisplayedImage()
        }
        updateModeControlsVisibility()
        updateCropChrome()
        updateActionButtonsState()
        setNeedsLayout()
    }

    @objc private func donePressed() {
        let inverseTurns = (4 - displayQuarterTurns) % 4
        switch activeMode {
        case .standard:
            let mapped = Self.transformNormalizedRect(cropRect, quarterTurns: inverseTurns)
            onFinish?(.standardRect(ImageAssetStore.clampedCropRect(mapped)))
        case .perspective3D:
            if let warped = renderPerspectiveCorrectedImage() {
                onFinish?(.processedImage(Self.rotatedImage(warped, quarterTurns: inverseTurns)))
            } else {
                onCancel?()
            }
        case .freehand:
            if let cutout = renderFreehandCutoutImage() {
                onFinish?(.processedImage(Self.rotatedImage(cutout, quarterTurns: inverseTurns)))
            } else {
                onCancel?()
            }
        case .chromaKey:
            if let rgb = chromaSampleRGB,
               let keyed = applyChromaKey(to: sourceImage, targetRGB: rgb, tolerance: chromaTolerance) {
                onFinish?(.processedImage(Self.rotatedImage(keyed, quarterTurns: inverseTurns)))
            } else {
                onCancel?()
            }
        }
    }

    public static func rotatedImage(_ image: UIImage, quarterTurns: Int) -> UIImage {
        let turns = ((quarterTurns % 4) + 4) % 4
        guard turns != 0 else { return image }
        let pixelW = CGFloat(image.cgImage?.width ?? Int(round(image.size.width * image.scale)))
        let pixelH = CGFloat(image.cgImage?.height ?? Int(round(image.size.height * image.scale)))
        guard pixelW > 0, pixelH > 0 else { return image }
        let outSize = (turns % 2 == 1) ? CGSize(width: pixelH, height: pixelW) : CGSize(width: pixelW, height: pixelH)
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = false
        return UIGraphicsImageRenderer(size: outSize, format: fmt).image { renderer in
            let ctx = renderer.cgContext
            ctx.translateBy(x: outSize.width * 0.5, y: outSize.height * 0.5)
            ctx.rotate(by: CGFloat(turns) * (.pi / 2))
            image.draw(in: CGRect(x: -pixelW * 0.5, y: -pixelH * 0.5, width: pixelW, height: pixelH))
        }
    }

    public static func transformNormalizedRect(_ rect: CGRect, quarterTurns: Int) -> CGRect {
        let turns = ((quarterTurns % 4) + 4) % 4
        switch turns {
        case 1:
            return CGRect(x: 1 - rect.maxY, y: rect.minX, width: rect.height, height: rect.width)
        case 2:
            return CGRect(x: 1 - rect.maxX, y: 1 - rect.maxY, width: rect.width, height: rect.height)
        case 3:
            return CGRect(x: rect.minY, y: 1 - rect.maxX, width: rect.height, height: rect.width)
        default:
            return rect
        }
    }
}

private final class CheckerboardBackdropView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let tile: CGFloat = 10
        let light = UIColor(white: 0.92, alpha: 1).cgColor
        let dark = UIColor(white: 0.76, alpha: 1).cgColor
        let cols = Int(ceil(bounds.width / tile))
        let rows = Int(ceil(bounds.height / tile))
        for r in 0..<rows {
            for c in 0..<cols {
                ctx.setFillColor(((r + c) & 1 == 0) ? light : dark)
                ctx.fill(CGRect(x: CGFloat(c) * tile, y: CGFloat(r) * tile,
                                width: tile, height: tile))
            }
        }
    }
}

private final class CropFrameView: UIView {
    var mode: ImageCropOverlayView.CropMode = .standard
    var imageFrame: CGRect = .zero
    var cropFrame: CGRect = .zero
    var quadPoints: [CGPoint] = []
    var activeQuadIndex: Int? = nil
    var freehandPoints: [CGPoint] = []
    var freehandClosed = false
    var chromaMarker: CGPoint? = nil
    var chromaColor: UIColor? = nil

    private let yellow = ImageCropOverlayView.handleYellow

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), !imageFrame.isEmpty else { return }
        switch mode {
        case .standard:
            drawStandardCrop(in: ctx)
        case .perspective3D:
            drawPerspectiveQuad(in: ctx)
        case .freehand:
            drawFreehandOverlay(in: ctx)
        case .chromaKey:
            drawChromaKeyOverlay(in: ctx)
        }
    }

    private func drawStandardCrop(in ctx: CGContext) {
        guard !cropFrame.isEmpty else { return }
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
        ctx.setStrokeColor(yellow.withAlphaComponent(0.45).cgColor)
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

        // Crisp yellow crop outline (#15).
        ctx.setStrokeColor(yellow.cgColor)
        ctx.setLineWidth(1.8)
        ctx.stroke(cropFrame)

        // Bold yellow L-shaped corner handles + edge mid-bars (#15).
        ctx.setShadow(offset: .zero, blur: 3, color: UIColor.black.withAlphaComponent(0.35).cgColor)
        let arm: CGFloat = min(22, min(cropFrame.width, cropFrame.height) * 0.35)
        ctx.setStrokeColor(yellow.cgColor)
        ctx.setLineWidth(4.2)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        let x0 = cropFrame.minX, x1 = cropFrame.maxX
        let y0 = cropFrame.minY, y1 = cropFrame.maxY
        ctx.move(to: CGPoint(x: x0, y: y0 + arm)); ctx.addLine(to: CGPoint(x: x0, y: y0)); ctx.addLine(to: CGPoint(x: x0 + arm, y: y0))
        ctx.move(to: CGPoint(x: x1 - arm, y: y0)); ctx.addLine(to: CGPoint(x: x1, y: y0)); ctx.addLine(to: CGPoint(x: x1, y: y0 + arm))
        ctx.move(to: CGPoint(x: x1, y: y1 - arm)); ctx.addLine(to: CGPoint(x: x1, y: y1)); ctx.addLine(to: CGPoint(x: x1 - arm, y: y1))
        ctx.move(to: CGPoint(x: x0 + arm, y: y1)); ctx.addLine(to: CGPoint(x: x0, y: y1)); ctx.addLine(to: CGPoint(x: x0, y: y1 - arm))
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

    private func drawPerspectiveQuad(in ctx: CGContext) {
        guard quadPoints.count == 4 else { return }
        let quadPath = CGMutablePath()
        quadPath.move(to: quadPoints[0])
        for pt in quadPoints.dropFirst() { quadPath.addLine(to: pt) }
        quadPath.closeSubpath()

        let maskPath = CGMutablePath()
        maskPath.addRect(imageFrame)
        maskPath.addPath(quadPath)
        ctx.saveGState()
        ctx.addPath(maskPath)
        ctx.setFillColor(UIColor.black.withAlphaComponent(0.54).cgColor)
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()

        // Perspective interior 3×3 helper lines interpolated across opposite edges.
        func lerp(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
            CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        }
        ctx.saveGState()
        ctx.setStrokeColor(yellow.withAlphaComponent(0.42).cgColor)
        ctx.setLineWidth(1)
        for i in 1...2 {
            let t = CGFloat(i) / 3
            let top = lerp(quadPoints[0], quadPoints[1], t)
            let bot = lerp(quadPoints[3], quadPoints[2], t)
            ctx.move(to: top); ctx.addLine(to: bot)
            let left = lerp(quadPoints[0], quadPoints[3], t)
            let right = lerp(quadPoints[1], quadPoints[2], t)
            ctx.move(to: left); ctx.addLine(to: right)
        }
        ctx.strokePath()

        // Crisp yellow quad outline.
        ctx.setShadow(offset: .zero, blur: 3, color: UIColor.black.withAlphaComponent(0.35).cgColor)
        ctx.setStrokeColor(yellow.cgColor)
        ctx.setLineWidth(2.6)
        ctx.setLineJoin(.round)
        ctx.addPath(quadPath)
        ctx.strokePath()

        // 4 freely draggable yellow circular corner handles.
        for (idx, pt) in quadPoints.enumerated() {
            let active = activeQuadIndex == idx
            let r: CGFloat = active ? 14 : 11
            let circle = CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)
            ctx.setFillColor(yellow.cgColor)
            ctx.fillEllipse(in: circle)
            ctx.setStrokeColor(UIColor.black.withAlphaComponent(0.45).cgColor)
            ctx.setLineWidth(1.6)
            ctx.strokeEllipse(in: circle)
            let innerR: CGFloat = 3.2
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fillEllipse(in: CGRect(x: pt.x - innerR, y: pt.y - innerR,
                                       width: innerR * 2, height: innerR * 2))
        }
        ctx.restoreGState()
    }

    private func drawFreehandOverlay(in ctx: CGContext) {
        guard freehandPoints.count >= 2 else { return }
        let loopPath = CGMutablePath()
        loopPath.move(to: freehandPoints[0])
        for pt in freehandPoints.dropFirst() { loopPath.addLine(to: pt) }
        if freehandClosed || freehandPoints.count >= 3 {
            loopPath.closeSubpath()
        }
        if freehandPoints.count >= 3 {
            let maskPath = CGMutablePath()
            maskPath.addRect(imageFrame)
            maskPath.addPath(loopPath)
            ctx.saveGState()
            ctx.addPath(maskPath)
            ctx.setFillColor(UIColor.black.withAlphaComponent(0.56).cgColor)
            ctx.fillPath(using: .evenOdd)
            ctx.restoreGState()
        }
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 3, color: UIColor.black.withAlphaComponent(0.4).cgColor)
        ctx.setStrokeColor(yellow.cgColor)
        ctx.setLineWidth(3)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        if !freehandClosed {
            ctx.setLineDash(phase: 0, lengths: [7, 5])
        }
        ctx.addPath(loopPath)
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawChromaKeyOverlay(in ctx: CGContext) {
        guard let marker = chromaMarker else { return }
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 4, color: UIColor.black.withAlphaComponent(0.45).cgColor)
        let r: CGFloat = 13
        let circle = CGRect(x: marker.x - r, y: marker.y - r, width: r * 2, height: r * 2)
        ctx.setFillColor((chromaColor ?? .clear).cgColor)
        ctx.fillEllipse(in: circle)
        ctx.setStrokeColor(yellow.cgColor)
        ctx.setLineWidth(3)
        ctx.strokeEllipse(in: circle)
        ctx.restoreGState()
    }
}
