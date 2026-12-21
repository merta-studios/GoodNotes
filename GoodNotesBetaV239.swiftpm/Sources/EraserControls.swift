import UIKit

// Original-rendered artwork stays unchanged; only the button surface animates.
// Image-bearing controls use explicit artwork/configuration rather than the
// deprecated UIButton image-state flags (size rings draw their own content).
class AccessoryButton: UIButton {
    var isPencilHovered = false { didSet { if oldValue != isPencilHovered { refreshSurface(animated: true) } } }
    var isSelectedMode = false { didSet { if oldValue != isSelectedMode { refreshSurface(animated: true) } } }
    var restingColor: UIColor = .clear { didSet { refreshSurface() } }
    var highlightsSurface = true { didSet { refreshSurface() } }
    var selectedSurfaceColor: UIColor? { didSet { refreshSurface() } }
    var pressedSurfaceColor: UIColor? { didSet { refreshSurface() } }
    var hoverSurfaceColor: UIColor? { didSet { refreshSurface() } }
    var restingTransform: CGAffineTransform = .identity {
        didSet { if restingTransform != oldValue { refreshSurface() } }
    }
    var wasPressedByPencil = false
    var animatePressScale = false
    /// V107 (#6): When true, always enforces full capsule corner radius (`bounds.height / 2`)
    /// so pill buttons stay perfectly rounded during hover, highlight, and press-scale animations!
    var usesCapsuleCorners = false { didSet { setNeedsLayout() } }
    var onPressedChange: (() -> Void)?
    private var lastPressAnimationTime: CFTimeInterval = 0
    private var pendingReleaseWork: DispatchWorkItem?

    /// Transform-safe layout setter: updates `bounds` and `center` instead of
    /// `frame`, so laying out a superview while `transform != .identity` (e.g.
    /// mid-press `0.94×` scale animation) NEVER stretches the button background
    /// back to full size while leaving inner labels shrunk.
    func setRestingFrame(_ rect: CGRect) {
        let newSize = rect.size
        let newCenter = CGPoint(x: rect.midX, y: rect.midY)
        if bounds.size != newSize {
            bounds = CGRect(origin: .zero, size: newSize)
        }
        if center != newCenter {
            center = newCenter
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = 10
        clipsToBounds = true
        accessibilityTraits = .button
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(trackOwnHover(_:)))
        addGestureRecognizer(hover)
    }

    @objc private func trackOwnHover(_ gesture: UIHoverGestureRecognizer) {
        switch gesture.state {
        case .began, .changed: isPencilHovered = gesture.altitudeAngle > 0
        case .ended, .cancelled, .failed: isPencilHovered = false
        default: break
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override var isHighlighted: Bool { didSet {
        if isHighlighted != oldValue {
            refreshSurface(animated: true)
            onPressedChange?()
        }
    } }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        wasPressedByPencil = touches.contains { $0.type == .pencil }
        super.touchesBegan(touches, with: event)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if usesCapsuleCorners {
            layer.cornerRadius = bounds.height * 0.5
            layer.cornerCurve = .continuous
        }
    }

    private func refreshSurface(animated: Bool = false) {
        let now = CACurrentMediaTime()
        if isHighlighted {
            pendingReleaseWork?.cancel()
            pendingReleaseWork = nil
            lastPressAnimationTime = now
        } else if animated && animatePressScale && window != nil && pendingReleaseWork == nil {
            let elapsed = now - lastPressAnimationTime
            let minHold: CFTimeInterval = 0.065
            if elapsed < minHold {
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.pendingReleaseWork = nil
                    if !self.isHighlighted {
                        self.applySurfaceState(animated: true)
                    }
                }
                pendingReleaseWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + (minHold - elapsed), execute: work)
                return
            }
        }
        applySurfaceState(animated: animated)
    }

    private func applySurfaceState(animated: Bool) {
        let color: UIColor = !highlightsSurface ? restingColor :
            isHighlighted ? (pressedSurfaceColor ?? AppTheme.pressed) :
            isSelectedMode ? (selectedSurfaceColor ?? AppTheme.selected) :
            isPencilHovered ? (hoverSurfaceColor ?? AppTheme.hover) : restingColor
        let transform = restingTransform.scaledBy(
            x: isHighlighted ? 0.94 : 1, y: isHighlighted ? 0.94 : 1)
        // Rebuilding swatches and rotating the dock must not enqueue dozens of
        // overlapping animations. Only a real hover/press gets a short fade.
        if animated && window != nil && (!isHighlighted || animatePressScale) {
            UIView.animate(withDuration: animatePressScale ? 0.16 : 0.13, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.backgroundColor = color
                self.transform = transform
            }
        } else {
            layer.removeAllAnimations()
            backgroundColor = color
            self.transform = transform
        }
    }
}

