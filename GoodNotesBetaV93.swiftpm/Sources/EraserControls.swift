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
        if isHighlighted != oldValue { refreshSurface(animated: true) }
    } }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        wasPressedByPencil = touches.contains { $0.type == .pencil }
        super.touchesBegan(touches, with: event)
    }

    private func refreshSurface(animated: Bool = false) {
        let color: UIColor = !highlightsSurface ? restingColor :
            isHighlighted ? (pressedSurfaceColor ?? AppTheme.pressed) :
            isSelectedMode ? (selectedSurfaceColor ?? AppTheme.selected) :
            isPencilHovered ? (hoverSurfaceColor ?? AppTheme.hover) : restingColor
        let transform = restingTransform.scaledBy(
            x: isHighlighted ? 0.94 : 1, y: isHighlighted ? 0.94 : 1)
        // Rebuilding swatches and rotating the dock must not enqueue dozens of
        // overlapping animations. Only a real hover/press gets a short fade.
        if animated && window != nil && !isHighlighted {
            UIView.animate(withDuration: 0.13, delay: 0,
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
    private let titleText = UILabel()
    private let arrow = UIImageView(image: UIImage(systemName: "chevron.right",
        withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)))
    var showsArrow = false { didSet { arrow.isHidden = !showsArrow } }
    func setLabel(_ title: String, destructive: Bool = false) {
        titleText.text = title
        titleText.textColor = destructive ? .systemRed : AppTheme.ink
        accessibilityLabel = title
    }
    override init(frame: CGRect) {
        super.init(frame: frame)
        restingColor = AppTheme.modeRest
        hoverSurfaceColor = AppTheme.pressed.withAlphaComponent(0.75)
        pressedSurfaceColor = AppTheme.pressed
        layer.cornerRadius = 22
        titleText.font = AppTheme.futuraDemi(16)
        titleText.adjustsFontSizeToFitWidth = true
        titleText.minimumScaleFactor = 0.8
        titleText.isUserInteractionEnabled = false
        addSubview(titleText)
        arrow.tintColor = .black
        arrow.contentMode = .scaleAspectFit
        arrow.isUserInteractionEnabled = false
        arrow.isHidden = true
        addSubview(arrow)
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
        titleText.frame = CGRect(x: 17, y: 0, width: bounds.width - (showsArrow ? 50 : 34),
                                 height: bounds.height)
        arrow.frame = CGRect(x: bounds.width - 34, y: (bounds.height - 17) / 2,
                             width: 17, height: 17)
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
    override func touchesShouldCancel(in view: UIView) -> Bool {
        // Never hijack horizontal slider drags or switches with vertical scroll.
        if view is UISlider || view is UISwitch { return false }
        if view is UIControl && !(view is UIButton) { return false }
        return super.touchesShouldCancel(in: view)
    }
}

final class AccessoryBubble: UIView {
    enum PointerEdge: Equatable { case top, bottom, left, right }
    var pointerEdge: PointerEdge = .top { didSet { setNeedsLayout() } }
    var pointerX: CGFloat = 55 { didSet { setNeedsLayout() } }
    var pointerY: CGFloat = 55 { didSet { setNeedsLayout() } }
    /// Clips scrolling panel content strictly inside the rounded bubble body
    /// (excluding the 12pt pointer triangle so scrolled rows never spill over
    /// the bottom edge when pointing upward).
    var clipsContentToBody = false { didSet { setNeedsLayout() } }
    private let shape = CAShapeLayer()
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
        contentView.alwaysBounceVertical = false
        contentView.delaysContentTouches = false
        contentView.canCancelContentTouches = true
        contentView.clipsToBounds = true
        // Content sits inside the body; masking here clipped native glass controls.
        addSubview(contentView)
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
    private func applyTheme() {
        shape.fillColor = AppTheme.surface.resolvedColor(with: traitCollection).cgColor
        shape.strokeColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
    }
    func pinAnimationToPointer() {
        guard bounds.width > 1, bounds.height > 1 else { return }
        let anchor: CGPoint
        switch pointerEdge {
        case .top: anchor = CGPoint(x: min(max(14, pointerX), bounds.width - 14) / bounds.width, y: 0)
        case .bottom: anchor = CGPoint(x: min(max(14, pointerX), bounds.width - 14) / bounds.width, y: 1)
        case .left: anchor = CGPoint(x: 0, y: min(max(14, pointerY), bounds.height - 14) / bounds.height)
        case .right: anchor = CGPoint(x: 1, y: min(max(14, pointerY), bounds.height - 14) / bounds.height)
        }
        guard anchor.x.isFinite, anchor.y.isFinite else { return }
        let old = CGPoint(x: bounds.width * layer.anchorPoint.x,
                          y: bounds.height * layer.anchorPoint.y)
        let new = CGPoint(x: bounds.width * anchor.x, y: bounds.height * anchor.y)
        layer.position = CGPoint(x: layer.position.x + new.x - old.x,
                                 y: layer.position.y + new.y - old.y)
        layer.anchorPoint = anchor
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        let body: CGRect
        switch pointerEdge {
        case .top: body = bounds.inset(by: UIEdgeInsets(top: 12, left: 0, bottom: 0, right: 0))
        case .bottom: body = bounds.inset(by: UIEdgeInsets(top: 0, left: 0, bottom: 12, right: 0))
        case .left: body = bounds.inset(by: UIEdgeInsets(top: 0, left: 12, bottom: 0, right: 0))
        case .right: body = bounds.inset(by: UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 12))
        }
        let tipX = min(max(body.minX + 28, pointerX), body.maxX - 28)
        let tipY = min(max(body.minY + 28, pointerY), body.maxY - 28)
        let r: CGFloat = 22, w: CGFloat = 13
        let path = UIBezierPath()
        path.move(to: CGPoint(x: body.minX + r, y: body.minY))
        if pointerEdge == .top {
            path.addLine(to: CGPoint(x: tipX - w, y: body.minY))
            path.addLine(to: CGPoint(x: tipX, y: bounds.minY))
            path.addLine(to: CGPoint(x: tipX + w, y: body.minY))
        }
        path.addLine(to: CGPoint(x: body.maxX - r, y: body.minY))
        path.addQuadCurve(to: CGPoint(x: body.maxX, y: body.minY + r),
                          controlPoint: CGPoint(x: body.maxX, y: body.minY))
        if pointerEdge == .right {
            path.addLine(to: CGPoint(x: body.maxX, y: tipY - w))
            path.addLine(to: CGPoint(x: bounds.maxX, y: tipY))
            path.addLine(to: CGPoint(x: body.maxX, y: tipY + w))
        }
        path.addLine(to: CGPoint(x: body.maxX, y: body.maxY - r))
        path.addQuadCurve(to: CGPoint(x: body.maxX - r, y: body.maxY),
                          controlPoint: CGPoint(x: body.maxX, y: body.maxY))
        if pointerEdge == .bottom {
            path.addLine(to: CGPoint(x: tipX + w, y: body.maxY))
            path.addLine(to: CGPoint(x: tipX, y: bounds.maxY))
            path.addLine(to: CGPoint(x: tipX - w, y: body.maxY))
        }
        path.addLine(to: CGPoint(x: body.minX + r, y: body.maxY))
        path.addQuadCurve(to: CGPoint(x: body.minX, y: body.maxY - r),
                          controlPoint: CGPoint(x: body.minX, y: body.maxY))
        if pointerEdge == .left {
            path.addLine(to: CGPoint(x: body.minX, y: tipY + w))
            path.addLine(to: CGPoint(x: bounds.minX, y: tipY))
            path.addLine(to: CGPoint(x: body.minX, y: tipY - w))
        }
        path.addLine(to: CGPoint(x: body.minX, y: body.minY + r))
        path.addQuadCurve(to: CGPoint(x: body.minX + r, y: body.minY),
                          controlPoint: CGPoint(x: body.minX, y: body.minY))
        path.close()
        if clipsContentToBody {
            contentView.frame = body
            contentView.layer.cornerRadius = r
            contentView.clipsToBounds = true
        } else {
            contentView.frame = bounds
            contentView.layer.cornerRadius = 0
        }
        shape.frame = bounds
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

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches { outsideTouch?(touch, touch.location(in: view)) }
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
            self.track.backgroundColor = self.isOn ? self.onTintColor : AppTheme.modeRest
            self.track.layer.borderColor = AppTheme.border.cgColor
            self.thumb.backgroundColor = .white
            self.thumb.center.x = self.isOn ? self.bounds.width - self.bounds.height / 2 : self.bounds.height / 2
            self.track.transform = self.hovered ? CGAffineTransform(scaleX: 1.035, y: 1.07) : .identity
            self.thumb.transform = self.hovered ? CGAffineTransform(scaleX: 1.12, y: 1.12) : .identity
            self.alpha = self.isEnabled ? 1 : 0.45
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
    private(set) var initialLocationInView: CGPoint = .zero

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        delegate = self
        maximumNumberOfTouches = 1
        cancelsTouchesInView = true
        delaysTouchesBegan = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        wasPressedByPencil = touches.contains { $0.type == .pencil }
        if let first = touches.first {
            initialLocationInView = first.location(in: view)
        }
        super.touchesBegan(touches, with: event)
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        let delta = translation(in: view)
        // Generous downward cone so even angled pulls from the bar's edges
        // trigger the scrub rail immediately without requiring exact verticality.
        return delta.y > 1.0 && delta.y >= abs(delta.x) * 0.25
    }
}

// An open rail: only straight separators. The gaps are square, with no gray pills.
final class UndoTimelineView: UIView {
    var steps = 0 { didSet { setNeedsDisplay() } }
    var selectedSteps = 0 { didSet { setNeedsDisplay() } }
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), steps > 0 else { return }
        ctx.setStrokeColor(AppTheme.border.resolvedColor(with: traitCollection).cgColor)
        ctx.setLineWidth(1.3)
        for step in 1...steps {
            let y = CGFloat(step) * 46
            ctx.move(to: CGPoint(x: 5, y: y))
            ctx.addLine(to: CGPoint(x: bounds.width - 5, y: y))
        }
        ctx.strokePath()
    }
}

