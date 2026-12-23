import UIKit

enum SqueezeTool: String, CaseIterable, Equatable {
    case lasso
    case mainPen
    case highlighter
    case pencil
    case tape
    case drawShape
    case eraser
    case text
    case stickers
    case images
    case forms
    case note
    case laser
    case zoomView
    case ruler
    case table
    case timer

    var accessibilityTitle: String {
        switch self {
        case .lasso: return "Lasso"
        case .mainPen: return "Hauptstift"
        case .highlighter: return "Textmarker"
        case .pencil: return "Buntstift"
        case .tape: return "Tape"
        case .drawShape: return "Draw Shape"
        case .eraser: return "Radierer"
        case .text: return "Text"
        case .stickers: return "Objekte"
        case .images: return "Bilder"
        case .forms: return "Formen"
        case .note: return "Notizzettel"
        case .laser: return "Laser Pointer"
        case .zoomView: return "Zoomansicht"
        case .ruler: return "Lineal"
        case .table: return "Tabelle"
        case .timer: return "Zeitmesser"
        }
    }

    /// BlattwerkArtwork base name used by the „Werkzeuge anpassen“ list rows.
    var assetName: String {
        switch self {
        case .lasso: return "BWLasso"
        case .mainPen: return "BWBallpoint"
        case .highlighter: return "BWHighlighter"
        case .pencil: return "BWPencil"
        case .tape: return "BWTape"
        case .drawShape: return "BWDrawShape"
        case .eraser: return "BWEraser"
        case .text: return "BWText"
        case .stickers: return "BWSticker"
        case .images: return "BWImages"
        case .forms: return "BWFormsTool"
        case .note: return "BWNote"
        case .laser: return "BWLaser"
        case .zoomView: return "B09ZoomView"
        case .ruler: return "G12Ruler"
        case .table: return "B01Table"
        case .timer: return "G12Timer"
        }
    }
}

private class RadialCircleButton: UIControl {
    enum ArtworkStyle {
        case undo
        case blitz
        case move
        case thicknessTrigger
        case tool(String)
        case zoomView
        case timer
        case ruler
        case formsSubTool(FormsSubTool, isTrigger: Bool)
        case laserMode(Bool)
        case thicknessOption(UIImage?)
        case colorSwatch(hex: String, roundedSquare: Bool, showsCheckmark: Bool)
    }

    private let scaleContainer = UIView()
    private let bgCircle = UIView()
    private let iconView = UIImageView()
    private let swatchView = UIView()
    private let checkView = UIImageView()
    private var hovered = false
    private(set) var wasPressedByPencil = false

    var artworkStyle: ArtworkStyle = .undo {
        didSet { refreshArtwork() }
    }
    var iconSize: CGFloat = 24 {
        didSet { setNeedsLayout() }
    }
    var swatchSize: CGFloat = 25 {
        didSet { setNeedsLayout() }
    }
    /// Used by hover triggers (Blitz, Thickness, Move) to indicate active/open outer bar.
    var isActionActive = false {
        didSet {
            guard isActionActive != oldValue else { return }
            refreshArtwork()
            applyVisualState(animated: true)
        }
    }
    /// Used by tool/mode buttons to display the Blattwerk green selected circle.
    var isToolSelected = false {
        didSet {
            guard isToolSelected != oldValue else { return }
            refreshArtwork()
            applyVisualState(animated: true)
        }
    }
    /// Used by circular thickness buttons in the Thickness outer bar (matches Bar 3 `.systemGray4`).
    var isGraySelected = false {
        didSet {
            guard isGraySelected != oldValue else { return }
            applyVisualState(animated: true)
        }
    }
    /// V96 (#8): Optional horizontal mirror (used when dragging Undo button right into Redo scrub).
    var isMirroredIcon = false {
        didSet {
            guard isMirroredIcon != oldValue else { return }
            iconView.transform = isMirroredIcon ? CGAffineTransform(scaleX: -1, y: 1) : .identity
        }
    }
    /// V96 (#8): Highlight active scrub knob brightly even if Undo alone had 0 steps (Redo active).
    var isScrubbingActive = false {
        didSet {
            guard isScrubbingActive != oldValue else { return }
            refreshArtwork()
            applyVisualState(animated: true)
        }
    }
    /// Used by Undo to dim cleanly when there is nothing to undo.
    var isActionAvailable = true {
        didSet {
            guard isActionAvailable != oldValue else { return }
            applyVisualState(animated: true)
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        clipsToBounds = false

        scaleContainer.backgroundColor = .clear
        scaleContainer.isUserInteractionEnabled = false
        addSubview(scaleContainer)

        bgCircle.isUserInteractionEnabled = false
        bgCircle.backgroundColor = .clear
        scaleContainer.addSubview(bgCircle)

        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        scaleContainer.addSubview(iconView)

        swatchView.isUserInteractionEnabled = false
        swatchView.isHidden = true
        swatchView.layer.borderWidth = 0.8
        swatchView.layer.shadowColor = UIColor.black.cgColor
        swatchView.layer.shadowOffset = CGSize(width: 0, height: 0.5)
        swatchView.layer.shadowOpacity = 0.14
        swatchView.layer.shadowRadius = 1.5
        scaleContainer.addSubview(swatchView)

        checkView.image = UIImage(
            systemName: "checkmark",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .bold))
        checkView.contentMode = .scaleAspectFit
        checkView.isUserInteractionEnabled = false
        checkView.isHidden = true
        swatchView.addSubview(checkView)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
            (btn: Self, _: UITraitCollection) in
            btn.refreshArtwork()
            btn.applyVisualState(animated: false)
        }
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        scaleContainer.bounds = bounds
        scaleContainer.center = CGPoint(x: bounds.midX, y: bounds.midY)
        bgCircle.frame = scaleContainer.bounds
        bgCircle.layer.cornerRadius = min(bounds.width, bounds.height) * 0.5
        iconView.frame = CGRect(x: (bounds.width - iconSize) * 0.5,
                                y: (bounds.height - iconSize) * 0.5,
                                width: iconSize, height: iconSize)
        swatchView.frame = CGRect(x: (bounds.width - swatchSize) * 0.5,
                                  y: (bounds.height - swatchSize) * 0.5,
                                  width: swatchSize, height: swatchSize)
        if case .colorSwatch(_, let roundedSquare, _) = artworkStyle {
            swatchView.layer.cornerRadius = roundedSquare ? 6.5 : swatchSize * 0.5
        }
        let checkSide: CGFloat = min(14, swatchSize * 0.58)
        checkView.frame = CGRect(x: (swatchSize - checkSide) * 0.5,
                                 y: (swatchSize - checkSide) * 0.5,
                                 width: checkSide, height: checkSide)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        wasPressedByPencil = touches.contains { $0.type == .pencil }
        super.touchesBegan(touches, with: event)
    }

    func setPencilHovered(_ active: Bool) {
        let effective = active && isActionAvailable
        guard hovered != effective else { return }
        hovered = effective
        refreshArtwork()
        applyVisualState(animated: true)
    }

    func resetVisualState() {
        hovered = false
        isActionActive = false
        isGraySelected = false
        isMirroredIcon = false
        isScrubbingActive = false
        isHighlighted = false
        scaleContainer.layer.removeAllAnimations()
        bgCircle.layer.removeAllAnimations()
        scaleContainer.transform = .identity
        iconView.transform = .identity
        refreshArtwork()
        applyVisualState(animated: false)
    }

    private static func isLightColor(_ color: UIColor) -> Bool {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard color.getRed(&r, green: &g, blue: &b, alpha: &a) else { return false }
        return (0.299 * r + 0.587 * g + 0.114 * b) > 0.58
    }

    func refreshArtwork() {
        let dark = traitCollection.userInterfaceStyle == .dark
        switch artworkStyle {
        case .undo:
            iconView.isHidden = false
            swatchView.isHidden = true
            // V98 (#8): Keep the Undo icon in white while actively scrubbing on the dark-gray knob.
            let useWhite = dark || isScrubbingActive
            iconView.image = BlattwerkArtwork.fixed(
                useWhite ? "B06UndoThickWhite" : "B06UndoThickBlack",
                traits: traitCollection)
        case .blitz:
            iconView.isHidden = false
            swatchView.isHidden = true
            iconView.image = BlattwerkArtwork.image(
                "B04Blitz",
                selected: hovered || isActionActive,
                traits: traitCollection)
        case .move:
            iconView.isHidden = false
            swatchView.isHidden = true
            iconView.image = BlattwerkArtwork.image(
                "B03Move",
                selected: hovered || isActionActive,
                traits: traitCollection)
        case .thicknessTrigger:
            iconView.isHidden = false
            swatchView.isHidden = true
            if hovered || isActionActive {
                iconView.image = BlattwerkArtwork.fixed("B05Thickness", traits: traitCollection)
            } else {
                iconView.image = BlattwerkArtwork.fixed(
                    dark ? "B07ThicknessWhite" : "B07ThicknessBlack",
                    traits: traitCollection)
            }
        case .tool(let base):
            iconView.isHidden = false
            swatchView.isHidden = true
            iconView.image = BlattwerkArtwork.image(
                base,
                selected: isToolSelected,
                traits: traitCollection)
        case .zoomView:
            iconView.isHidden = false
            swatchView.isHidden = true
            if isToolSelected {
                iconView.image = BlattwerkArtwork.fixed("B09ZoomViewWhite", traits: traitCollection)
            } else {
                iconView.image = BlattwerkArtwork.fixed(
                    dark ? "B09ZoomViewWhite" : "B09ZoomViewBlack",
                    traits: traitCollection)
            }
        case .timer:
            iconView.isHidden = false
            swatchView.isHidden = true
            // V101 (#8): Use colored icon `g12-stoppuhr-farbe.png` when active!
            if isToolSelected {
                iconView.image = BlattwerkArtwork.fixed("G12TimerColor", traits: traitCollection)
            } else {
                iconView.image = BlattwerkArtwork.fixed(
                    dark ? "G12TimerWhite" : "G12TimerBlack",
                    traits: traitCollection)
            }
        case .ruler:
            iconView.isHidden = false
            swatchView.isHidden = true
            // V101 (#13): Use colored icon `g12-lineal-farbe.png` when active!
            if isToolSelected {
                iconView.image = BlattwerkArtwork.fixed("G12RulerColor", traits: traitCollection)
            } else {
                iconView.image = BlattwerkArtwork.fixed(
                    dark ? "G12RulerWhite" : "G12RulerBlack",
                    traits: traitCollection)
            }
        case .formsSubTool(let subTool, let isTrigger):
            iconView.isHidden = false
            swatchView.isHidden = true
            if let base = subTool.blattwerkBase {
                // V102 (#1): On the right sub-mode trigger button, render the first 3 modes
                // colored whenever hovering OR while the Forms outer bar is open.
                let showColored = isTrigger ? (hovered || isActionActive) : isToolSelected
                iconView.image = BlattwerkArtwork.image(
                    base,
                    selected: showColored,
                    traits: traitCollection)
            } else {
                iconView.image = FormsDockView.shapeVectorIcon(
                    for: subTool,
                    selected: isTrigger ? false : isToolSelected,
                    traits: traitCollection)
            }
        case .laserMode(let isPoint):
            iconView.isHidden = false
            swatchView.isHidden = true
            iconView.image = LaserTypeArtwork.image(point: isPoint)
        case .thicknessOption(let image):
            iconView.isHidden = false
            swatchView.isHidden = true
            iconView.image = image
        case .colorSwatch(let hex, let roundedSquare, let showsCheckmark):
            iconView.isHidden = true
            swatchView.isHidden = false
            let color = PenPalette.color(hex)
            swatchView.backgroundColor = color
            swatchView.layer.cornerRadius = roundedSquare ? 6.5 : swatchSize * 0.5
            swatchView.layer.borderColor = (dark
                ? UIColor.white.withAlphaComponent(0.28)
                : UIColor.black.withAlphaComponent(0.22)).cgColor
            checkView.isHidden = !showsCheckmark
            checkView.tintColor = Self.isLightColor(color) ? .black : .white
        }
    }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            applyVisualState(animated: true)
        }
    }

    private func targetBackgroundColor() -> UIColor {
        let dark = traitCollection.userInterfaceStyle == .dark
        if isScrubbingActive {
            // V98 (#8): Dark gray scrubbing knob (never green).
            return dark ? UIColor(white: 0.34, alpha: 0.94)
                        : UIColor(white: 0.28, alpha: 0.90)
        }
        if isToolSelected {
            if isHighlighted {
                return UIColor(red: 0.28, green: 0.50, blue: 0.32, alpha: 1)
            }
            return AppTheme.penSelection
        }
        if isGraySelected {
            if isHighlighted {
                return UIColor.systemGray3
            }
            return UIColor.systemGray4
        }
        guard isActionAvailable else { return .clear }
        if isHighlighted {
            return dark ? UIColor.white.withAlphaComponent(0.28)
                        : UIColor(white: 0.0, alpha: 0.19)
        }
        if hovered || isActionActive {
            return dark ? UIColor.white.withAlphaComponent(0.15)
                        : UIColor(white: 0.0, alpha: 0.09)
        }
        return .clear
    }

    private func targetScale() -> CGFloat {
        // V95: Buttons must NOT grow on hover; keep ONLY the press-shrink animation.
        if isScrubbingActive { return 0.94 }
        guard isActionAvailable else { return 1.0 }
        if isHighlighted { return 0.85 }
        return 1.0
    }

    private func applyVisualState(animated: Bool) {
        let targetBg = targetBackgroundColor()
        let scale = targetScale()
        let targetTransform = CGAffineTransform(scaleX: scale, y: scale)
        let targetContentAlpha: CGFloat = (isActionAvailable || isScrubbingActive) ? 1.0 : 0.32

        if animated && window != nil {
            let duration: TimeInterval = isHighlighted ? 0.10 : 0.16
            UIView.animate(withDuration: duration, delay: 0,
                           options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState]) {
                self.bgCircle.backgroundColor = targetBg
                self.scaleContainer.transform = targetTransform
                self.iconView.alpha = targetContentAlpha
                self.swatchView.alpha = targetContentAlpha
            }
        } else {
            scaleContainer.layer.removeAllAnimations()
            bgCircle.layer.removeAllAnimations()
            bgCircle.backgroundColor = targetBg
            scaleContainer.transform = targetTransform
            iconView.alpha = targetContentAlpha
            swatchView.alpha = targetContentAlpha
        }
    }
}

/// V95 Blitz outer-bar Move button ("Verschieben"):
/// - Normal tap OR press-and-hold without dragging -> requests the red warning bubble.
/// - Press-and-drag (>= 6 pt) -> hides the Squeeze Bar and pans the paper faster than drag,
///   then restores the Squeeze Bar with the Move button positioned under the release point.
private final class RadialMoveCircleButton: RadialCircleButton {
    var onRequestHint: ((UIView) -> Void)?
    var onDragBegan: ((CGPoint) -> Void)?
    var onDragChanged: ((CGPoint, CGPoint) -> Void)?
    var onDragEnded: ((CGPoint) -> Void)?
    var onDragCancelled: (() -> Void)?

    private var activeTouch: UITouch?
    private var startWindowPoint: CGPoint = .zero
    private var lastWindowPoint: CGPoint = .zero
    private var hasStartedDragging = false
    private var didEmitHoldHint = false
    private var holdHintTimer: Timer?

