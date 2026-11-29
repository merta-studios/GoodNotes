import UIKit

// MARK: - V104 (#16): Zoom View Mode ("Zoom Ansicht Modus")
// Complete bottom zoom writing deck + upper overview green target box & vertical margin guide.

/// Document-space state for Zoom View Mode (page-width normalized coordinates: x in [0, 1],
/// y in [0, docHeightNorm], seamlessly crossing page boundaries).
struct ZoomViewState {
    var zoomRectDoc: CGRect = CGRect(x: 0.1, y: 0.1, width: 0.42, height: 0.18)
    /// Normalized X position of the vertical green return-margin line across all pages.
    var marginXDoc: CGFloat = 0.0
    /// Whether the left-35% blue auto-advance preview zone is currently active.
    var autoAdvancePreviewActive: Bool = false
    /// Target document X position that the Zoom Area jumps to when the user writes in the blue preview.
    var autoAdvanceTargetXDoc: CGFloat = 0.0

    static let minBoxWidthNorm: CGFloat = 0.14
    static let maxBoxWidthNorm: CGFloat = 0.92
    static let returnLineStepMM: CGFloat = 5.0
    static let returnLineStepNorm: CGFloat = returnLineStepMM / 148.0
    /// V105 (#10g): Zoom Area can extend up to 50% of its width/height beyond every page edge.
    static let edgeOverhangFraction: CGFloat = 0.50

    mutating func clamp(aspect: CGFloat, docHeightNorm: CGFloat) {
        let safeAspect = max(0.25, aspect)
        let maxWByHeight = max(Self.minBoxWidthNorm, docHeightNorm * safeAspect)
        let maxW = min(Self.maxBoxWidthNorm, 1.0, maxWByHeight)
        let w = max(Self.minBoxWidthNorm, min(maxW, zoomRectDoc.width))
        let h = min(docHeightNorm * 1.5, w / safeAspect)
        let finalW = min(1.0, h * safeAspect)
        let overX = finalW * Self.edgeOverhangFraction
        let overY = h * Self.edgeOverhangFraction
        let minX = -overX
        let maxX = 1.0 - finalW + overX
        let minY = -overY
        let maxY = docHeightNorm - h + overY
        let x = max(minX, min(maxX, zoomRectDoc.origin.x))
        let y = max(minY, min(maxY, zoomRectDoc.origin.y))
        zoomRectDoc = CGRect(x: x, y: y, width: finalW, height: h)
        clampMarginLine()
    }

    mutating func clampMarginLine() {
        let maxMargin = max(0, 1.0 - zoomRectDoc.width * 0.5)
        marginXDoc = max(0, min(maxMargin, marginXDoc))
    }

    var canShiftLeft: Bool {
        zoomRectDoc.minX > -(zoomRectDoc.width * Self.edgeOverhangFraction) + 0.002
    }
    var canShiftRight: Bool {
        zoomRectDoc.maxX < 1.0 + (zoomRectDoc.width * Self.edgeOverhangFraction) - 0.002
    }

    mutating func shiftHorizontal(fraction: CGFloat, docHeightNorm: CGFloat, aspect: CGFloat) {
        zoomRectDoc.origin.x += zoomRectDoc.width * fraction
        autoAdvancePreviewActive = false
        clamp(aspect: aspect, docHeightNorm: docHeightNorm)
    }

    mutating func advanceNewLine(docHeightNorm: CGFloat, aspect: CGFloat) {
        zoomRectDoc.origin.x = marginXDoc
        zoomRectDoc.origin.y += Self.returnLineStepNorm
        autoAdvancePreviewActive = false
        clamp(aspect: aspect, docHeightNorm: docHeightNorm)
    }

    /// Computes the preview doc rect shown in the left 35% blue zone (previewing the exact
    /// area right next to the user's last written stroke where the Zoom Area will advance).
    func autoAdvancePreviewDocRect() -> CGRect {
        let previewW = zoomRectDoc.width * 0.35
        return CGRect(x: autoAdvanceTargetXDoc,
                      y: zoomRectDoc.minY,
                      width: previewW,
                      height: zoomRectDoc.height)
    }

    /// V105 (#10e): Places the blue auto-advance target right next to the last written
    /// handwriting (`lastWrittenMaxXDoc`), shifted slightly to the left so the trailing edge
    /// of the just-written word stays visible as a writing anchor. Calling this repeatedly as
    /// the user writes further right smoothly advances `autoAdvanceTargetXDoc` live!
    @discardableResult
    mutating func updateAutoAdvancePreview(lastWrittenMaxXDoc: CGFloat) -> Bool {
        guard canShiftRight else {
            autoAdvancePreviewActive = false
            return false
        }
        // Place target beside the last written ink, shifted slightly left (~14% of zoom width)
        // so the user sees the end of their word on the left side of the blue preview box.
        let leftShift = zoomRectDoc.width * 0.14
        let desiredTarget = lastWrittenMaxXDoc - leftShift
        let minTarget = zoomRectDoc.minX + zoomRectDoc.width * 0.12
        let maxTarget = 1.0 - zoomRectDoc.width + zoomRectDoc.width * Self.edgeOverhangFraction
        let clampedTarget = max(minTarget, min(maxTarget, desiredTarget))
        guard clampedTarget > zoomRectDoc.minX + 0.005 else {
            if !autoAdvancePreviewActive { return false }
            return true
        }
        // Only shift rightward (or initialize) so brief leftward pen hooks don't jitter back.
        if !autoAdvancePreviewActive || clampedTarget > autoAdvanceTargetXDoc + 0.002 {
            autoAdvanceTargetXDoc = clampedTarget
        }
        autoAdvancePreviewActive = true
        return true
    }

