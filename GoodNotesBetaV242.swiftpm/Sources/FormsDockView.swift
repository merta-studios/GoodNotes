import UIKit

enum FormsSubTool: String, CaseIterable {
    case mixed
    case roundLines
    case angularLines
    case square
    case circle
    case triangle
    case diamond

    var title: String {
        switch self {
        case .mixed: return "Gemischt Modus"
        case .roundLines: return "Runde Linien"
        case .angularLines: return "Eckige Linien"
        case .square: return "Viereck"
        case .circle: return "Kreis"
        case .triangle: return "Dreieck"
        case .diamond: return "Karo"
        }
    }

    var isShapeTool: Bool {
        switch self {
        case .square, .circle, .triangle, .diamond: return true
        case .mixed, .roundLines, .angularLines: return false
        }
    }

    var blattwerkBase: String? {
        switch self {
        case .mixed: return "B02Mixed"
        case .roundLines: return "B02Round"
        case .angularLines: return "B02Angular"
        case .square, .circle, .triangle, .diamond: return nil
        }
    }
}

enum FormsArrowheadStyle: String, CaseIterable, Codable {
    case none
    case open
    case filled
}

final class FormsToolPreferences {
    static let shared = FormsToolPreferences()
    static let defaultColorHex = "000000"
    static let defaultWidthMM: Double = 0.70

    private enum Key {
        static let subTool = "goodnotes.forms.subTool"
        static let colorHex = "goodnotes.forms.colorHex"
        static let fillEnabled = "goodnotes.forms.fillEnabled"
        static let fillOpacityStep = "goodnotes.forms.fillOpacityStep"
        static let pattern = "goodnotes.forms.pattern"
        static let widthMM = "goodnotes.forms.widthMM"
        static let roundedCornersEnabled = "goodnotes.forms.roundedCornersEnabled"
        static let cornerRoundingPercent = "goodnotes.forms.cornerRoundingPercent"
        static let noOutline = "goodnotes.forms.noOutline"
        static let startArrowhead = "goodnotes.forms.startArrowhead"
        static let endArrowhead = "goodnotes.forms.endArrowhead"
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

    var fillEnabled: Bool {
        didSet {
            UserDefaults.standard.set(fillEnabled, forKey: Key.fillEnabled)
        }
    }

    var fillOpacityStep: Int {
        didSet {
            let clamped = max(0, min(10, fillOpacityStep))
            if clamped != fillOpacityStep { fillOpacityStep = clamped; return }
            UserDefaults.standard.set(clamped, forKey: Key.fillOpacityStep)
        }
    }

    var pattern: PenLinePattern {
        didSet {
            UserDefaults.standard.set(pattern.rawValue, forKey: Key.pattern)
        }
    }

    var widthMM: Double {
        didSet {
            let clamped = max(0.10, min(2.0, widthMM))
            if abs(clamped - widthMM) > 0.0001 { widthMM = clamped; return }
            UserDefaults.standard.set(clamped, forKey: Key.widthMM)
        }
    }

    var roundedCornersEnabled: Bool {
        didSet {
            UserDefaults.standard.set(roundedCornersEnabled, forKey: Key.roundedCornersEnabled)
        }
    }

    /// V242 (#3c): Strich-Typ "Ohne" — Kontur unsichtbar; `widthMM` bleibt die
    /// letzte Stärke (wird nie auf 0 geschrieben, Anzeige zeigt 0,00 mm).
    var noOutline: Bool {
        didSet {
            UserDefaults.standard.set(noOutline, forKey: Key.noOutline)
        }
    }

    var cornerRoundingPercent: Int {
        didSet {
            let clamped = max(0, min(100, cornerRoundingPercent))
            if clamped != cornerRoundingPercent { cornerRoundingPercent = clamped; return }
            UserDefaults.standard.set(clamped, forKey: Key.cornerRoundingPercent)
        }
    }

    var startArrowhead: FormsArrowheadStyle {
        didSet {
            UserDefaults.standard.set(startArrowhead.rawValue, forKey: Key.startArrowhead)
        }
    }

    var endArrowhead: FormsArrowheadStyle {
        didSet {
            UserDefaults.standard.set(endArrowhead.rawValue, forKey: Key.endArrowhead)
        }
    }

    var effectiveFillOpacity: Double {
        fillEnabled ? Double(max(0, min(10, fillOpacityStep))) / 10.0 : 0.0
    }

    var effectiveCornerRounding: CGFloat {
        // V242 (#3c): Kein An/Aus-Schalter mehr — die Abrundung selbst IST der
        // Schalter (0 % = eckig).
        CGFloat(max(0, min(100, cornerRoundingPercent))) / 100.0
    }

    var isStrokeSettingsDefault: Bool {
        pattern == .solid &&
            !noOutline &&
            abs(widthMM - Self.defaultWidthMM) < 0.005 &&
            cornerRoundingPercent == 0 &&
            startArrowhead == .none &&
            endArrowhead == .none
    }

    func resetStrokeSettings() {
        pattern = .solid
        noOutline = false
        widthMM = Self.defaultWidthMM
        roundedCornersEnabled = false
        cornerRoundingPercent = 0
        startArrowhead = .none
        endArrowhead = .none
    }