    func cancelInteraction() {
        holdHintTimer?.invalidate()
        holdHintTimer = nil
        activeTouch = nil
        hasStartedDragging = false
        didEmitHoldHint = false
        isHighlighted = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        guard activeTouch == nil, let touch = touches.first else { return }
        activeTouch = touch
        let winPt = touch.location(in: window)
        startWindowPoint = winPt
        lastWindowPoint = winPt
        hasStartedDragging = false
        didEmitHoldHint = false
        isHighlighted = true

        holdHintTimer?.invalidate()
        holdHintTimer = Timer.scheduledTimer(withTimeInterval: 0.42, repeats: false) { [weak self] _ in
            guard let self, self.activeTouch != nil, !self.hasStartedDragging else { return }
            self.didEmitHoldHint = true
            self.onRequestHint?(self)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = activeTouch, touches.contains(touch) else { return }
        let winPt = touch.location(in: window)
        if !hasStartedDragging {
            if hypot(winPt.x - startWindowPoint.x, winPt.y - startWindowPoint.y) >= 6.0 {
                holdHintTimer?.invalidate()
                holdHintTimer = nil
                hasStartedDragging = true
                lastWindowPoint = winPt
                onDragBegan?(winPt)
            }
            return
        }
        let delta = CGPoint(x: winPt.x - lastWindowPoint.x, y: winPt.y - lastWindowPoint.y)
        lastWindowPoint = winPt
        if delta.x != 0 || delta.y != 0 {
            onDragChanged?(delta, winPt)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = activeTouch, touches.contains(touch) else {
            super.touchesEnded(touches, with: event)
            return
        }
        let winPt = touch.location(in: window)
        let wasDragging = hasStartedDragging
        let emittedHint = didEmitHoldHint
        holdHintTimer?.invalidate()
        holdHintTimer = nil
        activeTouch = nil
        hasStartedDragging = false
        didEmitHoldHint = false
        isHighlighted = false
        super.touchesCancelled(touches, with: event)

        if wasDragging {
            onDragEnded?(winPt)
        } else if !emittedHint {
            onRequestHint?(self)
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = activeTouch, touches.contains(touch) else {
            super.touchesCancelled(touches, with: event)
            return
        }
        let wasDragging = hasStartedDragging
        cancelInteraction()
        super.touchesCancelled(touches, with: event)
        if wasDragging {
            onDragCancelled?()
        }
    }
}

/// V96 (#8): Reliable direct-touch Undo button in the Squeeze Bar:
/// - Single tap -> normal 1-step Undo (if available).
/// - Press-and-hold without dragging -> does nothing initially.
/// - Press-and-drag left or right (>= 7 pt) -> delegates circular Undo/Redo timeline scrub.
private final class RadialUndoScrubButton: RadialCircleButton {
    var onTap: ((Bool) -> Void)?
    var onScrubMove: ((CGPoint, CGPoint, Bool) -> Void)? // (startInSuperview, currentInSuperview, wasPencil)
    var onScrubEnd: ((Bool) -> Void)?                    // cancelled

    private var activeTouch: UITouch?
    private var startInSuperview: CGPoint = .zero
    private var hasDragged = false

    func cancelInteraction() {
        activeTouch = nil
        hasDragged = false
        isHighlighted = false
        isScrubbingActive = false
        isMirroredIcon = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        guard activeTouch == nil, let touch = touches.first, let host = superview else { return }
        activeTouch = touch
        startInSuperview = touch.location(in: host)
        hasDragged = false
        isHighlighted = true
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = activeTouch, touches.contains(touch), let host = superview else { return }
        let current = touch.location(in: host)
        if !hasDragged {
            guard hypot(current.x - startInSuperview.x, current.y - startInSuperview.y) >= 7.0 else {
                return
            }
            hasDragged = true
        }
        onScrubMove?(startInSuperview, current, wasPressedByPencil)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = activeTouch, touches.contains(touch) else {
            super.touchesEnded(touches, with: event)
            return
        }
        let dragged = hasDragged
        let pencil = wasPressedByPencil
        activeTouch = nil
        hasDragged = false
        isHighlighted = false
        super.touchesCancelled(touches, with: event)
        if dragged {
            onScrubEnd?(false)
        } else {
            onTap?(pencil)
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = activeTouch, touches.contains(touch) else {
            super.touchesCancelled(touches, with: event)
            return
        }
        let dragged = hasDragged
        activeTouch = nil
        hasDragged = false
        isHighlighted = false
        super.touchesCancelled(touches, with: event)
        if dragged {
            onScrubEnd?(true)
        }
    }
}

/// Renders the normal inner Squeeze Bar base arc fill + Undo/Blitz divider so it can fade
/// atomically with `normalChromeContainer` during circular Undo/Redo scrubbing.
private final class RadialInnerSurfaceView: UIView {
    struct Spec {
        let barPath: UIBezierPath
        let center: CGPoint
        let inner: CGFloat
        let outer: CGFloat
        let dividerAngle: CGFloat
    }

    var spec: Spec? { didSet { setNeedsDisplay() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
            (view: Self, _: UITraitCollection) in
            view.setNeedsDisplay()
        }
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), let spec else { return }
        ctx.addPath(spec.barPath.cgPath)
        ctx.setFillColor(AppTheme.surface.cgColor)
        ctx.fillPath()

        let divInner = spec.inner + 10
        let divOuter = spec.outer - 10
        let dCos = cos(spec.dividerAngle), dSin = sin(spec.dividerAngle)
        ctx.saveGState()
        ctx.setStrokeColor(AppTheme.border.cgColor)
        ctx.setLineWidth(1.0)
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: spec.center.x + divInner * dCos,
                             y: spec.center.y + divInner * dSin))
        ctx.addLine(to: CGPoint(x: spec.center.x + divOuter * dCos,
                                y: spec.center.y + divOuter * dSin))
        ctx.strokePath()
        ctx.restoreGState()
    }
}

/// V97 (#12): Bidirectional circular Undo/Redo timeline scrub rail with centered radial
/// divider lines matching the Undo–Blitz divider (no green fill, 1:1 tracking, button fits
/// cleanly in each slot between dividers, opens simultaneously for Undo & Redo).
private final class RadialHistoryScrubView: UIView {
    struct Spec {
        let center: CGPoint
        let radius: CGFloat
        let inner: CGFloat
        let outer: CGFloat
        let startAngle: CGFloat
        let redoSign: CGFloat
        let anglePerStep: CGFloat
        let isFullCircle: Bool
        let fullCircleSlots: Int
        let undoDisplayedSteps: Int
        let redoDisplayedSteps: Int
        let maxUndoReachable: Int
        let maxRedoReachable: Int
        let currentStepFloat: CGFloat
        let partialPath: UIBezierPath?
    }

    var spec: Spec? { didSet { setNeedsDisplay() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
            (view: Self, _: UITraitCollection) in
            view.setNeedsDisplay()
        }
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), let spec else { return }
        let dark = traitCollection.userInterfaceStyle == .dark
        let borderTint: UIColor = dark
            ? UIColor.white.withAlphaComponent(0.28)
            : UIColor(white: 0.75, alpha: 0.90)

        // 1. Base circular ring or partial rounded arc surface (no green progress fill)
        ctx.saveGState()
        if spec.isFullCircle {
            let ring = UIBezierPath(
                arcCenter: spec.center, radius: spec.outer,
                startAngle: 0, endAngle: .pi * 2, clockwise: true)
            ring.append(UIBezierPath(
                arcCenter: spec.center, radius: spec.inner,
                startAngle: 0, endAngle: .pi * 2, clockwise: false))
            ring.usesEvenOddFillRule = true
            ctx.addPath(ring.cgPath)
            ctx.setFillColor(AppTheme.surface.cgColor)
            ctx.fillPath(using: .evenOdd)
        } else if let path = spec.partialPath {
            ctx.addPath(path.cgPath)
            ctx.setFillColor(AppTheme.surface.cgColor)
            ctx.fillPath()
        }

        // 2. Centered radial step divider lines identical to the Undo–Blitz divider.
        // Dividers sit at half-step midpoints (k + 0.5) * anglePerStep so the Undo button
        // fits cleanly in the space between each pair of dividers.
        // V99 (#2): When approaching an Undo or Redo limit on the full circular track,
        // the FIRST divider behind the limit becomes completely transparent (alpha = 0)
        // and dividers further behind gradually fade back to full visibility.
        let divInner = spec.inner + 10
        let divOuter = spec.outer - 10
        let baseBorderColor = AppTheme.border.resolvedColor(with: traitCollection)
        var baseR: CGFloat = 0.5, baseG: CGFloat = 0.5, baseB: CGFloat = 0.5, baseA: CGFloat = 1
        baseBorderColor.getRed(&baseR, green: &baseG, blue: &baseB, alpha: &baseA)
        ctx.setLineWidth(1.0)
        ctx.setLineCap(.round)
        if spec.isFullCircle {
            let count = max(1, spec.fullCircleSlots)
            let undoLimit = -CGFloat(spec.maxUndoReachable)
            let redoLimit = CGFloat(spec.maxRedoReachable)
            // V100 (#1): Extend the behind-limit divider fade further back so reaching
            // the max step makes the terminal divider completely transparent and smoothly
            // fades the subsequent dividers further behind it.
            let fadeRange: CGFloat = 5.0
            let distUndo = max(0, spec.currentStepFloat - undoLimit)
            let distRedo = max(0, redoLimit - spec.currentStepFloat)
            let proxUndo = max(0, min(1, 1.0 - distUndo / fadeRange))
            let proxRedo = max(0, min(1, 1.0 - distRedo / fadeRange))

            // Modular index of the FIRST divider directly behind each limit:
            // Divider k lies at (k + 0.5); first behind undoLimit is (undoLimit - 0.5) => k = -maxUndo - 1.
            // First behind redoLimit is (redoLimit + 0.5) => k = maxRedo.
            let firstBehindUndo = ((-spec.maxUndoReachable - 1) % count + count) % count
            let firstBehindRedo = ((spec.maxRedoReachable) % count + count) % count

            func behindAlpha(_ behind: Int) -> CGFloat {
                switch behind {
                case 0: return 0.0   // Divider right at/past the limit: completely transparent
                case 1: return 0.0   // 2nd behind limit: also transparent for clean open stop
                case 2: return 0.14  // 3rd behind limit: faintly re-emerging
                case 3: return 0.34  // 4th behind limit
                case 4: return 0.56  // 5th behind limit
                case 5: return 0.76  // 6th behind limit
                case 6: return 0.90  // 7th behind limit
                default: return 1.0
                }
            }

            for k in 0..<count {
                let behindUndo = ((firstBehindUndo - k) % count + count) % count
                let behindRedo = ((k - firstBehindRedo) % count + count) % count
                let alphaUndo = 1.0 - proxUndo * (1.0 - behindAlpha(behindUndo))
                let alphaRedo = 1.0 - proxRedo * (1.0 - behindAlpha(behindRedo))
                let factor = min(alphaUndo, alphaRedo)
                guard factor > 0.01 else { continue }
                let theta = spec.startAngle + spec.redoSign * (CGFloat(k) + 0.5) * spec.anglePerStep
                let c = cos(theta), s = sin(theta)
                ctx.setStrokeColor(UIColor(red: baseR, green: baseG, blue: baseB,
                                           alpha: baseA * factor).cgColor)
                ctx.move(to: CGPoint(x: spec.center.x + divInner * c,
                                     y: spec.center.y + divInner * s))
                ctx.addLine(to: CGPoint(x: spec.center.x + divOuter * c,
                                        y: spec.center.y + divOuter * s))
                ctx.strokePath()
            }
        } else {
            let minSlot = -spec.undoDisplayedSteps
            let maxSlot = spec.redoDisplayedSteps
            let undoLimit = -CGFloat(spec.maxUndoReachable)
            let redoLimit = CGFloat(spec.maxRedoReachable)
            let fadeRange: CGFloat = 4.0
            let proxUndo = spec.maxUndoReachable > 0
                ? max(0, min(1, 1.0 - max(0, spec.currentStepFloat - undoLimit) / fadeRange)) : 0
            let proxRedo = spec.maxRedoReachable > 0
                ? max(0, min(1, 1.0 - max(0, redoLimit - spec.currentStepFloat) / fadeRange)) : 0
            func edgeFade(_ distFromEnd: Int) -> CGFloat {
                switch distFromEnd {
                case 0: return 0.0
                case 1: return 0.25
                case 2: return 0.55
                case 3: return 0.82
                default: return 1.0
                }
            }
            if minSlot < maxSlot {
                for k in minSlot..<maxSlot {
                    let fromUndoEnd = k - minSlot
                    let fromRedoEnd = (maxSlot - 1) - k
                    let alphaUndo = 1.0 - proxUndo * (1.0 - edgeFade(fromUndoEnd))
                    let alphaRedo = 1.0 - proxRedo * (1.0 - edgeFade(fromRedoEnd))
                    let factor = min(alphaUndo, alphaRedo)
                    guard factor > 0.01 else { continue }
                    let theta = spec.startAngle + spec.redoSign * (CGFloat(k) + 0.5) * spec.anglePerStep
                    let c = cos(theta), s = sin(theta)
                    ctx.setStrokeColor(UIColor(red: baseR, green: baseG, blue: baseB,
                                               alpha: baseA * factor).cgColor)
                    ctx.move(to: CGPoint(x: spec.center.x + divInner * c,
                                         y: spec.center.y + divInner * s))
                    ctx.addLine(to: CGPoint(x: spec.center.x + divOuter * c,
                                            y: spec.center.y + divOuter * s))
                    ctx.strokePath()
                }
            }
        }
        ctx.restoreGState()

        // 3. Crisp outer & inner ring borders
        ctx.saveGState()
        ctx.setStrokeColor(borderTint.cgColor)
        ctx.setLineWidth(0.65)
        if spec.isFullCircle {
            ctx.addArc(center: spec.center, radius: spec.outer,
                       startAngle: 0, endAngle: .pi * 2, clockwise: false)
            ctx.strokePath()
            ctx.addArc(center: spec.center, radius: spec.inner,
                       startAngle: 0, endAngle: .pi * 2, clockwise: false)
            ctx.strokePath()
        } else if let path = spec.partialPath {
            ctx.addPath(path.cgPath)
            ctx.strokePath()
        }
        ctx.restoreGState()
    }
}

private final class SecondaryRadialArcView: UIView {
    struct EdgeShadowSpec {
        let center: CGPoint
        let radius: CGFloat
        let leadingAngle: CGFloat
        let trailingAngle: CGFloat
        let stepSign: CGFloat
        let showLeading: Bool
        let showTrailing: Bool
    }

    var arcPath: UIBezierPath? { didSet { setNeedsDisplay() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
            (view: Self, _: UITraitCollection) in
            view.setNeedsDisplay()
        }
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), let path = arcPath else { return }
        ctx.addPath(path.cgPath)
        ctx.setFillColor(AppTheme.surface.cgColor)
        ctx.fillPath()
    }
}

/// Top overlay for the outer bar: renders subtle edge scroll shadows (when >3 colors are
/// scrollable) and the crisp outer-bar outline ABOVE scrolled outer color swatches.
private final class SecondaryRadialOutlineOverlayView: UIView {
    var arcPath: UIBezierPath? { didSet { setNeedsDisplay() } }
    var edgeShadowSpec: SecondaryRadialArcView.EdgeShadowSpec? { didSet { setNeedsDisplay() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
            (view: Self, _: UITraitCollection) in
            view.setNeedsDisplay()
        }
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), let path = arcPath else { return }
        let dark = traitCollection.userInterfaceStyle == .dark

        if let shadow = edgeShadowSpec, (shadow.showLeading || shadow.showTrailing) {
            // V99 (#1): In iPad Dark Mode, scroll bar edge shadows render white so they read cleanly on dark surfaces.
            let edgeColor = dark
                ? UIColor(white: 1.0, alpha: 0.30).cgColor
                : UIColor(white: 0.45, alpha: 0.30).cgColor
            let midColor = dark
                ? UIColor(white: 1.0, alpha: 0.10).cgColor
                : UIColor(white: 0.45, alpha: 0.10).cgColor
            let clearColor = (dark ? UIColor.white : UIColor(white: 0.45, alpha: 1))
                .withAlphaComponent(0).cgColor
            if let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [edgeColor, midColor, clearColor] as CFArray,
                locations: [0.0, 0.45, 1.0]
            ) {
                ctx.saveGState()
                ctx.addPath(path.cgPath)
                ctx.clip()
                let shadowLength: CGFloat = 24
                if shadow.showLeading {
                    let mid = CGPoint(x: shadow.center.x + shadow.radius * cos(shadow.leadingAngle),
                                      y: shadow.center.y + shadow.radius * sin(shadow.leadingAngle))
                    let inward = CGPoint(x: -sin(shadow.leadingAngle) * shadow.stepSign,
                                         y: cos(shadow.leadingAngle) * shadow.stepSign)
                    ctx.drawLinearGradient(
                        gradient,
                        start: CGPoint(x: mid.x - inward.x * 2, y: mid.y - inward.y * 2),
                        end: CGPoint(x: mid.x + inward.x * shadowLength, y: mid.y + inward.y * shadowLength),
                        options: [.drawsBeforeStartLocation])
                }
                if shadow.showTrailing {
                    let mid = CGPoint(x: shadow.center.x + shadow.radius * cos(shadow.trailingAngle),
                                      y: shadow.center.y + shadow.radius * sin(shadow.trailingAngle))
                    let inward = CGPoint(x: sin(shadow.trailingAngle) * shadow.stepSign,
                                         y: -cos(shadow.trailingAngle) * shadow.stepSign)
                    ctx.drawLinearGradient(
                        gradient,
                        start: CGPoint(x: mid.x - inward.x * 2, y: mid.y - inward.y * 2),
                        end: CGPoint(x: mid.x + inward.x * shadowLength, y: mid.y + inward.y * shadowLength),
                        options: [.drawsBeforeStartLocation])
                }
                ctx.restoreGState()
            }
        }

        let borderTint: UIColor = dark
            ? UIColor.white.withAlphaComponent(0.24)
            : UIColor(white: 0.78, alpha: 0.85)
        ctx.addPath(path.cgPath)
        ctx.setStrokeColor(borderTint.cgColor)
        ctx.setLineWidth(0.65)
        ctx.strokePath()
    }
}

/// Top overlay for the inner Squeeze Bar: renders both inward-facing edge shadows
/// ABOVE the scrollable circular tool icons (always framing the scroll window even
/// when the right extension grows dynamically), followed by the crisp arc border.
private final class RadialShadowOverlayView: UIView {
    struct RenderSpec {
        let barPath: UIBezierPath
        let scrollWindowPath: UIBezierPath
        let center: CGPoint
        let radius: CGFloat
        let rightShadowAngle: CGFloat
        let secondShadowAngle: CGFloat
        let stepSign: CGFloat
    }

