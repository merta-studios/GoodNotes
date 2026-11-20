import UIKit

// The image is never dimmed: only the button SURFACE changes color.
// UIButton's default image darkening is explicitly disabled for every control.
class AccessoryButton: UIButton {
    var isPencilHovered = false { didSet { if oldValue != isPencilHovered { refreshSurface() } } }
    var isSelectedMode = false { didSet { if oldValue != isSelectedMode { refreshSurface() } } }
    var restingColor: UIColor = .clear { didSet { refreshSurface() } }
    var wasPressedByPencil = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        adjustsImageWhenHighlighted = false
        adjustsImageWhenDisabled = false
        layer.cornerRadius = 10
        clipsToBounds = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override var isHighlighted: Bool { didSet {
        if isHighlighted != oldValue { refreshSurface() }
    } }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        wasPressedByPencil = touches.contains { $0.type == .pencil }
        super.touchesBegan(touches, with: event)
    }

    private func refreshSurface() {
        let color: UIColor = isHighlighted ? AppTheme.pressed :
            isSelectedMode ? AppTheme.selected :
            isPencilHovered ? AppTheme.hover : restingColor
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.backgroundColor = color
            self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.94, y: 0.94) : .identity
        }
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
        glyph.contentMode = .scaleAspectFit
        glyph.isUserInteractionEnabled = false
        text.font = AppTheme.futuraDemi(11)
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
        glyph.image = UIImage(named: mode.iconName, in: .module, compatibleWith: nil)?
            .withRenderingMode(.alwaysOriginal)
        text.text = mode.title
        accessibilityLabel = "Radierertyp: \(mode.title)"
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if compact {
            // Side docks: icon above a real system chevron, both upright.
            glyph.frame = CGRect(x: (bounds.width - 21) / 2, y: 2, width: 21, height: 21)
            chevron.frame = CGRect(x: (bounds.width - 13) / 2, y: bounds.height - 14,
                                   width: 13, height: 11)
        } else {
            glyph.frame = CGRect(x: 6, y: 5, width: 26, height: bounds.height - 10)
            chevron.frame = CGRect(x: bounds.width - 22, y: (bounds.height - 15) / 2,
                                   width: 16, height: 15)
            text.frame = CGRect(x: 35, y: 0, width: max(1, bounds.width - 61), height: bounds.height)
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
        let image = UIImage(named: mode.iconName, in: .module, compatibleWith: nil)
        // Keep each mode's original multi-color drawing, even on a selected tile.
        glyph.image = image?.withRenderingMode(.alwaysOriginal)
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
        adjustsImageWhenHighlighted = false
        adjustsImageWhenDisabled = false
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
final class AccessoryBubble: UIView {
    enum PointerEdge: Equatable { case top, bottom, left, right }
    var pointerEdge: PointerEdge = .top { didSet { setNeedsLayout() } }
    var pointerX: CGFloat = 55 { didSet { setNeedsLayout() } }
    var pointerY: CGFloat = 55 { didSet { setNeedsLayout() } }
    private let shape = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        applyTheme()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
            (view: Self, _: UITraitCollection) in view.applyTheme()
        }
        shape.shadowColor = UIColor.black.cgColor
        shape.shadowOpacity = 0.18
        shape.shadowRadius = 15
        shape.shadowOffset = CGSize(width: 0, height: 8)
        layer.insertSublayer(shape, at: 0)
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
    private func applyTheme() {
        shape.fillColor = AppTheme.surface.resolvedColor(with: traitCollection).cgColor
    }
    func pinAnimationToPointer() {
        let anchor: CGPoint
        switch pointerEdge {
        case .top: anchor = CGPoint(x: min(max(14, pointerX), bounds.width - 14) / bounds.width, y: 0)
        case .bottom: anchor = CGPoint(x: min(max(14, pointerX), bounds.width - 14) / bounds.width, y: 1)
        case .left: anchor = CGPoint(x: 0, y: min(max(14, pointerY), bounds.height - 14) / bounds.height)
        case .right: anchor = CGPoint(x: 1, y: min(max(14, pointerY), bounds.height - 14) / bounds.height)
        }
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
        let path = UIBezierPath(roundedRect: body, cornerRadius: 22)
        let tipX = min(max(14, pointerX), bounds.width - 14)
        let tipY = min(max(14, pointerY), bounds.height - 14)
        let tail = UIBezierPath()
        switch pointerEdge {
        case .top:
            tail.move(to: CGPoint(x: tipX - 13, y: body.minY))
            tail.addLine(to: CGPoint(x: tipX, y: bounds.minY))
            tail.addLine(to: CGPoint(x: tipX + 13, y: body.minY))
        case .bottom:
            tail.move(to: CGPoint(x: tipX - 13, y: body.maxY))
            tail.addLine(to: CGPoint(x: tipX, y: bounds.maxY))
            tail.addLine(to: CGPoint(x: tipX + 13, y: body.maxY))
        case .left:
            tail.move(to: CGPoint(x: body.minX, y: tipY - 13))
            tail.addLine(to: CGPoint(x: bounds.minX, y: tipY))
            tail.addLine(to: CGPoint(x: body.minX, y: tipY + 13))
        case .right:
            tail.move(to: CGPoint(x: body.maxX, y: tipY - 13))
            tail.addLine(to: CGPoint(x: bounds.maxX, y: tipY))
            tail.addLine(to: CGPoint(x: body.maxX, y: tipY + 13))
        }
        tail.close(); path.append(tail)
        shape.frame = bounds
        shape.path = path.cgPath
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
        #if compiler(>=6.2)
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
        // Do not override Apple's pressed, hover or pointer animations.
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
}

// Dismissal observes the beginning of any touch outside the window without
// swallowing drawing, dragging, tool changes, or finger navigation.
final class OutsidePopoverTouch: UIGestureRecognizer {
    var outsideTouch: ((CGPoint) -> Void)?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches { outsideTouch?(touch.location(in: view)) }
        state = .failed
    }
}

