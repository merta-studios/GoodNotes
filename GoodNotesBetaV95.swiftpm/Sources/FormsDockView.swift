import UIKit

enum FormsSubTool: String, CaseIterable {
    case mixed
    case roundLines
    case angularLines
    case square
    case circle
    case triangle
    case diamond
    case roundedRect

    var title: String {
        switch self {
        case .mixed: return "Gemischt Modus"
        case .roundLines: return "Runde Linien"
        case .angularLines: return "Eckige Linien"
        case .square: return "Quadrat"
        case .circle: return "Kreis"
        case .triangle: return "Dreieck"
        case .diamond: return "Karo"
        case .roundedRect: return "Abgerundetes Rechteck"
        }
    }

    var blattwerkBase: String? {
        switch self {
        case .mixed: return "B02Mixed"
        case .roundLines: return "B02Round"
        case .angularLines: return "B02Angular"
        case .square, .circle, .triangle, .diamond, .roundedRect: return nil
        }
    }
}

final class FormsToolPreferences {
    static let shared = FormsToolPreferences()
    static let defaultColorHex = "000000"

    private enum Key {
        static let subTool = "goodnotes.forms.subTool"
        static let colorHex = "goodnotes.forms.colorHex"
    }

    var selectedSubTool: FormsSubTool {
        didSet {
            UserDefaults.standard.set(selectedSubTool.rawValue, forKey: Key.subTool)
        }
    }

    var colorHex: String {
        didSet {
            UserDefaults.standard.set(colorHex, forKey: Key.colorHex)
        }
    }

    private init() {
        let savedTool = UserDefaults.standard.string(forKey: Key.subTool) ?? ""
        selectedSubTool = FormsSubTool(rawValue: savedTool) ?? .mixed
        let savedHex = UserDefaults.standard.string(forKey: Key.colorHex)
        colorHex = (savedHex?.isEmpty == false) ? savedHex! : Self.defaultColorHex
    }
}

/// V95 Bar 3 dock for the prepared Forms Tool (`.forms`).
/// Layout: [Gemischt | Runde Linien | Eckige Linien | Divider | Quadrat | Kreis | Dreieck | Karo | Stark abgerundetes Rechteck] | Divider | Dicke | Farbe
/// All 8 sub-tools belong to one mutually exclusive sliding-pill group (like PenDockView,
/// but without widening or downward chevrons since no settings popover opens for them).
final class FormsDockView: UIView {
    static let preferredWidth: CGFloat = 438

    var onSelectSubTool: ((FormsSubTool, AccessoryButton, Bool) -> Void)?
    var onThickness: ((AccessoryButton, Bool) -> Void)?
    var onColor: ((AccessoryButton, Bool) -> Void)?

    private var selectedSubTool: FormsSubTool = FormsToolPreferences.shared.selectedSubTool
    private var colorHex: String = FormsToolPreferences.shared.colorHex
    private var orientation: CGFloat = 0

    private let selectionPill = UIView()
    private let subToolHoverPill = UIView()
    private var hoveringSubTool = false

    private var subToolButtons: [(FormsSubTool, FittedIconButton)] = []
    private let groupDivider = UIView()
    private let trailingDivider = UIView()
    private let thicknessButton = AccessoryButton(frame: .zero)
    private let thicknessIcon = UIImageView()

    // Exact match to TextDockView's PenSwatchButton color control
    private let colorButton = PenSwatchButton(frame: CGRect(x: 0, y: 0, width: 34, height: 34))
    private let colorDot = UIView(frame: CGRect(x: 7, y: 7, width: 20, height: 20))
    private let colorArrow = UIImageView(image: UIImage(systemName: "chevron.down"))

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        groupDivider.backgroundColor = AppTheme.border
        groupDivider.isUserInteractionEnabled = false
        addSubview(groupDivider)

        subToolHoverPill.backgroundColor = AppTheme.toolHover
        subToolHoverPill.layer.cornerRadius = 10
        subToolHoverPill.alpha = 0
        subToolHoverPill.isUserInteractionEnabled = false
        addSubview(subToolHoverPill)

        selectionPill.backgroundColor = AppTheme.penSelection
        selectionPill.layer.cornerRadius = 10
        selectionPill.isUserInteractionEnabled = false
        addSubview(selectionPill)