    var spec: RenderSpec? { didSet { setNeedsDisplay() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
            (view: Self, _: UITraitCollection) in
            view.setNeedsDisplay()
        }
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), let spec else { return }
        let dark = traitCollection.userInterfaceStyle == .dark

        // V99 (#1): In iPad Dark Mode, tool scroll bar shadows are white.
        let edgeColor = dark
            ? UIColor(white: 1.0, alpha: 0.36).cgColor
            : UIColor(white: 0.45, alpha: 0.36).cgColor
        let midColor = dark
            ? UIColor(white: 1.0, alpha: 0.12).cgColor
            : UIColor(white: 0.45, alpha: 0.12).cgColor
        let clearColor = (dark ? UIColor.white : UIColor(white: 0.45, alpha: 1))
            .withAlphaComponent(0).cgColor

        ctx.saveGState()
        ctx.addPath(spec.scrollWindowPath.cgPath)
        ctx.clip()
        let shadowLength: CGFloat = 28
        if let gradient = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [edgeColor, midColor, clearColor] as CFArray,
            locations: [0.0, 0.45, 1.0]
        ) {
            // 1. Right inward shadow framing the scroll window (independent of right extension).
            let endMid = CGPoint(x: spec.center.x + spec.radius * cos(spec.rightShadowAngle),
                                 y: spec.center.y + spec.radius * sin(spec.rightShadowAngle))
            let inwardFromEnd = CGPoint(x: sin(spec.rightShadowAngle) * spec.stepSign,
                                        y: -cos(spec.rightShadowAngle) * spec.stepSign)
            let gradStart = CGPoint(x: endMid.x - inwardFromEnd.x * 2,
                                    y: endMid.y - inwardFromEnd.y * 2)
            let gradEnd = CGPoint(x: endMid.x + inwardFromEnd.x * shadowLength,
                                  y: endMid.y + inwardFromEnd.y * shadowLength)
            ctx.drawLinearGradient(gradient, start: gradStart, end: gradEnd,
                                   options: [.drawsBeforeStartLocation])

            // 2. Left inward shadow past the Blitz button.
            let sMid = CGPoint(x: spec.center.x + spec.radius * cos(spec.secondShadowAngle),
                               y: spec.center.y + spec.radius * sin(spec.secondShadowAngle))
            let inwardFromBtn2 = CGPoint(x: -sin(spec.secondShadowAngle) * spec.stepSign,
                                         y: cos(spec.secondShadowAngle) * spec.stepSign)
            let revStart = CGPoint(x: sMid.x - inwardFromBtn2.x * 2,
                                   y: sMid.y - inwardFromBtn2.y * 2)
            let revEnd = CGPoint(x: sMid.x + inwardFromBtn2.x * shadowLength,
                                 y: sMid.y + inwardFromBtn2.y * shadowLength)
            ctx.drawLinearGradient(gradient, start: revStart, end: revEnd,
                                   options: [.drawsBeforeStartLocation])
        }
        ctx.restoreGState()

        // Crisp arc border drawn on top of everything inside the inner bar.
        let borderTint: UIColor = dark
            ? UIColor.white.withAlphaComponent(0.24)
            : UIColor(white: 0.78, alpha: 0.85)
        ctx.addPath(spec.barPath.cgPath)
        ctx.setStrokeColor(borderTint.cgColor)
        ctx.setLineWidth(0.65)
        ctx.strokePath()
    }
}

/// Container that clips hit-testing to a specific arc path so clipped controls never intercept taps.
private final class RadialClipContainerView: UIView {
    var hitPath: UIBezierPath?

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard let path = hitPath else { return false }
        return path.contains(point)
    }
}

/// Transparent wrapper whose empty areas pass hit-testing through to siblings behind it (e.g. outerWrapperView).
private final class RadialPassThroughContainerView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

@MainActor
private final class RadialDisplayLinkProxy: NSObject {
    weak var owner: EmptyRadialBar?
    init(owner: EmptyRadialBar) { self.owner = owner }
    @objc func tick(_ link: CADisplayLink) {
        guard let owner else {
            link.invalidate()
            return
        }
        owner.stepAnimations(link)
    }
}

final class EmptyRadialBar: UIView, UIGestureRecognizerDelegate {
    enum OuterBarKind: Equatable {
        case none
        case blitz
        case penThickness
        case penColor
        case noteColor
        case formsSubTool
    }

    private struct ArcGeometry {
        let path: UIBezierPath
        let outerPath: UIBezierPath
        let scrollWindowPath: UIBezierPath
        let rightExtensionPath: UIBezierPath?
        let center: CGPoint
        let radius: CGFloat
        let inner: CGFloat
        let outer: CGFloat
        let outerInner: CGFloat
        let outerOuter: CGFloat
        let outerRadius: CGFloat
        let start: CGFloat
        let end: CGFloat
        let outerStart: CGFloat
        let outerEnd: CGFloat
        let outerLowerAngle: CGFloat
        let outerUpperAngle: CGFloat
        /// V97 (#11): Direction sign along outer bar from its leftmost end on screen.
        let outerStepSign: CGFloat
        let outerArcLength: CGFloat
        /// Bar start is ALWAYS the lowest endpoint on screen (largest screen Y).
        let lowerAngle: CGFloat
        /// Right end of the scrollable tool window (where the right shadow always sits).
        let rightShadowAngle: CGFloat
        /// Bar end including any dynamic right extension.
        let upperAngle: CGFloat
        /// +1 when moving from lowerAngle toward upperAngle increases angle, else -1.
        let stepSign: CGFloat
        let buttonAngles: [CGFloat]
        let rightButtonAngles: [CGFloat]
        let dividerAngle: CGFloat
        let secondShadowAngle: CGFloat
        let scrollWindowArcLength: CGFloat
    }

    var direction: CGFloat = 0 {
        didSet {
            setNeedsLayout()
            setNeedsDisplay()
        }
    }

    // Callbacks
    var onUndo: ((Bool) -> Void)?
    var onHistoryScrubBegan: ((Bool) -> Void)?            // isRedo
    var onHistoryScrubChanged: ((Int, Bool) -> Void)?     // (stepCount, isRedo)
    var onHistoryScrubEnded: ((Bool) -> Void)?            // cancelled
    var onSelectTool: ((SqueezeTool, Bool) -> Void)?
    /// V100 (#13): Independent Zeitmesser bar toggle directly from the Squeeze Bar tool strip.
    var onToggleTimer: ((Bool) -> Void)?
    /// V101 (#13): Independent Lineal (Ruler) toggle directly from the Squeeze Bar tool strip.
    var onToggleRuler: ((Bool) -> Void)?
    /// V104 (#16): Independent Zoom View Mode toggle directly from the Squeeze Bar tool strip.
    var onToggleZoomView: ((Bool) -> Void)?
    /// V101 (#1): Forms sub-tool picker in the Squeeze Bar outer arc bar.
    var onSelectFormsSubTool: ((FormsSubTool, Bool) -> Void)?
    var onSelectLassoMode: ((LassoMode, Bool) -> Void)?
    var onSelectLaserPointMode: ((Bool, Bool) -> Void)?
    var onSelectEraserSize: ((Int, Bool) -> Void)?
    var onSelectPenSize: ((Int, Bool) -> Void)?
    var onSelectPenColor: ((Int, Bool) -> Void)?
    var onSelectNoteColor: ((Int, Bool) -> Void)?
    var onMoveHintRequested: ((UIView) -> Void)?
    var onMoveDragBegan: ((CGPoint) -> Void)?
    var onMoveDragChanged: ((CGPoint, CGPoint) -> Void)?
    var onMoveDragEnded: ((CGPoint) -> Void)?
    var onMoveDragCancelled: (() -> Void)?
    var onGeometryChanged: ((Bool) -> Void)?

    // State synced from NotebookView
    var selectedTool: SqueezeTool = .mainPen {
        didSet {
            guard selectedTool != oldValue else { return }
            let animate = !isHidden && alpha > 0.01 && window != nil
            handleSelectedToolChanged(animated: animate)
        }
    }
    /// V100 (#13): Independent Zeitmesser toggle highlighted green in the Squeeze Bar.
    var isTimerActive: Bool = false {
        didSet {
            guard isTimerActive != oldValue else { return }
            syncToolButtons()
        }
    }
    /// V101 (#13): Independent Lineal toggle highlighted green in the Squeeze Bar.
    var isRulerActive: Bool = false {
        didSet {
            guard isRulerActive != oldValue else { return }
            syncToolButtons()
        }
    }
    var isZoomViewActive: Bool = false {
        didSet {
            guard isZoomViewActive != oldValue else { return }
            syncToolButtons()
        }
    }
    /// V101 (#1): Active Forms sub-tool synced with `FormsToolPreferences` & `FormsDockView`.
    var activeFormsSubTool: FormsSubTool = FormsToolPreferences.shared.selectedSubTool {
        didSet {
            guard activeFormsSubTool != oldValue else { return }
            syncRightExtensionVisuals()
            updateOuterFormsSelection()
        }
    }
    var lassoIsBoxMode: Bool = false {
        didSet {
            guard lassoIsBoxMode != oldValue else { return }
            syncToolButtons()
            syncRightExtensionVisuals()
        }
    }
    var laserIsPointMode: Bool = true {
        didSet {
            guard laserIsPointMode != oldValue else { return }
            syncRightExtensionVisuals()
        }
    }
    var mainPenKind: String = "ballpoint" {
        didSet {
            guard mainPenKind != oldValue else { return }
            syncToolButtons()
        }
    }
    var canUndo: Bool = false {
        didSet {
            undoScrubButton.isActionAvailable = canUndo
        }
    }
    var undoCount: Int = 0 {
        didSet {
            canUndo = undoCount > 0
        }
    }
    var redoCount: Int = 0
    var activeEraserSizeIndex: Int = 1 {
        didSet {
            guard activeEraserSizeIndex != oldValue else { return }
            syncRightExtensionVisuals()
        }
    }
    /// V235 (#3c): Im Handschrift-Tab gesperrte Werkzeuge — transluzent
    /// (Alpha 0,4) und nicht antipporbar, wie die übrigen gesperrten Elemente.
    var restrictedTools: Set<SqueezeTool> = [] {
        didSet {
            guard restrictedTools != oldValue else { return }
            syncToolButtons()
        }
    }
    var activePenFamily: PenFamily = .main
    var activePenOptions: PenFamilyOptions = PenFamilyOptions.defaults(.main)
    var noteColors: [String] = NoteColorDock.colors
    var activeNoteColorIndex: Int = 0

    func updateToolContext(penFamily: PenFamily, penOptions: PenFamilyOptions,
                           noteColorIndex: Int, laserPointMode: Bool,
                           lassoBoxMode: Bool, mainPenKind: String,
                           eraserSizeIndex: Int, undoCount: Int, redoCount: Int) {
        self.activePenFamily = penFamily
        self.activePenOptions = penOptions
        self.activeNoteColorIndex = max(0, min(max(0, noteColors.count - 1), noteColorIndex))
        self.laserIsPointMode = laserPointMode
        self.lassoIsBoxMode = lassoBoxMode
        self.mainPenKind = mainPenKind
        self.activeEraserSizeIndex = max(0, min(2, eraserSizeIndex))
        self.undoCount = max(0, undoCount)
        self.redoCount = max(0, redoCount)
        syncToolButtons()
        syncRightExtensionVisuals()
        if activeOuterBar == .penThickness || activeOuterBar == .penColor || activeOuterBar == .noteColor {
            rebuildOuterBarContent(resetScroll: false)
            layoutOuterBarContent(using: arcGeometry())
        }
    }

    // Subviews
    private let outerWrapperView = UIView(frame: .zero)
    private let outerArcView = SecondaryRadialArcView(frame: .zero)
    private let outerContentClipView = RadialClipContainerView(frame: .zero)
    private let outerContentMaskLayer = CAShapeLayer()
    private let outerOutlineOverlay = SecondaryRadialOutlineOverlayView(frame: .zero)

    private let moveButton = RadialMoveCircleButton(frame: .zero)
    private let outerThicknessButtons = [
        RadialCircleButton(frame: .zero),
        RadialCircleButton(frame: .zero),
        RadialCircleButton(frame: .zero)
    ]
    private var outerColorButtons: [RadialCircleButton] = []
    private var outerFormsButtons: [RadialCircleButton] = []

    /// V96 (#8): Wraps all normal inner Squeeze Bar visuals so circular Undo/Redo scrubbing
    /// fades them out atomically while the Undo knob glides over the circular scrub ring.
    private let normalChromeContainer = RadialPassThroughContainerView(frame: .zero)
    private let innerSurfaceView = RadialInnerSurfaceView(frame: .zero)
    private let undoScrubButton = RadialUndoScrubButton(frame: .zero)
    private let blitzButton = RadialCircleButton(frame: .zero)
    private var actionButtons: [RadialCircleButton] { [undoScrubButton, blitzButton] }
    private let historyScrubOverlay = RadialHistoryScrubView(frame: .zero)

    private let toolScrollClipView = RadialClipContainerView(frame: .zero)
    private let toolScrollMaskLayer = CAShapeLayer()
    private var toolButtons: [(SqueezeTool, RadialCircleButton)] = []

    /// V239 (#5): Mittelpunkt eines Segment-Knopfs in eigenen Koordinaten —
    /// das Squeeze-Fenster (Bilder/Objekte) wird EXAKT auf diesem Knopf
    /// zentriert statt auf der Ring-Mitte.
    func centerPoint(for tool: SqueezeTool) -> CGPoint? {
        toolButtons.first(where: { $0.0 == tool })?.1.center
    }
    private var squeezeLayoutObserver: NSObjectProtocol?

    private let rightExtClipView = RadialClipContainerView(frame: .zero)
    private let rightExtMaskLayer = CAShapeLayer()
    private let rightExtButtons = [RadialCircleButton(frame: .zero),
                                   RadialCircleButton(frame: .zero)]
    /// V96 (#2): Bar 3-identical Eraser sizes (28/50/80) clipped inside the right extension.
    private let rightEraserButtons: [EraserSizeButton] = [
        EraserSizeButton(index: 0, diameter: 28),
        EraserSizeButton(index: 1, diameter: 50),
        EraserSizeButton(index: 2, diameter: 80)
    ]

    private let shadowOverlay = RadialShadowOverlayView(frame: .zero)
    private var toolScrollPan: UIPanGestureRecognizer?
    private var outerColorScrollPan: UIPanGestureRecognizer?

    // V97 (#12): Bidirectional circular Undo/Redo history scrub state
    // 19 slots around r = 142 pt gives ~46.96 pt pitch so the 38 pt Undo button fits cleanly between dividers.
    private static let scrubStepsPerFullCircle: Int = 19
    private static let scrubAnglePerStep: CGFloat = (.pi * 2) / CGFloat(scrubStepsPerFullCircle)
    private(set) var isHistoryScrubbing = false
    private var scrubDidIgnoreZeroDrag = false
    private var scrubRedoSign: CGFloat = 1
    private var scrubStartAngle: CGFloat = 0
    private var scrubIsFullCircle = false
    private var scrubUndoDisplayedSteps: Int = 0
    private var scrubRedoDisplayedSteps: Int = 0
    private var scrubMaxUndoReachable: Int = 0
    private var scrubMaxRedoReachable: Int = 0
    private var scrubSignedStep: Int = 0
    /// V188 (#11): Track brief zero-step undo scrubs so an accidental micro-drag during
    /// a quick Undo tap still performs a normal 1-step Undo instead of doing nothing.
    private var scrubEverMovedStep: Bool = false
    private var scrubBeganTimestamp: CFTimeInterval = 0
    private var scrubBeganWithPencil: Bool = false
    private var scrubRawSignedAngle: CGFloat = 0
    private var scrubSignedAngle: CGFloat = 0
    private var scrubLastTouchAngle: CGFloat = 0
    private var scrubPartialArcPath: UIBezierPath?

    private(set) var activeOuterBar: OuterBarKind = .none
    var isOuterBarVisible: Bool { activeOuterBar != .none }
    /// Which outer bar geometry is currently rendered (kept during fade-out).
    private var displayedOuterBar: OuterBarKind = .blitz

    // Inner bar right extension animation state
    private var displayedRightExtensionLength: CGFloat = 0
    private var animRightExtStartLength: CGFloat = 0
    private var animRightExtTargetLength: CGFloat = 0
    private var animRightExtStartTime: CFTimeInterval = 0
    private let animRightExtDuration: CFTimeInterval = 0.24
    private var isAnimatingRightExtension = false
    /// Tool whose right-extension buttons are currently mounted (kept while shrinking to 0).
    private var mountedRightExtensionTool: SqueezeTool = .mainPen