// Empty contextual bar, deliberately pass-through until actions are defined.
private final class RadialPlaceholderButton: UIControl {
    private let bgCircle = UIView()
    private let iconView = UIImageView()
    private var hovered = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        bgCircle.isUserInteractionEnabled = false
        bgCircle.backgroundColor = .clear
        addSubview(bgCircle)

        let cfg = UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)
        iconView.image = UIImage(systemName: "wand.and.stars", withConfiguration: cfg)
        iconView.contentMode = .scaleAspectFit
        iconView.tintColor = AppTheme.ink
        iconView.isUserInteractionEnabled = false
        addSubview(iconView)

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        addGestureRecognizer(hover)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
            (btn: Self, _: UITraitCollection) in
            btn.iconView.tintColor = AppTheme.ink
            btn.applySurface(animated: false)
        }
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        bgCircle.frame = bounds
        bgCircle.layer.cornerRadius = min(bounds.width, bounds.height) * 0.5
        iconView.frame = CGRect(x: (bounds.width - 22) * 0.5,
                                y: (bounds.height - 22) * 0.5,
                                width: 22, height: 22)
    }

    var isPinnedOpen = false {
        didSet {
            guard isPinnedOpen != oldValue else { return }
            applySurface(animated: true)
        }
    }

    func setPencilHovered(_ active: Bool) {
        guard hovered != active else { return }
        hovered = active
        if !isHighlighted {
            applySurface(animated: true)
        }
    }

    func resetVisualState() {
        hovered = false
        isPinnedOpen = false
        isHighlighted = false
        bgCircle.layer.removeAllAnimations()
        bgCircle.backgroundColor = .clear
    }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            // Immediate darker gray on press; smooth animation back on release.
            applySurface(animated: !isHighlighted)
        }
    }

    private func targetBackgroundColor() -> UIColor {
        let dark = traitCollection.userInterfaceStyle == .dark
        if isHighlighted {
            return dark ? UIColor.white.withAlphaComponent(0.28)
                        : UIColor(white: 0.0, alpha: 0.19)
        }
        if hovered || isPinnedOpen {
            return dark ? UIColor.white.withAlphaComponent(0.15)
                        : UIColor(white: 0.0, alpha: 0.09)
        }
        return .clear
    }

    private func applySurface(animated: Bool) {
        let target = targetBackgroundColor()
        bgCircle.layer.removeAllAnimations()
        if animated {
            UIView.animate(withDuration: 0.22, delay: 0,
                           options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState]) {
                self.bgCircle.backgroundColor = target
            }
        } else {
            bgCircle.backgroundColor = target
        }
    }

    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        switch gesture.state {
        case .began, .changed:
            setPencilHovered(true)
        default:
            setPencilHovered(false)
        }
    }
}