// Standard UIKit switch visuals, with Pencil origin retained for feedback.
final class PencilSwitch: UISwitch {
    var wasPressedByPencil = false
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        wasPressedByPencil = touches.contains { $0.type == .pencil }
        super.touchesBegan(touches, with: event)
    }
}

// A normal tap stays a UIButton tap; a drag only begins after UIKit's pan
// threshold, so touching Undo no longer flashes an unwanted history rail.
final class HistoryScrubRecognizer: UIPanGestureRecognizer {
    var wasPressedByPencil = false
    private var pressedAt: TimeInterval = 0
    private var origin: CGPoint = .zero
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        wasPressedByPencil = touches.contains { $0.type == .pencil }
        if let touch = touches.first {
            pressedAt = touch.timestamp
            origin = touch.location(in: view)
        }
        super.touchesBegan(touches, with: event)
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch = touches.first, touch.timestamp - pressedAt < 0.25 {
            let point = touch.location(in: view)
            if hypot(point.x - origin.x, point.y - origin.y) > 8 {
                state = .failed // Dragging immediately is not a history scrub.
                return
            }
        }
        super.touchesMoved(touches, with: event)
    }
}

// The original 2:1 history surface stretches downward into equal-height cells.
// Lines are BETWEEN cells; the moving Undo button snaps inside each cell.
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
        let ink = AppTheme.border.resolvedColor(with: traitCollection).cgColor
        let fill = AppTheme.modeRest.resolvedColor(with: traitCollection).cgColor
        for step in 0...steps {
            let y = CGFloat(step) * 34 + 6
            ctx.setFillColor(fill)
            ctx.addPath(UIBezierPath(roundedRect: CGRect(x: 5, y: y, width: bounds.width - 10,
                                                        height: 31), cornerRadius: 9).cgPath)
            ctx.fillPath()
            if step > 0 {
                ctx.setStrokeColor(ink)
                ctx.setLineWidth(1.3)
                ctx.move(to: CGPoint(x: 12, y: y - 1.5))
                ctx.addLine(to: CGPoint(x: bounds.width - 12, y: y - 1.5))
                ctx.strokePath()
            }
        }
    }
}

// An intentionally empty, noninteractive radial shell for Pencil Pro squeeze.
// No invented menu actions are exposed before the radial UX is defined.
final class EmptyRadialBar: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
    override func draw(_ rect: CGRect) {
        let outer = UIBezierPath(ovalIn: bounds.insetBy(dx: 2, dy: 2))
        outer.append(UIBezierPath(ovalIn: bounds.insetBy(dx: 38, dy: 38)))
        outer.usesEvenOddFillRule = true
        AppTheme.surface.setFill()
        outer.fill()
        AppTheme.border.setStroke()
        UIBezierPath(ovalIn: bounds.insetBy(dx: 2, dy: 2)).stroke()
        UIBezierPath(ovalIn: bounds.insetBy(dx: 38, dy: 38)).stroke()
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

final class LassoModeChoice: AccessoryButton {
    let mode: LassoMode
    private let glyph = UIImageView()
    private let caption = UILabel()
    init(mode: LassoMode) {
        self.mode = mode
        super.init(frame: .zero)
        restingColor = AppTheme.modeRest
        glyph.image = UIImage(named: mode == .freehand ? "Lasso" : "LassoRectangle",
                              in: .module, compatibleWith: nil)?.withRenderingMode(.alwaysOriginal)
        glyph.contentMode = .scaleAspectFit
        glyph.isUserInteractionEnabled = false
        caption.text = mode == .freehand ? "Lasso" : "Rechteck"
        caption.font = AppTheme.futuraDemi(15)
        caption.textAlignment = .center
        caption.isUserInteractionEnabled = false
        addSubview(glyph); addSubview(caption)
        accessibilityLabel = caption.text
    }
    required init?(coder: NSCoder) { fatalError("Use init(mode:)") }
    func setSelected(_ selected: Bool) {
        isSelectedMode = selected
        caption.textColor = selected ? .white : AppTheme.ink
        accessibilityTraits = selected ? [.button, .selected] : .button
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        glyph.frame = CGRect(x: (bounds.width - 55) / 2, y: 8, width: 55, height: 55)
        caption.frame = CGRect(x: 4, y: bounds.height - 29, width: bounds.width - 8, height: 24)
    }
}