    // Inner circular tool-bar scrolling state (V95: noticeably larger tool icons, stricter & faster scroll)
    private static let buttonDiameter: CGFloat = 38.0
    private static let toolButtonDiameter: CGFloat = 40.0
    private static let toolIconSize: CGFloat = 31.0
    private static let toolArcPitch: CGFloat = 46.0
    private static let toolEdgeLead: CGFloat = 25.3
    private static let rightButtonGap: CGFloat = 6.0
    private static let outerColorPitch: CGFloat = 44.0
    private static let outerColorEdgeLead: CGFloat = 24.3
    private static let scrollSpeedMultiplier: CGFloat = 1.35
    private static let maxOverscrollPt: CGFloat = 10.0

    private var toolScrollArcOffset: CGFloat = 0
    private var toolScrollVelocity: CGFloat = 0
    private var isDraggingToolScroll = false
    private var lastScrollPanAngle: CGFloat = 0
    private var lastScrollPanTime: CFTimeInterval = 0

    // Outer color-bar scrolling state
    private var outerColorScrollOffset: CGFloat = 0
    private var outerColorScrollVelocity: CGFloat = 0
    private var isDraggingOuterColorScroll = false
    private var lastOuterPanAngle: CGFloat = 0
    private var lastOuterPanTime: CFTimeInterval = 0

    // Shared display link for scroll momentum & right-extension animation
    private var displayLink: CADisplayLink?
    private var lastDisplayLinkTime: CFTimeInterval = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = true

        // Outer concentric bar hierarchy (fades atomically via opacity only)
        outerWrapperView.backgroundColor = .clear
        outerWrapperView.isOpaque = false
        outerWrapperView.isHidden = true
        outerWrapperView.alpha = 0
        addSubview(outerWrapperView)

        outerWrapperView.addSubview(outerArcView)

        outerContentClipView.backgroundColor = .clear
        outerContentClipView.isOpaque = false
        outerContentClipView.layer.mask = outerContentMaskLayer
        outerWrapperView.addSubview(outerContentClipView)

        moveButton.artworkStyle = .move
        moveButton.iconSize = 25
        moveButton.accessibilityLabel = "Seite verschieben"
        moveButton.onRequestHint = { [weak self] view in self?.onMoveHintRequested?(view) }
        moveButton.onDragBegan = { [weak self] pt in self?.onMoveDragBegan?(pt) }
        moveButton.onDragChanged = { [weak self] delta, pt in self?.onMoveDragChanged?(delta, pt) }
        moveButton.onDragEnded = { [weak self] pt in self?.onMoveDragEnded?(pt) }
        moveButton.onDragCancelled = { [weak self] in self?.onMoveDragCancelled?() }
        outerContentClipView.addSubview(moveButton)

        for (index, btn) in outerThicknessButtons.enumerated() {
            btn.tag = index
            btn.iconSize = 26
            btn.accessibilityLabel = "Stiftstärke \(index + 1)"
            btn.addTarget(self, action: #selector(outerThicknessTapped(_:)), for: .touchUpInside)
            outerContentClipView.addSubview(btn)
        }

        outerWrapperView.addSubview(outerOutlineOverlay)

        // Normal inner chrome container (fades out during circular Undo/Redo scrub)
        normalChromeContainer.backgroundColor = .clear
        normalChromeContainer.isOpaque = false
        addSubview(normalChromeContainer)

        normalChromeContainer.addSubview(innerSurfaceView)

        // Inner scrollable tool window
        toolScrollClipView.backgroundColor = .clear
        toolScrollClipView.isOpaque = false
        toolScrollClipView.layer.mask = toolScrollMaskLayer
        normalChromeContainer.addSubview(toolScrollClipView)

        installToolButtons(order: AppSettingsStore.shared.visibleSqueezeTools)
        squeezeLayoutObserver = NotificationCenter.default.addObserver(
            forName: AppSettingsStore.squeezeLayoutDidChangeNotification,
            object: nil, queue: .main) { [weak self] _ in
            self?.rebuildToolButtonsFromStore()
        }

        // Dynamic right extension clip container
        rightExtClipView.backgroundColor = .clear
        rightExtClipView.isOpaque = false
        rightExtClipView.layer.mask = rightExtMaskLayer
        normalChromeContainer.addSubview(rightExtClipView)

        for (index, btn) in rightExtButtons.enumerated() {
            btn.tag = index
            btn.iconSize = 25
            btn.swatchSize = 25
            btn.addTarget(self, action: #selector(rightExtensionButtonTapped(_:)), for: .touchUpInside)
            rightExtClipView.addSubview(btn)
        }

        let eraserLabels = ["Kleiner Radierer", "Mittlerer Radierer", "Großer Radierer"]
        for (index, btn) in rightEraserButtons.enumerated() {
            btn.tag = index
            btn.accessibilityLabel = eraserLabels[index]
            btn.addTarget(self, action: #selector(rightEraserSizeTapped(_:)), for: .touchUpInside)
            btn.isHidden = true
            rightExtClipView.addSubview(btn)
        }

        // Action button 1: Blitz (V95: strictly hover-only, clicking does NOT open/pin outer bar)
        blitzButton.artworkStyle = .blitz
        blitzButton.iconSize = 24
        blitzButton.accessibilityLabel = "Schnellaktionen"
        normalChromeContainer.addSubview(blitzButton)

        // Shadows & crisp arc outline render ABOVE both scroll zone and right extension
        normalChromeContainer.addSubview(shadowOverlay)

        // Circular Undo/Redo scrub overlay (sits above normal chrome, below Undo knob)
        historyScrubOverlay.isHidden = true
        historyScrubOverlay.alpha = 0
        addSubview(historyScrubOverlay)

        // Action button 0: Undo (direct-touch tap + left/right circular history scrub)
        undoScrubButton.artworkStyle = .undo
        undoScrubButton.iconSize = 22
        undoScrubButton.accessibilityLabel = "Rückgängig"
        undoScrubButton.isActionAvailable = false
        undoScrubButton.onTap = { [weak self] wasPencil in
            guard let self, self.canUndo else { return }
            self.onUndo?(wasPencil)
        }
        undoScrubButton.onScrubMove = { [weak self] startPt, currentPt, wasPencil in
            self?.handleUndoScrubMove(start: startPt, current: currentPt, wasPencil: wasPencil)
        }
        undoScrubButton.onScrubEnd = { [weak self] cancelled in
            self?.handleUndoScrubEnd(cancelled: cancelled)
        }
        addSubview(undoScrubButton)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleToolScrollPan(_:)))
        pan.delegate = self
        pan.minimumNumberOfTouches = 1
        pan.maximumNumberOfTouches = 1
        pan.cancelsTouchesInView = true
        pan.delaysTouchesBegan = false
        pan.allowedTouchTypes = [
            NSNumber(value: UITouch.TouchType.direct.rawValue),
            NSNumber(value: UITouch.TouchType.pencil.rawValue)
        ]
        toolScrollClipView.addGestureRecognizer(pan)
        toolScrollPan = pan

        let outerPan = UIPanGestureRecognizer(target: self, action: #selector(handleOuterColorScrollPan(_:)))
        outerPan.delegate = self
        outerPan.minimumNumberOfTouches = 1
        outerPan.maximumNumberOfTouches = 1
        outerPan.cancelsTouchesInView = true
        outerPan.delaysTouchesBegan = false
        outerPan.allowedTouchTypes = [
            NSNumber(value: UITouch.TouchType.direct.rawValue),
            NSNumber(value: UITouch.TouchType.pencil.rawValue)
        ]
        outerContentClipView.addGestureRecognizer(outerPan)
        outerColorScrollPan = outerPan

        mountedRightExtensionTool = selectedTool
        displayedRightExtensionLength = targetRightExtensionArcLength(for: selectedTool)
        syncToolButtons()
        syncRightExtensionVisuals()

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
            (bar: Self, _: UITraitCollection) in
            bar.refreshAppearance()
        }
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil {
            stopDisplayLinkIfIdle(force: true)
            moveButton.cancelInteraction()
            undoScrubButton.cancelInteraction()
        }
    }

    // MARK: - Tool & Right-Extension Mapping

    private static func isPenTool(_ tool: SqueezeTool) -> Bool {
        switch tool {
        case .mainPen, .highlighter, .pencil, .tape, .drawShape: return true
        default: return false
        }
    }

    private func rightExtensionSlotCount(for tool: SqueezeTool) -> Int {
        switch tool {
        case .eraser:
            return 3
        case .lasso, .mainPen, .highlighter, .pencil, .tape, .drawShape, .laser:
            return 2
        case .note, .forms:
            return 1
        case .text, .stickers, .images, .zoomView, .ruler, .table, .timer:
            return 0
        }
    }

    private func targetRightExtensionArcLength(for tool: SqueezeTool) -> CGFloat {
        let count = rightExtensionSlotCount(for: tool)
        guard count > 0 else { return 0 }
        let edgeMargin: CGFloat = 24.3 - Self.buttonDiameter * 0.5 // 5.3 pt
        if tool == .eraser {
            // V96 (#2): Exact Bar 3 eraser sizes (28, 50, 80) with 4 pt gaps, clipped identically.
            return edgeMargin + 28.0 + 4.0 + 50.0 + 4.0 + 80.0 + edgeMargin
        }
        return edgeMargin * 2.0 + CGFloat(count) * Self.buttonDiameter +
            CGFloat(max(0, count - 1)) * Self.rightButtonGap
    }

    private func toolIconBase(for tool: SqueezeTool) -> String {
        switch tool {
        case .lasso:
            return lassoIsBoxMode ? "BWBoxLasso" : "BWLasso"
        case .mainPen:
            if mainPenKind == "fountain" { return "BWFountain" }
            if mainPenKind == "brush" { return "BWBrush" }
            return "BWBallpoint"
        case .highlighter: return "BWHighlighter"
        case .pencil: return "BWPencil"
        case .tape: return "BWTape"
        case .drawShape: return "BWDrawShape"
        case .eraser: return "BWEraser"
        case .text: return "BWText"
        case .stickers: return "BWSticker"
        case .images: return "BWImages"
        case .forms: return "BWFormsTool"
        case .note: return "BWNote"
        case .laser: return "BWLaser"
        case .zoomView: return "B09ZoomView"
        case .ruler: return "G12Ruler"
        case .table: return "B01Table"
        case .timer: return "G12Timer"
        }
    }

    private func syncToolButtons() {
        for (tool, button) in toolButtons {
            // V235 (#3c): Gesperrte Werkzeuge (Handschrift-Tab) abdunkeln.
            let restricted = restrictedTools.contains(tool)
            button.alpha = restricted ? 0.4 : 1.0
            button.isUserInteractionEnabled = !restricted
            if tool == .timer {
                button.artworkStyle = .timer
                button.isToolSelected = isTimerActive
            } else if tool == .ruler {
                button.artworkStyle = .ruler
                button.isToolSelected = isRulerActive
            } else if tool == .zoomView {
                button.artworkStyle = .zoomView
                button.isToolSelected = isZoomViewActive
            } else {
                button.artworkStyle = .tool(toolIconBase(for: tool))
                button.isToolSelected = (tool == selectedTool)
            }
        }
    }

    private func handleSelectedToolChanged(animated: Bool) {
        syncToolButtons()
        // Close any tool-specific outer bar when switching tools.
        if activeOuterBar == .penThickness || activeOuterBar == .penColor ||
           activeOuterBar == .noteColor || activeOuterBar == .formsSubTool {
            setActiveOuterBar(.none, animated: animated)
        }

        let targetLength = targetRightExtensionArcLength(for: selectedTool)
        if rightExtensionSlotCount(for: selectedTool) > 0 {
            mountedRightExtensionTool = selectedTool
            syncRightExtensionVisuals()
        }

        if animated {
            animRightExtStartLength = displayedRightExtensionLength
            animRightExtTargetLength = targetLength
            animRightExtStartTime = CACurrentMediaTime()
            isAnimatingRightExtension = abs(targetLength - displayedRightExtensionLength) > 0.25
            if isAnimatingRightExtension {
                ensureDisplayLinkRunning()
            } else {
                displayedRightExtensionLength = targetLength
                if rightExtensionSlotCount(for: selectedTool) == 0 {
                    mountedRightExtensionTool = selectedTool
                    syncRightExtensionVisuals()
                }
                applyArcGeometryLayout()
            }
        } else {
            isAnimatingRightExtension = false
            displayedRightExtensionLength = targetLength
            mountedRightExtensionTool = selectedTool
            syncRightExtensionVisuals()
            applyArcGeometryLayout()
        }
    }

    private func syncRightExtensionVisuals() {
        let tool = mountedRightExtensionTool
        let isEraser = (tool == .eraser)
        let count = rightExtensionSlotCount(for: tool)
        let btn0 = rightExtButtons[0]
        let btn1 = rightExtButtons[1]

        btn0.isHidden = isEraser || count < 1
        btn1.isHidden = isEraser || count < 2
        for (idx, eraserBtn) in rightEraserButtons.enumerated() {
            eraserBtn.isHidden = !isEraser
            eraserBtn.isSelectedSize = (idx == activeEraserSizeIndex)
            eraserBtn.setNeedsDisplay()
        }

        if count == 0 || isEraser {
            btn0.isActionActive = false
            btn0.isToolSelected = false
            btn1.isActionActive = false
            btn1.isToolSelected = false
            return
        }

        switch tool {
        case .lasso:
            btn0.artworkStyle = .tool("BWLasso")
            btn0.iconSize = 26
            btn0.isToolSelected = !lassoIsBoxMode
            btn0.isActionActive = false
            btn0.accessibilityLabel = "Freihand-Lasso"

            btn1.artworkStyle = .tool("BWBoxLasso")
            btn1.iconSize = 26
            btn1.isToolSelected = lassoIsBoxMode
            btn1.isActionActive = false
            btn1.accessibilityLabel = "Box-Lasso"

        case .mainPen, .highlighter, .pencil, .tape, .drawShape:
            btn0.artworkStyle = .thicknessTrigger
            btn0.iconSize = 24
            btn0.isToolSelected = false
            btn0.isActionActive = (activeOuterBar == .penThickness)
            btn0.accessibilityLabel = "Stiftdicken"

            let colorHex = activePenOptions.colors.indices.contains(activePenOptions.activeColor)
                ? activePenOptions.colors[activePenOptions.activeColor]
                : "000000"
            btn1.artworkStyle = .colorSwatch(hex: colorHex, roundedSquare: false, showsCheckmark: false)
            btn1.swatchSize = 24
            btn1.isToolSelected = false
            btn1.isActionActive = (activeOuterBar == .penColor)
            btn1.accessibilityLabel = "Stiftfarbe"

        case .note:
            let hex = noteColors.indices.contains(activeNoteColorIndex) ? noteColors[activeNoteColorIndex] : noteColors[0]
            btn0.artworkStyle = .colorSwatch(hex: hex, roundedSquare: true, showsCheckmark: false)
            btn0.swatchSize = 24
            btn0.isToolSelected = false
            btn0.isActionActive = (activeOuterBar == .noteColor)
            btn0.accessibilityLabel = "Notizzettelfarbe"

        case .forms:
            // V101 (#1) / V102 (#1): Forms right extension mirrors Note's 1-slot extension,
            // displaying the active Forms sub-tool (and rendering the first 3 modes colored
            // while hovering or while the Forms outer bar is open).
            btn0.artworkStyle = .formsSubTool(activeFormsSubTool, isTrigger: true)
            btn0.iconSize = 25
            btn0.isToolSelected = false
            btn0.isActionActive = (activeOuterBar == .formsSubTool)
            btn0.accessibilityLabel = activeFormsSubTool.title

        case .laser:
            btn0.artworkStyle = .laserMode(true)
            btn0.iconSize = 28
            btn0.isToolSelected = laserIsPointMode
            btn0.isActionActive = false
            btn0.accessibilityLabel = "Laserpunkt"

            btn1.artworkStyle = .laserMode(false)
            btn1.iconSize = 28
            btn1.isToolSelected = !laserIsPointMode
            btn1.isActionActive = false
            btn1.accessibilityLabel = "Laserlinie"

        default:
            break
        }
    }

    func refreshAppearance() {
        innerSurfaceView.setNeedsDisplay()
        historyScrubOverlay.setNeedsDisplay()
        shadowOverlay.setNeedsDisplay()
        outerArcView.setNeedsDisplay()
        outerOutlineOverlay.setNeedsDisplay()
        actionButtons.forEach { $0.refreshArtwork() }
        toolButtons.forEach { $0.1.refreshArtwork() }
        rightExtButtons.forEach { $0.refreshArtwork() }
        rightEraserButtons.forEach { $0.setNeedsDisplay() }
        moveButton.refreshArtwork()
        if activeOuterBar == .penThickness || displayedOuterBar == .penThickness {
            refreshOuterThicknessGlyphs()
        }
        outerColorButtons.forEach { $0.refreshArtwork() }
        outerFormsButtons.forEach { $0.refreshArtwork() }
    }

    /// V101 (#1): Re-renders live vector icons (e.g. Forms sub-tool buttons with live color,
    /// fill opacity, and corner rounding) on the right extension & outer Forms bar.
    func refreshAllButtonArtwork() {
        syncRightExtensionVisuals()
        if activeOuterBar == .formsSubTool || displayedOuterBar == .formsSubTool {
            updateOuterFormsSelection()
        }
    }