final class RoundedActionButton: AccessoryButton {
    private let leadingIcon = UIImageView()
    private let titleText = UILabel()
    private let detailText = UILabel()
    private let arrow = UIImageView(image: UIImage(systemName: "chevron.right",
        withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)))
    private let checkmarkView = UIImageView(image: UIImage(systemName: "checkmark",
        withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .bold)))
    enum ArrowDirection {
        case right
        case down
    }
    private var hasLeadingIcon = false
    private var hasDetailValue = false
    var showsArrow = false { didSet { arrow.isHidden = !showsArrow; setNeedsLayout() } }
    var showsCheckmark = false { didSet { checkmarkView.isHidden = !showsCheckmark; setNeedsLayout() } }
    var titleNumberOfLines: Int {
        get { titleText.numberOfLines }
        set {
            titleText.numberOfLines = newValue
            titleText.lineBreakMode = newValue == 1 ? .byTruncatingTail : .byWordWrapping
            setNeedsLayout()
        }
    }
    var arrowDirection: ArrowDirection = .right {
        didSet {
            let sym = arrowDirection == .down ? "chevron.down" : "chevron.right"
            arrow.image = UIImage(systemName: sym,
                                  withConfiguration: UIImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold))
        }
    }
    var arrowTintColor: UIColor = .black { didSet { arrow.tintColor = arrowTintColor } }
    /// V110 (#6): Flips the downward chevron 180° when an inline expandable row (e.g. slider) is open.
    var arrowFlipped: Bool = false {
        didSet {
            guard oldValue != arrowFlipped else { return }
            arrow.transform = arrowFlipped ? CGAffineTransform(rotationAngle: .pi) : .identity
        }
    }
    /// When `true` (default), uses full stadium pill radius (`bounds.height / 2`) matching
    /// `PenPaletteViewController` & `PenSettingsViewController` action rows.
    var usesFullPillCorners = true { didSet { setNeedsLayout() } }
    var customCornerRadius: CGFloat = 22 { didSet { setNeedsLayout() } }

    /// V155 (P6): when `true`, the leading swatch sits directly BEFORE the
    /// detail value (the circle in front of "Weiß") instead of before the
    /// option title ("Papierfarbe").
    var swatchBeforeValue = false { didSet { setNeedsLayout() } }
    /// V222 (#6a): „KEIN Farbcode, nur Farbkreis" — der Swatch sitzt rechts am
    /// Value-Platz (vor dem Pfeil), auch OHNE Detailtext.
    var swatchOnlyValue = false { didSet { setNeedsLayout() } }

    /// V116 (#8): Shows the selected paper colour as a small circle directly before the
    /// option text (used by "Papierfarbe").
    func setLeadingSwatch(_ color: UIColor?) {
        if let color {
            let dot = UIGraphicsImageRenderer(size: CGSize(width: 18, height: 18)).image { ctx in
                let rect = CGRect(x: 1.5, y: 1.5, width: 15, height: 15)
                ctx.cgContext.setFillColor(color.cgColor)
                ctx.cgContext.fillEllipse(in: rect)
                ctx.cgContext.setStrokeColor(UIColor.label.withAlphaComponent(0.25).cgColor)
                ctx.cgContext.setLineWidth(1)
                ctx.cgContext.strokeEllipse(in: rect)
            }.withRenderingMode(.alwaysOriginal)
            setLeadingIcon(dot)
        } else {
            setLeadingIcon(nil)
        }
    }

    func setLabel(_ title: String, destructive: Bool = false, color: UIColor? = nil) {
        titleText.text = title
        titleText.textColor = color ?? (destructive ? .systemRed : AppTheme.ink)
        accessibilityLabel = title
        setNeedsLayout()
    }
    func setLeadingIcon(_ image: UIImage?, tintColor: UIColor? = nil) {
        if let tintColor {
            leadingIcon.image = image?.withRenderingMode(.alwaysTemplate)
            leadingIcon.tintColor = tintColor
        } else {
            leadingIcon.image = image?.withRenderingMode(.alwaysOriginal)
        }
        hasLeadingIcon = (image != nil)
        leadingIcon.isHidden = !hasLeadingIcon
        setNeedsLayout()
    }
    func setDetailValue(_ value: String?, color: UIColor = AppTheme.muted) {
        detailText.text = value
        detailText.textColor = color
        hasDetailValue = (value != nil && !(value?.isEmpty ?? true))
        detailText.isHidden = !hasDetailValue
        setNeedsLayout()
    }
    func setValueText(_ value: String?) {
        setDetailValue(value)
    }
    convenience init(title: String,
                     value: String? = nil,
                     icon: UIImage? = nil,
                     showsChevron: Bool = false) {
        self.init(frame: .zero)
        setLabel(title)
        if let value { setDetailValue(value) }
        if let icon { setLeadingIcon(icon) }
        showsArrow = showsChevron
        arrowTintColor = AppTheme.muted
        titleText.font = AppTheme.futuraMedium(14.5)
    }
    override init(frame: CGRect) {
        super.init(frame: frame)
        restingColor = AppTheme.modeRest
        hoverSurfaceColor = AppTheme.pressed.withAlphaComponent(0.75)
        pressedSurfaceColor = AppTheme.pressed
        animatePressScale = true
        layer.cornerRadius = 22
        leadingIcon.contentMode = .scaleAspectFit
        leadingIcon.isUserInteractionEnabled = false
        leadingIcon.isHidden = true
        addSubview(leadingIcon)
        titleText.font = AppTheme.futuraDemi(16)
        titleText.adjustsFontSizeToFitWidth = true
        titleText.minimumScaleFactor = 0.8
        titleText.isUserInteractionEnabled = false
        addSubview(titleText)
        detailText.font = AppTheme.futuraMedium(14.5)
        detailText.textColor = AppTheme.muted
        detailText.textAlignment = .right
        detailText.lineBreakMode = .byTruncatingTail
        detailText.isUserInteractionEnabled = false
        detailText.isHidden = true
        addSubview(detailText)
        arrow.tintColor = .black
        arrow.contentMode = .scaleAspectFit
        arrow.isUserInteractionEnabled = false
        arrow.isHidden = true
        addSubview(arrow)
        checkmarkView.tintColor = AppTheme.penSelection
        checkmarkView.contentMode = .scaleAspectFit
        checkmarkView.isUserInteractionEnabled = false
        checkmarkView.isHidden = true
        addSubview(checkmarkView)
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleButtonHover(_:)))
        addGestureRecognizer(hover)
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
    @objc private func handleButtonHover(_ recognizer: UIHoverGestureRecognizer) {
        isPencilHovered = recognizer.state == .began || recognizer.state == .changed
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = usesFullPillCorners ? (bounds.height / 2) : customCornerRadius
        // V155 (P6): with `swatchBeforeValue` the circle travels to the value
        // side, so the title column keeps the full left edge.
        // V223 (#4): „die Texte sind zu weit rechts verrutscht" — `swatchOnlyValue`
        // (Umschlag-Farbreihen) zählt WIE `hasDetailValue` für den Swatch-am-Wert-Platz;
        // sonst fiel der Swatch auf die LEADING-Position und schob den Titel auf x=50.
        let swatchAtValue = hasLeadingIcon && swatchBeforeValue && (hasDetailValue || swatchOnlyValue)
        let leftX: CGFloat
        if hasLeadingIcon && !swatchAtValue {
            let iconSize: CGFloat = 22
            leadingIcon.frame = CGRect(x: 16, y: (bounds.height - iconSize) * 0.5,
                                       width: iconSize, height: iconSize)
            leftX = leadingIcon.frame.maxX + 12
        } else {
            leftX = 17
        }
        var rightEdge = bounds.width - 17
        if showsArrow {
            arrow.frame = CGRect(x: bounds.width - 32, y: (bounds.height - 16) * 0.5,
                                 width: 15, height: 16)
            rightEdge = arrow.frame.minX - 6
        } else if showsCheckmark {
            checkmarkView.frame = CGRect(x: bounds.width - 33, y: (bounds.height - 16) * 0.5,
                                         width: 16, height: 16)
            rightEdge = checkmarkView.frame.minX - 8
        } else if checkmarkView.superview != nil {
            // Reserve trailing space if another row in the same group displays a checkmark? No, only when shown.
        }
        if hasDetailValue {
            let detailW = min(max(44, (rightEdge - leftX) * 0.52),
                              ceil(detailText.sizeThatFits(CGSize(width: rightEdge - leftX,
                                                                  height: bounds.height)).width) + 4)
            let detailX = rightEdge - detailW
            if swatchAtValue {
                let iconSize: CGFloat = 18
                let iconX = detailX - 8 - iconSize
                leadingIcon.frame = CGRect(x: iconX, y: (bounds.height - iconSize) * 0.5,
                                           width: iconSize, height: iconSize)
                detailText.frame = CGRect(x: detailX, y: 0,
                                          width: detailW, height: bounds.height)
                let titleW = max(20, iconX - leftX - 10)
                titleText.frame = CGRect(x: leftX, y: 0, width: titleW, height: bounds.height)
            } else {
                detailText.frame = CGRect(x: detailX, y: 0,
                                          width: detailW, height: bounds.height)
                let titleW = max(20, detailText.frame.minX - leftX - 8)
                titleText.frame = CGRect(x: leftX, y: 0, width: titleW, height: bounds.height)
            }
        } else if swatchOnlyValue && hasLeadingIcon && swatchBeforeValue {
            // V222 (#6a): Farbkreis am Value-Platz OHNE Text.
            let iconSize: CGFloat = 18
            leadingIcon.frame = CGRect(x: rightEdge - iconSize, y: (bounds.height - iconSize) * 0.5,
                                       width: iconSize, height: iconSize)
            titleText.frame = CGRect(x: leftX, y: 0,
                                     width: max(20, leadingIcon.frame.minX - leftX - 10),
                                     height: bounds.height)
        } else {
            titleText.frame = CGRect(x: leftX, y: 0,
                                     width: max(20, rightEdge - leftX),
                                     height: bounds.height)
        }
    }
}

