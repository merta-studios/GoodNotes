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
    private let chevron = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        restingColor = AppTheme.modeRest
        glyph.contentMode = .scaleAspectFit
        glyph.isUserInteractionEnabled = false
        text.font = AppTheme.futuraDemi(11)
        text.textColor = AppTheme.ink
        text.adjustsFontSizeToFitWidth = true
        text.minimumScaleFactor = 0.7
        chevron.text = "⌄"
        chevron.font = AppTheme.futuraDemi(20)
        chevron.textAlignment = .center
        chevron.textColor = text.textColor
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
        glyph.frame = CGRect(x: 4, y: 5, width: 19, height: bounds.height - 10)
        chevron.frame = CGRect(x: bounds.width - 13, y: 0, width: 11, height: bounds.height - 5)
        text.frame = CGRect(x: 24, y: 0, width: max(1, bounds.width - 37), height: bounds.height)
    }
}

final class EraserModeChoice: AccessoryButton {
    let mode: EraserMode
    private let glyph = UIImageView()
    private let caption = UILabel()

    init(mode: EraserMode) {
        self.mode = mode
        super.init(frame: .zero)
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

    override func layoutSubviews() {
        super.layoutSubviews()
        let body = bounds.inset(by: UIEdgeInsets(top: pointsUp ? 12 : 0,
                                                left: 0, bottom: pointsUp ? 0 : 12, right: 0))
        let tip = min(max(23, pointerX), bounds.width - 23)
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

// On iPadOS 26 use Apple's interactive Liquid Glass effect. Older iPads get
// adaptive system material with the same circular specular edge and depth.
final class GlassCloseButton: UIButton {
    private let glass = UIVisualEffectView()
    private let highlight = CAShapeLayer()
    var wasPressedByPencil = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        glass.effect = UIBlurEffect(style: .systemMaterial)
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            let effect = UIGlassEffect(style: .regular)
            effect.isInteractive = true
            glass.effect = effect
        }
        #endif
        glass.isUserInteractionEnabled = false
        glass.clipsToBounds = true
        insertSubview(glass, at: 0)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.19
        layer.shadowOffset = CGSize(width: 0, height: 4)
        layer.shadowRadius = 8
        highlight.fillColor = UIColor.clear.cgColor
        highlight.strokeColor = UIColor.white.withAlphaComponent(0.75).cgColor
        highlight.lineWidth = 1.6
        layer.addSublayer(highlight)
        setImage(UIImage(systemName: "xmark", withConfiguration:
            UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)), for: .normal)
        tintColor = AppTheme.ink
        adjustsImageWhenHighlighted = false
        accessibilityLabel = "Fenster schließen"
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        wasPressedByPencil = touches.contains { $0.type == .pencil }
        super.touchesBegan(touches, with: event)
    }

    override var isHighlighted: Bool { didSet {
        UIView.animate(withDuration: 0.13) {
            self.transform = self.isHighlighted
                ? CGAffineTransform(scaleX: 0.93, y: 0.93) : .identity
        }
    } }

    override func layoutSubviews() {
        super.layoutSubviews()
        glass.frame = bounds
        glass.layer.cornerRadius = bounds.width / 2
        layer.shadowPath = UIBezierPath(ovalIn: bounds).cgPath
        highlight.frame = bounds
        highlight.path = UIBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1)).cgPath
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