private final class SecondaryRadialArcView: UIView {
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
        let dark = traitCollection.userInterfaceStyle == .dark
        ctx.addPath(path.cgPath)
        ctx.setFillColor(AppTheme.surface.cgColor)
        ctx.fillPath()
        let borderTint: UIColor = dark
            ? UIColor.white.withAlphaComponent(0.24)
            : UIColor(white: 0.78, alpha: 0.85)
        ctx.addPath(path.cgPath)
        ctx.setStrokeColor(borderTint.cgColor)
        ctx.setLineWidth(0.65)
        ctx.strokePath()
    }
}

final class EmptyRadialBar: UIView {
    private struct ArcGeometry {
        let path: UIBezierPath
        let outerPath: UIBezierPath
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
        /// Bar start is ALWAYS the lowest endpoint on screen (largest screen Y).
        let lowerAngle: CGFloat
        /// Bar end is ALWAYS the highest endpoint on screen (smallest screen Y).
        let upperAngle: CGFloat
        /// +1 when moving from lowerAngle toward upperAngle increases angle, else -1.
        let stepSign: CGFloat
        let buttonAngles: [CGFloat]
        let dividerAngle: CGFloat
        let secondShadowAngle: CGFloat
    }

    var direction: CGFloat = 0 {
        didSet {
            setNeedsLayout()
            setNeedsDisplay()
        }
    }