    private init() {
        let defaults = UserDefaults.standard
        let savedTool = defaults.string(forKey: Key.subTool) ?? ""
        if savedTool == "roundedRect" {
            selectedSubTool = .square
        } else {
            selectedSubTool = FormsSubTool(rawValue: savedTool) ?? .mixed
        }
        let savedHex = defaults.string(forKey: Key.colorHex)
        colorHex = (savedHex?.isEmpty == false) ? savedHex! : Self.defaultColorHex
        fillEnabled = defaults.bool(forKey: Key.fillEnabled)
        fillOpacityStep = max(0, min(10, defaults.integer(forKey: Key.fillOpacityStep)))
        if !fillEnabled { fillOpacityStep = 0 }
        let savedPattern = defaults.string(forKey: Key.pattern) ?? ""
        pattern = PenLinePattern(rawValue: savedPattern) ?? .solid
        let savedWidth = defaults.object(forKey: Key.widthMM) as? Double
        widthMM = max(0.10, min(2.0, savedWidth ?? Self.defaultWidthMM))
        roundedCornersEnabled = defaults.bool(forKey: Key.roundedCornersEnabled)
        let savedRounded = max(0, min(100, defaults.integer(forKey: Key.cornerRoundingPercent)))
        cornerRoundingPercent = ((savedRounded + 5) / 10) * 10
        noOutline = defaults.bool(forKey: Key.noOutline)
        let savedStartArrow = defaults.string(forKey: Key.startArrowhead) ?? ""
        startArrowhead = FormsArrowheadStyle(rawValue: savedStartArrow) ?? .none
        let savedEndArrow = defaults.string(forKey: Key.endArrowhead) ?? ""
        endArrowhead = FormsArrowheadStyle(rawValue: savedEndArrow) ?? .none
    }
}

/// V96 Bar 3 dock for the Forms Tool (`.forms`).
/// Layout: [Gemischt | Runde Linien | Eckige Linien | Divider | Viereck | Kreis | Dreieck | Karo] | Divider | Stricheinstellungen | Farbe
final class FormsDockView: UIView {
    static let preferredWidth: CGFloat = 396

    var onSelectSubTool: ((FormsSubTool, AccessoryButton, Bool) -> Void)?
    var onThickness: ((AccessoryButton, Bool) -> Void)?
    var onColor: ((AccessoryButton, Bool) -> Void)?

    private var selectedSubTool: FormsSubTool = FormsToolPreferences.shared.selectedSubTool
    /// V96 (#4) / V102 (#3): Tracks which button currently renders its white-on-green selected
    /// artwork (`nil` during the 0.11s slide transition so `refreshShapeIcons()` never repaints
    /// an outgoing preset shape back to white!).
    private var visuallySelectedSubTool: FormsSubTool? = FormsToolPreferences.shared.selectedSubTool
    private var selectionEpoch: Int = 0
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

        thicknessButton.accessibilityLabel = "Stricheinstellungen"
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
        let previousTool = selectedSubTool
        let changedTool = subTool != selectedSubTool
        let shouldAnimate = animated && changedTool && window != nil && bounds.width > 0
        if shouldAnimate { layoutIfNeeded() }
        let previousPill = selectionPill.layer.presentation()?.frame ?? selectionPill.frame

        selectedSubTool = subTool
        self.colorHex = colorHex
        selectionEpoch += 1
        let epoch = selectionEpoch

        for (kind, button) in subToolButtons {
            let isActive = kind == selectedSubTool
            button.isSelectedMode = isActive
            button.pressedSurfaceColor = isActive ? .clear : AppTheme.pressed
            button.accessibilityLabel = kind.title + (isActive ? ", ausgewählt" : "")
        }