    // MARK: - Button Actions

    @objc private func rightEraserSizeTapped(_ sender: EraserSizeButton) {
        let idx = sender.tag
        guard (0..<3).contains(idx) else { return }
        activeEraserSizeIndex = idx
        onSelectEraserSize?(idx, sender.wasPressedByPencil)
    }

    @objc private func toolButtonTapped(_ sender: RadialCircleButton) {
        guard toolButtons.indices.contains(sender.tag) else { return }
        let chosen = toolButtons[sender.tag].0
        // V235 (#3c): Gesperrte Werkzeuge (Handschrift-Tab) ignorieren jeden Tap.
        guard !restrictedTools.contains(chosen) else { return }
        if chosen == .timer {
            onToggleTimer?(sender.wasPressedByPencil)
            return
        }
        if chosen == .ruler {
            onToggleRuler?(sender.wasPressedByPencil)
            return
        }
        if chosen == .zoomView {
            onToggleZoomView?(sender.wasPressedByPencil)
            return
        }
        selectedTool = chosen
        onSelectTool?(chosen, sender.wasPressedByPencil)
    }

    @objc private func outerFormsSubToolTapped(_ sender: RadialCircleButton) {
        let all = FormsSubTool.allCases
        guard all.indices.contains(sender.tag) else { return }
        let chosen = all[sender.tag]
        activeFormsSubTool = chosen
        syncRightExtensionVisuals()
        updateOuterFormsSelection()
        onSelectFormsSubTool?(chosen, sender.wasPressedByPencil)
    }

    @objc private func rightExtensionButtonTapped(_ sender: RadialCircleButton) {
        let idx = sender.tag
        switch mountedRightExtensionTool {
        case .lasso:
            let nextMode: LassoMode = idx == 0 ? .freehand : .rectangle
            guard (nextMode == .rectangle) != lassoIsBoxMode else { return }
            lassoIsBoxMode = (nextMode == .rectangle)
            onSelectLassoMode?(nextMode, sender.wasPressedByPencil)
        case .laser:
            let nextPoint = (idx == 0)
            guard nextPoint != laserIsPointMode else { return }
            laserIsPointMode = nextPoint
            onSelectLaserPointMode?(nextPoint, sender.wasPressedByPencil)
        default:
            // Pen Thickness, Pen Color, and Note Color open strictly via hover (like Blitz).
            break
        }
    }

    @objc private func outerThicknessTapped(_ sender: RadialCircleButton) {
        let idx = sender.tag
        guard (0..<3).contains(idx) else { return }
        // V95 Limit: Tapping an already-selected thickness must NOT open any settings window.
        guard idx != activePenOptions.activeSize else { return }
        activePenOptions.activeSize = idx
        refreshOuterThicknessGlyphs()
        onSelectPenSize?(idx, sender.wasPressedByPencil)
    }

    @objc private func outerColorTapped(_ sender: RadialCircleButton) {
        let idx = sender.tag
        if activeOuterBar == .penColor {
            guard activePenOptions.colors.indices.contains(idx) else { return }
            // V95 Limit: Tapping an already-selected color must NOT open any settings/edit window.
            guard idx != activePenOptions.activeColor else { return }
            activePenOptions.activeColor = idx
            syncRightExtensionVisuals()
            updateOuterColorCheckmarks()
            onSelectPenColor?(idx, sender.wasPressedByPencil)
        } else if activeOuterBar == .noteColor {
            guard noteColors.indices.contains(idx) else { return }
            guard idx != activeNoteColorIndex else { return }
            activeNoteColorIndex = idx
            syncRightExtensionVisuals()
            updateOuterColorCheckmarks()
            onSelectNoteColor?(idx, sender.wasPressedByPencil)
        }
    }

    func resetButtonStates() {
        stopDisplayLinkIfIdle(force: true)
        moveButton.cancelInteraction()
        undoScrubButton.cancelInteraction()
        isHistoryScrubbing = false
        scrubDidIgnoreZeroDrag = false
        scrubSignedStep = 0
        scrubRawSignedAngle = 0
        scrubSignedAngle = 0
        scrubPartialArcPath = nil
        historyScrubOverlay.isHidden = true
        historyScrubOverlay.alpha = 0
        normalChromeContainer.layer.removeAllAnimations()
        normalChromeContainer.alpha = 1
        isDraggingToolScroll = false
        isDraggingOuterColorScroll = false
        isAnimatingRightExtension = false
        toolScrollArcOffset = 0
        toolScrollVelocity = 0
        outerColorScrollOffset = 0
        outerColorScrollVelocity = 0

        mountedRightExtensionTool = selectedTool
        displayedRightExtensionLength = targetRightExtensionArcLength(for: selectedTool)

        actionButtons.forEach { $0.resetVisualState() }
        undoScrubButton.isActionAvailable = canUndo
        for (tool, button) in toolButtons {
            button.resetVisualState()
            // V235 (#3c): Sperr-Zustand nach dem Reset wiederherstellen.
            let restricted = restrictedTools.contains(tool)
            button.alpha = restricted ? 0.4 : 1.0
            button.isUserInteractionEnabled = !restricted
            if tool == .timer {
                button.isToolSelected = isTimerActive
            } else if tool == .ruler {
                button.isToolSelected = isRulerActive
            } else if tool == .zoomView {
                button.isToolSelected = isZoomViewActive
            } else {
                button.isToolSelected = (tool == selectedTool)
            }
        }
        rightExtButtons.forEach { $0.resetVisualState() }
        rightEraserButtons.forEach { $0.isPencilHovered = false }
        moveButton.resetVisualState()
        outerThicknessButtons.forEach { $0.resetVisualState() }
        outerColorButtons.forEach { $0.resetVisualState() }
        outerFormsButtons.forEach { $0.resetVisualState() }

        setActiveOuterBar(.none, animated: false)
        syncRightExtensionVisuals()
        applyArcGeometryLayout()
    }

    // MARK: - Global Single Outer Bar Management

    private func activeColorsForOuterBar(_ kind: OuterBarKind) -> ([String], Int, Bool) {
        switch kind {
        case .penColor:
            return (activePenOptions.colors, activePenOptions.activeColor, false)
        case .noteColor:
            return (noteColors, activeNoteColorIndex, true)
        default:
            return ([], 0, false)
        }
    }

    private func updateOuterFormsSelection() {
        let all = FormsSubTool.allCases
        for (idx, btn) in outerFormsButtons.enumerated() where all.indices.contains(idx) {
            let sub = all[idx]
            btn.isToolSelected = (sub == activeFormsSubTool)
            btn.artworkStyle = .formsSubTool(sub, isTrigger: false)
        }
    }

    private func refreshOuterThicknessGlyphs() {
        for (idx, btn) in outerThicknessButtons.enumerated() {
            let img = PenDockView.sizeGlyph(family: activePenFamily,
                                            options: activePenOptions,
                                            index: idx,
                                            traits: traitCollection)
            btn.artworkStyle = .thicknessOption(img)
            btn.isGraySelected = (idx == activePenOptions.activeSize)
        }
    }

    private func updateOuterColorCheckmarks() {
        let kind = activeOuterBar == .none ? displayedOuterBar : activeOuterBar
        let (colors, selectedIdx, roundedSquare) = activeColorsForOuterBar(kind)
        for (idx, btn) in outerColorButtons.enumerated() where colors.indices.contains(idx) {
            btn.artworkStyle = .colorSwatch(
                hex: colors[idx],
                roundedSquare: roundedSquare,
                showsCheckmark: idx == selectedIdx)
        }
    }