    private let outerArcView = SecondaryRadialArcView(frame: .zero)
    private let placeholderButtons = [RadialPlaceholderButton(frame: .zero),
                                      RadialPlaceholderButton(frame: .zero)]
    private(set) var isOuterBarVisible = false
    private var outerBarPinnedByClick = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        // V88 (#11): Interactive strictly along the visible arc(s) so tapping/swiping
        // on the squeeze bar keeps it open and never leaks strokes underneath.
        isUserInteractionEnabled = true
        outerArcView.isHidden = true
        outerArcView.alpha = 0
        addSubview(outerArcView)
        for (index, button) in placeholderButtons.enumerated() {
            button.accessibilityLabel = "Platzhalter \(index + 1)"
            if index == 1 {
                button.addTarget(self, action: #selector(secondWandTapped), for: .touchUpInside)
            }
            addSubview(button)
        }
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    @objc private func secondWandTapped() {
        outerBarPinnedByClick = true
        placeholderButtons[1].isPinnedOpen = true
        setOuterBarVisible(true, animated: true)
    }

    func resetButtonStates() {
        outerBarPinnedByClick = false
        placeholderButtons.forEach { $0.resetVisualState() }
        setOuterBarVisible(false, animated: false)
    }

    private func setOuterBarVisible(_ visible: Bool, animated: Bool) {
        guard isOuterBarVisible != visible || (visible && outerArcView.isHidden) else { return }
        isOuterBarVisible = visible
        let geo = arcGeometry()
        outerArcView.arcPath = geo.outerPath
        let originShift = CGAffineTransform(translationX: geo.center.x - bounds.midX,
                                            y: geo.center.y - bounds.midY)
        let collapsed = originShift
            .scaledBy(x: 0.88, y: 0.88)
            .translatedBy(x: -(geo.center.x - bounds.midX), y: -(geo.center.y - bounds.midY))
        outerArcView.layer.removeAllAnimations()
        if visible {
            if outerArcView.isHidden {
                outerArcView.transform = collapsed
                outerArcView.alpha = 0
                outerArcView.isHidden = false
            }
            if animated {
                UIView.animate(withDuration: 0.16, delay: 0,
                               usingSpringWithDamping: 0.86, initialSpringVelocity: 0.2,
                               options: [.beginFromCurrentState, .allowUserInteraction]) {
                    self.outerArcView.transform = .identity
                    self.outerArcView.alpha = 1
                }
            } else {
                outerArcView.transform = .identity
                outerArcView.alpha = 1
            }
        } else {
            if animated && !outerArcView.isHidden {
                UIView.animate(withDuration: 0.13, delay: 0,
                               options: [.curveEaseIn, .beginFromCurrentState, .allowUserInteraction]) {
                    self.outerArcView.transform = collapsed
                    self.outerArcView.alpha = 0
                } completion: { _ in
                    if !self.isOuterBarVisible {
                        self.outerArcView.isHidden = true
                        self.outerArcView.transform = .identity
                    }
                }
            } else {
                outerArcView.alpha = 0
                outerArcView.isHidden = true
                outerArcView.transform = .identity
            }
        }
    }

    /// Updates Pencil hover highlight on the 2 start placeholder buttons and controls
    /// the concentric secondary outer arc bar on hover/pin transitions.
    func updateHover(at point: CGPoint, active: Bool) {
        let canHover = active && !isHidden && alpha > 0.01
        var hits = [false, false]
        for (index, button) in placeholderButtons.enumerated() {
            let hit = canHover &&
                hypot(point.x - button.center.x, point.y - button.center.y) <= button.bounds.width * 0.55
            hits[index] = hit
            button.setPencilHovered(hit)
        }
        guard canHover else {
            if !outerBarPinnedByClick { setOuterBarVisible(false, animated: true) }
            return
        }
        let geo = arcGeometry()
        if hits[1] {
            setOuterBarVisible(true, animated: true)
            return
        }
        if isOuterBarVisible {
            let inOuter = containsPath(geo.outerPath, point: point, tolerance: 8)
            // Small radial bridge between wand button 1 and the concentric outer bar
            // so sliding directly outward from button 1 into the outer bar never drops hover.
            let dx = point.x - geo.center.x, dy = point.y - geo.center.y
            let r = hypot(dx, dy)
            let ang = atan2(dy, dx)
            let deltaToBtn1 = abs(atan2(sin(ang - geo.buttonAngles[1]), cos(ang - geo.buttonAngles[1])))
            let inBridge = r >= geo.inner && r <= geo.outerOuter + 6 && deltaToBtn1 <= 0.24
            if inOuter || inBridge { return }
            if !outerBarPinnedByClick {
                setOuterBarVisible(false, animated: true)
            }
        }
    }

    private func buildRoundedArcPath(center: CGPoint, inner: CGFloat, outer: CGFloat,
                                     start: CGFloat, end: CGFloat, corner: CGFloat) -> UIBezierPath {
        let span = end - start
        func point(_ r: CGFloat, _ t: CGFloat) -> CGPoint {
            CGPoint(x: center.x + r * cos(t), y: center.y + r * sin(t))
        }
        let path = UIBezierPath()
        path.move(to: point(inner, start + corner / inner))
        path.addQuadCurve(to: point(inner + corner, start), controlPoint: point(inner, start))
        path.addLine(to: point(outer - corner, start))
        path.addQuadCurve(to: point(outer, start + corner / outer),
                          controlPoint: point(outer, start))
        let steps = 24
        for step in 1...steps {
            let progress = CGFloat(step) / CGFloat(steps)
            path.addLine(to: point(outer,
                start + corner / outer + progress * (span - 2 * corner / outer)))
        }
        path.addQuadCurve(to: point(outer - corner, end), controlPoint: point(outer, end))
        path.addLine(to: point(inner + corner, end))
        path.addQuadCurve(to: point(inner, end - corner / inner),
                          controlPoint: point(inner, end))
        for step in 1...steps {
            let progress = CGFloat(step) / CGFloat(steps)
            path.addLine(to: point(inner,
                end - corner / inner - progress * (span - 2 * corner / inner)))
        }
        path.close()
        return path
    }

    /// Exact arc geometry used identically for rendering, button placement, secondary outer arc,
    /// and hit-testing (V93).
    private func arcGeometry() -> ArcGeometry {
        let hoverCenter = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius: CGFloat = 142.0
        let halfThickness: CGFloat = 24.3
        let inner = radius - halfThickness // 117.7 pt
        let outer = radius + halfThickness // 166.3 pt
        let innerDistance: CGFloat = 61.2 * 0.75 // 45.9 pt (25% closer than V91's 61.2 pt)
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
        // Keep exact 100° span and arc midpoint.
        let arcMid = (start90 + end90) * 0.5
        let span: CGFloat = 100.0 * .pi / 180.0
        let start = arcMid - span * 0.5
        let end = arcMid + span * 0.5
        let corner: CGFloat = 11
        let path = buildRoundedArcPath(center: center, inner: inner, outer: outer,
                                       start: start, end: end, corner: corner)

        func midPoint(_ t: CGFloat) -> CGPoint {
            CGPoint(x: center.x + radius * cos(t), y: center.y + radius * sin(t))
        }
        let startPt = midPoint(start)
        let endPt = midPoint(end)
        let lowerAngle = startPt.y >= endPt.y ? start : end
        let upperAngle = startPt.y >= endPt.y ? end : start
        let stepSign: CGFloat = upperAngle >= lowerAngle ? 1 : -1

        let firstArcOffset: CGFloat = 25.5
        let arcPitch: CGFloat = 41.0
        let theta0 = lowerAngle + stepSign * (firstArcOffset / radius)
        let theta1 = lowerAngle + stepSign * ((firstArcOffset + arcPitch) / radius)
        let dividerAngle = (theta0 + theta1) * 0.5
        // Rounded inward shadow starts right past button 1's outer edge (66.5 + 22.0 = 88.5 pt).
        let secondShadowAngle = lowerAngle + stepSign * ((firstArcOffset + arcPitch + 22.0) / radius)

        // Concentric outer arc bar: same circle center, same 48.6 pt thickness, 8 pt concentric gap,
        // ~3 wand buttons long (~138 pt arc length), positioned right outside wand button 1.
        let concentricGap: CGFloat = 8.0
        let outerInner = outer + concentricGap
        let outerOuter = outerInner + halfThickness * 2.0
        let outerRadius = (outerInner + outerOuter) * 0.5
        let outerArcLength: CGFloat = 3.0 * arcPitch + 15.0
        let outerSpan = outerArcLength / outerRadius
        let outerCenterAngle = theta1 + stepSign * (22.0 / outerRadius)
        let outerStart = outerCenterAngle - outerSpan * 0.5
        let outerEnd = outerCenterAngle + outerSpan * 0.5
        let outerPath = buildRoundedArcPath(center: center, inner: outerInner, outer: outerOuter,
                                            start: outerStart, end: outerEnd, corner: corner)

        return ArcGeometry(path: path, outerPath: outerPath, center: center, radius: radius,
                           inner: inner, outer: outer,
                           outerInner: outerInner, outerOuter: outerOuter, outerRadius: outerRadius,
                           start: start, end: end, outerStart: outerStart, outerEnd: outerEnd,
                           lowerAngle: lowerAngle, upperAngle: upperAngle,
                           stepSign: stepSign, buttonAngles: [theta0, theta1],
                           dividerAngle: dividerAngle, secondShadowAngle: secondShadowAngle)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 1, bounds.height > 1 else { return }
        let geo = arcGeometry()
        outerArcView.bounds = bounds
        outerArcView.center = CGPoint(x: bounds.midX, y: bounds.midY)
        outerArcView.arcPath = geo.outerPath
        let buttonDiameter: CGFloat = 38
        for (index, button) in placeholderButtons.enumerated() {
            let theta = geo.buttonAngles[index]
            let cx = geo.center.x + geo.radius * cos(theta)
            let cy = geo.center.y + geo.radius * sin(theta)
            button.bounds = CGRect(x: 0, y: 0, width: buttonDiameter, height: buttonDiameter)
            button.center = CGPoint(x: cx, y: cy)
        }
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
        if containsPath(geo.path, point: point, tolerance: tolerance) { return true }
        if isOuterBarVisible && containsPath(geo.outerPath, point: point, tolerance: tolerance) {
            return true
        }
        return false
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard !isHidden, alpha > 0.01 else { return false }
        return containsArcPoint(point)
    }

    // Absorb touches & swipes on the squeeze bar so it stays open and never draws below.
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {}

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let geo = arcGeometry()
        let path = geo.path
        let dark = traitCollection.userInterfaceStyle == .dark

        ctx.addPath(path.cgPath)
        ctx.setFillColor(AppTheme.surface.cgColor)
        ctx.fillPath()

        let edgeColor = dark
            ? UIColor(white: 0.0, alpha: 0.50).cgColor
            : UIColor(white: 0.45, alpha: 0.36).cgColor
        let midColor = dark
            ? UIColor(white: 0.0, alpha: 0.16).cgColor
            : UIColor(white: 0.45, alpha: 0.12).cgColor
        let clearColor = (dark ? UIColor.black : UIColor(white: 0.45, alpha: 1))
            .withAlphaComponent(0).cgColor

        // 1. V92 Upper-end inward-facing medium-gray edge shadow at the END of the bar (upperAngle).
        ctx.saveGState()
        ctx.addPath(path.cgPath)
        ctx.clip()
        let endMid = CGPoint(x: geo.center.x + geo.radius * cos(geo.upperAngle),
                             y: geo.center.y + geo.radius * sin(geo.upperAngle))
        let inwardFromEnd = CGPoint(x: sin(geo.upperAngle) * geo.stepSign,
                                    y: -cos(geo.upperAngle) * geo.stepSign)
        let shadowLength: CGFloat = 28
        if let gradient = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [edgeColor, midColor, clearColor] as CFArray,
            locations: [0.0, 0.45, 1.0]
        ) {
            let gradStart = CGPoint(x: endMid.x - inwardFromEnd.x * 2,
                                    y: endMid.y - inwardFromEnd.y * 2)
            let gradEnd = CGPoint(x: endMid.x + inwardFromEnd.x * shadowLength,
                                  y: endMid.y + inwardFromEnd.y * shadowLength)
            ctx.drawLinearGradient(gradient, start: gradStart, end: gradEnd,
                                   options: [.drawsBeforeStartLocation])

            // 2. V93 Reversed inward shadow right next to the 2nd wand button, pointing toward
            // the upper shadow with a curved rounded-cap start line matching the bar's rounded end!
            let sMin = min(geo.secondShadowAngle, geo.upperAngle)
            let sMax = max(geo.secondShadowAngle, geo.upperAngle)
            if sMax - sMin > 0.18 {
                let roundedCapRegion = buildRoundedArcPath(
                    center: geo.center, inner: geo.inner, outer: geo.outer,
                    start: sMin, end: sMax, corner: 11)
                ctx.saveGState()
                ctx.addPath(roundedCapRegion.cgPath)
                ctx.clip()
                let sMid = CGPoint(x: geo.center.x + geo.radius * cos(geo.secondShadowAngle),
                                   y: geo.center.y + geo.radius * sin(geo.secondShadowAngle))
                let inwardFromBtn2 = CGPoint(x: -sin(geo.secondShadowAngle) * geo.stepSign,
                                             y: cos(geo.secondShadowAngle) * geo.stepSign)
                let revStart = CGPoint(x: sMid.x - inwardFromBtn2.x * 2,
                                       y: sMid.y - inwardFromBtn2.y * 2)
                let revEnd = CGPoint(x: sMid.x + inwardFromBtn2.x * shadowLength,
                                     y: sMid.y + inwardFromBtn2.y * shadowLength)
                ctx.drawLinearGradient(gradient, start: revStart, end: revEnd,
                                       options: [.drawsBeforeStartLocation])
                ctx.restoreGState()
            }
        }
        ctx.restoreGState()