        if shouldAnimate {
            // V96 (#4) / V102 (#3): Clear `visuallySelectedSubTool` during the pill slide so
            // `refreshColorVisuals()` -> `refreshShapeIcons()` never repaints `previousTool` white!
            visuallySelectedSubTool = nil
            if let outgoing = subToolButtons.first(where: { $0.0 == previousTool })?.1 {
                UIView.transition(with: outgoing, duration: 0.12,
                                  options: [.transitionCrossDissolve, .allowUserInteraction]) {
                    self.applyArtwork(to: outgoing, kind: previousTool, selected: false)
                }
            }
            for (kind, button) in subToolButtons where kind != previousTool {
                applyArtwork(to: button, kind: kind, selected: false)
            }
            refreshColorVisuals()
            setNeedsLayout()
            layoutIfNeeded()

            let targetPill = selectionPill.frame
            selectionPill.frame = previousPill
            UIView.animate(withDuration: 0.26, delay: 0,
                           options: [.beginFromCurrentState, .curveEaseInOut, .allowUserInteraction]) {
                self.selectionPill.frame = targetPill
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.11) { [weak self] in
                guard let self, self.selectionEpoch == epoch else { return }
                self.visuallySelectedSubTool = subTool
                if let incoming = self.subToolButtons.first(where: { $0.0 == subTool })?.1 {
                    UIView.transition(with: incoming, duration: 0.13,
                                      options: [.transitionCrossDissolve, .allowUserInteraction]) {
                        self.applyArtwork(to: incoming, kind: subTool, selected: true)
                    }
                }
            }
        } else {
            visuallySelectedSubTool = subTool
            refreshArtwork()
            refreshColorVisuals()
            setNeedsLayout()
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
            4 * side + 3 * gap + (divGap * 2 + 1) +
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
                // Group-internal divider between Angular Lines and the 4 preset shapes.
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

    private func applyArtwork(to button: FittedIconButton, kind: FormsSubTool, selected: Bool) {
        if let base = kind.blattwerkBase {
            button.setArtwork(BlattwerkArtwork.image(base, selected: selected,
                                                     traits: traitCollection))
        } else {
            button.setArtwork(Self.shapeVectorIcon(for: kind, selected: selected,
                                                   traits: traitCollection))
        }
    }

    /// V97 (#8): Refreshes the 4 preset shape icons live whenever fill opacity or corner rounding changes.
    func refreshShapeIcons() {
        for (kind, button) in subToolButtons where kind.blattwerkBase == nil {
            applyArtwork(to: button, kind: kind, selected: kind == visuallySelectedSubTool)
        }
    }

    private func refreshArtwork() {
        let dark = traitCollection.userInterfaceStyle == .dark
        thicknessIcon.image = BlattwerkArtwork.fixed(
            dark ? "B07ThicknessWhite" : "B07ThicknessBlack",
            traits: traitCollection)

        for (kind, button) in subToolButtons {
            applyArtwork(to: button, kind: kind, selected: kind == visuallySelectedSubTool)
        }
    }

    private func refreshColorVisuals() {
        let col = PenPalette.color(colorHex)
        colorDot.backgroundColor = col
        colorArrow.tintColor = Self.isLightColor(col) ? .black : .white
        colorButton.isActiveSwatch = true
        refreshShapeIcons()
    }

    private static func isLightColor(_ color: UIColor) -> Bool {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard color.getRed(&r, green: &g, blue: &b, alpha: &a) else { return false }
        return (0.299 * r + 0.587 * g + 0.114 * b) > 0.62
    }

    /// V97 (#8) / V101 (#1): Live vector glyphs for the 4 preset shape sub-tools reflecting
    /// current Forms fill, opacity, color, and corner rounding in real time (white when selected
    /// on the green selection pill so contrast stays crisp).
    static func shapeVectorIcon(for kind: FormsSubTool,
                                selected: Bool,
                                traits: UITraitCollection) -> UIImage {
        let size = CGSize(width: 28, height: 28)
        let dark = traits.userInterfaceStyle == .dark
        let prefs = FormsToolPreferences.shared
        let fillOpacity = CGFloat(prefs.effectiveFillOpacity)
        let cornerRounding = CGFloat(prefs.effectiveCornerRounding)
        // V238 (#11): Die 4 Mittel-Formen sind FARBNEUTRAL — sie folgen NICHT
        // der gewählten Formfarbe (nur Füll-Opacity + Rundung bleiben live).
        // Unselektiert: hell=Schwarz / dunkel=Weiß; selektiert Weiß (auf Gras).
        let displayColor: UIColor = selected ? .white : (dark ? .white : .black)
        var dR: CGFloat = 0, dG: CGFloat = 0, dB: CGFloat = 0, dA: CGFloat = 1
        displayColor.getRed(&dR, green: &dG, blue: &dB, alpha: &dA)
        let luma = 0.299 * dR + 0.587 * dG + 0.114 * dB
        let needsContrastRim = !selected && ((dark && luma < 0.16) || (!dark && luma > 0.88))
        let strokeColor: UIColor = selected ? .white : displayColor
        let fillColor: UIColor = fillOpacity > 0.001
            ? strokeColor.withAlphaComponent(min(0.92, fillOpacity * 0.85))
            : .clear

        func roundedPolygonPath(vertices: [CGPoint], rounding: CGFloat) -> UIBezierPath {
            let path = UIBezierPath()
            let n = vertices.count
            guard n >= 3 else { return path }
            if rounding <= 0.001 {
                path.move(to: vertices[0])
                for i in 1..<n { path.addLine(to: vertices[i]) }
                path.close()
                return path
            }
            let rFrac = min(0.46, rounding * 0.46)
            var starts: [CGPoint] = []
            var ends: [CGPoint] = []
            for i in 0..<n {
                let prev = vertices[(i - 1 + n) % n]
                let curr = vertices[i]
                let next = vertices[(i + 1) % n]
                let dPrev = hypot(curr.x - prev.x, curr.y - prev.y)
                let dNext = hypot(next.x - curr.x, next.y - curr.y)
                let d = min(dPrev, dNext) * rFrac
                let pStart = CGPoint(x: curr.x + (prev.x - curr.x) * (d / max(0.001, dPrev)),
                                     y: curr.y + (prev.y - curr.y) * (d / max(0.001, dPrev)))
                let pEnd = CGPoint(x: curr.x + (next.x - curr.x) * (d / max(0.001, dNext)),
                                   y: curr.y + (next.y - curr.y) * (d / max(0.001, dNext)))
                starts.append(pStart)
                ends.append(pEnd)
            }
            path.move(to: ends[n - 1])
            for i in 0..<n {
                path.addLine(to: starts[i])
                path.addQuadCurve(to: ends[i], controlPoint: vertices[i])
            }
            path.close()
            return path
        }

        return UIGraphicsImageRenderer(size: size).image { _ in
            let path: UIBezierPath
            switch kind {
            case .square:
                let r: CGFloat = 1.5 + cornerRounding * 7.5
                path = UIBezierPath(roundedRect: CGRect(x: 5, y: 5, width: 18, height: 18),
                                    cornerRadius: r)
            case .circle:
                path = UIBezierPath(ovalIn: CGRect(x: 4.5, y: 4.5, width: 19, height: 19))
            case .triangle:
                path = roundedPolygonPath(
                    vertices: [CGPoint(x: 14, y: 4.5),
                               CGPoint(x: 23.5, y: 22.5),
                               CGPoint(x: 4.5, y: 22.5)],
                    rounding: cornerRounding)
            case .diamond:
                path = roundedPolygonPath(
                    vertices: [CGPoint(x: 14, y: 3.8),
                               CGPoint(x: 24.2, y: 14),
                               CGPoint(x: 14, y: 24.2),
                               CGPoint(x: 3.8, y: 14)],
                    rounding: cornerRounding)
            default:
                path = UIBezierPath()
            }
            path.lineWidth = 2.1
            path.lineJoinStyle = .round
            path.lineCapStyle = .round
            if fillOpacity > 0.001 {
                fillColor.setFill()
                path.fill()
            }
            if needsContrastRim {
                let rimColor = dark ? UIColor.white.withAlphaComponent(0.32) : UIColor.black.withAlphaComponent(0.24)
                path.lineWidth = 3.2
                rimColor.setStroke()
                path.stroke()
                path.lineWidth = 2.1
            }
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

/// V96 (#12): Forms Bar 3 "Stricheinstellungen" popover with settings reset subpage,
/// standard line pattern + thickness controls, "Ecken" (Abgerundete Ecken toggle + 0-100% slider),
/// and "Pfeilspitzen" (2x3 start/end arrowhead columns).
final class FormsStrokeSettingsViewController: UIViewController, BubbleHostedPanel {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?
    var onChange: (() -> Void)?

    private let prefs = FormsToolPreferences.shared
    private var showingSettings = false

    private let header = UIView()
    private let heading = UILabel()
    private let optionsButton = GlassBackButton(frame: .zero)
    private let backButton = GlassBackButton(frame: .zero)
    private let closeButton = GlassCloseButton(frame: .zero)

    private let pageWindow = UIView()
    private let mainScroll = BubbleScrollView()
    private let mainContent = UIView()
    private let settingsContainer = UIView()
    private let resetButton = RoundedActionButton(frame: .zero)
    private var animatingPageSlide = false

    private let patternRow = UIStackView()
    private var patternCards: [AccessoryButton] = []
    private var patternCardValues: [PenLinePattern?] = []
    private let thicknessLabel = UILabel()
    private let thicknessSlider = PenThicknessSlider(frame: .zero)

    private let roundedSliderLabel = UILabel()
    private let roundedSlider = CornerRoundingSlider(frame: .zero)
    private var lastRoundedStep = -1

    private let arrowsDivider = UIView()
    private let arrowsHeading = UILabel()
    private var startArrowButtons: [(FormsArrowheadStyle, AccessoryButton)] = []
    private var endArrowButtons: [(FormsArrowheadStyle, AccessoryButton)] = []

    private static let mainPreferredHeight: CGFloat = 458
    private static let settingsPreferredHeight: CGFloat = 148

    init() {
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 452, height: Self.mainPreferredHeight)
    }
    required init?(coder: NSCoder) { fatalError("Use init()") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        header.backgroundColor = .clear
        view.addSubview(header)

        heading.font = AppTheme.futuraDemi(19)
        heading.textColor = AppTheme.ink
        heading.textAlignment = .center
        header.addSubview(heading)

        optionsButton.setImage(UIImage(systemName: "slider.horizontal.3"), for: .normal)
        optionsButton.accessibilityLabel = "Weitere Stricheinstellungen"
        optionsButton.addTarget(self, action: #selector(openSettingsPage), for: .touchUpInside)
        header.addSubview(optionsButton)

        backButton.accessibilityLabel = "Zurück"
        backButton.addTarget(self, action: #selector(closeSettingsPage), for: .touchUpInside)
        backButton.isHidden = true
        header.addSubview(backButton)

        closeButton.addTarget(self, action: #selector(closePanel), for: .touchUpInside)
        header.addSubview(closeButton)

        pageWindow.backgroundColor = .clear
        pageWindow.clipsToBounds = true
        view.addSubview(pageWindow)

        mainScroll.backgroundColor = .clear
        mainScroll.alwaysBounceVertical = false
        mainScroll.showsVerticalScrollIndicator = true
        mainScroll.delaysContentTouches = false
        mainScroll.canCancelContentTouches = true
        mainScroll.contentInsetAdjustmentBehavior = .never
        pageWindow.addSubview(mainScroll)
        mainScroll.addSubview(mainContent)

        // 1. Standard line patterns
        patternRow.axis = .horizontal
        patternRow.spacing = 8
        patternRow.distribution = .fillEqually
        mainContent.addSubview(patternRow)
        // V242 (#3c): Vierter Typ ganz links — "Ohne" (Stopp-Schild).
        var cardOptions: [PenLinePattern?] = [nil]
        cardOptions.append(contentsOf: PenLinePattern.allCases.map { $0 as PenLinePattern? })
        for option in cardOptions {
            let card = AccessoryButton(frame: .zero)
            card.restingColor = AppTheme.modeRest
            card.selectedSurfaceColor = AppTheme.penSelection
            card.accessibilityLabel = option?.title ?? "Ohne"
            let icon = UIImageView()
            icon.tag = 101
            icon.contentMode = .scaleAspectFit
            icon.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(icon)
            let label = UILabel()
            label.tag = 102
            label.text = option?.title ?? "Ohne"
            label.font = AppTheme.futuraDemi(10)
            label.textAlignment = .center
            label.adjustsFontSizeToFitWidth = true
            label.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(label)
            NSLayoutConstraint.activate([
                icon.topAnchor.constraint(equalTo: card.topAnchor, constant: 10),
                icon.centerXAnchor.constraint(equalTo: card.centerXAnchor),
                icon.widthAnchor.constraint(equalToConstant: 60),
                icon.heightAnchor.constraint(equalToConstant: 28),
                label.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 3),
                label.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -3),
                label.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12)
            ])
            let chosen = option
            card.addAction(UIAction { [weak self, weak card] _ in
                guard let self, let card else { return }
                self.selectPattern(chosen, source: card)
            }, for: .touchUpInside)
            patternCards.append(card)
            patternCardValues.append(option)
            patternRow.addArrangedSubview(card)
        }

        // 2. Standard thickness slider
        thicknessLabel.font = AppTheme.futuraDemi(14)
        thicknessLabel.textColor = AppTheme.ink
        mainContent.addSubview(thicknessLabel)

        thicknessSlider.minimumValue = 0
        thicknessSlider.maximumValue = 2.00
        thicknessSlider.accessibilityLabel = "Strichstärke"
        thicknessSlider.addTarget(self, action: #selector(thicknessChanged), for: .valueChanged)
        mainContent.addSubview(thicknessSlider)

        roundedSliderLabel.font = AppTheme.futuraDemi(14)
        roundedSliderLabel.textColor = AppTheme.ink
        mainContent.addSubview(roundedSliderLabel)

        roundedSlider.accessibilityLabel = "Abgerundete Ecken in 10-Prozent-Schritten"
        roundedSlider.addTarget(self, action: #selector(roundedSliderChanged), for: .valueChanged)
        roundedSlider.addTarget(self, action: #selector(roundedSliderFinished),
                                for: [.touchUpInside, .touchUpOutside, .touchCancel])
        roundedSlider.onDraggingChanged = { [weak self] _ in self?.updateRoundingCaption() }
        mainContent.addSubview(roundedSlider)
        thicknessSlider.onDraggingChanged = { [weak self] _ in self?.updateThicknessCaption() }

        // 4. Category "Pfeilspitzen" (Left column = Start, Right column = End)
        arrowsDivider.backgroundColor = AppTheme.border
        mainContent.addSubview(arrowsDivider)

        arrowsHeading.text = "Pfeilspitzen"
        arrowsHeading.font = AppTheme.futuraDemi(13)
        arrowsHeading.textColor = AppTheme.muted
        mainContent.addSubview(arrowsHeading)

        for style in FormsArrowheadStyle.allCases {
            let leftBtn = makeArrowButton(style: style, isEnd: false)
            startArrowButtons.append((style, leftBtn))
            mainContent.addSubview(leftBtn)

            let rightBtn = makeArrowButton(style: style, isEnd: true)
            endArrowButtons.append((style, rightBtn))
            mainContent.addSubview(rightBtn)
        }

        // Settings subpage ("Stricheinstellungen zurücksetzen") inside clipping pageWindow
        settingsContainer.backgroundColor = .clear
        settingsContainer.isHidden = true
        pageWindow.addSubview(settingsContainer)

        resetButton.restingColor = AppTheme.modeRest
        resetButton.setTitle("Stricheinstellungen zurücksetzen", for: .normal)
        resetButton.setTitleColor(.systemRed, for: .normal)
        resetButton.titleLabel?.font = AppTheme.futuraDemi(15)
        resetButton.addTarget(self, action: #selector(tappedReset), for: .touchUpInside)
        settingsContainer.addSubview(resetButton)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
            (panel: Self, _: UITraitCollection) in
            panel.syncControls()
        }

        lastRoundedStep = max(0, min(10, (prefs.cornerRoundingPercent + 5) / 10))
        syncControls()
    }

    private func makeArrowButton(style: FormsArrowheadStyle, isEnd: Bool) -> AccessoryButton {
        let btn = AccessoryButton(frame: .zero)
        btn.restingColor = AppTheme.modeRest
        btn.selectedSurfaceColor = AppTheme.penSelection
        btn.layer.cornerRadius = 11
        let sideName = isEnd ? "Ende" : "Start"
        let styleName: String
        switch style {
        case .none: styleName = "Ohne Pfeilspitze"
        case .open: styleName = "Offene Pfeilspitze"
        case .filled: styleName = "Gefüllte Pfeilspitze"
        }
        btn.accessibilityLabel = "\(sideName): \(styleName)"
        let icon = UIImageView()
        icon.tag = 201
        icon.contentMode = .scaleAspectFit
        icon.isUserInteractionEnabled = false
        icon.translatesAutoresizingMaskIntoConstraints = false
        btn.addSubview(icon)
        NSLayoutConstraint.activate([
            icon.centerXAnchor.constraint(equalTo: btn.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: btn.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 78),
            icon.heightAnchor.constraint(equalToConstant: 24)
        ])
        btn.addAction(UIAction { [weak self, weak btn] _ in
            guard let self, let btn else { return }
            self.selectArrowhead(style, isEnd: isEnd, source: btn)
        }, for: .touchUpInside)
        return btn
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        let h = view.bounds.height
        header.frame = CGRect(x: 0, y: 0, width: w, height: 66)
        heading.frame = CGRect(x: 68, y: 16, width: w - 136, height: 34)
        optionsButton.frame = CGRect(x: 12, y: 8, width: 50, height: 50)
        backButton.frame = optionsButton.frame
        closeButton.frame = CGRect(x: w - 62, y: 8, width: 50, height: 50)

        let bodyRect = CGRect(x: 0, y: 66, width: w, height: max(0, h - 66))
        pageWindow.frame = bodyRect
        let contentHeight: CGFloat = Self.mainPreferredHeight - 66
        if !animatingPageSlide {
            mainScroll.frame = pageWindow.bounds
            settingsContainer.frame = pageWindow.bounds
        }
        mainContent.frame = CGRect(x: 0, y: 0, width: w, height: contentHeight)
        mainScroll.contentSize = CGSize(width: w, height: contentHeight)
        let needsScroll = contentHeight > bodyRect.height + 1
        mainScroll.isScrollEnabled = needsScroll
        mainScroll.alwaysBounceVertical = needsScroll

        // 1. Pattern cards (V242 #3c: vier Typen inkl. "Ohne")
        patternRow.frame = CGRect(x: 12, y: 3, width: w - 24, height: 82)
        // 2. Stärke + Abrundung NEBENEINANDER (V242 #3c) — kein An/Aus-Schalter.
        let sliderColGap: CGFloat = 16
        let sliderColW = (w - 40 - sliderColGap) / 2
        thicknessLabel.frame = CGRect(x: 20, y: 94, width: sliderColW, height: 24)
        thicknessSlider.frame = CGRect(x: 18, y: 120, width: sliderColW + 4, height: 84)
        roundedSliderLabel.frame = CGRect(x: 20 + sliderColW + sliderColGap + 2, y: 94, width: sliderColW, height: 24)
        roundedSlider.frame = CGRect(x: 18 + sliderColW + sliderColGap + 2, y: 120, width: sliderColW + 4, height: 84)
        // 3. Category "Pfeilspitzen"
        arrowsDivider.frame = CGRect(x: 16, y: 216, width: w - 32, height: 1)
        arrowsHeading.frame = CGRect(x: 20, y: 225, width: w - 40, height: 18)

        let colGap: CGFloat = 10
        let colW = (w - 32 - colGap) * 0.5
        let btnH: CGFloat = 38
        let rowGap: CGFloat = 6
        let gridTop: CGFloat = 254
        for (idx, (_, btn)) in startArrowButtons.enumerated() {
            btn.frame = CGRect(x: 16, y: gridTop + CGFloat(idx) * (btnH + rowGap),
                               width: colW, height: btnH)
        }
        for (idx, (_, btn)) in endArrowButtons.enumerated() {
            btn.frame = CGRect(x: 16 + colW + colGap, y: gridTop + CGFloat(idx) * (btnH + rowGap),
                               width: colW, height: btnH)
        }

        // Settings subpage button
        resetButton.frame = CGRect(x: 16, y: 14, width: w - 32, height: 48)
    }

    private func syncControls() {
        heading.text = showingSettings ? "Einstellungen" : "Stricheinstellungen"
        optionsButton.isHidden = showingSettings
        backButton.isHidden = !showingSettings
        if !animatingPageSlide {
            mainScroll.isHidden = showingSettings
            settingsContainer.isHidden = !showingSettings
        }

        // Pattern cards (V242 #3c: idx 0 = "Ohne")
        for (idx, card) in patternCards.enumerated() {
            let option = patternCardValues[idx]
            let selected = option.map { !prefs.noOutline && $0 == prefs.pattern } ?? prefs.noOutline
            card.isSelectedMode = selected
            (card.viewWithTag(102) as? UILabel)?.textColor = selected ? .white : UIColor {
                $0.userInterfaceStyle == .dark ? .white : .black
            }
            (card.viewWithTag(101) as? UIImageView)?.image =
                option.map { patternImage($0, selected: selected) } ?? noOutlineImage(selected: selected)
        }

        // Thickness (V242 #3c: "Ohne" zeigt 0,00 mm)
        updateThicknessCaption()
        if !thicknessSlider.isDraggingThumb {
            thicknessSlider.value = prefs.noOutline ? 0 : Float(prefs.widthMM)
        }

        // Corners ("Ecken") — V242 (#3c): kein An/Aus-Schalter mehr; der Regler
        // ist immer aktiv (0 % = eckig). Custom CornerRoundingSlider, 10 %-Schritte.
        let step = max(0, min(10, (prefs.cornerRoundingPercent + 5) / 10))
        updateRoundingCaption()
        roundedSliderLabel.alpha = 1.0
        roundedSlider.isEnabled = true
        roundedSlider.alpha = 1.0
        if !roundedSlider.isDraggingThumb {
            roundedSlider.setStep(step, animated: false)
        }

        // Arrowheads ("Pfeilspitzen")
        for (style, btn) in startArrowButtons {
            let selected = (style == prefs.startArrowhead)
            btn.isSelectedMode = selected
            (btn.viewWithTag(201) as? UIImageView)?.image =
                arrowGlyph(style: style, isEnd: false, selected: selected)
        }
        for (style, btn) in endArrowButtons {
            let selected = (style == prefs.endArrowhead)
            btn.isSelectedMode = selected
            (btn.viewWithTag(201) as? UIImageView)?.image =
                arrowGlyph(style: style, isEnd: true, selected: selected)
        }

        // Reset button state
        let canReset = !prefs.isStrokeSettingsDefault
        resetButton.isEnabled = canReset
        resetButton.alpha = canReset ? 1.0 : 0.42
    }

    /// V242 (#3c): Stopp-Schild-Vorschau für den "Ohne"-Typ.
    private func noOutlineImage(selected: Bool) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 60, height: 28)).image { _ in
            let center = CGPoint(x: 30, y: 14)
            let radius: CGFloat = 11
            let path = UIBezierPath()
            for i in 0..<8 {
                let angle = CGFloat(i) * .pi / 4 + .pi / 8
                let point = CGPoint(x: center.x + cos(angle) * radius,
                                    y: center.y + sin(angle) * radius)
                if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            path.close()
            (selected ? UIColor.white : UIColor.systemRed).setFill()
            path.fill()
            if selected {
                path.lineWidth = 1.6
                UIColor.systemRed.setStroke()
                path.stroke()
            }
            let bar = UIBezierPath(rect: CGRect(x: center.x - 6.5, y: center.y - 1.8, width: 13, height: 3.6))
            (selected ? UIColor.systemRed : UIColor.white).setFill()
            bar.fill()
        }
    }

    private func patternImage(_ option: PenLinePattern, selected: Bool) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 60, height: 28)).image { image in
            let ctx = image.cgContext
            let fg: UIColor = selected ? .white : UIColor {
                $0.userInterfaceStyle == .dark ? .white : .black
            }
            ctx.setStrokeColor(fg.resolvedColor(with: traitCollection).cgColor)
            ctx.setLineWidth(3.2)
            ctx.setLineCap(.round)
            if option == .dashed { ctx.setLineDash(phase: 0, lengths: [11, 7]) }
            if option == .dotted { ctx.setLineDash(phase: 0, lengths: [0.1, 8]) }
            ctx.move(to: CGPoint(x: 5, y: 14))
            ctx.addLine(to: CGPoint(x: 55, y: 14))
            ctx.strokePath()
        }
    }