// Fixed-size artwork lives in an image view, never UIButton.Configuration:
// the source files are 64pt raster assets and must NOT grow to their intrinsic
// size when a toolbar button changes selection state.
final class FittedIconButton: AccessoryButton {
    private let glyph = UIImageView()
    var iconSize: CGFloat = 30 { didSet { setNeedsLayout() } }
    var iconTrailingSpace: CGFloat = 0 { didSet { setNeedsLayout() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        glyph.contentMode = .scaleAspectFit
        glyph.isUserInteractionEnabled = false
        addSubview(glyph)
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
    func setArtwork(_ image: UIImage?) {
        glyph.image = image?.withRenderingMode(.alwaysOriginal)
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        let available = max(0, bounds.width - iconTrailingSpace)
        let size = min(iconSize, available, bounds.height - 6)
        glyph.frame = CGRect(x: (available - size) / 2, y: (bounds.height - size) / 2,
                             width: size, height: size)
    }
}

final class EraserModeButton: AccessoryButton {
    private let glyph = UIImageView()
    private let text = UILabel()
    private let chevron = UIImageView()
    var compact = false { didSet { text.isHidden = compact; setNeedsLayout() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        restingColor = AppTheme.modeRest
        selectedSurfaceColor = AppTheme.penSelection
        glyph.contentMode = .scaleAspectFit
        glyph.isUserInteractionEnabled = false
        text.font = AppTheme.futuraDemi(13)
        text.textColor = AppTheme.ink
        text.adjustsFontSizeToFitWidth = true
        text.minimumScaleFactor = 0.7
        chevron.image = UIImage(systemName: "chevron.down", withConfiguration:
            UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
        chevron.tintColor = AppTheme.muted
        chevron.contentMode = .scaleAspectFit
        chevron.isUserInteractionEnabled = false
        [glyph, text, chevron].forEach { addSubview($0) }
        accessibilityHint = "Radierertyp öffnen"
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func display(_ mode: EraserMode) {
        glyph.image = BlattwerkArtwork.fixed(mode.blattwerkIcon, traits: traitCollection)
        text.text = mode.title
        accessibilityLabel = "Radierertyp: \(mode.title)"
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if compact {
            // Side docks: icon and arrow sit beside each other in one square.
            glyph.frame = CGRect(x: 3, y: (bounds.height - 20) / 2, width: 20, height: 20)
            chevron.frame = CGRect(x: bounds.width - 13, y: (bounds.height - 10) / 2,
                                   width: 10, height: 10)
        } else {
            glyph.frame = CGRect(x: 5, y: 3, width: 32, height: bounds.height - 6)
            chevron.frame = CGRect(x: bounds.width - 22, y: (bounds.height - 15) / 2,
                                   width: 16, height: 15)
            text.frame = CGRect(x: 41, y: 0, width: max(1, bounds.width - 67), height: bounds.height)
        }
    }
}

final class EraserModeChoice: AccessoryButton {
    let mode: EraserMode
    private let glyph = UIImageView()
    private let caption = UILabel()

    init(mode: EraserMode) {
        self.mode = mode
        super.init(frame: .zero)
        restingColor = AppTheme.modeRest
        selectedSurfaceColor = AppTheme.penSelection
        glyph.contentMode = .scaleAspectFit
        glyph.isUserInteractionEnabled = false
        caption.font = AppTheme.futuraDemi(14)
        caption.textAlignment = .center
        caption.text = mode.title
        [glyph, caption].forEach { addSubview($0) }
        setSelected(false)
        accessibilityLabel = mode.title
    }

    required init?(coder: NSCoder) { fatalError("Use init(mode:)") }

    func setSelected(_ selected: Bool) {
        isSelectedMode = selected
        glyph.image = BlattwerkArtwork.fixed(mode.blattwerkIcon, traits: traitCollection)
        caption.textColor = selected ? .white : AppTheme.ink
        accessibilityTraits = selected ? [.button, .selected] : .button
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        glyph.frame = CGRect(x: (bounds.width - 58) / 2, y: 12, width: 58, height: 58)
        caption.frame = CGRect(x: 4, y: bounds.height - 32, width: bounds.width - 8, height: 25)
    }
}

// Custom vector checkerboard: transparent grid remains visible inside the
// rings, including the oversized last ring clipped by the toolbar itself.
final class EraserSizeButton: UIButton {
    let index: Int
    let diameter: CGFloat
    var isSelectedSize = false { didSet { setNeedsDisplay() } }
    var isPencilHovered = false { didSet { setNeedsDisplay() } }
    var wasPressedByPencil = false

    init(index: Int, diameter: CGFloat) {
        self.index = index
        self.diameter = diameter
        super.init(frame: .zero)
        backgroundColor = .clear
        accessibilityLabel = ["Kleiner Radierer", "Mittlerer Radierer", "Großer Radierer"][index]
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
            (view: Self, _: UITraitCollection) in view.setNeedsDisplay()
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(index:diameter:)") }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        wasPressedByPencil = touches.contains { $0.type == .pencil }
        super.touchesBegan(touches, with: event)
    }

    override var isHighlighted: Bool { didSet { setNeedsDisplay() } }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        let r = max(14, min(diameter, min(bounds.width, bounds.height)) * 0.5)
        return hypot(point.x - bounds.midX, point.y - bounds.midY) <= r + 2
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let diameter = min(self.diameter, min(bounds.width, bounds.height) - 2)
        let circle = CGRect(x: (bounds.width - diameter) / 2,
                            y: (bounds.height - diameter) / 2,
                            width: diameter, height: diameter)
        ctx.saveGState()
        ctx.addEllipse(in: circle)
        ctx.clip()
        ctx.setFillColor(AppTheme.checkerWhite.resolvedColor(with: traitCollection).cgColor)
        ctx.fill(circle)
        let step: CGFloat = 7
        for row in 0..<Int(ceil(circle.height / step)) {
            for col in 0..<Int(ceil(circle.width / step)) where (row + col).isMultiple(of: 2) {
                ctx.setFillColor(AppTheme.checkerGray.resolvedColor(with: traitCollection).cgColor)
                ctx.fill(CGRect(x: circle.minX + CGFloat(col) * step,
                                y: circle.minY + CGFloat(row) * step,
                                width: step, height: step))
            }
        }
        if isHighlighted || isPencilHovered {
            ctx.setFillColor(UIColor(white: isHighlighted ? 0.28 : 0.72, alpha: 0.18).cgColor)
            ctx.fill(circle)
        }
        ctx.restoreGState()
        ctx.setStrokeColor((isSelectedSize ? UIColor.systemBlue : AppTheme.muted)
            .resolvedColor(with: traitCollection).cgColor)
        ctx.setLineWidth(isSelectedSize ? 3.5 : 3)
        ctx.strokeEllipse(in: circle.insetBy(dx: 2, dy: 2))
    }
}

// The body's white outline and the triangular tail are one continuous
// speech-bubble shape; the tail points toward its source button.
final class BubbleScrollView: UIScrollView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        // V180: deliver touches to content (buttons) immediately instead of
        // holding them until a scroll can be ruled out. `touchesShouldCancel`
        // already re-grabs touches that turn into drags on buttons, and the
        // default `delaysContentTouches = true` is exactly why settings and
        // popover buttons felt like they reacted too late.
        delaysContentTouches = false
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func touchesShouldCancel(in view: UIView) -> Bool {
        // V103 (#12): Never hijack sliders, switches, or pickers, while ALWAYS allowing
        // drags starting on `UIButton`/`AccessoryButton` to scroll smoothly!
        if view is UISlider || view is UISwitch || view is UIPickerView { return false }
        if view is UIControl && !(view is UIButton) { return false }
        return true
    }
}

final class AccessoryBubble: UIView, UIGestureRecognizerDelegate {
    enum PointerEdge: Equatable { case top, bottom, left, right }
    var pointerEdge: PointerEdge = .top { didSet { setNeedsLayout() } }
    var pointerX: CGFloat = 55 { didSet { setNeedsLayout() } }
    var pointerY: CGFloat = 55 { didSet { setNeedsLayout() } }
    /// V239 (#5): Ohne Sprechblase — das Fenster ist ein reines, exakt
    /// zentriertes Rechteck (Squeeze-Radial-Anker statt Knopf-Anker). Der
    /// Body füllt dann die ganzen Bounds, es wird kein Zeiger gezeichnet.
    var hidesPointer = false { didSet { setNeedsLayout() } }
    /// Clips scrolling panel content strictly inside the rounded bubble body
    /// (excluding the 12pt pointer triangle so scrolled rows never spill over
    /// the bottom edge when pointing upward).
    var clipsContentToBody = false { didSet { setNeedsLayout() } }
    /// V96 (#5): Keep the pointer tip directly aligned under edge buttons (e.g. Bar 2 `…`)
    /// by reducing corner rounding instead of shifting the arrow inward.
    var prefersExactPointerPosition = false { didSet { setNeedsLayout() } }
    /// V102 (#16): In compact/multitasking windows, transforms ANY popover/window into a
    /// bottom slide-in sheet with grabber handle, pull-down-to-dismiss, and scrollable content.
    var isBottomSheet = false {
        didSet {
            sheetGrabber.isHidden = !isBottomSheet
            sheetDismissPan.isEnabled = isBottomSheet
            setNeedsLayout()
        }
    }
    var onSheetDismiss: (() -> Void)?
    /// V103 (#12): Reports normalized pull-down progress `0...1` while interactively swiping
    /// down a bottom sheet so the dimmed modal backdrop fades smoothly with the finger.
    var onSheetDragProgress: ((CGFloat) -> Void)?
    /// V104 (#7): True while the user is actively dragging a bottom sheet vertically so parent
    /// `layoutSubviews()` never resets `.frame` / `.transform` mid-drag!
    var isInteractivelyDraggingSheet: Bool { sheetDragEngaged }
    private let shape = CAShapeLayer()
    private let sheetGrabber = UIView()
    private lazy var sheetDismissPan = UIPanGestureRecognizer(target: self, action: #selector(handleSheetDismissPan(_:)))
    private weak var sheetTrackedScroll: UIScrollView?
    private var sheetDragStartedInHeader = false
    private var sheetDragEngaged = false
    private var sheetDragStartTranslationY: CGFloat = 0
    let contentView = BubbleScrollView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        applyTheme()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
            (view: Self, _: UITraitCollection) in view.applyTheme()
        }
        shape.strokeColor = UIColor.systemGray3.cgColor
        shape.lineWidth = 0.8
        shape.shadowColor = UIColor.black.cgColor
        shape.shadowOpacity = 0.18
        shape.shadowRadius = 15
        shape.shadowOffset = CGSize(width: 0, height: 8)
        layer.insertSublayer(shape, at: 0)
        contentView.backgroundColor = .clear
        contentView.showsVerticalScrollIndicator = true
        contentView.showsHorizontalScrollIndicator = false
        contentView.alwaysBounceVertical = false
        contentView.delaysContentTouches = false
        contentView.canCancelContentTouches = true
        contentView.clipsToBounds = true
        // Content sits inside the body; masking here clipped native glass controls.
        addSubview(contentView)

        sheetGrabber.backgroundColor = UIColor.systemGray3
        sheetGrabber.layer.cornerRadius = 2.5
        sheetGrabber.isUserInteractionEnabled = false
        sheetGrabber.isHidden = true
        addSubview(sheetGrabber)

        sheetDismissPan.delegate = self
        sheetDismissPan.isEnabled = false
        sheetDismissPan.cancelsTouchesInView = false
        sheetDismissPan.allowedTouchTypes = [
            NSNumber(value: UITouch.TouchType.direct.rawValue),
            NSNumber(value: UITouch.TouchType.pencil.rawValue)
        ]
        addGestureRecognizer(sheetDismissPan)
    }

    private func innermostScrollView(from view: UIView?) -> UIScrollView? {
        var cursor = view
        while let v = cursor, v !== self {
            if let sv = v as? UIScrollView, sv.isScrollEnabled,
               sv.contentSize.height > sv.bounds.height + 1 {
                return sv
            }
            cursor = v.superview
        }
        return nil
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === sheetDismissPan else {
            return super.gestureRecognizerShouldBegin(gestureRecognizer)
        }
        guard isBottomSheet else { return false }
        let vel = sheetDismissPan.velocity(in: self)
        // Must be primarily vertical drag (never hijack horizontal sliders or horizontal scroll).
        guard abs(vel.y) > abs(vel.x) * 1.05 else { return false }
        let loc = sheetDismissPan.location(in: self)
        let hit = hitTest(loc, with: nil)
        if let hit {
            var cursor: UIView? = hit
            while let v = cursor, v !== self {
                if v is UISlider || v is UIPickerView || v is UISwitch { return false }
                if v is UIControl && !(v is UIButton) { return false }
                cursor = v.superview
            }
        }
        sheetDragStartedInHeader = (loc.y <= 64)
        sheetTrackedScroll = sheetDragStartedInHeader ? nil : innermostScrollView(from: hit)
        if sheetDragStartedInHeader {
            return vel.y > -40
        }
        // V116 (#9): Body drags inside a scrollable sheet NEVER dismiss it anymore. Previously
        // any small downward movement at scroll top translated the whole sheet, so working
        // inside the sheet (card taps, arranging, small drags) kept pushing it down.
        if sheetTrackedScroll != nil { return false }
        return vel.y > -20
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === sheetDismissPan, isBottomSheet else { return false }
        if sheetDragStartedInHeader { return false }
        // V116 (#9): Body scrolling stays owned by the inner scroll view — the sheet is
        // only draggable from its header grabber, so in-sheet interaction can never
        // slide the panel down.
        return false
    }

    @objc private func handleSheetDismissPan(_ pan: UIPanGestureRecognizer) {
        guard isBottomSheet else { return }
        let rawY = pan.translation(in: superview ?? self).y
        let vy = pan.velocity(in: superview ?? self).y
        switch pan.state {
        case .began:
            // V116 (#9): Only the header grabber dismisses a sheet — body content never does.
            sheetDragEngaged = sheetDragStartedInHeader || sheetTrackedScroll == nil
            sheetDragStartTranslationY = rawY
            if sheetDragEngaged, let sv = sheetTrackedScroll {
                sv.bounces = false
                sv.contentOffset.y = 0
            }
        case .changed:
            if !sheetDragEngaged {
                // V116 (#9): A body drag never converts into a sheet dismissal.
                return
            }
            let dy = rawY - sheetDragStartTranslationY
            if let sv = sheetTrackedScroll, dy >= 0 {
                // Keep inner scroll pinned at top while interactively pulling the sheet down.
                sv.contentOffset.y = 0
            }
            if dy < 0 {
                if !sheetDragStartedInHeader, let sv = sheetTrackedScroll {
                    // User reversed upward -> release sheet back to inner scrolling cleanly!
                    sheetDragEngaged = false
                    sv.bounces = true
                    transform = .identity
                    onSheetDragProgress?(0)
                    return
                }
                // Gentle rubber-band resistance when pulling upward on the header.
                let rubber = -sqrt(max(0, -dy)) * 2.2
                transform = CGAffineTransform(translationX: 0, y: rubber)
                onSheetDragProgress?(0)
            } else {
                transform = CGAffineTransform(translationX: 0, y: dy)
                let progress = min(1, max(0, dy / max(140, bounds.height)))
                onSheetDragProgress?(progress)
            }
        case .ended, .cancelled, .failed:
            sheetTrackedScroll?.bounces = true
            let wasEngaged = sheetDragEngaged
            let dy = wasEngaged ? max(0, rawY - sheetDragStartTranslationY) : 0
            sheetDragEngaged = false
            sheetTrackedScroll = nil
            sheetDragStartedInHeader = false
            let threshold = min(84, bounds.height * 0.20)
            if pan.state == .ended && wasEngaged && (dy > threshold || (vy > 380 && dy > 10)) {
                onSheetDismiss?()
            } else {
                UIView.animate(withDuration: 0.30, delay: 0,
                               usingSpringWithDamping: 0.88, initialSpringVelocity: 0.2,
                               options: [.beginFromCurrentState, .allowUserInteraction]) {
                    self.transform = .identity
                    self.onSheetDragProgress?(0)
                }
            }
        default:
            break
        }
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
    private func applyTheme() {
        shape.fillColor = AppTheme.surface.resolvedColor(with: traitCollection).cgColor
        shape.strokeColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
    }
    func pinAnimationToPointer() {
        guard !hidesPointer, bounds.width > 1, bounds.height > 1 else { return }
        let limit: CGFloat = prefersExactPointerPosition ? 18 : 35
        let insetX = min(limit, bounds.width * 0.5)
        let insetY = min(limit, bounds.height * 0.5)
        let anchor: CGPoint
        switch pointerEdge {
        case .top: anchor = CGPoint(x: min(max(insetX, pointerX), bounds.width - insetX) / bounds.width, y: 0)
        case .bottom: anchor = CGPoint(x: min(max(insetX, pointerX), bounds.width - insetX) / bounds.width, y: 1)
        case .left: anchor = CGPoint(x: 0, y: min(max(insetY, pointerY), bounds.height - insetY) / bounds.height)
        case .right: anchor = CGPoint(x: 1, y: min(max(insetY, pointerY), bounds.height - insetY) / bounds.height)
        }
        guard anchor.x.isFinite, anchor.y.isFinite else { return }
        let old = CGPoint(x: bounds.width * layer.anchorPoint.x,
                          y: bounds.height * layer.anchorPoint.y)
        let new = CGPoint(x: bounds.width * anchor.x, y: bounds.height * anchor.y)
        layer.position = CGPoint(x: layer.position.x + new.x - old.x,
                                 y: layer.position.y + new.y - old.y)
        layer.anchorPoint = anchor
    }

    /// V109 (#1): Safely positions the bubble to match `targetFrame` regardless of whether
    /// `pinAnimationToPointer()` shifted `layer.anchorPoint` away from `(0.5, 0.5)`.
    /// Setting `center = (target.midX, target.midY)` while `anchorPoint.y == 0` shifted
    /// popovers downward by half their height — using `layer.anchorPoint` eliminates all drift.
    func setAnchorSafeFrame(_ targetFrame: CGRect) {
        let size = targetFrame.size
        bounds = CGRect(origin: .zero, size: size)
        let anchor = layer.anchorPoint
        center = CGPoint(
            x: targetFrame.minX + size.width * anchor.x,
            y: targetFrame.minY + size.height * anchor.y)
    }

    /// V109 (#1): Resets `layer.anchorPoint` cleanly back to `(0.5, 0.5)` while preserving visual frame.
    func resetAnchorToCenter() {
        let anchor = CGPoint(x: 0.5, y: 0.5)
        guard layer.anchorPoint != anchor else { return }
        let old = CGPoint(x: bounds.width * layer.anchorPoint.x,
                          y: bounds.height * layer.anchorPoint.y)
        let new = CGPoint(x: bounds.width * anchor.x, y: bounds.height * anchor.y)
        layer.position = CGPoint(x: layer.position.x + new.x - old.x,
                                 y: layer.position.y + new.y - old.y)
        layer.anchorPoint = anchor
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        if isBottomSheet {
            let r: CGFloat = 24
            let path = UIBezierPath(
                roundedRect: bounds,
                byRoundingCorners: [.topLeft, .topRight],
                cornerRadii: CGSize(width: r, height: r))
            let boundsAnim = (layer.animation(forKey: "bounds.size") as? CABasicAnimation)
                ?? (layer.animation(forKey: "bounds") as? CABasicAnimation)
                ?? (layer.animation(forKey: "position") as? CABasicAnimation)
            let oldPath = shape.presentation()?.path ?? shape.path
            shape.frame = bounds
            if let anim = boundsAnim, let oldPath {
                let pathAnim = CABasicAnimation(keyPath: "path")
                pathAnim.fromValue = oldPath
                pathAnim.toValue = path.cgPath
                pathAnim.duration = anim.duration
                pathAnim.timingFunction = anim.timingFunction
                pathAnim.fillMode = .backwards
                shape.add(pathAnim, forKey: "path")
            }
            shape.path = path.cgPath
            sheetGrabber.isHidden = false
            sheetGrabber.frame = CGRect(x: (bounds.width - 38) * 0.5, y: 8, width: 38, height: 5)
            bringSubviewToFront(sheetGrabber)
            contentView.layer.mask = nil
            contentView.layer.cornerRadius = 0
            contentView.frame = CGRect(x: 0, y: 18, width: bounds.width,
                                       height: max(1, bounds.height - 18))
            contentView.clipsToBounds = true
            let needsVerticalScroll = contentView.contentSize.height > contentView.bounds.height + 1
            let needsHorizontalScroll = contentView.contentSize.width > contentView.bounds.width + 1
            contentView.isScrollEnabled = needsVerticalScroll || needsHorizontalScroll
            contentView.alwaysBounceVertical = needsVerticalScroll
            contentView.alwaysBounceHorizontal = needsHorizontalScroll
            if !needsVerticalScroll && contentView.contentOffset.y != 0 {
                contentView.contentOffset.y = 0
            }
            if !needsHorizontalScroll && contentView.contentOffset.x != 0 {
                contentView.contentOffset.x = 0
            }
            return
        }
        sheetGrabber.isHidden = true
        let body: CGRect
        if hidesPointer {
            body = bounds
        } else {
        switch pointerEdge {
        case .top: body = bounds.inset(by: UIEdgeInsets(top: 12, left: 0, bottom: 0, right: 0))
        case .bottom: body = bounds.inset(by: UIEdgeInsets(top: 0, left: 0, bottom: 12, right: 0))
        case .left: body = bounds.inset(by: UIEdgeInsets(top: 0, left: 12, bottom: 0, right: 0))
        case .right: body = bounds.inset(by: UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 12))
        }
        }
        let w: CGFloat = 13
        var rTL: CGFloat = 22
        var rTR: CGFloat = 22
        var rBR: CGFloat = 22
        var rBL: CGFloat = 22
        let tipX: CGFloat
        let tipY: CGFloat
        if !hidesPointer && prefersExactPointerPosition {
            let edgeMin: CGFloat = w + 5
            if pointerEdge == .top || pointerEdge == .bottom {
                tipX = min(max(body.minX + edgeMin, pointerX), body.maxX - edgeMin)
                let leftAvail = min(22, max(6, floor(tipX - w - body.minX)))
                let rightAvail = min(22, max(6, floor(body.maxX - (tipX + w))))
                // V97 (#2): Only reduce the specific corner(s) adjacent to the pointer
                // instead of shrinking all four corners of the popover bubble.
                if !hidesPointer && pointerEdge == .top {
                    rTL = leftAvail
                    rTR = rightAvail
                } else {
                    rBL = leftAvail
                    rBR = rightAvail
                }
                let insetY = min(22 + w, max(0, body.height * 0.5))
                tipY = min(max(body.minY + insetY, pointerY), body.maxY - insetY)
            } else {
                tipY = min(max(body.minY + edgeMin, pointerY), body.maxY - edgeMin)
                let topAvail = min(22, max(6, floor(tipY - w - body.minY)))
                let bottomAvail = min(22, max(6, floor(body.maxY - (tipY + w))))
                if !hidesPointer && pointerEdge == .left {
                    rTL = topAvail
                    rBL = bottomAvail
                } else {
                    rTR = topAvail
                    rBR = bottomAvail
                }
                let insetX = min(22 + w, max(0, body.width * 0.5))
                tipX = min(max(body.minX + insetX, pointerX), body.maxX - insetX)
            }
        } else {
            // Keep the full pointer triangle base [tip - w, tip + w] strictly
            // inside the flat segment between the two corner arcs of radius 22.
            let insetX = min(22 + w, max(0, body.width * 0.5))
            let insetY = min(22 + w, max(0, body.height * 0.5))
            tipX = min(max(body.minX + insetX, pointerX), body.maxX - insetX)
            tipY = min(max(body.minY + insetY, pointerY), body.maxY - insetY)
        }
        let path = UIBezierPath()
        path.move(to: CGPoint(x: body.minX + rTL, y: body.minY))
        if !hidesPointer && pointerEdge == .top {
            path.addLine(to: CGPoint(x: tipX - w, y: body.minY))
            path.addLine(to: CGPoint(x: tipX, y: bounds.minY))
            path.addLine(to: CGPoint(x: tipX + w, y: body.minY))
        }
        path.addLine(to: CGPoint(x: body.maxX - rTR, y: body.minY))
        path.addQuadCurve(to: CGPoint(x: body.maxX, y: body.minY + rTR),
                          controlPoint: CGPoint(x: body.maxX, y: body.minY))
        if !hidesPointer && pointerEdge == .right {
            path.addLine(to: CGPoint(x: body.maxX, y: tipY - w))
            path.addLine(to: CGPoint(x: bounds.maxX, y: tipY))
            path.addLine(to: CGPoint(x: body.maxX, y: tipY + w))
        }
        path.addLine(to: CGPoint(x: body.maxX, y: body.maxY - rBR))
        path.addQuadCurve(to: CGPoint(x: body.maxX - rBR, y: body.maxY),
                          controlPoint: CGPoint(x: body.maxX, y: body.maxY))
        if !hidesPointer && pointerEdge == .bottom {
            path.addLine(to: CGPoint(x: tipX + w, y: body.maxY))
            path.addLine(to: CGPoint(x: tipX, y: bounds.maxY))
            path.addLine(to: CGPoint(x: tipX - w, y: body.maxY))
        }
        path.addLine(to: CGPoint(x: body.minX + rBL, y: body.maxY))
        path.addQuadCurve(to: CGPoint(x: body.minX, y: body.maxY - rBL),
                          controlPoint: CGPoint(x: body.minX, y: body.maxY))
        if !hidesPointer && pointerEdge == .left {
            path.addLine(to: CGPoint(x: body.minX, y: tipY + w))
            path.addLine(to: CGPoint(x: bounds.minX, y: tipY))
            path.addLine(to: CGPoint(x: body.minX, y: tipY - w))
        }
        path.addLine(to: CGPoint(x: body.minX, y: body.minY + rTL))
        path.addQuadCurve(to: CGPoint(x: body.minX + rTL, y: body.minY),
                          controlPoint: CGPoint(x: body.minX, y: body.minY))
        path.close()
        let boundsAnim = (layer.animation(forKey: "bounds.size") as? CABasicAnimation)
            ?? (layer.animation(forKey: "bounds") as? CABasicAnimation)
            ?? (layer.animation(forKey: "position") as? CABasicAnimation)
        if clipsContentToBody {
            contentView.frame = body
            let sameRadius = (rTL == rTR && rTR == rBR && rBR == rBL)
            if sameRadius {
                contentView.layer.mask = nil
                contentView.layer.cornerRadius = rTL
            } else {
                contentView.layer.cornerRadius = 0
                let b = CGRect(origin: .zero, size: body.size)
                let bodyMask = UIBezierPath()
                bodyMask.move(to: CGPoint(x: b.minX + rTL, y: b.minY))
                bodyMask.addLine(to: CGPoint(x: b.maxX - rTR, y: b.minY))
                bodyMask.addQuadCurve(to: CGPoint(x: b.maxX, y: b.minY + rTR),
                                      controlPoint: CGPoint(x: b.maxX, y: b.minY))
                bodyMask.addLine(to: CGPoint(x: b.maxX, y: b.maxY - rBR))
                bodyMask.addQuadCurve(to: CGPoint(x: b.maxX - rBR, y: b.maxY),
                                      controlPoint: CGPoint(x: b.maxX, y: b.maxY))
                bodyMask.addLine(to: CGPoint(x: b.minX + rBL, y: b.maxY))
                bodyMask.addQuadCurve(to: CGPoint(x: b.minX, y: b.maxY - rBL),
                                      controlPoint: CGPoint(x: b.minX, y: b.maxY))
                bodyMask.addLine(to: CGPoint(x: b.minX, y: b.minY + rTL))
                bodyMask.addQuadCurve(to: CGPoint(x: b.minX + rTL, y: b.minY),
                                      controlPoint: CGPoint(x: b.minX, y: b.minY))
                bodyMask.close()
                let maskLayer = (contentView.layer.mask as? CAShapeLayer) ?? CAShapeLayer()
                let oldMaskPath = maskLayer.presentation()?.path ?? maskLayer.path
                maskLayer.frame = b
                if let anim = boundsAnim, let oldMaskPath {
                    let pathAnim = CABasicAnimation(keyPath: "path")
                    pathAnim.fromValue = oldMaskPath
                    pathAnim.toValue = bodyMask.cgPath
                    pathAnim.duration = anim.duration
                    pathAnim.timingFunction = anim.timingFunction
                    pathAnim.fillMode = .backwards
                    maskLayer.add(pathAnim, forKey: "path")
                }
                maskLayer.path = bodyMask.cgPath
                contentView.layer.mask = maskLayer
            }
            contentView.clipsToBounds = true
        } else {
            contentView.frame = bounds
            contentView.layer.mask = nil
            contentView.layer.cornerRadius = 0
        }
        let oldPath = shape.presentation()?.path ?? shape.path
        shape.frame = bounds
        if let anim = boundsAnim, let oldPath {
            let pathAnim = CABasicAnimation(keyPath: "path")
            pathAnim.fromValue = oldPath
            pathAnim.toValue = path.cgPath
            pathAnim.duration = anim.duration
            pathAnim.timingFunction = anim.timingFunction
            pathAnim.fillMode = .backwards
            shape.add(pathAnim, forKey: "path")
        }
        shape.path = path.cgPath
        let needsVerticalScroll = contentView.contentSize.height > contentView.bounds.height + 1
        contentView.isScrollEnabled = needsVerticalScroll
        contentView.alwaysBounceVertical = needsVerticalScroll
        if !needsVerticalScroll && contentView.contentOffset.y != 0 {
            contentView.contentOffset = .zero
        }
    }
}

// Use the native UIKit button configuration, not a homemade blur/glass view.
// iPadOS 17–25 cannot render Liquid Glass; they use an adaptive pill button.
class GlassCloseButton: UIButton {
    var wasPressedByPencil = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        let image = UIImage(systemName: "xmark", withConfiguration:
            UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold))
        // Swift Playground 4.7 ships Swift 6 + the iOS 26 SDK, NOT Swift 6.2.
        // The old 6.2 gate silently selected the non-glass fallback on iPad.
        #if compiler(>=6.0)
        if #available(iOS 26.0, *) {
            var glass = UIButton.Configuration.glass()
            glass.image = image
            glass.cornerStyle = .capsule
            glass.baseForegroundColor = AppTheme.ink
            configuration = glass
        } else {
            configureLegacy(image: image)
        }
        #else
        configureLegacy(image: image)
        #endif
        accessibilityLabel = "Fenster schließen"
        isPointerInteractionEnabled = true
        // Keep UIKit's native Configuration animations for press/hover.
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    /// Updates the symbol point size cleanly (used by compact 42×42 Liquid Glass
    /// header controls in Objects & Images panels so icons aren't oversized).
    func setSymbol(name: String, pointSize: CGFloat, weight: UIImage.SymbolWeight = .semibold) {
        var style = configuration
        style?.image = UIImage(systemName: name, withConfiguration:
            UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight))
        configuration = style
    }

    /// V107 (#11): Applies a tinted Liquid Glass appearance (e.g. blue checkmark button in More Templates).
    func applyTintedGlass(background: UIColor, foreground: UIColor) {
        let currentImage = configuration?.image
        let currentTitle = configuration?.title
        #if compiler(>=6.0)
        if #available(iOS 26.0, *) {
            var glass = UIButton.Configuration.prominentGlass()
            glass.image = currentImage
            glass.title = currentTitle
            glass.cornerStyle = .capsule
            glass.baseBackgroundColor = background
            glass.baseForegroundColor = foreground
            configuration = glass
            return
        }
        #endif
        var style = UIButton.Configuration.filled()
        style.image = currentImage
        style.title = currentTitle
        style.cornerStyle = .capsule
        style.baseBackgroundColor = background
        style.baseForegroundColor = foreground
        configuration = style
    }

    private func configureLegacy(image: UIImage?) {
        var style = UIButton.Configuration.filled()
        style.image = image
        style.cornerStyle = .capsule
        style.baseBackgroundColor = AppTheme.surface
        style.baseForegroundColor = AppTheme.ink
        configuration = style
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        wasPressedByPencil = touches.contains { $0.type == .pencil }
        super.touchesBegan(touches, with: event)
    }

    // Standalone UIKit sheets have no NotebookView feedback owner. The glass
    // configuration remains UIKit-native; only the successful action signals.
    func feedback(in host: UIView) {
        let point = convert(CGPoint(x: bounds.midX, y: bounds.midY), to: host)
        if wasPressedByPencil, #available(iOS 17.5, *) {
            UICanvasFeedbackGenerator(view: host).alignmentOccurred(at: point)
        } else if #available(iOS 17.5, *) {
            UISelectionFeedbackGenerator(view: host).selectionChanged(at: point)
        } else { UISelectionFeedbackGenerator().selectionChanged() }
    }
}