    private func rebuildOuterBarContent(resetScroll: Bool) {
        let kind = activeOuterBar == .none ? displayedOuterBar : activeOuterBar
        moveButton.isHidden = (kind != .blitz)
        for btn in outerThicknessButtons {
            btn.isHidden = (kind != .penThickness)
        }
        if kind == .penThickness {
            refreshOuterThicknessGlyphs()
        }

        if kind == .penColor || kind == .noteColor {
            let (colors, selectedIdx, roundedSquare) = activeColorsForOuterBar(kind)
            if outerColorButtons.count != colors.count {
                outerColorButtons.forEach { $0.removeFromSuperview() }
                outerColorButtons.removeAll()
                for idx in colors.indices {
                    let btn = RadialCircleButton(frame: .zero)
                    btn.tag = idx
                    btn.swatchSize = 26
                    btn.accessibilityLabel = "Farbe \(idx + 1)"
                    btn.addTarget(self, action: #selector(outerColorTapped(_:)), for: .touchUpInside)
                    outerContentClipView.addSubview(btn)
                    outerColorButtons.append(btn)
                }
            }
            for (idx, btn) in outerColorButtons.enumerated() {
                btn.isHidden = false
                btn.artworkStyle = .colorSwatch(
                    hex: colors[idx],
                    roundedSquare: roundedSquare,
                    showsCheckmark: idx == selectedIdx)
            }
            outerFormsButtons.forEach { $0.isHidden = true }
            if resetScroll {
                // V96 (#3): Always open the Squeeze Bar color outer bar scrolled at the beginning (0).
                outerColorScrollVelocity = 0
                isDraggingOuterColorScroll = false
                outerColorScrollOffset = 0
            }
        } else if kind == .formsSubTool {
            let all = FormsSubTool.allCases
            if outerFormsButtons.count != all.count {
                outerFormsButtons.forEach { $0.removeFromSuperview() }
                outerFormsButtons.removeAll()
                for (idx, sub) in all.enumerated() {
                    let btn = RadialCircleButton(frame: .zero)
                    btn.tag = idx
                    btn.iconSize = 25
                    btn.accessibilityLabel = sub.title
                    btn.addTarget(self, action: #selector(outerFormsSubToolTapped(_:)), for: .touchUpInside)
                    outerContentClipView.addSubview(btn)
                    outerFormsButtons.append(btn)
                }
            }
            for (idx, btn) in outerFormsButtons.enumerated() where all.indices.contains(idx) {
                let sub = all[idx]
                btn.isHidden = false
                btn.isToolSelected = (sub == activeFormsSubTool)
                btn.artworkStyle = .formsSubTool(sub, isTrigger: false)
            }
            outerColorButtons.forEach { $0.isHidden = true }
            if resetScroll {
                // V101 (#1): Always open the Forms outer arc bar scrolled at the beginning (0).
                outerColorScrollVelocity = 0
                isDraggingOuterColorScroll = false
                outerColorScrollOffset = 0
            }
        } else {
            outerColorButtons.forEach { $0.isHidden = true }
            outerFormsButtons.forEach { $0.isHidden = true }
        }
    }

    /// V95: Opacity-only fade animation; strictly at most ONE outer bar open globally.
    func setActiveOuterBar(_ kind: OuterBarKind, animated: Bool) {
        let needsShow = kind != .none && outerWrapperView.isHidden
        guard activeOuterBar != kind || needsShow else { return }

        let switchingBetweenOuterBars = activeOuterBar != .none && kind != .none && activeOuterBar != kind
        activeOuterBar = kind
        if kind != .none {
            displayedOuterBar = kind
        }

        actionButtons[1].isActionActive = (kind == .blitz)
        syncRightExtensionVisuals()

        if kind != .none {
            rebuildOuterBarContent(resetScroll: true)
        }

        let geo = arcGeometry()
        layoutOuterBarContent(using: geo)
        outerWrapperView.layer.removeAllAnimations()

        if kind != .none {
            if outerWrapperView.isHidden || switchingBetweenOuterBars {
                outerWrapperView.alpha = 0
                outerWrapperView.isHidden = false
            }
            if animated {
                UIView.animate(withDuration: 0.14, delay: 0,
                               options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
                    self.outerWrapperView.alpha = 1
                }
            } else {
                outerWrapperView.alpha = 1
            }
            onGeometryChanged?(true)
        } else {
            if animated && !outerWrapperView.isHidden {
                UIView.animate(withDuration: 0.12, delay: 0,
                               options: [.curveEaseIn, .beginFromCurrentState, .allowUserInteraction]) {
                    self.outerWrapperView.alpha = 0
                } completion: { _ in
                    if self.activeOuterBar == .none {
                        self.outerWrapperView.isHidden = true
                    }
                }
            } else {
                outerWrapperView.alpha = 0
                outerWrapperView.isHidden = true
            }
        }
    }

    // MARK: - Pencil Hover Routing

    func updateHover(at point: CGPoint, active: Bool) {
        let canHover = active && !isHidden && alpha > 0.01 && !isHistoryScrubbing
        let geo = arcGeometry()

        // 1. Left static buttons (Undo, Blitz)
        var actionHits = [false, false]
        for (index, button) in actionButtons.enumerated() {
            let hit = canHover && !isDraggingToolScroll && !isDraggingOuterColorScroll &&
                hypot(point.x - button.center.x, point.y - button.center.y) <= button.bounds.width * 0.54
            actionHits[index] = hit
            button.setPencilHovered(hit)
        }

        // 2. Scrollable tool buttons
        var hoveredToolIndex: Int? = nil
        if canHover && !isDraggingToolScroll && !isDraggingOuterColorScroll &&
            containsPath(geo.scrollWindowPath, point: point, tolerance: 2) {
            var bestDistance = Self.toolButtonDiameter * 0.54
            for (index, (_, button)) in toolButtons.enumerated() {
                guard !button.isHidden else { continue }
                let d = hypot(point.x - button.center.x, point.y - button.center.y)
                if d <= bestDistance {
                    bestDistance = d
                    hoveredToolIndex = index
                }
            }
        }
        for (index, (_, button)) in toolButtons.enumerated() {
            button.setPencilHovered(index == hoveredToolIndex)
        }

        // 3. Dynamic right-extension buttons (including V96 Eraser 3-size circles)
        var rightHits = [false, false]
        let insideRightExt = geo.rightExtensionPath.map { containsPath($0, point: point, tolerance: 2) } ?? false
        for (index, button) in rightExtButtons.enumerated() {
            let hit = canHover && !button.isHidden && insideRightExt &&
                !isDraggingToolScroll && !isDraggingOuterColorScroll &&
                hypot(point.x - button.center.x, point.y - button.center.y) <= button.bounds.width * 0.54
            rightHits[index] = hit
            button.setPencilHovered(hit)
        }
        var hoveredEraserIdx: Int? = nil
        if canHover && insideRightExt && mountedRightExtensionTool == .eraser &&
            !isDraggingToolScroll && !isDraggingOuterColorScroll {
            var bestScore = CGFloat.greatestFiniteMagnitude
            for (index, button) in rightEraserButtons.enumerated() where !button.isHidden {
                let d = hypot(point.x - button.center.x, point.y - button.center.y)
                if d <= button.diameter * 0.5 && d < bestScore {
                    bestScore = d
                    hoveredEraserIdx = index
                }
            }
        }
        for (index, button) in rightEraserButtons.enumerated() {
            button.isPencilHovered = (index == hoveredEraserIdx)
        }

        // 4. Active outer-bar buttons
        let insideOuter = activeOuterBar != .none && containsPath(geo.outerPath, point: point, tolerance: 2)
        let moveHit = canHover && insideOuter && activeOuterBar == .blitz && !moveButton.isHidden &&
            hypot(point.x - moveButton.center.x, point.y - moveButton.center.y) <= moveButton.bounds.width * 0.54
        moveButton.setPencilHovered(moveHit)

        for btn in outerThicknessButtons {
            let hit = canHover && insideOuter && activeOuterBar == .penThickness && !btn.isHidden &&
                hypot(point.x - btn.center.x, point.y - btn.center.y) <= btn.bounds.width * 0.54
            btn.setPencilHovered(hit)
        }

        var hoveredOuterColorIdx: Int? = nil
        if canHover && insideOuter && (activeOuterBar == .penColor || activeOuterBar == .noteColor) &&
            !isDraggingOuterColorScroll {
            var bestDist = Self.buttonDiameter * 0.54
            for (idx, btn) in outerColorButtons.enumerated() where !btn.isHidden {
                let d = hypot(point.x - btn.center.x, point.y - btn.center.y)
                if d <= bestDist {
                    bestDist = d
                    hoveredOuterColorIdx = idx
                }
            }
        }
        for (idx, btn) in outerColorButtons.enumerated() {
            btn.setPencilHovered(idx == hoveredOuterColorIdx)
        }

        var hoveredOuterFormsIdx: Int? = nil
        if canHover && insideOuter && activeOuterBar == .formsSubTool &&
            !isDraggingOuterColorScroll {
            var bestDist = Self.buttonDiameter * 0.54
            for (idx, btn) in outerFormsButtons.enumerated() where !btn.isHidden {
                let d = hypot(point.x - btn.center.x, point.y - btn.center.y)
                if d <= bestDist {
                    bestDist = d
                    hoveredOuterFormsIdx = idx
                }
            }
        }
        for (idx, btn) in outerFormsButtons.enumerated() {
            btn.setPencilHovered(idx == hoveredOuterFormsIdx)
        }

        guard canHover else { return }

        // 5. Outer bar hover-trigger openings (strictly max 1 open globally)
        if actionHits[1] {
            setActiveOuterBar(.blitz, animated: true)
            return
        }
        if Self.isPenTool(mountedRightExtensionTool) {
            if rightHits[0] {
                setActiveOuterBar(.penThickness, animated: true)
                return
            }
            if rightHits[1] {
                setActiveOuterBar(.penColor, animated: true)
                return
            }
        } else if mountedRightExtensionTool == .note, rightHits[0] {
            setActiveOuterBar(.noteColor, animated: true)
            return
        } else if mountedRightExtensionTool == .forms, rightHits[0] {
            setActiveOuterBar(.formsSubTool, animated: true)
            return
        }

        // 6. Dismiss hover-opened outer bar ONLY when hovering somewhere else inside the inner bar
        //    (never when hovering outside the bar, in the outer bar, or crossing straight outward
        //    from the active outer bar's own trigger button).
        if activeOuterBar != .none {
            let insideInnerBar = containsPath(geo.path, point: point, tolerance: 2)
            if insideInnerBar {
                let triggerAngle: CGFloat?
                switch activeOuterBar {
                case .blitz:
                    triggerAngle = geo.buttonAngles[1]
                case .penThickness:
                    triggerAngle = geo.rightButtonAngles.indices.contains(0) ? geo.rightButtonAngles[0] : nil
                case .penColor:
                    triggerAngle = geo.rightButtonAngles.indices.contains(1) ? geo.rightButtonAngles[1] : nil
                case .noteColor, .formsSubTool:
                    triggerAngle = geo.rightButtonAngles.indices.contains(0) ? geo.rightButtonAngles[0] : nil
                case .none:
                    triggerAngle = nil
                }
                if let triggerAngle {
                    let ang = atan2(point.y - geo.center.y, point.x - geo.center.x)
                    let deltaArc = abs(atan2(sin(ang - triggerAngle), cos(ang - triggerAngle))) * geo.radius
                    if deltaArc > 23.0 {
                        setActiveOuterBar(.none, animated: true)
                    }
                } else {
                    setActiveOuterBar(.none, animated: true)
                }
            }
        }
    }

    // MARK: - Circular Scrolling (Inner Tools & Outer Color Bar)

    private func maxToolScrollOffset(for geo: ArcGeometry) -> CGFloat {
        let count = CGFloat(toolButtons.count)
        let contentArcLength = Self.toolEdgeLead * 2.0 + max(0, count - 1) * Self.toolArcPitch
        return max(0, contentArcLength - geo.scrollWindowArcLength)
    }

    private func outerColorMaxOffset(for geo: ArcGeometry) -> CGFloat {
        let kind = activeOuterBar == .none ? displayedOuterBar : activeOuterBar
        let count: CGFloat
        if kind == .formsSubTool {
            count = CGFloat(FormsSubTool.allCases.count)
        } else {
            count = CGFloat(activeColorsForOuterBar(kind).0.count)
        }
        guard count > 3 else { return 0 }
        let contentArcLength = Self.outerColorEdgeLead * 2.0 + max(0, count - 1) * Self.outerColorPitch
        return max(0, contentArcLength - geo.outerArcLength)
    }

    private func clampOverscroll(_ value: CGFloat, maxOffset: CGFloat) -> CGFloat {
        max(-Self.maxOverscrollPt, min(maxOffset + Self.maxOverscrollPt, value))
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        let geo = arcGeometry()
        let location = gestureRecognizer.location(in: self)
        if gestureRecognizer === toolScrollPan {
            return containsPath(geo.scrollWindowPath, point: location, tolerance: 6)
        }
        if gestureRecognizer === outerColorScrollPan {
            guard activeOuterBar == .penColor || activeOuterBar == .noteColor || activeOuterBar == .formsSubTool,
                  outerColorMaxOffset(for: geo) > 0.5 else { return false }
            return containsPath(geo.outerPath, point: location, tolerance: 6)
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    @objc private func handleToolScrollPan(_ gesture: UIPanGestureRecognizer) {
        let geo = arcGeometry()
        let loc = gesture.location(in: self)
        let maxOffset = maxToolScrollOffset(for: geo)
        let angle = atan2(loc.y - geo.center.y, loc.x - geo.center.x)
        let now = CACurrentMediaTime()

        switch gesture.state {
        case .began:
            toolScrollVelocity = 0
            isDraggingToolScroll = true
            lastScrollPanAngle = angle
            lastScrollPanTime = now
            for (_, button) in toolButtons {
                button.setPencilHovered(false)
                button.isHighlighted = false
            }
        case .changed:
            let dTheta = atan2(sin(angle - lastScrollPanAngle), cos(angle - lastScrollPanAngle))
            let deltaArc = dTheta * geo.stepSign * geo.radius
            let dt = max(0.001, now - lastScrollPanTime)
            // V95: Slightly faster than swipe (1.35×) and stricter / less elastic at bounds.
            let rawDelta = -deltaArc * Self.scrollSpeedMultiplier
            let atBound = (toolScrollArcOffset < 0 && rawDelta < 0) ||
                (toolScrollArcOffset > maxOffset && rawDelta > 0)
            let damping: CGFloat = atBound ? 0.12 : 1.0
            toolScrollArcOffset = clampOverscroll(toolScrollArcOffset + rawDelta * damping, maxOffset: maxOffset)
            let instantVelocity = rawDelta / CGFloat(dt)
            toolScrollVelocity = toolScrollVelocity * 0.40 + instantVelocity * 0.60
            lastScrollPanAngle = angle
            lastScrollPanTime = now
            layoutToolButtons(using: geo)
        case .ended, .cancelled, .failed:
            isDraggingToolScroll = false
            let outOfBounds = toolScrollArcOffset < 0 || toolScrollArcOffset > maxOffset
            if outOfBounds || abs(toolScrollVelocity) > 35 {
                toolScrollVelocity = max(-1500, min(1500, toolScrollVelocity))
                ensureDisplayLinkRunning()
            } else {
                toolScrollArcOffset = max(0, min(maxOffset, toolScrollArcOffset))
                toolScrollVelocity = 0
                layoutToolButtons(using: geo)
            }
        default:
            break
        }
    }

    @objc private func handleOuterColorScrollPan(_ gesture: UIPanGestureRecognizer) {
        let geo = arcGeometry()
        let loc = gesture.location(in: self)
        let maxOffset = outerColorMaxOffset(for: geo)
        guard maxOffset > 0.5 else { return }
        let angle = atan2(loc.y - geo.center.y, loc.x - geo.center.x)
        let now = CACurrentMediaTime()

        switch gesture.state {
        case .began:
            outerColorScrollVelocity = 0
            isDraggingOuterColorScroll = true
            lastOuterPanAngle = angle
            lastOuterPanTime = now
            for btn in outerColorButtons {
                btn.setPencilHovered(false)
                btn.isHighlighted = false
            }
            for btn in outerFormsButtons {
                btn.setPencilHovered(false)
                btn.isHighlighted = false
            }
        case .changed:
            let dTheta = atan2(sin(angle - lastOuterPanAngle), cos(angle - lastOuterPanAngle))
            let deltaArc = dTheta * geo.outerStepSign * geo.outerRadius
            let dt = max(0.001, now - lastOuterPanTime)
            let rawDelta = -deltaArc * Self.scrollSpeedMultiplier
            let atBound = (outerColorScrollOffset < 0 && rawDelta < 0) ||
                (outerColorScrollOffset > maxOffset && rawDelta > 0)
            let damping: CGFloat = atBound ? 0.12 : 1.0
            outerColorScrollOffset = clampOverscroll(outerColorScrollOffset + rawDelta * damping, maxOffset: maxOffset)
            let instantVelocity = rawDelta / CGFloat(dt)
            outerColorScrollVelocity = outerColorScrollVelocity * 0.40 + instantVelocity * 0.60
            lastOuterPanAngle = angle
            lastOuterPanTime = now
            layoutOuterBarContent(using: geo)
        case .ended, .cancelled, .failed:
            isDraggingOuterColorScroll = false
            let outOfBounds = outerColorScrollOffset < 0 || outerColorScrollOffset > maxOffset
            if outOfBounds || abs(outerColorScrollVelocity) > 35 {
                outerColorScrollVelocity = max(-1500, min(1500, outerColorScrollVelocity))
                ensureDisplayLinkRunning()
            } else {
                outerColorScrollOffset = max(0, min(maxOffset, outerColorScrollOffset))
                outerColorScrollVelocity = 0
                layoutOuterBarContent(using: geo)
            }
        default:
            break
        }
    }

    private func ensureDisplayLinkRunning() {
        guard displayLink == nil else { return }
        lastDisplayLinkTime = CACurrentMediaTime()
        let proxy = RadialDisplayLinkProxy(owner: self)
        let link = CADisplayLink(target: proxy, selector: #selector(RadialDisplayLinkProxy.tick(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLinkIfIdle(force: Bool = false) {
        if force || (!isAnimatingRightExtension &&
                     abs(toolScrollVelocity) < 0.01 && !isDraggingToolScroll &&
                     abs(outerColorScrollVelocity) < 0.01 && !isDraggingOuterColorScroll) {
            displayLink?.invalidate()
            displayLink = nil
        }
    }

    fileprivate func stepAnimations(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt = CGFloat(max(0.001, min(0.04, now - lastDisplayLinkTime)))
        lastDisplayLinkTime = now

        var needsFullLayout = false
        var needsToolLayout = false
        var needsOuterLayout = false

        // 1. Dynamic right extension growth/shrink animation
        if isAnimatingRightExtension {
            let elapsed = CACurrentMediaTime() - animRightExtStartTime
            let rawT = max(0.0, min(1.0, elapsed / animRightExtDuration))
            let eased: CGFloat = rawT < 0.5
                ? CGFloat(4 * rawT * rawT * rawT)
                : CGFloat(1 - pow(-2 * rawT + 2, 3) / 2)
            displayedRightExtensionLength = animRightExtStartLength +
                (animRightExtTargetLength - animRightExtStartLength) * eased
            needsFullLayout = true
            if rawT >= 1.0 {
                displayedRightExtensionLength = animRightExtTargetLength
                isAnimatingRightExtension = false
                if rightExtensionSlotCount(for: selectedTool) == 0 {
                    mountedRightExtensionTool = selectedTool
                    syncRightExtensionVisuals()
                }
                onGeometryChanged?(false)
            } else {
                onGeometryChanged?(false)
            }
        }

        let geo = arcGeometry()

        // 2. Inner tool-scroll momentum (stricter, tighter brake, minimal elasticity)
        if !isDraggingToolScroll {
            let maxOffset = maxToolScrollOffset(for: geo)
            if toolScrollArcOffset < 0 || toolScrollArcOffset > maxOffset {
                let target: CGFloat = toolScrollArcOffset < 0 ? 0 : maxOffset
                let displacement = target - toolScrollArcOffset
                toolScrollArcOffset += displacement * min(1, dt * 26)
                toolScrollVelocity = 0
                if abs(displacement) < 0.35 {
                    toolScrollArcOffset = target
                }
                needsToolLayout = true
            } else if abs(toolScrollVelocity) > 0.01 {
                toolScrollArcOffset += toolScrollVelocity * dt
                toolScrollVelocity *= pow(0.84, dt * 60)
                if toolScrollArcOffset <= 0 {
                    toolScrollArcOffset = 0
                    toolScrollVelocity = 0
                } else if toolScrollArcOffset >= maxOffset {
                    toolScrollArcOffset = maxOffset
                    toolScrollVelocity = 0
                } else if abs(toolScrollVelocity) < 16 {
                    toolScrollVelocity = 0
                }
                needsToolLayout = true
            }
        }

        // 3. Outer color-bar scroll momentum
        if !isDraggingOuterColorScroll {
            let maxOffset = outerColorMaxOffset(for: geo)
            if outerColorScrollOffset < 0 || outerColorScrollOffset > maxOffset {
                let target: CGFloat = outerColorScrollOffset < 0 ? 0 : maxOffset
                let displacement = target - outerColorScrollOffset
                outerColorScrollOffset += displacement * min(1, dt * 26)
                outerColorScrollVelocity = 0
                if abs(displacement) < 0.35 {
                    outerColorScrollOffset = target
                }
                needsOuterLayout = true
            } else if abs(outerColorScrollVelocity) > 0.01 {
                outerColorScrollOffset += outerColorScrollVelocity * dt
                outerColorScrollVelocity *= pow(0.84, dt * 60)
                if outerColorScrollOffset <= 0 {
                    outerColorScrollOffset = 0
                    outerColorScrollVelocity = 0
                } else if outerColorScrollOffset >= maxOffset {
                    outerColorScrollOffset = maxOffset
                    outerColorScrollVelocity = 0
                } else if abs(outerColorScrollVelocity) < 16 {
                    outerColorScrollVelocity = 0
                }
                needsOuterLayout = true
            }
        }

        if needsFullLayout {
            applyArcGeometryLayout()
        } else {
            if needsToolLayout { layoutToolButtons(using: geo) }
            if needsOuterLayout { layoutOuterBarContent(using: geo) }
        }

        let toolSettled = toolScrollArcOffset >= 0 &&
            toolScrollArcOffset <= maxToolScrollOffset(for: geo) &&
            abs(toolScrollVelocity) < 0.01
        let outerSettled = outerColorScrollOffset >= 0 &&
            outerColorScrollOffset <= outerColorMaxOffset(for: geo) &&
            abs(outerColorScrollVelocity) < 0.01
        if !isAnimatingRightExtension && toolSettled && outerSettled {
            stopDisplayLinkIfIdle(force: true)
        }
    }

    // MARK: - Arc Geometry & Bounds

    private func buildRoundedArcPath(center: CGPoint, inner: CGFloat, outer: CGFloat,
                                     start: CGFloat, end: CGFloat, corner: CGFloat) -> UIBezierPath {
        let span = end - start
        guard span > 0.001 else { return UIBezierPath() }
        let safeCorner = min(corner, span * inner * 0.45, (outer - inner) * 0.48)
        func point(_ r: CGFloat, _ t: CGFloat) -> CGPoint {
            CGPoint(x: center.x + r * cos(t), y: center.y + r * sin(t))
        }
        let path = UIBezierPath()
        path.move(to: point(inner, start + safeCorner / inner))
        path.addQuadCurve(to: point(inner + safeCorner, start), controlPoint: point(inner, start))
        path.addLine(to: point(outer - safeCorner, start))
        path.addQuadCurve(to: point(outer, start + safeCorner / outer),
                          controlPoint: point(outer, start))
        let steps = max(16, Int(ceil(span * 18)))
        for step in 1...steps {
            let progress = CGFloat(step) / CGFloat(steps)
            path.addLine(to: point(outer,
                start + safeCorner / outer + progress * (span - 2 * safeCorner / outer)))
        }
        path.addQuadCurve(to: point(outer - safeCorner, end), controlPoint: point(outer, end))
        path.addLine(to: point(inner + safeCorner, end))
        path.addQuadCurve(to: point(inner, end - safeCorner / inner),
                          controlPoint: point(inner, end))
        for step in 1...steps {
            let progress = CGFloat(step) / CGFloat(steps)
            path.addLine(to: point(inner,
                end - safeCorner / inner - progress * (span - 2 * safeCorner / inner)))
        }
        path.close()
        return path
    }

    private func arcGeometry(overrideOuterKind: OuterBarKind? = nil) -> ArcGeometry {
        let hoverCenter = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius: CGFloat = 142.0
        let halfThickness: CGFloat = 24.3
        let inner = radius - halfThickness // 117.7 pt
        let outer = radius + halfThickness // 166.3 pt
        let innerDistance: CGFloat = 61.2 * 0.75 // 45.9 pt
        let centerOffset: CGFloat = inner - innerDistance // 71.8 pt
        let angle = (direction + 2 * .pi).truncatingRemainder(dividingBy: 2 * .pi)
        let sector = Int(angle / (.pi / 2)) & 3
        let midAngle = CGFloat((sector + 2) & 3) * .pi / 2 + .pi / 4 - 5 * .pi / 180
        let center = CGPoint(x: hoverCenter.x - centerOffset * cos(midAngle),
                             y: hoverCenter.y - centerOffset * sin(midAngle))
        let baseSpan = min(CGFloat.pi * 0.72, (.pi / 2) * (126.0 / max(1, radius)))
        let span90: CGFloat = .pi / 2
        let extraSpan = max(0, span90 - baseSpan)
        let baseStart = midAngle - baseSpan / 2
        let baseEnd = midAngle + baseSpan / 2
        let start90: CGFloat
        let end90: CGFloat
        if cos(baseStart) < cos(baseEnd) {
            start90 = baseStart - extraSpan
            end90 = baseEnd
        } else {
            start90 = baseStart
            end90 = baseEnd + extraSpan
        }

        let arcMid = (start90 + end90) * 0.5
        let baseTotalSpan: CGFloat = 100.0 * .pi / 180.0
        let origStart = arcMid - baseTotalSpan * 0.5
        let origEnd = arcMid + baseTotalSpan * 0.5
        func midPoint(_ t: CGFloat) -> CGPoint {
            CGPoint(x: center.x + radius * cos(t), y: center.y + radius * sin(t))
        }
        let origStartPt = midPoint(origStart)
        let origEndPt = midPoint(origEnd)
        let origLower = origStartPt.y >= origEndPt.y ? origStart : origEnd
        let rightShadowAngle = origStartPt.y >= origEndPt.y ? origEnd : origStart
        let stepSign: CGFloat = rightShadowAngle >= origLower ? 1 : -1

        // Symmetric 5.3 pt radial & arc margins around 38 pt left action buttons
        let buttonRadius = Self.buttonDiameter * 0.5 // 19.0 pt
        let edgeMargin = halfThickness - buttonRadius // 5.3 pt
        let dividerHalfWidth: CGFloat = 0.5
        let sBtn0 = edgeMargin + buttonRadius // 24.3 pt
        let sDivider = sBtn0 + buttonRadius + edgeMargin + dividerHalfWidth // 49.1 pt
        let sBtn1 = sDivider + dividerHalfWidth + edgeMargin + buttonRadius // 73.9 pt
        let sSecondShadow = sBtn1 + buttonRadius + edgeMargin // 98.2 pt

        let extraLeftArc: CGFloat = sSecondShadow - 88.5 // +9.7 pt to the left
        let lowerAngle = origLower - stepSign * (extraLeftArc / radius)

        // V95: Dynamic right extension past `rightShadowAngle`
        let extLength = max(0, displayedRightExtensionLength)
        let upperAngle = rightShadowAngle + stepSign * (extLength / radius)

        let start = min(lowerAngle, upperAngle)
        let end = max(lowerAngle, upperAngle)
        let corner: CGFloat = 11

        let path = buildRoundedArcPath(center: center, inner: inner, outer: outer,
                                       start: start, end: end, corner: corner)

        let theta0 = lowerAngle + stepSign * (sBtn0 / radius)
        let theta1 = lowerAngle + stepSign * (sBtn1 / radius)
        let dividerAngle = lowerAngle + stepSign * (sDivider / radius)
        let secondShadowAngle = lowerAngle + stepSign * (sSecondShadow / radius)

        let sMin = min(secondShadowAngle, rightShadowAngle)
        let sMax = max(secondShadowAngle, rightShadowAngle)
        let scrollWindowPath = buildRoundedArcPath(
            center: center, inner: inner, outer: outer,
            start: sMin, end: sMax, corner: corner)
        let scrollWindowArcLength = abs(rightShadowAngle - secondShadowAngle) * radius

        let rTheta0 = rightShadowAngle + stepSign * ((edgeMargin + buttonRadius) / radius)
        let rTheta1 = rTheta0 + stepSign * ((Self.buttonDiameter + Self.rightButtonGap) / radius)
        let rightExtPath: UIBezierPath? = extLength > 1.0
            ? buildRoundedArcPath(center: center, inner: inner, outer: outer,
                                  start: min(rightShadowAngle, upperAngle),
                                  end: max(rightShadowAngle, upperAngle),
                                  corner: corner)
            : nil

        // Concentric outer arc bar geometry depending on active/displayed outer bar kind
        let concentricGap: CGFloat = 8.0
        let outerInner = outer + concentricGap
        let outerOuter = outerInner + halfThickness * 2.0
        let outerRadius = (outerInner + outerOuter) * 0.5
        let outerKind = overrideOuterKind ?? (activeOuterBar == .none ? displayedOuterBar : activeOuterBar)

        let outerArcLength: CGFloat
        let outerCenterAngle: CGFloat
        switch outerKind {
        case .blitz, .none:
            outerArcLength = 138.0
            outerCenterAngle = theta1 + stepSign * (22.0 / outerRadius)
        case .penThickness:
            // Exactly 3 circular thickness buttons (5.3 + 38 + 6 + 38 + 6 + 38 + 5.3 = 136.6 pt)
            outerArcLength = edgeMargin * 2.0 + 3.0 * Self.buttonDiameter + 2.0 * Self.rightButtonGap
            outerCenterAngle = rTheta0
        case .penColor:
            let count = activePenOptions.colors.count
            if count > 3 {
                // 3.5 buttons long so half of the 4th swatch peeks out to signal scrolling.
                outerArcLength = edgeMargin * 2.0 + 3.5 * Self.outerColorPitch - 6.0
            } else {
                let n = CGFloat(max(1, count))
                outerArcLength = edgeMargin * 2.0 + n * Self.buttonDiameter + max(0, n - 1) * Self.rightButtonGap
            }
            outerCenterAngle = rTheta1 - stepSign * (18.0 / outerRadius)
        case .noteColor:
            let count = noteColors.count
            if count > 3 {
                outerArcLength = edgeMargin * 2.0 + 3.5 * Self.outerColorPitch - 6.0
            } else {
                let n = CGFloat(max(1, count))
                outerArcLength = edgeMargin * 2.0 + n * Self.buttonDiameter + max(0, n - 1) * Self.rightButtonGap
            }
            outerCenterAngle = rTheta0 - stepSign * (12.0 / outerRadius)
        case .formsSubTool:
            // Scrollable arc bar for all 7 Forms sub-tools (identical proportion to Note/Pen color bar).
            outerArcLength = edgeMargin * 2.0 + 3.5 * Self.outerColorPitch - 6.0
            outerCenterAngle = rTheta0 - stepSign * (12.0 / outerRadius)
        }

        let outerSpan = outerArcLength / outerRadius
        let outerStart = outerCenterAngle - outerSpan * 0.5
        let outerEnd = outerCenterAngle + outerSpan * 0.5
        // V98 (#7): Compare the ACTUAL screen X of the inner bar's `start` vs `end` endpoints
        // (`start < end` and `outerStart < outerEnd` share the exact same center). Whichever end
        // of the inner bar sits further LEFT on screen (smaller X) is ALWAYS the start of every
        // outer bar (Blitz, Dicke, Farbe) — working cleanly in ALL 4 quadrants including bottom arcs!
        let innerStartX = center.x + radius * cos(start)
        let innerEndX = center.x + radius * cos(end)
        let outerStepSign: CGFloat = innerStartX <= innerEndX ? 1 : -1
        let outerLowerAngle = outerStepSign > 0 ? outerStart : outerEnd
        let outerUpperAngle = outerStepSign > 0 ? outerEnd : outerStart
        let outerPath = buildRoundedArcPath(center: center, inner: outerInner, outer: outerOuter,
                                            start: outerStart, end: outerEnd, corner: corner)

        return ArcGeometry(path: path, outerPath: outerPath, scrollWindowPath: scrollWindowPath,
                           rightExtensionPath: rightExtPath,
                           center: center, radius: radius,
                           inner: inner, outer: outer,
                           outerInner: outerInner, outerOuter: outerOuter, outerRadius: outerRadius,
                           start: start, end: end, outerStart: outerStart, outerEnd: outerEnd,
                           outerLowerAngle: outerLowerAngle, outerUpperAngle: outerUpperAngle,
                           outerStepSign: outerStepSign,
                           outerArcLength: outerArcLength,
                           lowerAngle: lowerAngle, rightShadowAngle: rightShadowAngle,
                           upperAngle: upperAngle, stepSign: stepSign,
                           buttonAngles: [theta0, theta1],
                           rightButtonAngles: [rTheta0, rTheta1],
                           dividerAngle: dividerAngle, secondShadowAngle: secondShadowAngle,
                           scrollWindowArcLength: scrollWindowArcLength)
    }

    /// Tight bounding box of the visible Squeeze Bar arc(s) in local coordinates so
    /// NotebookView can move the Squeeze Bar all the way to every app-window edge (Req #4).
    func visibleArcBoundingBox(includeOuterBar: Bool) -> CGRect {
        let geo = arcGeometry()
        var rect = geo.path.bounds
        if includeOuterBar && activeOuterBar != .none {
            rect = rect.union(geo.outerPath.bounds)
        }
        return rect.insetBy(dx: -2, dy: -2)
    }

    /// Exact offset from `CGPoint(x: bounds.midX, y: bounds.midY)` to the Blitz Move button center.
    func moveButtonOffsetFromCenter() -> CGPoint {
        let geo = arcGeometry(overrideOuterKind: .blitz)
        let sMove: CGFloat = 24.3
        let theta = geo.outerLowerAngle + geo.outerStepSign * (sMove / geo.outerRadius)
        let cx = geo.center.x + geo.outerRadius * cos(theta)
        let cy = geo.center.y + geo.outerRadius * sin(theta)
        return CGPoint(x: cx - bounds.midX, y: cy - bounds.midY)
    }

    private func layoutToolButtons(using geo: ArcGeometry) {
        guard bounds.width > 1, bounds.height > 1 else { return }
        let d = Self.toolButtonDiameter
        let visibleMargin: CGFloat = d * 0.85
        for (index, (_, button)) in toolButtons.enumerated() {
            let itemArc = Self.toolEdgeLead + CGFloat(index) * Self.toolArcPitch - toolScrollArcOffset
            let inRange = itemArc >= -visibleMargin && itemArc <= geo.scrollWindowArcLength + visibleMargin
            button.isHidden = !inRange
            guard inRange else { continue }
            let theta = geo.secondShadowAngle + geo.stepSign * (itemArc / geo.radius)
            let cx = geo.center.x + geo.radius * cos(theta)
            let cy = geo.center.y + geo.radius * sin(theta)
            button.bounds = CGRect(x: 0, y: 0, width: d, height: d)
            button.center = CGPoint(x: cx, y: cy)
        }
    }

    private func layoutRightExtensionButtons(using geo: ArcGeometry) {
        guard bounds.width > 1, bounds.height > 1 else { return }
        let d = Self.buttonDiameter
        for (index, btn) in rightExtButtons.enumerated() where geo.rightButtonAngles.indices.contains(index) {
            let theta = geo.rightButtonAngles[index]
            let cx = geo.center.x + geo.radius * cos(theta)
            let cy = geo.center.y + geo.radius * sin(theta)
            btn.bounds = CGRect(x: 0, y: 0, width: d, height: d)
            btn.center = CGPoint(x: cx, y: cy)
        }
        // V96 (#2): Position the 3 EraserSizeButtons (28, 50, 80) along the right extension arc
        // with 4 pt gaps, clipped identically to Bar 3 by rightExtClipView + shadowOverlay border.
        let edgeMargin: CGFloat = 24.3 - Self.buttonDiameter * 0.5 // 5.3 pt
        let eraserArcCenters: [CGFloat] = [
            edgeMargin + 14.0,                    // Small (28)
            edgeMargin + 28.0 + 4.0 + 25.0,       // Medium (50)
            edgeMargin + 28.0 + 4.0 + 50.0 + 4.0 + 40.0 // Large (80)
        ]
        for (index, btn) in rightEraserButtons.enumerated() {
            let theta = geo.rightShadowAngle + geo.stepSign * (eraserArcCenters[index] / geo.radius)
            let cx = geo.center.x + geo.radius * cos(theta)
            let cy = geo.center.y + geo.radius * sin(theta)
            btn.bounds = CGRect(x: 0, y: 0, width: btn.diameter, height: btn.diameter)
            btn.center = CGPoint(x: cx, y: cy)
        }
    }

    private func layoutOuterBarContent(using geo: ArcGeometry) {
        guard bounds.width > 1, bounds.height > 1 else { return }
        let kind = activeOuterBar == .none ? displayedOuterBar : activeOuterBar
        let d = Self.buttonDiameter

        outerWrapperView.frame = bounds
        outerArcView.frame = bounds
        outerArcView.arcPath = geo.outerPath
        outerContentClipView.frame = bounds
        outerContentClipView.hitPath = geo.outerPath
        outerContentMaskLayer.frame = outerContentClipView.bounds
        outerContentMaskLayer.path = geo.outerPath.cgPath
        outerOutlineOverlay.frame = bounds
        outerOutlineOverlay.arcPath = geo.outerPath

        // Move button at slot 0 of Blitz outer bar (leftmost end on screen)
        let sMove: CGFloat = 24.3
        let moveTheta = geo.outerLowerAngle + geo.outerStepSign * (sMove / geo.outerRadius)
        moveButton.bounds = CGRect(x: 0, y: 0, width: d, height: d)
        moveButton.center = CGPoint(x: geo.center.x + geo.outerRadius * cos(moveTheta),
                                    y: geo.center.y + geo.outerRadius * sin(moveTheta))

        // 3 circular thickness buttons (smallest -> largest from leftmost end)
        for (idx, btn) in outerThicknessButtons.enumerated() {
            let s = 24.3 + CGFloat(idx) * (Self.buttonDiameter + Self.rightButtonGap)
            let theta = geo.outerLowerAngle + geo.outerStepSign * (s / geo.outerRadius)
            btn.bounds = CGRect(x: 0, y: 0, width: d, height: d)
            btn.center = CGPoint(x: geo.center.x + geo.outerRadius * cos(theta),
                                 y: geo.center.y + geo.outerRadius * sin(theta))
        }

        // Dynamic color swatches & Forms sub-tools (scrollable 3.5-long when > 3)
        let isColorBar = (kind == .penColor || kind == .noteColor)
        let isFormsBar = (kind == .formsSubTool)
        let isScrollableOuter = isColorBar || isFormsBar
        let maxOff = isScrollableOuter ? outerColorMaxOffset(for: geo) : 0
        if isScrollableOuter {
            let visibleMargin: CGFloat = d * 0.9
            let buttons = isFormsBar ? outerFormsButtons : outerColorButtons
            for (idx, btn) in buttons.enumerated() {
                let itemArc = Self.outerColorEdgeLead + CGFloat(idx) * Self.outerColorPitch - outerColorScrollOffset
                let inRange = itemArc >= -visibleMargin && itemArc <= geo.outerArcLength + visibleMargin
                btn.isHidden = !inRange
                guard inRange else { continue }
                let theta = geo.outerLowerAngle + geo.outerStepSign * (itemArc / geo.outerRadius)
                btn.bounds = CGRect(x: 0, y: 0, width: d, height: d)
                btn.center = CGPoint(x: geo.center.x + geo.outerRadius * cos(theta),
                                     y: geo.center.y + geo.outerRadius * sin(theta))
            }
            outerOutlineOverlay.edgeShadowSpec = maxOff > 0.5
                ? SecondaryRadialArcView.EdgeShadowSpec(
                    center: geo.center,
                    radius: geo.outerRadius,
                    leadingAngle: geo.outerLowerAngle,
                    trailingAngle: geo.outerUpperAngle,
                    stepSign: geo.outerStepSign,
                    showLeading: outerColorScrollOffset > 1.5,
                    showTrailing: outerColorScrollOffset < maxOff - 1.5)
                : nil
        } else {
            outerOutlineOverlay.edgeShadowSpec = nil
        }
    }

    private func applyArcGeometryLayout() {
        guard bounds.width > 1, bounds.height > 1 else { return }
        let geo = arcGeometry()

        layoutOuterBarContent(using: geo)

        normalChromeContainer.frame = bounds
        innerSurfaceView.frame = bounds
        innerSurfaceView.spec = RadialInnerSurfaceView.Spec(
            barPath: geo.path,
            center: geo.center,
            inner: geo.inner,
            outer: geo.outer,
            dividerAngle: geo.dividerAngle)

        historyScrubOverlay.frame = bounds

        toolScrollClipView.frame = bounds
        toolScrollClipView.hitPath = geo.scrollWindowPath
        toolScrollMaskLayer.frame = toolScrollClipView.bounds
        toolScrollMaskLayer.path = geo.scrollWindowPath.cgPath

        rightExtClipView.frame = bounds
        rightExtClipView.hitPath = geo.rightExtensionPath
        rightExtMaskLayer.frame = rightExtClipView.bounds
        rightExtMaskLayer.path = geo.rightExtensionPath?.cgPath

        shadowOverlay.frame = bounds
        shadowOverlay.spec = RadialShadowOverlayView.RenderSpec(
            barPath: geo.path,
            scrollWindowPath: geo.scrollWindowPath,
            center: geo.center,
            radius: geo.radius,
            rightShadowAngle: geo.rightShadowAngle,
            secondShadowAngle: geo.secondShadowAngle,
            stepSign: geo.stepSign)

        let d = Self.buttonDiameter
        if !isHistoryScrubbing {
            let theta0 = geo.buttonAngles[0]
            undoScrubButton.bounds = CGRect(x: 0, y: 0, width: d, height: d)
            undoScrubButton.center = CGPoint(
                x: geo.center.x + geo.radius * cos(theta0),
                y: geo.center.y + geo.radius * sin(theta0))
        }
        let theta1 = geo.buttonAngles[1]
        blitzButton.bounds = CGRect(x: 0, y: 0, width: d, height: d)
        blitzButton.center = CGPoint(
            x: geo.center.x + geo.radius * cos(theta1),
            y: geo.center.y + geo.radius * sin(theta1))

        layoutToolButtons(using: geo)
        layoutRightExtensionButtons(using: geo)
        innerSurfaceView.setNeedsDisplay()
    }

    // MARK: - V97 (#12): Bidirectional 1:1 Circular Undo/Redo History Scrubbing

    private func handleUndoScrubMove(start: CGPoint, current: CGPoint, wasPencil: Bool = false) {
        let geo = arcGeometry()
        if !isHistoryScrubbing {
            if scrubDidIgnoreZeroDrag { return }
            scrubEverMovedStep = false
            scrubBeganTimestamp = CACurrentMediaTime()
            scrubBeganWithPencil = wasPencil
            guard undoCount > 0 || redoCount > 0 else {
                scrubDidIgnoreZeroDrag = true
                undoScrubButton.isHighlighted = false
                return
            }

            // V97 (#12): Strictly bar-relative directions:
            // +geo.stepSign (toward Blitz & Tools inside the bar) = Redo
            // -geo.stepSign (out of the bar away from Tools)     = Undo
            let theta0 = geo.buttonAngles[0]
            let redoSign = geo.stepSign
            let undoSign = -geo.stepSign
            let maxRingSteps = Self.scrubStepsPerFullCircle
            let anglePerStep = Self.scrubAnglePerStep
            let capPaddingAngle: CGFloat = 24.3 / geo.radius

            // Measure how many steps fit in EACH direction simultaneously (capped by screen edges).
            let hostBounds: CGRect? = superview?.bounds.insetBy(dx: 4, dy: 4)
            func fitsCount(available: Int, sign: CGFloat) -> Int {
                let limit = min(available, maxRingSteps)
                guard limit > 0 else { return 0 }
                guard let host = superview, let allowed = hostBounds else { return limit }
                var fit = 0
                for k in 1...limit {
                    let testAngle = theta0 + sign * (CGFloat(k) * anglePerStep + capPaddingAngle * 0.7)
                    let outerPt = CGPoint(
                        x: geo.center.x + geo.outer * cos(testAngle),
                        y: geo.center.y + geo.outer * sin(testAngle))
                    if allowed.contains(convert(outerPt, to: host)) {
                        fit = k
                    } else {
                        break
                    }
                }
                return fit
            }

            var undoFit = fitsCount(available: undoCount, sign: undoSign)
            var redoFit = fitsCount(available: redoCount, sign: redoSign)

            // Check whether a full 360° ring fits on screen when combined steps cover the circle.
            var fullCircleFits = true
            if let host = superview, let allowed = hostBounds {
                for s in 0..<24 {
                    let a = CGFloat(s) * (.pi * 2 / 24)
                    let pt = CGPoint(x: geo.center.x + geo.outer * cos(a),
                                     y: geo.center.y + geo.outer * sin(a))
                    if !allowed.contains(convert(pt, to: host)) {
                        fullCircleFits = false
                        break
                    }
                }
            }

            let wantsFullCircle = (undoFit + redoFit >= maxRingSteps) ||
                (undoCount >= maxRingSteps && undoFit == maxRingSteps) ||
                (redoCount >= maxRingSteps && redoFit == maxRingSteps)
            let isFullCircle = wantsFullCircle && fullCircleFits

            if !isFullCircle {
                // Keep partial bidirectional arc strictly below a full circle so caps never collide.
                let maxNonOverlap = max(1, maxRingSteps - 2)
                while undoFit + redoFit > maxNonOverlap {
                    if undoFit >= redoFit && undoFit > 0 { undoFit -= 1 }
                    else if redoFit > 0 { redoFit -= 1 }
                    else { break }
                }
            }

            // V98 (#8): Pure polar angle directly from circle center relative to theta0 (radius irrelevant).
            let curAng = atan2(current.y - geo.center.y, current.x - geo.center.x)
            let initialSignedDelta = atan2(sin(curAng - theta0), cos(curAng - theta0)) * redoSign

            // Ensure at least one direction has room to scrub; if user drags into a 0-step
            // direction while the opposite side ALSO has 0 steps, ignore cleanly.
            let maxUndoReach = isFullCircle ? undoCount : undoFit
            let maxRedoReach = isFullCircle ? redoCount : redoFit
            guard maxUndoReach > 0 || maxRedoReach > 0 else {
                scrubDidIgnoreZeroDrag = true
                undoScrubButton.isHighlighted = false
                return
            }

            isHistoryScrubbing = true
            scrubRedoSign = redoSign
            scrubStartAngle = theta0
            scrubIsFullCircle = isFullCircle
            scrubUndoDisplayedSteps = undoFit
            scrubRedoDisplayedSteps = redoFit
            scrubMaxUndoReachable = maxUndoReach
            scrubMaxRedoReachable = maxRedoReach
            scrubSignedStep = 0

            if !isFullCircle {
                // One continuous rounded arc spanning [-undoFit ... +redoFit] around theta0!
                let undoEnd = theta0 - redoSign * (CGFloat(undoFit) * anglePerStep + capPaddingAngle)
                let redoEnd = theta0 + redoSign * (CGFloat(redoFit) * anglePerStep + capPaddingAngle)
                scrubPartialArcPath = buildRoundedArcPath(
                    center: geo.center, inner: geo.inner, outer: geo.outer,
                    start: min(undoEnd, redoEnd), end: max(undoEnd, redoEnd), corner: 11)
            } else {
                scrubPartialArcPath = nil
            }

            let minAngle = -CGFloat(scrubMaxUndoReachable) * anglePerStep
            let maxAngle = CGFloat(scrubMaxRedoReachable) * anglePerStep
            // V99 (#2): Track the TRUE unwrapped polar angle unclamped so overshooting a limit
            // and moving back keeps the knob pinned at the limit until the Pencil/finger actually
            // crosses back into [minAngle, maxAngle].
            scrubRawSignedAngle = initialSignedDelta
            scrubSignedAngle = max(minAngle, min(maxAngle, scrubRawSignedAngle))
            scrubLastTouchAngle = curAng

            setActiveOuterBar(.none, animated: true)
            undoScrubButton.isScrubbingActive = true
            // V98 (#8): ALWAYS keep the Undo icon (never mirror/swap to Redo icon).
            undoScrubButton.isMirroredIcon = false

            historyScrubOverlay.isHidden = false
            historyScrubOverlay.alpha = 0
            updateHistoryScrubVisuals(using: geo)

            UIView.animate(withDuration: 0.14, delay: 0,
                           options: [.beginFromCurrentState, .curveEaseOut, .allowUserInteraction]) {
                self.normalChromeContainer.alpha = 0
                self.historyScrubOverlay.alpha = 1
            }

            onHistoryScrubBegan?(scrubSignedAngle > 0)
            let initialSignedStep = max(-scrubMaxUndoReachable,
                min(scrubMaxRedoReachable, Int((scrubSignedAngle / anglePerStep).rounded())))
            if initialSignedStep != scrubSignedStep {
                scrubSignedStep = initialSignedStep
                if initialSignedStep != 0 { scrubEverMovedStep = true }
                updateHistoryScrubVisuals(using: geo)
                onHistoryScrubChanged?(abs(initialSignedStep), initialSignedStep > 0)
            }
            return
        }

        // V99 (#2): Pure unwrapped polar angle around the circle's TRUE center — NEVER clamped
        // before deriving the displayed clamped angle, so the knob follows the Pencil/finger 1:1
        // and never prematurely slides back from a limit while the input is still past the limit!
        let dxCenter = current.x - geo.center.x
        let dyCenter = current.y - geo.center.y
        guard (dxCenter * dxCenter + dyCenter * dyCenter) > 4 else { return }
        let curAng = atan2(dyCenter, dxCenter)
        let dAng = atan2(sin(curAng - scrubLastTouchAngle), cos(curAng - scrubLastTouchAngle))
        scrubLastTouchAngle = curAng

        let minAngle = -CGFloat(scrubMaxUndoReachable) * Self.scrubAnglePerStep
        let maxAngle = CGFloat(scrubMaxRedoReachable) * Self.scrubAnglePerStep
        scrubRawSignedAngle += dAng * scrubRedoSign
        scrubSignedAngle = max(minAngle, min(maxAngle, scrubRawSignedAngle))

        let targetSignedStep = max(-scrubMaxUndoReachable,
            min(scrubMaxRedoReachable, Int((scrubSignedAngle / Self.scrubAnglePerStep).rounded())))
        undoScrubButton.isMirroredIcon = false
        let didStepChange = (targetSignedStep != scrubSignedStep)
        if didStepChange {
            scrubSignedStep = targetSignedStep
            if targetSignedStep != 0 { scrubEverMovedStep = true }
            onHistoryScrubChanged?(abs(targetSignedStep), targetSignedStep > 0)
        }
        updateHistoryScrubVisuals(using: geo, elasticSnap: didStepChange)
    }

    private func updateHistoryScrubVisuals(using geo: ArcGeometry, elasticSnap: Bool = false) {
        // V100 (#1): Crisp elastic detent snapping between dividers — the knob stays
        // centered within its slot with taut rubber-band play (±0.20 slot) before popping
        // elastically across each divider into the next slot!
        let stepFloat = scrubSignedAngle / Self.scrubAnglePerStep
        let slotCenter = CGFloat(scrubSignedStep)
        let rawDelta = stepFloat - slotCenter
        let elasticPlay = max(-0.20, min(0.20, rawDelta * 0.42))
        let displayStep = slotCenter + elasticPlay
        let knobAngle = scrubStartAngle + scrubRedoSign * displayStep * Self.scrubAnglePerStep
        let targetCenter = CGPoint(
            x: geo.center.x + geo.radius * cos(knobAngle),
            y: geo.center.y + geo.radius * sin(knobAngle))

        if elasticSnap {
            UIView.animate(withDuration: 0.24, delay: 0,
                           usingSpringWithDamping: 0.72, initialSpringVelocity: 0.9,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.undoScrubButton.center = targetCenter
            }
        } else {
            UIView.animate(withDuration: 0.07, delay: 0,
                           options: [.beginFromCurrentState, .curveEaseOut, .allowUserInteraction]) {
                self.undoScrubButton.center = targetCenter
            }
        }

        historyScrubOverlay.spec = RadialHistoryScrubView.Spec(
            center: geo.center,
            radius: geo.radius,
            inner: geo.inner,
            outer: geo.outer,
            startAngle: scrubStartAngle,
            redoSign: scrubRedoSign,
            anglePerStep: Self.scrubAnglePerStep,
            isFullCircle: scrubIsFullCircle,
            fullCircleSlots: Self.scrubStepsPerFullCircle,
            undoDisplayedSteps: scrubUndoDisplayedSteps,
            redoDisplayedSteps: scrubRedoDisplayedSteps,
            maxUndoReachable: scrubMaxUndoReachable,
            maxRedoReachable: scrubMaxRedoReachable,
            currentStepFloat: stepFloat,
            partialPath: scrubPartialArcPath)
    }

    private func handleUndoScrubEnd(cancelled: Bool) {
        let wasScrubbing = isHistoryScrubbing
        let everStepped = scrubEverMovedStep
        let finalStep = scrubSignedStep
        let elapsed = CACurrentMediaTime() - scrubBeganTimestamp
        let wasPencil = scrubBeganWithPencil
        scrubDidIgnoreZeroDrag = false
        scrubEverMovedStep = false
        guard wasScrubbing else { return }

        isHistoryScrubbing = false
        scrubSignedStep = 0
        scrubRawSignedAngle = 0
        scrubSignedAngle = 0
        onHistoryScrubEnded?(cancelled)

        // V188 (#11): If the user only briefly touched & nudged Undo without ever crossing
        // into a single scrub step (`< 0.36 s`, `0` steps dragged), treat the release as a
        // normal 1-step Undo tap so slight jitter while clicking never drops the Undo!
        if !cancelled && !everStepped && finalStep == 0 && elapsed < 0.36 && canUndo {
            onUndo?(wasPencil)
        }

        let geo = arcGeometry()
        let theta0 = geo.buttonAngles[0]
        let restCenter = CGPoint(
            x: geo.center.x + geo.radius * cos(theta0),
            y: geo.center.y + geo.radius * sin(theta0))
        undoScrubButton.isScrubbingActive = false
        undoScrubButton.isMirroredIcon = false

        UIView.animate(withDuration: 0.18, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseOut, .allowUserInteraction]) {
            self.undoScrubButton.center = restCenter
            self.normalChromeContainer.alpha = 1
            self.historyScrubOverlay.alpha = 0
        } completion: { [weak self] _ in
            guard let self, !self.isHistoryScrubbing else { return }
            self.historyScrubOverlay.isHidden = true
            self.scrubPartialArcPath = nil
        }
    }

    private func makeToolButton(for tool: SqueezeTool) -> RadialCircleButton {
        let button = RadialCircleButton(frame: .zero)
        button.iconSize = Self.toolIconSize
        button.accessibilityLabel = tool.accessibilityTitle
        button.addTarget(self, action: #selector(toolButtonTapped(_:)), for: .touchUpInside)
        button.refreshArtwork()
        return button
    }

    private func installToolButtons(order: [SqueezeTool], animated: Bool = false) {
        var existing = Dictionary(uniqueKeysWithValues: toolButtons)
        var next: [(SqueezeTool, RadialCircleButton)] = []
        for (index, tool) in order.enumerated() {
            let isNew = existing[tool] == nil
            let button = existing.removeValue(forKey: tool) ?? makeToolButton(for: tool)
            button.tag = index
            button.accessibilityLabel = tool.accessibilityTitle
            next.append((tool, button))
            toolScrollClipView.addSubview(button)
            if animated && isNew {
                // V181 (#5): newly added Werkzeugpalette tools grow in instead of popping in.
                button.layer.removeAllAnimations()
                button.transform = CGAffineTransform(scaleX: 0.4, y: 0.4)
                button.alpha = 0
                button.isHidden = false
                UIView.animate(withDuration: 0.26, delay: 0,
                               usingSpringWithDamping: 0.72, initialSpringVelocity: 0.3,
                               options: [.beginFromCurrentState, .allowUserInteraction]) {
                    button.transform = .identity
                    button.alpha = 1
                }
            }
        }
        let stale = Array(existing.values)
        if animated && !stale.isEmpty {
            // V181 (#5): Werkzeuge, die aus der Werkzeugpalette entfernt werden,
            // schrumpfen weich weg statt hart zu verschwinden.
            for button in stale {
                button.layer.removeAllAnimations()
                UIView.animate(withDuration: 0.18, delay: 0,
                               options: [.beginFromCurrentState, .curveEaseIn, .allowUserInteraction]) {
                    button.transform = CGAffineTransform(scaleX: 0.1, y: 0.1)
                    button.alpha = 0
                } completion: { _ in
                    button.removeFromSuperview()
                    button.transform = .identity
                    button.alpha = 1
                }
            }
        } else {
            for (_, button) in existing {
                button.removeFromSuperview()
            }
        }
        toolButtons = next
        syncToolButtons()
    }

    /// Rebuilds the visible Squeeze Bar tool strip from the persisted, user-customized order.
    private func rebuildToolButtonsFromStore() {
        let desired = AppSettingsStore.shared.visibleSqueezeTools
        guard desired != toolButtons.map(\.0) else { return }
        installToolButtons(order: desired, animated: true)
        let geo = arcGeometry()
        let maxOffset = maxToolScrollOffset(for: geo)
        toolScrollArcOffset = max(0, min(toolScrollArcOffset, maxOffset))
        toolScrollVelocity = 0
        layoutToolButtons(using: geo)
        setNeedsLayout()
        setNeedsDisplay()
        applyArcGeometryLayout()
        setNeedsDisplay()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        applyArcGeometryLayout()
    }

    private func containsPath(_ path: UIBezierPath, point: CGPoint, tolerance: CGFloat) -> Bool {
        if path.contains(point) { return true }
        guard tolerance > 0 else { return false }
        let stroked = path.cgPath.copy(strokingWithWidth: tolerance * 2,
                                       lineCap: .round, lineJoin: .round, miterLimit: 2)
        return stroked.contains(point)
    }

    func containsArcPoint(_ point: CGPoint, tolerance: CGFloat = 6) -> Bool {
        let geo = arcGeometry()
        if isHistoryScrubbing {
            if scrubIsFullCircle {
                let d = hypot(point.x - geo.center.x, point.y - geo.center.y)
                if d >= geo.inner - tolerance && d <= geo.outer + tolerance { return true }
            } else if let partial = scrubPartialArcPath,
                      containsPath(partial, point: point, tolerance: tolerance) {
                return true
            }
            if hypot(point.x - undoScrubButton.center.x,
                     point.y - undoScrubButton.center.y) <= Self.buttonDiameter * 0.65 {
                return true
            }
        }
        if containsPath(geo.path, point: point, tolerance: tolerance) { return true }
        if activeOuterBar != .none && containsPath(geo.outerPath, point: point, tolerance: tolerance) {
            return true
        }
        return false
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard !isHidden, alpha > 0.01 else { return false }
        return containsArcPoint(point)
    }

    deinit {
        if let squeezeLayoutObserver {
            NotificationCenter.default.removeObserver(squeezeLayoutObserver)
        }
    }

    // Absorb touches & swipes on the squeeze bar so it stays open and never draws below.
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {}
}
