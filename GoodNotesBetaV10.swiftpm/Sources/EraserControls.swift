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
    var pointsUp = true { didSet { setNeedsLayout() } }
    var pointerX: CGFloat = 55 { didSet { setNeedsLayout() } }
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

    // Keep the arrow tip fixed on screen while the bubble scales in or out.
    func pinAnimationToPointer() {
        let newAnchor = CGPoint(x: min(max(14, pointerX), bounds.width - 14) / bounds.width,
                                y: pointsUp ? 0 : 1)
        let old = CGPoint(x: bounds.width * layer.anchorPoint.x,
                          y: bounds.height * layer.anchorPoint.y)
        let new = CGPoint(x: bounds.width * newAnchor.x,
                          y: bounds.height * newAnchor.y)
        layer.position = CGPoint(x: layer.position.x + new.x - old.x,
                                 y: layer.position.y + new.y - old.y)
        layer.anchorPoint = newAnchor
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let body = bounds.inset(by: UIEdgeInsets(top: pointsUp ? 12 : 0,
                                                left: 0, bottom: pointsUp ? 0 : 12, right: 0))
        let tip = min(max(14, pointerX), bounds.width - 14)
        let path = UIBezierPath(roundedRect: body, cornerRadius: 22)
        let tail = UIBezierPath()
        let edge = pointsUp ? body.minY : body.maxY
        let apex: CGFloat = pointsUp ? bounds.minY : bounds.maxY
        tail.move(to: CGPoint(x: tip - 13, y: edge))
        tail.addLine(to: CGPoint(x: tip, y: apex))
        tail.addLine(to: CGPoint(x: tip + 13, y: edge))
        tail.close()
        path.append(tail)
        shape.frame = bounds
        shape.path = path.cgPath
    }
}

// Use the native UIKit button configuration, not a homemade blur/glass view.
// iPadOS 17–25 cannot render Liquid Glass; they use an adaptive pill button.
final class GlassCloseButton: UIButton {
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

// Hold begins immediately; the button remains the accessibility action, while
// the recognizer owns a finger/Pencil drag well outside its small bounds.
final class HistoryScrubRecognizer: UILongPressGestureRecognizer {
    var wasPressedByPencil = false
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        wasPressedByPencil = touches.contains { $0.type == .pencil }
        super.touchesBegan(touches, with: event)
    }
}

final class UndoTimelineView: UIView {
    var steps = 0 { didSet { setNeedsDisplay() } }
    var selectedSteps = 0 { didSet { setNeedsDisplay() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let panel = UIBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), cornerRadius: 15)
        ctx.setFillColor(AppTheme.surface.resolvedColor(with: traitCollection).cgColor)
        ctx.addPath(panel.cgPath); ctx.fillPath()
        ctx.setStrokeColor(AppTheme.border.resolvedColor(with: traitCollection).cgColor)
        ctx.setLineWidth(1); ctx.addPath(panel.cgPath); ctx.strokePath()
        for step in 1...max(1, steps) where step <= steps {
            let y = CGFloat(step) * 24 + 4
            let selected = step <= selectedSteps
            ctx.setStrokeColor((selected ? UIColor.systemBlue : AppTheme.muted)
                .resolvedColor(with: traitCollection).cgColor)
            ctx.setLineWidth(selected ? 3 : 2)
            ctx.move(to: CGPoint(x: 18, y: y))
            ctx.addLine(to: CGPoint(x: bounds.width - 18, y: y))
            ctx.strokePath()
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