        // 3. V93 Radial divider line between the 2 wand buttons, perfectly aligned with the circle!
        let divInner = geo.inner + 10
        let divOuter = geo.outer - 10
        let dCos = cos(geo.dividerAngle), dSin = sin(geo.dividerAngle)
        ctx.saveGState()
        ctx.setStrokeColor(AppTheme.border.cgColor)
        ctx.setLineWidth(1.0)
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: geo.center.x + divInner * dCos,
                             y: geo.center.y + divInner * dSin))
        ctx.addLine(to: CGPoint(x: geo.center.x + divOuter * dCos,
                                y: geo.center.y + divOuter * dSin))
        ctx.strokePath()
        ctx.restoreGState()

        // V91 (#2): Slightly thinner and brighter/lighter border around the radial arc.
        let borderTint: UIColor = dark
            ? UIColor.white.withAlphaComponent(0.24)
            : UIColor(white: 0.78, alpha: 0.85)
        ctx.addPath(path.cgPath)
        ctx.setStrokeColor(borderTint.cgColor)
        ctx.setLineWidth(0.65)
        ctx.strokePath()
    }
}

final class GlassBackButton: GlassCloseButton {
    override init(frame: CGRect) {
        super.init(frame: frame)
        var style = configuration
        style?.image = UIImage(systemName: "chevron.left", withConfiguration:
            UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold))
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
    var suppressHoverHalo: Bool = false { didSet { updateHalo() } }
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
        pressFlash.frame = bounds
        pressFlash.layer.cornerRadius = leadingGlyphInset != nil ? 13 : 10
        hoverHalo.frame = leadingGlyphInset != nil
            ? bounds
            : CGRect(x: (bounds.width - 42) / 2, y: (bounds.height - 42) / 2,
                     width: 42, height: 42)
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