// Dismissal observes the beginning of any touch outside the window without
// swallowing drawing, dragging, tool changes, or finger navigation.
final class OutsidePopoverTouch: UIGestureRecognizer {
    var outsideTouch: ((UITouch, CGPoint) -> Void)?
    var outsideTouchMoved: ((UITouch, CGPoint) -> Void)?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches { outsideTouch?(touch, touch.location(in: view)) }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches { outsideTouchMoved?(touch, touch.location(in: view)) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        state = .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        state = .failed
    }
}

// Dedicated pen-setting switch. A successful release inside this control is
// the ONLY path that changes its value and emits feedback / valueChanged.
final class PencilSwitch: UIControl {
    var wasPressedByPencil = false
    var onTintColor: UIColor = AppTheme.penSelection { didSet { updateAppearance(animated: false) } }
    var isOn = false { didSet { updateAppearance(animated: window != nil) } }
    private var hovered = false
    private let track = UIView()
    private let thumb = UIView()
    private let tactile = UIImpactFeedbackGenerator(style: .medium)
    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .button
        track.isUserInteractionEnabled = false
        thumb.isUserInteractionEnabled = false
        addSubview(track)
        addSubview(thumb)
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(hoverChanged(_:)))
        addGestureRecognizer(hover)
        updateAppearance(animated: false)
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
    override func layoutSubviews() {
        super.layoutSubviews()
        track.frame = bounds.insetBy(dx: 1, dy: 1)
        track.layer.cornerRadius = track.bounds.height / 2
        track.layer.borderWidth = 1
        thumb.bounds = CGRect(x: 0, y: 0, width: max(12, bounds.height - 8),
                             height: max(12, bounds.height - 8))
        thumb.layer.cornerRadius = thumb.bounds.height / 2
        thumb.layer.shadowColor = UIColor.black.cgColor
        thumb.layer.shadowOpacity = hovered ? 0.38 : 0.19
        thumb.layer.shadowRadius = 2
        thumb.layer.shadowOffset = CGSize(width: 0, height: 1)
        thumb.center = CGPoint(x: isOn ? bounds.width - bounds.height / 2 : bounds.height / 2,
                               y: bounds.midY)
    }
    private func updateAppearance(animated: Bool) {
        accessibilityValue = isOn ? "Ein" : "Aus"
        let changes = {
            // V96 (#7): Keep the active green track color when disabled (e.g. last active
            // Lasso/Eraser filter) and communicate locked state via uniform half-transparency.
            self.track.backgroundColor = self.isOn ? self.onTintColor : AppTheme.modeRest
            self.track.layer.borderColor = AppTheme.border.cgColor
            self.thumb.backgroundColor = .white
            self.thumb.center.x = self.isOn ? self.bounds.width - self.bounds.height / 2 : self.bounds.height / 2
            self.track.transform = (self.hovered && self.isEnabled) ? CGAffineTransform(scaleX: 1.035, y: 1.07) : .identity
            self.thumb.transform = (self.hovered && self.isEnabled) ? CGAffineTransform(scaleX: 1.12, y: 1.12) : .identity
            self.alpha = self.isEnabled ? 1 : 0.48
        }
        if animated { UIView.animate(withDuration: 0.11,
            delay: 0, options: [.beginFromCurrentState, .allowUserInteraction],
            animations: changes) }
        else { changes() }
        setNeedsLayout()
    }
    @objc private func hoverChanged(_ gesture: UIHoverGestureRecognizer) {
        let next = (gesture.state == .began || gesture.state == .changed) &&
            gesture.altitudeAngle > 0
        guard hovered != next else { return }
        hovered = next
        UIView.animate(withDuration: 0.13, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.updateAppearance(animated: false)
        }
    }
    override var isEnabled: Bool { didSet { updateAppearance(animated: false) } }
    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        guard isEnabled else { return false }
        wasPressedByPencil = touch.type == .pencil
        if !wasPressedByPencil { tactile.prepare() }
        return true
    }
    override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
        guard let touch, bounds.contains(touch.location(in: self)), isEnabled else { return }
        isOn.toggle()
        if !wasPressedByPencil { tactile.impactOccurred(); tactile.prepare() }
        sendActions(for: .valueChanged)
    }
}