    mutating func triggerAutoAdvancePreviewIfPossible() -> Bool {
        updateAutoAdvancePreview(lastWrittenMaxXDoc: zoomRectDoc.minX + zoomRectDoc.width * 0.72)
    }

    mutating func commitAutoAdvanceJump(aspect: CGFloat, docHeightNorm: CGFloat) {
        guard autoAdvancePreviewActive else { return }
        zoomRectDoc.origin.x = autoAdvanceTargetXDoc
        autoAdvancePreviewActive = false
        clamp(aspect: aspect, docHeightNorm: docHeightNorm)
    }
}

// MARK: - Upper Overview Overlay (Green Box + Full-Document Green Vertical Margin Line)

final class ZoomOverviewOverlayView: UIView, UIGestureRecognizerDelegate {
    var onDragZoomBoxDelta: ((CGPoint) -> Void)?      // delta in overview view points
    var onZoomBoxEnd: (() -> Void)?
    var onPinchZoomBoxScale: ((CGFloat) -> Void)?     // relative scale factor
    var onDragMarginLineX: ((CGFloat) -> Void)?       // new screen X in self coordinates

    private(set) var greenBoxScreenFrame: CGRect = .zero
    private(set) var marginLineScreenX: CGFloat = 0
    private(set) var marginLineMinY: CGFloat = 0
    private(set) var marginLineMaxY: CGFloat = 0
    private(set) var marginHandleCenter: CGPoint = .zero
    private(set) var overviewClipRect: CGRect = .zero

    private let boxLayer = CAShapeLayer()
    private let marginLineLayer = CAShapeLayer()
    private let marginHandleView = UIView()
    private let marginHandleIconView = UIImageView()