    private func arrowGlyph(style: FormsArrowheadStyle, isEnd: Bool, selected: Bool) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 78, height: 24)).image { image in
            let ctx = image.cgContext
            let fg: UIColor = selected ? .white : UIColor {
                $0.userInterfaceStyle == .dark ? .white : .black
            }
            let cgColor = fg.resolvedColor(with: traitCollection).cgColor
            ctx.setStrokeColor(cgColor)
            ctx.setFillColor(cgColor)
            ctx.setLineWidth(2.6)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            let y: CGFloat = 12
            let leftX: CGFloat = 12
            let rightX: CGFloat = 66
            let headLen: CGFloat = 10
            let headHalfH: CGFloat = 6.5

            switch style {
            case .none:
                ctx.move(to: CGPoint(x: leftX, y: y))
                ctx.addLine(to: CGPoint(x: rightX, y: y))
                ctx.strokePath()
            case .open:
                if !isEnd {
                    // Left-pointing open arrowhead
                    ctx.move(to: CGPoint(x: leftX + 2, y: y))
                    ctx.addLine(to: CGPoint(x: rightX, y: y))
                    ctx.strokePath()
                    ctx.move(to: CGPoint(x: leftX + headLen, y: y - headHalfH))
                    ctx.addLine(to: CGPoint(x: leftX, y: y))
                    ctx.addLine(to: CGPoint(x: leftX + headLen, y: y + headHalfH))
                    ctx.strokePath()
                } else {
                    // Right-pointing open arrowhead
                    ctx.move(to: CGPoint(x: leftX, y: y))
                    ctx.addLine(to: CGPoint(x: rightX - 2, y: y))
                    ctx.strokePath()
                    ctx.move(to: CGPoint(x: rightX - headLen, y: y - headHalfH))
                    ctx.addLine(to: CGPoint(x: rightX, y: y))
                    ctx.addLine(to: CGPoint(x: rightX - headLen, y: y + headHalfH))
                    ctx.strokePath()
                }
            case .filled:
                if !isEnd {
                    ctx.move(to: CGPoint(x: leftX + headLen - 1, y: y))
                    ctx.addLine(to: CGPoint(x: rightX, y: y))
                    ctx.strokePath()
                    ctx.move(to: CGPoint(x: leftX, y: y))
                    ctx.addLine(to: CGPoint(x: leftX + headLen + 1, y: y - headHalfH))
                    ctx.addLine(to: CGPoint(x: leftX + headLen + 1, y: y + headHalfH))
                    ctx.closePath()
                    ctx.fillPath()
                } else {
                    ctx.move(to: CGPoint(x: leftX, y: y))
                    ctx.addLine(to: CGPoint(x: rightX - headLen + 1, y: y))
                    ctx.strokePath()
                    ctx.move(to: CGPoint(x: rightX, y: y))
                    ctx.addLine(to: CGPoint(x: rightX - headLen - 1, y: y - headHalfH))
                    ctx.addLine(to: CGPoint(x: rightX - headLen - 1, y: y + headHalfH))
                    ctx.closePath()
                    ctx.fillPath()
                }
            }
        }.withRenderingMode(.alwaysOriginal)
    }

    private func selectPattern(_ option: PenLinePattern?, source: AccessoryButton) {
        if let option {
            if prefs.noOutline {
                // V242 (#3c): Von "Ohne" weg ⇒ letzte Stärke (widthMM) gilt wieder.
                prefs.noOutline = false
                prefs.pattern = option
                syncControls()
                onInteraction?(source, source.wasPressedByPencil)
                onChange?()
                return
            }
            guard prefs.pattern != option else { return }
            prefs.pattern = option
        } else {
            guard !prefs.noOutline else { return }
            prefs.noOutline = true
        }
        syncControls()
        onInteraction?(source, source.wasPressedByPencil)
        onChange?()
    }

    private func updateThicknessCaption() {
        thicknessLabel.text = thicknessSlider.isDraggingThumb
            ? "Stärke des Stiftes"
            : String(format: "Stärke des Stiftes  %.2f mm", prefs.noOutline ? 0.0 : prefs.widthMM)
    }

    private func updateRoundingCaption() {
        let pct = max(0, min(10, (prefs.cornerRoundingPercent + 5) / 10)) * 10
        roundedSliderLabel.text = roundedSlider.isDraggingThumb ? "Abrundung" : "Abrundung  \(pct)%"
    }

    @objc private func thicknessChanged() {
        let quantized = (Double(thicknessSlider.value) * 20).rounded() / 20
        if quantized <= 0.001 {
            // V242 (#3c): Auf 0,00 mm gezogen ⇒ Typ "Ohne" (widthMM bleibt gespeichert).
            guard !prefs.noOutline else { return }
            prefs.noOutline = true
            syncControls()
            onChange?()
            return
        }
        if prefs.noOutline {
            // V242 (#3c): Von "Ohne" größer gezogen ⇒ "Durchgezogen".
            prefs.noOutline = false
            prefs.pattern = .solid
        }
        prefs.widthMM = quantized
        updateThicknessCaption()
        onChange?()
    }

    @objc private func roundedSliderChanged() {
        let step = max(0, min(10, roundedSlider.step))
        guard step != lastRoundedStep else { return }
        lastRoundedStep = step
        let pct = step * 10
        prefs.cornerRoundingPercent = pct
        syncControls()
        onChange?()
    }

    @objc private func roundedSliderFinished() {
        syncControls()
    }

    private func selectArrowhead(_ style: FormsArrowheadStyle, isEnd: Bool, source: AccessoryButton) {
        if isEnd {
            guard prefs.endArrowhead != style else { return }
            prefs.endArrowhead = style
        } else {
            guard prefs.startArrowhead != style else { return }
            prefs.startArrowhead = style
        }
        syncControls()
        onInteraction?(source, source.wasPressedByPencil)
        onChange?()
    }

    /// V97 (#14): Horizontal slide transition between main stroke settings and reset subpage.
    private func transitionPage(toSettings: Bool) {
        guard showingSettings != toSettings else { return }
        showingSettings = toSettings
        let w = max(1, pageWindow.bounds.width)
        let incoming: UIView = toSettings ? settingsContainer : mainScroll
        let outgoing: UIView = toSettings ? mainScroll : settingsContainer
        let enterOffset: CGFloat = toSettings ? w : -w
        let exitOffset: CGFloat = toSettings ? -w : w

        animatingPageSlide = true
        incoming.isHidden = false
        outgoing.isHidden = false
        incoming.frame = pageWindow.bounds.offsetBy(dx: enterOffset, dy: 0)
        outgoing.frame = pageWindow.bounds

        syncControls()
        preferredContentSize = CGSize(
            width: 452,
            height: toSettings ? Self.settingsPreferredHeight : Self.mainPreferredHeight)
        onBubbleSizeChange?()

        UIView.animate(withDuration: 0.28, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseInOut, .allowUserInteraction]) {
            incoming.frame = self.pageWindow.bounds
            outgoing.frame = self.pageWindow.bounds.offsetBy(dx: exitOffset, dy: 0)
        } completion: { _ in
            self.animatingPageSlide = false
            outgoing.isHidden = true
            outgoing.frame = self.pageWindow.bounds
            incoming.frame = self.pageWindow.bounds
        }
    }

    @objc private func openSettingsPage() {
        transitionPage(toSettings: true)
        onInteraction?(optionsButton, optionsButton.wasPressedByPencil)
    }

    @objc private func closeSettingsPage() {
        transitionPage(toSettings: false)
        onInteraction?(backButton, backButton.wasPressedByPencil)
    }

    @objc private func tappedReset() {
        let alert = UIAlertController(
            title: "Stricheinstellungen zurücksetzen",
            message: "Das kann nicht rückgängig gemacht werden!",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Stricheinstellungen zurücksetzen", style: .destructive) { [weak self] _ in
            guard let self else { return }
            self.prefs.resetStrokeSettings()
            self.lastRoundedStep = 0
            self.transitionPage(toSettings: false)
            self.onChange?()
        })
        present(alert, animated: true)
    }

    @objc private func closePanel() {
        onBubbleDismiss?()
    }
}