// A downward pan anywhere on the history bar starts the scrub immediately;
// an ordinary tap remains a UIButton tap.
final class HistoryScrubRecognizer: UIPanGestureRecognizer, UIGestureRecognizerDelegate {
    var wasPressedByPencil = false
    /// V103 (#5): True when `historyBar` lives inside horizontal `compactStickyScroll` so
    /// horizontal swipes scroll the sticky bar while downward drags trigger History Scrub cleanly.
    var requireVerticalDominance = false
    private(set) var initialLocationInView: CGPoint = .zero
    private var initialTouchLocation: CGPoint = .zero

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        delegate = self
        maximumNumberOfTouches = 1
        cancelsTouchesInView = true
        delaysTouchesBegan = false
        allowedTouchTypes = [
            NSNumber(value: UITouch.TouchType.direct.rawValue),
            NSNumber(value: UITouch.TouchType.pencil.rawValue)
        ]
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        wasPressedByPencil = touches.contains { $0.type == .pencil }
        if let first = touches.first {
            initialLocationInView = first.location(in: view)
            initialTouchLocation = first.location(in: view?.window)
        }
        super.touchesBegan(touches, with: event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        if state == .possible, let first = touches.first {
            let cur = first.location(in: view?.window)
            let dy = cur.y - initialTouchLocation.y
            let dx = abs(cur.x - initialTouchLocation.x)
            if requireVerticalDominance {
                if dx >= 8 && dx > dy * 1.15 {
                    state = .failed
                    return
                }
                if dy >= 6 && dy >= dx * 1.1 {
                    state = .began
                }
            } else {
                // V100 (#1): Trigger scrub decisively after just 4.5 pt of downward pull
                // (even slightly angled) so top-left Undo/Redo scrubbing never drops drags.
                if dy >= 4.5 && dy >= dx * 0.25 {
                    state = .began
                }
            }
        }
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        let delta = translation(in: view)
        let vel = velocity(in: view)
        if requireVerticalDominance {
            return (delta.y > 2.0 && delta.y >= abs(delta.x) * 1.1) ||
                   (vel.y > 40 && vel.y >= abs(vel.x) * 1.1)
        }
        return (delta.y > 0.3 && delta.y >= abs(delta.x) * 0.15) ||
               (vel.y > 20 && vel.y >= abs(vel.x) * 0.25)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        false
    }
}