        for kind in FormsSubTool.allCases {
            let button = FittedIconButton(frame: .zero)
            button.accessibilityLabel = kind.title
            button.layer.cornerRadius = 10
            button.selectedSurfaceColor = .clear
            button.hoverSurfaceColor = .clear
            button.pressedSurfaceColor = kind == selectedSubTool ? .clear : AppTheme.pressed
            button.iconSize = 27
            button.iconTrailingSpace = 0
            button.addTarget(self, action: #selector(pressSubTool(_:)), for: .touchDown)
            button.addTarget(self, action: #selector(releaseSubTool(_:)),
                             for: [.touchUpInside, .touchUpOutside, .touchCancel])
            button.addTarget(self, action: #selector(tappedSubTool(_:)), for: .touchUpInside)
            subToolButtons.append((kind, button))
            addSubview(button)
        }

        trailingDivider.backgroundColor = AppTheme.border
        trailingDivider.isUserInteractionEnabled = false
        addSubview(trailingDivider)

        thicknessButton.accessibilityLabel = "Linienstärke"
        thicknessButton.layer.cornerRadius = 10
        thicknessButton.restingColor = .clear
        thicknessButton.selectedSurfaceColor = .systemGray4
        thicknessButton.pressedSurfaceColor = .systemGray5
        thicknessButton.addTarget(self, action: #selector(tappedThickness(_:)), for: .touchUpInside)
        addSubview(thicknessButton)

        thicknessIcon.contentMode = .scaleAspectFit
        thicknessIcon.isUserInteractionEnabled = false
        thicknessButton.addSubview(thicknessIcon)

        // Exact TextDockView / PenDockView color swatch button with downward arrow
        colorButton.restingColor = .clear
        colorButton.highlightsSurface = false
        colorButton.layer.cornerRadius = 10
        colorButton.clipsToBounds = false
        colorButton.accessibilityLabel = "Formenfarbe"
        colorButton.addTarget(self, action: #selector(tappedColor(_:)), for: .touchUpInside)

        colorDot.isUserInteractionEnabled = false
        colorDot.layer.cornerRadius = 10
        colorDot.layer.borderWidth = 0.7
        colorDot.layer.borderColor = UIColor.black.withAlphaComponent(0.2).cgColor
        colorDot.layer.shadowColor = UIColor.black.cgColor
        colorDot.layer.shadowOffset = CGSize(width: 0, height: -1)
        colorDot.layer.shadowOpacity = 0.13
        colorDot.layer.shadowRadius = 1.5
        colorButton.addSubview(colorDot)
        colorButton.dot = colorDot
        colorButton.isActiveSwatch = true

        colorArrow.frame = CGRect(x: 6, y: 7, width: 8, height: 6)
        colorArrow.contentMode = .scaleAspectFit
        colorArrow.isUserInteractionEnabled = false
        colorDot.addSubview(colorArrow)
        addSubview(colorButton)

        refreshArtwork()
        refreshColorVisuals()

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
            (dock: Self, _: UITraitCollection) in
            dock.refreshArtwork()
            dock.refreshColorVisuals()
        }
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func display(subTool: FormsSubTool, colorHex: String, animated: Bool = false) {
        let changedTool = subTool != selectedSubTool
        let shouldAnimate = animated && changedTool && window != nil && bounds.width > 0
        if shouldAnimate { layoutIfNeeded() }
        let previousPill = selectionPill.layer.presentation()?.frame ?? selectionPill.frame

        selectedSubTool = subTool
        self.colorHex = colorHex

        for (kind, button) in subToolButtons {
            let isActive = kind == selectedSubTool
            button.isSelectedMode = isActive
            button.pressedSurfaceColor = isActive ? .clear : AppTheme.pressed
            button.accessibilityLabel = kind.title + (isActive ? ", ausgewählt" : "")
        }
        refreshArtwork()
        refreshColorVisuals()
        setNeedsLayout()

        if shouldAnimate {
            layoutIfNeeded()
            let targetPill = selectionPill.frame
            selectionPill.frame = previousPill
            UIView.animate(withDuration: 0.26, delay: 0,
                           options: [.beginFromCurrentState, .curveEaseInOut, .allowUserInteraction]) {
                self.selectionPill.frame = targetPill
            }
        }
    }

    func setOrientation(_ angle: CGFloat) {
        orientation = angle
        let transform = CGAffineTransform(rotationAngle: angle)
        for button in interactiveButtons {
            button.restingTransform = transform
        }
    }

    func hover(at point: CGPoint, active: Bool) {
        for button in interactiveButtons {
            let p = button.convert(point, from: self)
            button.isPencilHovered = active && !button.isHidden && button.bounds.contains(p)
        }
        let hovered = subToolButtons.first { $0.0 != selectedSubTool && $0.1.isPencilHovered }?.1
        let hovering = active && hovered != nil
        guard hovering != hoveringSubTool ||
            (hovering && hovered.map({ abs(subToolHoverPill.frame.midX - $0.center.x) > 0.5 }) == true) else {
            return
        }
        hoveringSubTool = hovering
        if let hovered {
            let side = hovered.bounds.width
            subToolHoverPill.frame = CGRect(x: hovered.center.x - side * 0.5,
                                            y: hovered.center.y - side * 0.5,
                                            width: side, height: side)
        }
        UIView.animate(withDuration: 0.17, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.subToolHoverPill.alpha = hovering ? 1 : 0
        }
    }

    private var interactiveButtons: [AccessoryButton] {
        var buttons: [AccessoryButton] = subToolButtons.map { $0.1 as AccessoryButton }
        buttons.append(thicknessButton)
        buttons.append(colorButton)
        return buttons
    }

    private func position(_ button: UIView, in slot: CGRect) {
        button.bounds = CGRect(origin: .zero, size: slot.size)
        button.center = CGPoint(x: slot.midX, y: slot.midY)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 1, bounds.height > 1 else { return }

        let compactScale: CGFloat = bounds.width < Self.preferredWidth
            ? max(0.76, bounds.width / Self.preferredWidth)
            : 1.0
        let side: CGFloat = floor(38 * compactScale)
        let gap: CGFloat = max(2, floor(4 * compactScale))
        let divGap: CGFloat = max(3, floor(5 * compactScale))
        let thickSide: CGFloat = floor(36 * compactScale)
        let colorSide: CGFloat = 34
        let iconSide: CGFloat = floor(27 * compactScale)

        let totalContent = 3 * side + 2 * gap + (divGap * 2 + 1) +
            5 * side + 4 * gap + (divGap * 2 + 1) +
            thickSide + gap + colorSide
        var x = max(4, (bounds.width - totalContent) * 0.5)
        let h = bounds.height

        for (index, (kind, button)) in subToolButtons.enumerated() {
            button.iconSize = iconSide
            button.iconTrailingSpace = 0
            let slot = CGRect(x: x, y: (h - side) * 0.5, width: side, height: side)
            position(button, in: slot)
            if kind == selectedSubTool {
                selectionPill.frame = slot
            }
            x += side
            if index == 2 {
                // Group-internal divider between Angular Lines and the 5 preset shapes.
                x += divGap
                groupDivider.frame = CGRect(x: x, y: 7, width: 1, height: max(1, h - 14))
                x += 1 + divGap
            } else if index < subToolButtons.count - 1 {
                x += gap
            }
        }

        x += divGap
        trailingDivider.frame = CGRect(x: x, y: 7, width: 1, height: max(1, h - 14))
        x += 1 + divGap

        let thickSlot = CGRect(x: x, y: (h - thickSide) * 0.5, width: thickSide, height: thickSide)
        position(thicknessButton, in: thickSlot)
        let thickGlyph = floor(24 * compactScale)
        thicknessIcon.frame = CGRect(x: (thickSide - thickGlyph) * 0.5,
                                     y: (thickSide - thickGlyph) * 0.5,
                                     width: thickGlyph, height: thickGlyph)
        x += thickSide + gap

        let colorSlot = CGRect(x: x, y: (h - colorSide) * 0.5, width: colorSide, height: colorSide)
        position(colorButton, in: colorSlot)
        colorDot.bounds = CGRect(x: 0, y: 0, width: 20, height: 20)
        colorDot.center = CGPoint(x: colorSide * 0.5, y: colorSide * 0.5)
    }

    private func refreshArtwork() {
        let dark = traitCollection.userInterfaceStyle == .dark
        thicknessIcon.image = BlattwerkArtwork.fixed(
            dark ? "B07ThicknessWhite" : "B07ThicknessBlack",
            traits: traitCollection)

        for (kind, button) in subToolButtons {
            let isSelected = kind == selectedSubTool
            if let base = kind.blattwerkBase {
                button.setArtwork(BlattwerkArtwork.image(base, selected: isSelected,
                                                         traits: traitCollection))
            } else {
                button.setArtwork(Self.shapeVectorIcon(for: kind, selected: isSelected,
                                                       traits: traitCollection))
            }
        }
    }

    private func refreshColorVisuals() {
        let col = PenPalette.color(colorHex)
        colorDot.backgroundColor = col
        colorArrow.tintColor = Self.isLightColor(col) ? .black : .white
        colorButton.isActiveSwatch = true
    }

    private static func isLightColor(_ color: UIColor) -> Bool {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard color.getRed(&r, green: &g, blue: &b, alpha: &a) else { return false }
        return (0.299 * r + 0.587 * g + 0.114 * b) > 0.62
    }

    /// Crisp grey-tone vector glyphs for the 5 preset shape sub-tools (white when selected on green pill).
    private static func shapeVectorIcon(for kind: FormsSubTool,
                                        selected: Bool,
                                        traits: UITraitCollection) -> UIImage {
        let size = CGSize(width: 28, height: 28)
        let dark = traits.userInterfaceStyle == .dark
        let strokeColor: UIColor = selected
            ? .white
            : (dark ? UIColor(white: 0.80, alpha: 1) : UIColor(white: 0.34, alpha: 1))
        let fillColor: UIColor = selected
            ? UIColor.white.withAlphaComponent(0.24)
            : (dark ? UIColor(white: 0.72, alpha: 0.22) : UIColor(white: 0.48, alpha: 0.18))

        return UIGraphicsImageRenderer(size: size).image { _ in
            let path: UIBezierPath
            switch kind {
            case .square:
                path = UIBezierPath(roundedRect: CGRect(x: 5, y: 5, width: 18, height: 18),
                                    cornerRadius: 1.5)
            case .circle:
                path = UIBezierPath(ovalIn: CGRect(x: 4.5, y: 4.5, width: 19, height: 19))
            case .triangle:
                path = UIBezierPath()
                path.move(to: CGPoint(x: 14, y: 4.5))
                path.addLine(to: CGPoint(x: 23.5, y: 22.5))
                path.addLine(to: CGPoint(x: 4.5, y: 22.5))
                path.close()
            case .diamond:
                path = UIBezierPath()
                path.move(to: CGPoint(x: 14, y: 3.8))
                path.addLine(to: CGPoint(x: 24.2, y: 14))
                path.addLine(to: CGPoint(x: 14, y: 24.2))
                path.addLine(to: CGPoint(x: 3.8, y: 14))
                path.close()
            case .roundedRect:
                path = UIBezierPath(roundedRect: CGRect(x: 3.5, y: 6.5, width: 21, height: 15),
                                    cornerRadius: 6.5)
            default:
                path = UIBezierPath()
            }
            path.lineWidth = 2.1
            path.lineJoinStyle = .round
            path.lineCapStyle = .round
            fillColor.setFill()
            path.fill()
            strokeColor.setStroke()
            path.stroke()
        }.withRenderingMode(.alwaysOriginal)
    }

    @objc private func pressSubTool(_ button: AccessoryButton) {
        guard subToolButtons.contains(where: { $0.0 == selectedSubTool && $0.1 === button }) else { return }
        UIView.animate(withDuration: 0.13, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.selectionPill.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
        }
    }

    @objc private func releaseSubTool(_ button: AccessoryButton) {
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.selectionPill.transform = .identity
        }
    }

    @objc private func tappedSubTool(_ button: AccessoryButton) {
        guard let kind = subToolButtons.first(where: { $0.1 === button })?.0 else { return }
        onSelectSubTool?(kind, button, button.wasPressedByPencil)
    }

    @objc private func tappedThickness(_ button: AccessoryButton) {
        onThickness?(button, button.wasPressedByPencil)
    }

    @objc private func tappedColor(_ button: AccessoryButton) {
        onColor?(button, button.wasPressedByPencil)
    }
}