    private lazy var boxPan = UIPanGestureRecognizer(target: self, action: #selector(handleBoxPan(_:)))
    private lazy var boxPinch = UIPinchGestureRecognizer(target: self, action: #selector(handleBoxPinch(_:)))
    private lazy var marginPan = UIPanGestureRecognizer(target: self, action: #selector(handleMarginPan(_:)))

    private var lastPanPoint: CGPoint = .zero
    private var lastPinchScale: CGFloat = 1.0
    private var activeDragMode: DragMode = .none
    private enum DragMode { case none, box, margin }

    private static let darkGreen = UIColor(red: 0.08, green: 0.44, blue: 0.24, alpha: 1)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = true

        marginLineLayer.strokeColor = Self.darkGreen.withAlphaComponent(0.92).cgColor
        marginLineLayer.lineWidth = 2.5
        marginLineLayer.fillColor = UIColor.clear.cgColor
        layer.addSublayer(marginLineLayer)

        boxLayer.strokeColor = Self.darkGreen.cgColor
        boxLayer.fillColor = Self.darkGreen.withAlphaComponent(0.16).cgColor
        boxLayer.lineWidth = 2.8
        boxLayer.lineJoin = .round
        layer.addSublayer(boxLayer)

        marginHandleView.backgroundColor = Self.darkGreen
        marginHandleView.layer.cornerRadius = 13
        marginHandleView.layer.borderWidth = 2.2
        marginHandleView.layer.borderColor = UIColor.white.cgColor
        marginHandleView.layer.shadowColor = UIColor.black.cgColor
        marginHandleView.layer.shadowOpacity = 0.28
        marginHandleView.layer.shadowRadius = 4
        marginHandleView.layer.shadowOffset = CGSize(width: 0, height: 1)
        marginHandleView.isUserInteractionEnabled = false
        addSubview(marginHandleView)

        marginHandleIconView.image = UIImage(named: "B03SideGrabberWhite", in: .module, compatibleWith: nil)?
            .withRenderingMode(.alwaysOriginal)
        marginHandleIconView.contentMode = .scaleAspectFit
        marginHandleIconView.isUserInteractionEnabled = false
        marginHandleView.addSubview(marginHandleIconView)

        let bothTouchTypes: [NSNumber] = [
            NSNumber(value: UITouch.TouchType.direct.rawValue),
            NSNumber(value: UITouch.TouchType.pencil.rawValue)
        ]

        boxPan.maximumNumberOfTouches = 1
        boxPan.allowedTouchTypes = bothTouchTypes
        boxPan.delegate = self
        addGestureRecognizer(boxPan)

        boxPinch.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        boxPinch.delegate = self
        addGestureRecognizer(boxPinch)

        marginPan.maximumNumberOfTouches = 1
        marginPan.allowedTouchTypes = bothTouchTypes
        marginPan.delegate = self
        addGestureRecognizer(marginPan)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func updateGeometry(greenBox: CGRect,
                        marginX: CGFloat,
                        docMinY: CGFloat,
                        docMaxY: CGFloat,
                        overviewViewport: CGRect) {
        greenBoxScreenFrame = greenBox
        marginLineScreenX = marginX
        marginLineMinY = docMinY
        marginLineMaxY = docMaxY
        overviewClipRect = overviewViewport

        let handleY = max(overviewViewport.minY + 18,
                          min(overviewViewport.maxY - 18, overviewViewport.midY))
        marginHandleCenter = CGPoint(x: marginX, y: handleY)

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let maskLayer = (layer.mask as? CAShapeLayer) ?? CAShapeLayer()
        maskLayer.path = UIBezierPath(rect: overviewViewport).cgPath
        layer.mask = maskLayer

        let linePath = UIBezierPath()
        linePath.move(to: CGPoint(x: marginX, y: max(overviewViewport.minY, docMinY)))
        linePath.addLine(to: CGPoint(x: marginX, y: min(overviewViewport.maxY, docMaxY)))
        marginLineLayer.path = linePath.cgPath

        boxLayer.path = UIBezierPath(roundedRect: greenBox, cornerRadius: 4).cgPath
        marginHandleView.frame = CGRect(x: marginHandleCenter.x - 13,
                                        y: marginHandleCenter.y - 13,
                                        width: 26, height: 26)
        marginHandleIconView.frame = marginHandleView.bounds.insetBy(dx: 4, dy: 4)
        CATransaction.commit()
    }

    private func hitsMarginHandle(_ point: CGPoint) -> Bool {
        hypot(point.x - marginHandleCenter.x, point.y - marginHandleCenter.y) <= 28
    }

    private func hitsGreenBox(_ point: CGPoint) -> Bool {
        greenBoxScreenFrame.insetBy(dx: -8, dy: -8).contains(point)
    }

    /// Pass ALL touches outside the Green Box and Green Margin Dot straight through to the
    /// upper overview document scroll view!
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, alpha > 0.01, overviewClipRect.contains(point) else { return nil }
        if hitsMarginHandle(point) || hitsGreenBox(point) {
            return self
        }
        return nil
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        let loc = gestureRecognizer.location(in: self)
        if gestureRecognizer === marginPan {
            return hitsMarginHandle(loc)
        }
        if gestureRecognizer === boxPan {
            if hitsMarginHandle(loc) { return false }
            return hitsGreenBox(loc)
        }
        if gestureRecognizer === boxPinch {
            return hitsGreenBox(loc)
        }
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        if (gestureRecognizer === boxPan && otherGestureRecognizer === boxPinch) ||
           (gestureRecognizer === boxPinch && otherGestureRecognizer === boxPan) {
            return true
        }
        return false
    }

    @objc private func handleMarginPan(_ pan: UIPanGestureRecognizer) {
        let loc = pan.location(in: self)
        switch pan.state {
        case .began:
            activeDragMode = .margin
            UIView.animate(withDuration: 0.14) {
                self.marginHandleView.transform = CGAffineTransform(scaleX: 1.24, y: 1.24)
            }
            onDragMarginLineX?(loc.x)
        case .changed:
            onDragMarginLineX?(loc.x)
        case .ended, .cancelled, .failed:
            activeDragMode = .none
            UIView.animate(withDuration: 0.18) {
                self.marginHandleView.transform = .identity
            }
        default: break
        }
    }

    @objc private func handleBoxPan(_ pan: UIPanGestureRecognizer) {
        let loc = pan.location(in: self)
        switch pan.state {
        case .began:
            activeDragMode = .box
            lastPanPoint = loc
        case .changed:
            let delta = CGPoint(x: loc.x - lastPanPoint.x, y: loc.y - lastPanPoint.y)
            lastPanPoint = loc
            onDragZoomBoxDelta?(delta)
        case .ended, .cancelled, .failed:
            activeDragMode = .none
            onZoomBoxEnd?()
        default: break
        }
    }

    @objc private func handleBoxPinch(_ pinch: UIPinchGestureRecognizer) {
        switch pinch.state {
        case .began:
            lastPinchScale = pinch.scale
        case .changed:
            let current = max(0.05, pinch.scale)
            let rel = current / max(0.05, lastPinchScale)
            lastPinchScale = current
            onPinchZoomBoxScale?(rel)
        case .ended, .cancelled, .failed:
            lastPinchScale = 1.0
            onZoomBoxEnd?()
        default: break
        }
    }
}

// MARK: - Live In-Progress Stroke Layer Inside the Lower Zoom Area

final class ZoomLiveStrokeOverlayView: UIView {
    var drawHandler: ((CGContext, CGRect) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        contentMode = .redraw
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        drawHandler?(ctx, bounds)
    }
}

// MARK: - Complete Bottom Zoom View Panel (Upper Bar + Zoom Area + Lower Bar + Palm Rest)

final class ZoomViewPanelView: UIView, UIGestureRecognizerDelegate {
    static let upperBarHeight: CGFloat = 38
    static let lowerBarHeight: CGFloat = 32
    static let minZoomAreaHeight: CGFloat = 110

    // Layout dimensions owned & persisted across drags during the session
    var zoomAreaHeight: CGFloat = 220
    var palmRestHeight: CGFloat = 56

    var totalHeight: CGFloat {
        Self.upperBarHeight + zoomAreaHeight + Self.lowerBarHeight + palmRestHeight
    }

    // Callbacks into NotebookView
    var onShiftLeft: ((UIView, Bool) -> Void)?
    var onShiftRight: ((UIView, Bool) -> Void)?
    var onReturnLine: ((UIView, Bool) -> Void)?
    var onClose: ((UIView, Bool) -> Void)?
    var onMore: ((UIView, Bool) -> Void)?
    var onDismissBluePreview: ((UIView, Bool) -> Void)?
    var onHeightChanged: ((Bool) -> Void)?  // V105 (#10d): true when dragging lower bar (anchor top), false for upper bar
    var onZoomAreaPanDelta: ((CGPoint) -> Void)?       // delta in zoomArea points (finger drag)
    var onZoomAreaPinch: ((CGFloat, CGPoint) -> Void)? // (relativeScale, anchorInZoomArea)
    var onZoomAreaGestureEnded: (() -> Void)?
    var onPencilBeganInZoomArea: ((UITouch, CGPoint, Bool) -> Void)?   // (touch, pointInZoomArea, inBluePreview)
    var onPencilMovedInZoomArea: ((UITouch, UIEvent?, CGPoint) -> Void)?
    var onPencilEndedInZoomArea: ((UITouch, CGPoint) -> Void)?
    var onPencilCancelledInZoomArea: ((UITouch) -> Void)?
    var onPencilHoverInZoomArea: ((CGPoint, Bool) -> Void)?            // (pointInZoomArea, active)
    /// Maximum allowed total height (so Upper Bar never overlaps Bar 3 + minimum overview).
    var maxTotalHeightProvider: (() -> CGFloat)?

    // Exposed subviews
    let upperBar = UIView()
    let zoomArea = UIView()
    let committedImageView = UIImageView()
    let liveOverlay = ZoomLiveStrokeOverlayView(frame: .zero)
    let lowerBar = UIView()
    let palmRestView = UIView()

    // Upper bar grabber & buttons
    private let upperDivider = UIView()
    private let upperGrabber = UIView()
    private let leftButton = AccessoryButton(frame: .zero)
    private let rightButton = AccessoryButton(frame: .zero)
    private let enterButton = AccessoryButton(frame: .zero)
    private let closeButton = AccessoryButton(frame: .zero)
    private let moreButton = AccessoryButton(frame: .zero)

    // Lower bar grabber
    private let lowerTopDivider = UIView()
    private let lowerGrabber = UIView()

    // Auto-advance left-35% blue preview box
    private let bluePreviewContainer = UIView()
    private let bluePreviewImageView = UIImageView()
    private let blueTintOverlay = UIView()
    private let bluePreviewCloseButton = AccessoryButton(frame: .zero)
    private(set) var isBluePreviewVisible = false

    // Draw Shape incompatibility overlay
    private let drawShapeOverlay = UIView()
    private let drawShapeCard = UIView()
    private let drawShapeLabel = UILabel()
    var showsDrawShapeNotice = false {
        didSet {
            drawShapeOverlay.isHidden = !showsDrawShapeNotice
        }
    }

    // Gesture recognizers
    private lazy var upperBarDrag = UIPanGestureRecognizer(target: self, action: #selector(handleUpperBarDrag(_:)))
    private lazy var lowerBarDrag = UIPanGestureRecognizer(target: self, action: #selector(handleLowerBarDrag(_:)))
    private lazy var zoomPan = UIPanGestureRecognizer(target: self, action: #selector(handleZoomPan(_:)))
    private lazy var zoomPinch = UIPinchGestureRecognizer(target: self, action: #selector(handleZoomPinch(_:)))

    private var dragStartZoomH: CGFloat = 0
    private var dragStartPalmH: CGFloat = 0
    private var lastZoomPanPt: CGPoint = .zero
    private var lastZoomPinchScale: CGFloat = 1.0
    private var activePencilTouch: UITouch?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        clipsToBounds = false
        setupUI()
        applyTheme()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (v: Self, _) in
            v.applyTheme()
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    private func setupUI() {
        // 1. Upper Bar
        upperBar.layer.shadowColor = UIColor.black.cgColor
        upperBar.layer.shadowOpacity = 0.14
        upperBar.layer.shadowRadius = 8
        upperBar.layer.shadowOffset = CGSize(width: 0, height: -2)
        addSubview(upperBar)

        upperDivider.isUserInteractionEnabled = false
        upperBar.addSubview(upperDivider)

        upperGrabber.layer.cornerRadius = 2.5
        upperGrabber.isUserInteractionEnabled = false
        upperBar.addSubview(upperGrabber)

        let symCfg = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        func configureNavBtn(_ btn: AccessoryButton, symbol: String, label: String, action: Selector) {
            btn.setImage(UIImage(systemName: symbol, withConfiguration: symCfg), for: .normal)
            btn.restingColor = .clear
            btn.hoverSurfaceColor = UIColor.label.withAlphaComponent(0.10)
            btn.pressedSurfaceColor = UIColor.label.withAlphaComponent(0.18)
            btn.layer.cornerRadius = 8
            btn.animatePressScale = true
            btn.accessibilityLabel = label
            btn.imageView?.contentMode = .scaleAspectFit
            btn.addTarget(self, action: action, for: .touchUpInside)
            upperBar.addSubview(btn)
        }
        configureNavBtn(leftButton, symbol: "arrow.left", label: "Nach links", action: #selector(leftTapped))
        configureNavBtn(rightButton, symbol: "arrow.right", label: "Nach rechts", action: #selector(rightTapped))
        configureNavBtn(enterButton, symbol: "return", label: "Neue Zeile", action: #selector(enterTapped))
        configureNavBtn(closeButton, symbol: "xmark", label: "Zoomansicht schließen", action: #selector(closeTapped))
        configureNavBtn(moreButton, symbol: "ellipsis", label: "Mehr", action: #selector(moreTapped))

        let bothTypes: [NSNumber] = [
            NSNumber(value: UITouch.TouchType.direct.rawValue),
            NSNumber(value: UITouch.TouchType.pencil.rawValue)
        ]
        upperBarDrag.allowedTouchTypes = bothTypes
        upperBarDrag.delegate = self
        upperBar.addGestureRecognizer(upperBarDrag)

        // 2. Zoom Area
        zoomArea.clipsToBounds = true
        zoomArea.isMultipleTouchEnabled = true
        addSubview(zoomArea)

        committedImageView.contentMode = .scaleToFill
        committedImageView.isUserInteractionEnabled = false
        zoomArea.addSubview(committedImageView)

        zoomArea.addSubview(liveOverlay)

        // Left-35% Blue Auto-Advance Preview Overlay
        bluePreviewContainer.isHidden = true
        bluePreviewContainer.clipsToBounds = true
        bluePreviewContainer.layer.borderWidth = 2.2
        bluePreviewContainer.layer.borderColor = UIColor.systemBlue.cgColor
        bluePreviewContainer.isUserInteractionEnabled = true
        zoomArea.addSubview(bluePreviewContainer)

        bluePreviewImageView.contentMode = .scaleToFill
        bluePreviewImageView.isUserInteractionEnabled = false
        bluePreviewContainer.addSubview(bluePreviewImageView)

        blueTintOverlay.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.16)
        blueTintOverlay.isUserInteractionEnabled = false
        bluePreviewContainer.addSubview(blueTintOverlay)

        let closePreviewCfg = UIImage.SymbolConfiguration(pointSize: 12, weight: .bold)
        bluePreviewCloseButton.setImage(UIImage(systemName: "xmark", withConfiguration: closePreviewCfg), for: .normal)
        bluePreviewCloseButton.tintColor = .white
        bluePreviewCloseButton.restingColor = UIColor.systemBlue.withAlphaComponent(0.88)
        bluePreviewCloseButton.hoverSurfaceColor = UIColor.systemBlue
        bluePreviewCloseButton.pressedSurfaceColor = UIColor.systemBlue.withAlphaComponent(0.70)
        bluePreviewCloseButton.layer.cornerRadius = 12
        bluePreviewCloseButton.animatePressScale = true
        bluePreviewCloseButton.accessibilityLabel = "Vorschau schließen"
        bluePreviewCloseButton.addTarget(self, action: #selector(dismissBluePreviewTapped), for: .touchUpInside)
        bluePreviewContainer.addSubview(bluePreviewCloseButton)

        // Draw Shape warning overlay
        drawShapeOverlay.isHidden = true
        drawShapeOverlay.backgroundColor = UIColor.systemBackground.withAlphaComponent(0.78)
        drawShapeOverlay.isUserInteractionEnabled = true
        zoomArea.addSubview(drawShapeOverlay)

        drawShapeCard.layer.cornerRadius = 14
        drawShapeCard.layer.borderWidth = 1
        drawShapeOverlay.addSubview(drawShapeCard)

        drawShapeLabel.text = "Wähle ein anderes Tool. Draw Shape ist hier nicht geeignet."
        drawShapeLabel.font = AppTheme.futuraDemi(15)
        drawShapeLabel.textAlignment = .center
        drawShapeLabel.numberOfLines = 0
        drawShapeCard.addSubview(drawShapeLabel)

        // Finger-only pan & pinch inside Zoom Area (Apple Pencil writes directly!)
        let fingerOnly = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        zoomPan.allowedTouchTypes = fingerOnly
        zoomPan.maximumNumberOfTouches = 2
        zoomPan.delegate = self
        zoomArea.addGestureRecognizer(zoomPan)

        zoomPinch.allowedTouchTypes = fingerOnly
        zoomPinch.delegate = self
        zoomArea.addGestureRecognizer(zoomPinch)

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleZoomHover(_:)))
        zoomArea.addGestureRecognizer(hover)

        // 3. Lower Bar
        addSubview(lowerBar)
        lowerTopDivider.isUserInteractionEnabled = false
        lowerBar.addSubview(lowerTopDivider)
        lowerGrabber.layer.cornerRadius = 2.5
        lowerGrabber.isUserInteractionEnabled = false
        lowerBar.addSubview(lowerGrabber)

        lowerBarDrag.allowedTouchTypes = bothTypes
        lowerBar.addGestureRecognizer(lowerBarDrag)

        // 4. Palm-Rest Dead Zone (solid gray, absorbs ALL touches)
        palmRestView.isUserInteractionEnabled = true
        addSubview(palmRestView)
    }

    func applyTheme() {
        let dark = traitCollection.userInterfaceStyle == .dark
        let barColor = dark ? UIColor(white: 0.17, alpha: 1) : UIColor(white: 0.87, alpha: 1)
        let palmColor = dark ? UIColor(white: 0.14, alpha: 1) : UIColor(white: 0.84, alpha: 1)
        let grabberColor = dark ? UIColor(white: 0.42, alpha: 1) : UIColor(white: 0.60, alpha: 1)
        let dividerColor = dark ? UIColor(white: 0.28, alpha: 1) : UIColor(white: 0.74, alpha: 1)
        let iconTint = dark ? UIColor.white : UIColor(white: 0.14, alpha: 1)

        upperBar.backgroundColor = barColor
        lowerBar.backgroundColor = barColor
        palmRestView.backgroundColor = palmColor
        upperGrabber.backgroundColor = grabberColor
        lowerGrabber.backgroundColor = grabberColor
        upperDivider.backgroundColor = dividerColor
        lowerTopDivider.backgroundColor = dividerColor

        for btn in [leftButton, rightButton, enterButton, closeButton, moreButton] {
            btn.tintColor = iconTint
        }
        // V105 (#10h): Apply official B03 icons (Black in Light Mode, White in Dark Mode)
        let suffix = dark ? "White" : "Black"
        func applyB03Icon(_ btn: AccessoryButton, baseName: String, fallbackSymbol: String) {
            if let raw = UIImage(named: "\(baseName)\(suffix)", in: .module, compatibleWith: nil) {
                let scaled = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { _ in
                    raw.draw(in: CGRect(x: 0, y: 0, width: 20, height: 20))
                }.withRenderingMode(.alwaysOriginal)
                btn.setImage(scaled, for: .normal)
            } else {
                btn.setImage(UIImage(systemName: fallbackSymbol,
                                     withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)),
                             for: .normal)
            }
        }
        applyB03Icon(leftButton, baseName: "B03ArrowLeft", fallbackSymbol: "arrow.left")
        applyB03Icon(rightButton, baseName: "B03ArrowRight", fallbackSymbol: "arrow.right")
        applyB03Icon(enterButton, baseName: "B03EnterArrow", fallbackSymbol: "return")
        applyB03Icon(moreButton, baseName: "B03MoreDots", fallbackSymbol: "ellipsis")
        closeButton.setImage(UIImage(systemName: "xmark",
                                     withConfiguration: UIImage.SymbolConfiguration(pointSize: 14.5, weight: .bold)),
                             for: .normal)
        zoomArea.backgroundColor = dark
            ? UIColor(red: 0.065, green: 0.077, blue: 0.071, alpha: 1)
            : UIColor(red: 0.92, green: 0.93, blue: 0.92, alpha: 1)
        drawShapeCard.backgroundColor = AppTheme.surface
        drawShapeCard.layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
        drawShapeLabel.textColor = AppTheme.ink
    }

    func updateNavigationAvailability(canLeft: Bool, canRight: Bool) {
        leftButton.isEnabled = canLeft
        leftButton.alpha = canLeft ? 1.0 : 0.30
        rightButton.isEnabled = canRight
        rightButton.alpha = canRight ? 1.0 : 0.30
    }

    func setBluePreview(visible: Bool, image: UIImage?) {
        isBluePreviewVisible = visible
        bluePreviewContainer.isHidden = !visible
        bluePreviewImageView.image = visible ? image : nil
        if visible {
            layoutBluePreview()
        }
    }

    /// V105 (#10f): Fast directional slide transition when tapping Left or Right arrows.
    /// `direction`: +1 when moving right (content slides left), -1 when moving left (content slides right).
    func animateHorizontalShift(direction: CGFloat, newImage: UIImage?) {
        let slideDist = min(zoomArea.bounds.width * 0.42, 220)
        if let oldImg = committedImageView.image, zoomArea.bounds.width > 20 {
            let outgoing = UIImageView(frame: committedImageView.frame)
            outgoing.image = oldImg
            outgoing.contentMode = .scaleToFill
            outgoing.isUserInteractionEnabled = false
            zoomArea.insertSubview(outgoing, aboveSubview: committedImageView)

            committedImageView.image = newImage
            committedImageView.transform = CGAffineTransform(translationX: direction * slideDist, y: 0)
            UIView.animate(withDuration: 0.17, delay: 0,
                           usingSpringWithDamping: 0.94, initialSpringVelocity: 0.25,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                outgoing.transform = CGAffineTransform(translationX: -direction * slideDist, y: 0)
                outgoing.alpha = 0
                self.committedImageView.transform = .identity
            } completion: { _ in
                outgoing.removeFromSuperview()
            }
        } else {
            committedImageView.image = newImage
        }
    }

    func refreshLiveOverlay() {
        liveOverlay.setNeedsDisplay()
    }

    private func layoutBluePreview() {
        let w = zoomArea.bounds.width
        let h = zoomArea.bounds.height
        let pw = floor(w * 0.35)
        bluePreviewContainer.frame = CGRect(x: 0, y: 0, width: pw, height: h)
        bluePreviewImageView.frame = bluePreviewContainer.bounds
        blueTintOverlay.frame = bluePreviewContainer.bounds
        bluePreviewCloseButton.setRestingFrame(CGRect(x: max(4, pw - 30), y: 6, width: 24, height: 24))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let ubH = Self.upperBarHeight
        let lbH = Self.lowerBarHeight

        upperBar.frame = CGRect(x: 0, y: 0, width: w, height: ubH)
        upperDivider.frame = CGRect(x: 0, y: 0, width: w, height: 0.8)

        // V105 (#10h): Square upper-bar buttons (30x30) with official B03 icons
        let btnSide: CGFloat = 30
        let btnGap: CGFloat = 5
        let buttons = [leftButton, rightButton, enterButton, closeButton, moreButton]
        let buttonsTotalW = CGFloat(buttons.count) * btnSide + CGFloat(buttons.count - 1) * btnGap
        let buttonsStartX = max(8, w - 10 - buttonsTotalW)
        for (idx, btn) in buttons.enumerated() {
            let x = buttonsStartX + CGFloat(idx) * (btnSide + btnGap)
            btn.setRestingFrame(CGRect(x: x, y: (ubH - btnSide) * 0.5, width: btnSide, height: btnSide))
        }

        let grabW: CGFloat = 46
        let idealGrabX = (w - grabW) * 0.5
        let clampedGrabX = min(idealGrabX, max(12, buttonsStartX - grabW - 10))
        upperGrabber.frame = CGRect(x: clampedGrabX, y: (ubH - 5) * 0.5, width: grabW, height: 5)

        zoomArea.frame = CGRect(x: 0, y: ubH, width: w, height: max(1, zoomAreaHeight))
        committedImageView.frame = zoomArea.bounds
        liveOverlay.frame = zoomArea.bounds
        if isBluePreviewVisible {
            layoutBluePreview()
        }

        drawShapeOverlay.frame = zoomArea.bounds
        let cardW = min(max(220, w - 36), 440)
        let labelH = ceil(drawShapeLabel.sizeThatFits(CGSize(width: cardW - 32, height: 120)).height)
        let cardH = labelH + 28
        drawShapeCard.frame = CGRect(x: (w - cardW) * 0.5,
                                     y: (zoomArea.bounds.height - cardH) * 0.5,
                                     width: cardW, height: cardH)
        drawShapeLabel.frame = drawShapeCard.bounds.insetBy(dx: 16, dy: 12)

        let lowerY = ubH + zoomAreaHeight
        lowerBar.frame = CGRect(x: 0, y: lowerY, width: w, height: lbH)
        lowerTopDivider.frame = CGRect(x: 0, y: 0, width: w, height: 0.8)
        lowerGrabber.frame = CGRect(x: (w - grabW) * 0.5, y: (lbH - 5) * 0.5, width: grabW, height: 5)

        let palmY = lowerY + lbH
        palmRestView.frame = CGRect(x: 0, y: palmY, width: w, height: max(0, bounds.height - palmY))
    }

    // MARK: - Button Actions

    @objc private func leftTapped() { onShiftLeft?(leftButton, leftButton.wasPressedByPencil) }
    @objc private func rightTapped() { onShiftRight?(rightButton, rightButton.wasPressedByPencil) }
    @objc private func enterTapped() { onReturnLine?(enterButton, enterButton.wasPressedByPencil) }
    @objc private func closeTapped() { onClose?(closeButton, closeButton.wasPressedByPencil) }
    @objc private func moreTapped() { onMore?(moreButton, moreButton.wasPressedByPencil) }
    @objc private func dismissBluePreviewTapped() {
        onDismissBluePreview?(bluePreviewCloseButton, bluePreviewCloseButton.wasPressedByPencil)
    }

    // MARK: - Upper Bar & Lower Bar Resizing

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === upperBarDrag {
            let loc = gestureRecognizer.location(in: upperBar)
            for btn in [leftButton, rightButton, enterButton, closeButton, moreButton] {
                if btn.frame.insetBy(dx: -4, dy: -4).contains(loc) { return false }
            }
            return true
        }
        if gestureRecognizer === zoomPan || gestureRecognizer === zoomPinch {
            return !showsDrawShapeNotice
        }
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        if (gestureRecognizer === zoomPan && otherGestureRecognizer === zoomPinch) ||
           (gestureRecognizer === zoomPinch && otherGestureRecognizer === zoomPan) {
            return true
        }
        return false
    }

    @objc private func handleUpperBarDrag(_ pan: UIPanGestureRecognizer) {
        let dy = pan.translation(in: superview ?? self).y
        switch pan.state {
        case .began:
            dragStartZoomH = zoomAreaHeight
            dragStartPalmH = palmRestHeight
        case .changed:
            // Dragging UP (dy < 0) increases totalHeight; dragging DOWN (dy > 0) decreases totalHeight.
            let maxTotal = maxTotalHeightProvider?() ?? 560
            let minTotal = Self.upperBarHeight + Self.minZoomAreaHeight + Self.lowerBarHeight
            let startTotal = Self.upperBarHeight + dragStartZoomH + Self.lowerBarHeight + dragStartPalmH
            let desiredTotal = max(minTotal, min(maxTotal, startTotal - dy))
            let delta = desiredTotal - startTotal
            // Move Upper Bar + Zoom Area + Lower Bar together first (adjusting palmRestHeight).
            // Once palmRestHeight hits 0 (Lower Bar reaches bottom of screen), Lower Bar stays
            // pinned at bottom and Zoom Area shrinks down to minZoomAreaHeight!
            var newPalm = dragStartPalmH + delta
            var newZoom = dragStartZoomH
            if newPalm < 0 {
                newZoom = max(Self.minZoomAreaHeight, dragStartZoomH + newPalm)
                newPalm = 0
            }
            let maxZoom = max(Self.minZoomAreaHeight, maxTotal - Self.upperBarHeight - Self.lowerBarHeight - newPalm)
            newZoom = min(newZoom, maxZoom)
            zoomAreaHeight = newZoom
            palmRestHeight = newPalm
            onHeightChanged?(false)
        default:
            break
        }
    }

    @objc private func handleLowerBarDrag(_ pan: UIPanGestureRecognizer) {
        let dy = pan.translation(in: superview ?? self).y
        switch pan.state {
        case .began:
            dragStartZoomH = zoomAreaHeight
            dragStartPalmH = palmRestHeight
        case .changed:
            // Upper Bar stays fixed at its current Y; Lower Bar slides between bottom screen edge
            // (palmRestHeight = 0) and the minimum Zoom Area height!
            let fixedSum = dragStartZoomH + dragStartPalmH
            let maxPalm = max(0, fixedSum - Self.minZoomAreaHeight)
            let newPalm = max(0, min(maxPalm, dragStartPalmH - dy))
            let newZoom = max(Self.minZoomAreaHeight, fixedSum - newPalm)
            palmRestHeight = newPalm
            zoomAreaHeight = newZoom
            onHeightChanged?(true)
        default:
            break
        }
    }

    // MARK: - Finger Pan & Pinch Inside Zoom Area

    @objc private func handleZoomPan(_ pan: UIPanGestureRecognizer) {
        let loc = pan.location(in: zoomArea)
        switch pan.state {
        case .began:
            lastZoomPanPt = loc
        case .changed:
            let delta = CGPoint(x: loc.x - lastZoomPanPt.x, y: loc.y - lastZoomPanPt.y)
            lastZoomPanPt = loc
            onZoomAreaPanDelta?(delta)
        case .ended, .cancelled, .failed:
            onZoomAreaGestureEnded?()
        default: break
        }
    }

    @objc private func handleZoomPinch(_ pinch: UIPinchGestureRecognizer) {
        let anchor = pinch.location(in: zoomArea)
        switch pinch.state {
        case .began:
            lastZoomPinchScale = pinch.scale
        case .changed:
            let current = max(0.05, pinch.scale)
            let rel = current / max(0.05, lastZoomPinchScale)
            lastZoomPinchScale = current
            onZoomAreaPinch?(rel, anchor)
        case .ended, .cancelled, .failed:
            lastZoomPinchScale = 1.0
            onZoomAreaGestureEnded?()
        default: break
        }
    }

    @objc private func handleZoomHover(_ hover: UIHoverGestureRecognizer) {
        let loc = hover.location(in: zoomArea)
        let active = (hover.state == .began || hover.state == .changed) &&
            zoomArea.bounds.contains(loc) && !showsDrawShapeNotice
        onPencilHoverInZoomArea?(loc, active)
    }

    // MARK: - Apple Pencil Drawing Directly Inside Zoom Area (Palm Rest Absorbs Everything)

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches where touch.type == .pencil {
            let locInZoom = touch.location(in: zoomArea)
            guard !showsDrawShapeNotice, zoomArea.bounds.contains(locInZoom) else { continue }
            // Do not intercept taps on the blue preview's own close button.
            if isBluePreviewVisible {
                let locInBlue = touch.location(in: bluePreviewContainer)
                if bluePreviewCloseButton.frame.insetBy(dx: -6, dy: -6).contains(locInBlue) {
                    continue
                }
            }
            activePencilTouch = touch
            let inBlue = isBluePreviewVisible && bluePreviewContainer.frame.contains(locInZoom)
            onPencilBeganInZoomArea?(touch, locInZoom, inBlue)
            return
        }
        // Absorb all non-pencil touches (e.g. palm resting on palmRestView or empty zoomArea)
        // so taps in the Zoom Area never select objects or leak to the canvas behind.
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let active = activePencilTouch, touches.contains(active) else { return }
        let loc = active.preciseLocation(in: zoomArea)
        onPencilMovedInZoomArea?(active, event, loc)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let active = activePencilTouch, touches.contains(active) else { return }
        let loc = active.preciseLocation(in: zoomArea)
        activePencilTouch = nil
        onPencilEndedInZoomArea?(active, loc)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let active = activePencilTouch, touches.contains(active) else { return }
        activePencilTouch = nil
        onPencilCancelledInZoomArea?(active)
    }
}

// MARK: - Zoom View Options Popover (`…` Button on Upper Bar)

final class ZoomMorePopoverViewController: UIViewController, BubbleHostedPanel {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onResetMarginLine: (() -> Void)?
    var onRecenterZoom: (() -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?

    private let resetMarginButton = AccessoryButton(frame: .zero)
    private let recenterButton = AccessoryButton(frame: .zero)
    private let divider = UIView()

    override init(nibName: String?, bundle: Bundle?) {
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 244, height: 102)
    }
    required init?(coder: NSCoder) { fatalError("Use init()") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        configureRow(resetMarginButton, title: "Rücksprunglinie zurücksetzen",
                     symbol: "arrow.left.to.line", action: #selector(resetMarginTapped))
        configureRow(recenterButton, title: "Zoomansicht zentrieren",
                     symbol: "scope", action: #selector(recenterTapped))
        divider.backgroundColor = AppTheme.border
        view.addSubview(divider)
    }

    private func configureRow(_ btn: AccessoryButton, title: String, symbol: String, action: Selector) {
        var cfg = UIButton.Configuration.plain()
        cfg.title = title
        cfg.image = UIImage(systemName: symbol,
                            withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold))
        cfg.imagePadding = 10
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14)
        cfg.baseForegroundColor = AppTheme.ink
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = AppTheme.futuraDemi(14)
            return out
        }
        btn.configuration = cfg
        btn.contentHorizontalAlignment = .left
        btn.restingColor = .clear
        btn.hoverSurfaceColor = AppTheme.hover
        btn.pressedSurfaceColor = AppTheme.pressed
        btn.layer.cornerRadius = 10
        btn.addTarget(self, action: action, for: .touchUpInside)
        view.addSubview(btn)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        resetMarginButton.frame = CGRect(x: 6, y: 8, width: max(100, w - 12), height: 40)
        divider.frame = CGRect(x: 14, y: 50.5, width: max(60, w - 28), height: 0.5)
        recenterButton.frame = CGRect(x: 6, y: 54, width: max(100, w - 12), height: 40)
    }

    @objc private func resetMarginTapped() {
        onInteraction?(resetMarginButton, resetMarginButton.wasPressedByPencil)
        onResetMarginLine?()
        onBubbleDismiss?()
    }

    @objc private func recenterTapped() {
        onInteraction?(recenterButton, recenterButton.wasPressedByPencil)
        onRecenterZoom?()
        onBubbleDismiss?()
    }
}