// An open rail: only straight separators. The gaps are square, with no gray pills.
// V100 (#1): Dividers behind/at the max-step limit smoothly fade out transparently
// just like the Squeeze Bar radial scrub track.
final class UndoTimelineView: UIView {
    var steps = 0 { didSet { setNeedsDisplay() } }
    var selectedSteps = 0 { didSet { setNeedsDisplay() } }
    var currentStepFloat: CGFloat = 0 { didSet { setNeedsDisplay() } }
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
        guard let ctx = UIGraphicsGetCurrentContext(), steps > 0 else { return }
        let base = AppTheme.border.resolvedColor(with: traitCollection)
        var r: CGFloat = 0.5, g: CGFloat = 0.5, b: CGFloat = 0.5, a: CGFloat = 1
        base.getRed(&r, green: &g, blue: &b, alpha: &a)
        ctx.setLineWidth(1.3)
        ctx.setLineCap(.round)
        // Proximity to the bottom max-step limit (0 = far away, 1 = right at max limit).
        let distToMax = max(0, CGFloat(steps) - currentStepFloat)
        let proxMax = max(0, min(1, 1.0 - distToMax / 3.5))
        for step in 1...steps {
            // Divider `step` sits at y = step * 46, separating slot (step-1) and slot (step).
            // As the user approaches/reaches `steps`, dividers closest to the bottom limit
            // fade smoothly so the terminal divider becomes transparent at max.
            let fromLimit = steps - step // 0 = last divider right before max slot
            let behindFactor: CGFloat
            switch fromLimit {
            case 0: behindFactor = 0.0
            case 1: behindFactor = 0.25
            case 2: behindFactor = 0.55
            case 3: behindFactor = 0.82
            default: behindFactor = 1.0
            }
            let alphaFactor = 1.0 - proxMax * (1.0 - behindFactor)
            guard alphaFactor > 0.01 else { continue }
            let y = CGFloat(step) * 46
            ctx.setStrokeColor(UIColor(red: r, green: g, blue: b, alpha: a * alphaFactor).cgColor)
            ctx.move(to: CGPoint(x: 5, y: y))
            ctx.addLine(to: CGPoint(x: bounds.width - 5, y: y))
            ctx.strokePath()
        }
    }
}

final class GlassBackButton: GlassCloseButton {
    override init(frame: CGRect) {
        super.init(frame: frame)
        var style = configuration
        style?.image = UIImage(systemName: "chevron.left", withConfiguration:
            UIImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold))
        configuration = style
        accessibilityLabel = "Zurück"
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
}

/// V87 (#17): Circular Liquid Glass icon button matching `GlassCloseButton`
/// for the Images window `+` import menu and Settings gear controls.
final class GlassIconButton: GlassCloseButton {
    init(systemName: String, accessibilityLabel label: String, pointSize: CGFloat = 17) {
        super.init(frame: .zero)
        var style = configuration
        style?.image = UIImage(systemName: systemName, withConfiguration:
            UIImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold))
        configuration = style
        accessibilityLabel = label
    }
    required init?(coder: NSCoder) { fatalError("Use init(systemName:accessibilityLabel:)") }
}

final class LassoModeChoice: AccessoryButton {
    let mode: LassoMode
    private let glyph = UIImageView()
    private let caption = UILabel()
    init(mode: LassoMode) {
        self.mode = mode
        super.init(frame: .zero)
        restingColor = AppTheme.modeRest
        glyph.image = BlattwerkArtwork.image(mode == .freehand ? "BWLasso" : "BWBoxLasso",
            selected: false, traits: traitCollection)
        glyph.contentMode = .scaleAspectFit
        glyph.isUserInteractionEnabled = false
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
            (choice: Self, _: UITraitCollection) in choice.setSelected(choice.isSelectedMode)
        }
        caption.text = mode == .freehand ? "Lasso" : "Box"
        caption.font = AppTheme.futuraDemi(15)
        caption.textAlignment = .center
        caption.isUserInteractionEnabled = false
        addSubview(glyph); addSubview(caption)
        accessibilityLabel = caption.text
    }
    required init?(coder: NSCoder) { fatalError("Use init(mode:)") }
    func setSelected(_ selected: Bool) {
        selectedSurfaceColor = AppTheme.penSelection
        isSelectedMode = selected
        glyph.image = BlattwerkArtwork.image(mode == .freehand ? "BWLasso" : "BWBoxLasso",
            selected: selected, traits: traitCollection)
        caption.textColor = selected ? .white : AppTheme.ink
        accessibilityTraits = selected ? [.button, .selected] : .button
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        glyph.frame = CGRect(x: (bounds.width - 55) / 2, y: 8, width: 55, height: 55)
        caption.frame = CGRect(x: 4, y: bounds.height - 29, width: bounds.width - 8, height: 24)
    }
}

// Navigation placeholders: the only side effect is visible, transient feedback.
// A white pulse never moves Bar 2's white tool-selection tile.
final class PreparedBarButton: AccessoryButton {
    private let glyph = UIImageView()
    var iconSize: CGFloat = 30 { didSet { setNeedsLayout() } }
    var leadingGlyphInset: CGFloat? = nil { didSet { setNeedsLayout() } }
    /// V98 (#6): Optional custom square size for hover halo & click flash (defaults to 42 / bounds).
    var hoverHaloSize: CGFloat = 42 { didSet { setNeedsLayout() } }
    var pressFlashSize: CGFloat? = nil { didSet { setNeedsLayout() } }
    var haloCornerRadius: CGFloat = 10 { didSet { setNeedsLayout() } }
    var suppressHoverHalo: Bool = false { didSet { updateHalo() } }
    var suppressPressFlash: Bool = false
    func setArtwork(_ image: UIImage?) {
        glyph.image = image?.withRenderingMode(.alwaysOriginal)
    }
    var onActivation: ((PreparedBarButton, Bool) -> Void)?
    var onHoverEntry: ((PreparedBarButton) -> Void)?
    private let pressFlash = UIView()
    private let hoverHalo = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = false
        highlightsSurface = false // The single shared hover halo is the only painted surface.
        hoverHalo.isUserInteractionEnabled = false
        hoverHalo.backgroundColor = AppTheme.toolHover
        hoverHalo.layer.cornerRadius = 10
        hoverHalo.alpha = 0
        addSubview(hoverHalo)
        glyph.contentMode = .scaleAspectFit
        glyph.isUserInteractionEnabled = false
        addSubview(glyph)
        hoverSurfaceColor = .clear
        pressedSurfaceColor = .clear
        pressFlash.backgroundColor = UIColor.black.withAlphaComponent(0.22)
        pressFlash.layer.cornerRadius = 10
        pressFlash.alpha = 0
        pressFlash.isUserInteractionEnabled = false
        addSubview(pressFlash)
        sendSubviewToBack(pressFlash)
        addTarget(self, action: #selector(activate), for: .touchUpInside)
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
    override func layoutSubviews() {
        super.layoutSubviews()
        if let customFlash = pressFlashSize {
            pressFlash.frame = CGRect(x: (bounds.width - customFlash) / 2,
                                      y: (bounds.height - customFlash) / 2,
                                      width: customFlash, height: customFlash)
            pressFlash.layer.cornerRadius = haloCornerRadius
        } else {
            pressFlash.frame = bounds
            pressFlash.layer.cornerRadius = leadingGlyphInset != nil ? 13 : haloCornerRadius
        }
        hoverHalo.layer.cornerRadius = leadingGlyphInset != nil ? 13 : haloCornerRadius
        hoverHalo.frame = leadingGlyphInset != nil
            ? bounds
            : CGRect(x: (bounds.width - hoverHaloSize) / 2, y: (bounds.height - hoverHaloSize) / 2,
                     width: hoverHaloSize, height: hoverHaloSize)
        let size = min(iconSize, bounds.width - 6, bounds.height - 6)
        let gx = leadingGlyphInset ?? ((bounds.width - size) / 2)
        glyph.frame = CGRect(x: gx,
                             y: (bounds.height - size) / 2 - (iconSize < 22 ? 2 : 0),
                             width: size, height: size)
    }
    override var isPencilHovered: Bool {
        didSet {
            if isPencilHovered && !oldValue { onHoverEntry?(self) }
            updateHalo()
        }
    }
    override var isHighlighted: Bool { didSet { updateHalo() } }
    private func updateHalo() {
        let show = !suppressHoverHalo && (isPencilHovered || isHighlighted)
        UIView.animate(withDuration: 0.13, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.hoverHalo.alpha = show ? 1 : 0
        }
    }
    @objc private func activate() {
        onActivation?(self, wasPressedByPencil)
        pressFlash.layer.removeAllAnimations()
        guard !suppressPressFlash else {
            pressFlash.alpha = 0
            return
        }
        pressFlash.alpha = 0.55
        UIView.animate(withDuration: 0.22, delay: 0, options: [.allowUserInteraction]) {
            self.pressFlash.alpha = 0
        }
    }
}

// UIKit can leave a button's pressed state on-screen after dismissing a menu
// without choosing an action. Never persist that temporary dark surface.
final class TransientMenuButton: AccessoryButton {
    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.38) { [weak self] in
                self?.isHighlighted = false
                self?.isPencilHovered = false
            }
        }
    }
}
