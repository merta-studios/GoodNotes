import UIKit

/// V91 Redesigned Bar 3 dock displayed when the Text Tool (`.text`) is active.
/// - Exact order: Farbe | Schriftart | Schriftgröße | Divider | Format | Ausrichtung | Zeilenabstand | Stil | Divider | Stecknadel.
/// - Favorites completely removed.
/// - Color button reuses `PenSwatchButton` with the exact selected-color look, ring, downward arrow, and press animation from Pen Bar 3.
/// - Font Family & Font Size buttons match `EraserModeButton` chrome, press/scale animation, and chevron size/tint — never turning green while open, and rendering Font Family in its actual font with tail truncation (`…`).
/// - Left/right docked (vertical) orientation places smaller left-shifted content alongside a right-hand downward chevron, matching `EraserModeButton.compact`.
/// - Right-side buttons match Pen Bar 3's thickness buttons (`36×36`, `cornerRadius = 10`, gray press/selection surfaces) with enlarged icons.
final class TextDockView: UIView {
    enum Control: Int, CaseIterable {
        case color = 0
        case fontFamily = 1
        case fontSize = 2
        case formatting = 3
        case alignment = 4
        case lineSpacing = 5
        case boxStyle = 6
        case pin = 7
    }

    static let horizontalPreferredWidth: CGFloat = 468
    static let verticalPreferredHeight: CGFloat = 368

    var onSelectControl: ((Control, UIView, Bool) -> Void)?

    private var vertical = false
    private var formatting = TextFormatting()
    private var isPinned = false
    private var activeControl: Control?

    // Exact Pen Bar selected-color swatch button with downward arrow
    private let colorButton = PenSwatchButton(frame: .zero)
    private let colorDot = UIView(frame: CGRect(x: 7, y: 7, width: 20, height: 20))
    private let colorArrow = UIImageView(image: UIImage(systemName: "chevron.down"))

    // Exact EraserModeButton-styled dropdown pills
    private let fontFamilyButton = AccessoryButton(frame: .zero)
    private let fontFamilyIcon = UIImageView()
    private let fontFamilyLabel = UILabel()
    private let fontFamilyChevron = UIImageView()

    private let fontSizeButton = AccessoryButton(frame: .zero)
    private let fontSizeLabel = UILabel()
    private let fontSizeChevron = UIImageView()

    // Right-side normal buttons matching Pen Bar thickness buttons
    private let formattingButton = AccessoryButton(frame: .zero)
    private let formattingIcon = UIImageView()

    private let alignmentButton = AccessoryButton(frame: .zero)
    private let alignmentIcon = UIImageView()

    private let lineSpacingButton = AccessoryButton(frame: .zero)
    private let lineSpacingIcon = UIImageView()

    private let boxStyleButton = AccessoryButton(frame: .zero)
    private let boxStylePreview = TextBoxStyleSwatchView(frame: .zero)

    private let pinButton = AccessoryButton(frame: .zero)
    private let pinIcon = UIImageView()

    private let div1 = UIView()
    private let div2 = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        configureButtons()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
            (dock: Self, _: UITraitCollection) in
            dock.refreshVisuals()
        }
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    private func configureButtons() {
        // 1. Color swatch button (exact match to PenDockView's selected PenSwatchButton)
        colorButton.tag = Control.color.rawValue
        colorButton.restingColor = .clear
        colorButton.highlightsSurface = false
        colorButton.layer.cornerRadius = 10
        colorButton.clipsToBounds = false
        colorButton.accessibilityLabel = "Textfarbe"
        colorButton.addTarget(self, action: #selector(controlPressed(_:)), for: .touchUpInside)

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

        // 2. Font Family & Font Size buttons (exact EraserModeButton chrome & chevron)
        let eraserChevron = UIImage(
            systemName: "chevron.down",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        )
        for (control, button, label) in [
            (Control.fontFamily, fontFamilyButton, "Schriftart"),
            (Control.fontSize,   fontSizeButton,   "Schriftgröße")
        ] {
            button.tag = control.rawValue
            button.accessibilityLabel = label
            button.restingColor = AppTheme.modeRest
            button.selectedSurfaceColor = AppTheme.penSelection
            button.layer.cornerRadius = 11
            button.addTarget(self, action: #selector(controlPressed(_:)), for: .touchUpInside)
            addSubview(button)
        }

        fontFamilyIcon.contentMode = .scaleAspectFit
        fontFamilyIcon.isUserInteractionEnabled = false
        fontFamilyButton.addSubview(fontFamilyIcon)

        for (lbl, chev, parent) in [
            (fontFamilyLabel, fontFamilyChevron, fontFamilyButton),
            (fontSizeLabel, fontSizeChevron, fontSizeButton)
        ] {
            lbl.textColor = AppTheme.ink
            lbl.lineBreakMode = .byTruncatingTail
            lbl.isUserInteractionEnabled = false
            parent.addSubview(lbl)

            chev.image = eraserChevron
            chev.tintColor = AppTheme.muted
            chev.contentMode = .scaleAspectFit
            chev.isUserInteractionEnabled = false
            parent.addSubview(chev)
        }

        // 3. Right-side normal buttons (matching PenDockView's 3 thickness buttons)
        let normalSpecs: [(Control, AccessoryButton, String)] = [
            (.formatting,  formattingButton,  "Textformat"),
            (.alignment,   alignmentButton,   "Ausrichtung"),
            (.lineSpacing, lineSpacingButton, "Zeilenabstand"),
            (.boxStyle,    boxStyleButton,    "Textfeld-Stil"),
            (.pin,         pinButton,         "Textwerkzeug fixieren")
        ]
        for (control, button, label) in normalSpecs {
            button.tag = control.rawValue
            button.accessibilityLabel = label
            button.tintColor = AppTheme.ink
            button.layer.cornerRadius = 10
            button.restingColor = .clear
            button.selectedSurfaceColor = .systemGray4
            button.pressedSurfaceColor = .systemGray5
            button.addTarget(self, action: #selector(controlPressed(_:)), for: .touchUpInside)
            addSubview(button)
        }

        for (iv, parent) in [
            (formattingIcon,  formattingButton),
            (alignmentIcon,   alignmentButton),
            (lineSpacingIcon, lineSpacingButton),
            (pinIcon,         pinButton)
        ] {
            iv.contentMode = .scaleAspectFit
            iv.isUserInteractionEnabled = false
            parent.addSubview(iv)
        }

        boxStylePreview.isUserInteractionEnabled = false
        boxStyleButton.addSubview(boxStylePreview)

        for div in [div1, div2] {
            div.backgroundColor = AppTheme.border
            div.isUserInteractionEnabled = false
            addSubview(div)
        }

        refreshVisuals()
    }

    @objc private func controlPressed(_ sender: AccessoryButton) {
        guard let control = Control(rawValue: sender.tag) else { return }
        onSelectControl?(control, sender, sender.wasPressedByPencil)
    }

    func update(formatting: TextFormatting, isPinned: Bool,
                activeControl: Control?, vertical: Bool) {
        self.formatting = formatting
        self.isPinned = isPinned
        self.activeControl = activeControl
        self.vertical = vertical
        refreshVisuals()
        setNeedsLayout()
    }

    func anchorView(for control: Control) -> UIView {
        switch control {
        case .color:       return colorButton
        case .fontFamily:  return fontFamilyButton
        case .fontSize:    return fontSizeButton
        case .formatting:  return formattingButton
        case .alignment:   return alignmentButton
        case .lineSpacing: return lineSpacingButton
        case .boxStyle:    return boxStyleButton
        case .pin:         return pinButton
        }
    }

    func preferredSize(vertical: Bool) -> CGSize {
        vertical
            ? CGSize(width: 50, height: Self.verticalPreferredHeight)
            : CGSize(width: Self.horizontalPreferredWidth, height: 50)
    }

    func hover(at point: CGPoint, active: Bool) {
        let buttons: [AccessoryButton] = [
            colorButton, fontFamilyButton, fontSizeButton,
            formattingButton, alignmentButton, lineSpacingButton,
            boxStyleButton, pinButton
        ]
        for button in buttons {
            let local = button.convert(point, from: self)
            button.isPencilHovered = active && !button.isHidden && button.bounds.contains(local)
        }
    }

    private func assetImage(_ name: String) -> UIImage? {
        UIImage(named: name, in: .module, compatibleWith: traitCollection)?
            .withRenderingMode(.alwaysOriginal)
    }

    private static func isLightHex(_ hex: String) -> Bool {
        let color = PenPalette.color(hex)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard color.getRed(&r, green: &g, blue: &b, alpha: &a) else { return false }
        let luminance = 0.299 * r + 0.587 * g + 0.114 * b
        return luminance > 0.72
    }

    private func refreshVisuals() {
        let isDark = traitCollection.userInterfaceStyle == .dark

        // 1. Color swatch (exact PenSwatchButton look + light/dark contrast arrow)
        colorDot.backgroundColor = PenPalette.color(formatting.colorHex)
        colorButton.isActiveSwatch = true
        colorArrow.tintColor = Self.isLightHex(formatting.colorHex) ? .black : .white

        // 2. Font Family button (stays normal AppTheme.modeRest even when popover is open;
        //    renders actual font family with tail truncation `…`)
        fontFamilyIcon.image = assetImage("B02FontGreen")
        fontFamilyButton.restingColor = AppTheme.modeRest
        fontFamilyButton.isSelectedMode = false
        fontFamilyLabel.textColor = AppTheme.ink
        fontFamilyChevron.tintColor = AppTheme.muted
        fontFamilyChevron.isHidden = false
        if vertical {
            fontFamilyIcon.isHidden = false
            fontFamilyLabel.isHidden = true
        } else {
            fontFamilyIcon.isHidden = false
            fontFamilyLabel.isHidden = false
            fontFamilyLabel.text = formatting.fontFamily == "System" ? "System" : formatting.fontFamily
            fontFamilyLabel.font = TextToolPreferences.resolveFont(
                family: formatting.fontFamily, size: 14, bold: false, italic: false
            )
            fontFamilyLabel.textAlignment = .left
        }

        // 3. Font Size button (stays normal AppTheme.modeRest even when popover is open)
        fontSizeButton.restingColor = AppTheme.modeRest
        fontSizeButton.isSelectedMode = false
        fontSizeLabel.textColor = AppTheme.ink
        fontSizeChevron.tintColor = AppTheme.muted
        fontSizeChevron.isHidden = false
        if vertical {
            fontSizeLabel.text = "\(formatting.fontSize)"
            fontSizeLabel.font = AppTheme.futuraDemi(12.5)
            fontSizeLabel.textAlignment = .center
            fontSizeLabel.adjustsFontSizeToFitWidth = true
            fontSizeLabel.minimumScaleFactor = 0.7
        } else {
            fontSizeLabel.text = "\(formatting.fontSize) pt"
            fontSizeLabel.font = AppTheme.futuraDemi(13.5)
            fontSizeLabel.textAlignment = .left
            fontSizeLabel.adjustsFontSizeToFitWidth = false
        }

        // 4. Format, Alignment, Line Spacing, Style, Pin
        formattingIcon.image = assetImage("B02TextFormatGreen")
        alignmentIcon.image = formatting.alignment.iconImage(
            selected: false,
            traits: traitCollection
        )
        lineSpacingIcon.image = assetImage("B02LineSpacingGreen")
        boxStylePreview.boxStyle = formatting.boxStyle
        let pinName = isPinned ? "B03PinColor" : (isDark ? "B03PinWhite" : "B03PinBlack")
        pinIcon.image = assetImage(pinName)

        // Subtle Pen-thickness-button style selection state for open popovers (never green)
        formattingButton.isSelectedMode = (activeControl == .formatting)
        alignmentButton.isSelectedMode = (activeControl == .alignment)
        lineSpacingButton.isSelectedMode = (activeControl == .lineSpacing)
        boxStyleButton.isSelectedMode = (activeControl == .boxStyle)
        pinButton.isSelectedMode = false
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 1, bounds.height > 1 else { return }
        if vertical {
            layoutVertical()
            // Exact EraserModeButton compact layout: smaller left-shifted content + right downward chevron
            let fw = fontFamilyButton.bounds.width, fh = fontFamilyButton.bounds.height
            let compactIconS: CGFloat = min(20, fh - 10)
            fontFamilyIcon.frame = CGRect(x: 3, y: (fh - compactIconS) * 0.5,
                                          width: compactIconS, height: compactIconS)
            fontFamilyChevron.frame = CGRect(x: max(1, fw - 13), y: (fh - 10) * 0.5,
                                             width: 10, height: 10)

            let sw = fontSizeButton.bounds.width, sh = fontSizeButton.bounds.height
            fontSizeLabel.frame = CGRect(x: 2, y: 0, width: max(1, sw - 15), height: sh)
            fontSizeChevron.frame = CGRect(x: max(1, sw - 13), y: (sh - 10) * 0.5,
                                           width: 10, height: 10)
        } else {
            layoutHorizontal()
            let fw = fontFamilyButton.bounds.width, fh = fontFamilyButton.bounds.height
            let iconS: CGFloat = 24
            fontFamilyIcon.frame = CGRect(x: 6, y: (fh - iconS) * 0.5, width: iconS, height: iconS)
            fontFamilyChevron.frame = CGRect(x: max(1, fw - 22), y: (fh - 15) * 0.5,
                                             width: 16, height: 15)
            fontFamilyLabel.frame = CGRect(x: 33, y: 0, width: max(1, fw - 57), height: fh)

            let sw = fontSizeButton.bounds.width, sh = fontSizeButton.bounds.height
            fontSizeChevron.frame = CGRect(x: max(1, sw - 22), y: (sh - 15) * 0.5,
                                           width: 16, height: 15)
            fontSizeLabel.frame = CGRect(x: 10, y: 0, width: max(1, sw - 33), height: sh)
        }

        // Center PenSwatchButton dot cleanly inside the 34×34 button
        let dotS: CGFloat = 20
        colorDot.frame = CGRect(
            x: (colorButton.bounds.width - dotS) * 0.5,
            y: (colorButton.bounds.height - dotS) * 0.5,
            width: dotS, height: dotS
        )
        colorButton.selectionRing.path = UIBezierPath(
            roundedRect: colorDot.frame.insetBy(dx: -3, dy: -3),
            cornerRadius: colorDot.layer.cornerRadius + 3
        ).cgPath
        colorArrow.frame = CGRect(x: (dotS - 8) * 0.5, y: (dotS - 6) * 0.5 + 0.5, width: 8, height: 6)

        // Enlarged crisp icons matching Pen Bar thickness button scale
        for (iv, parent, sz) in [
            (formattingIcon,  formattingButton,  CGFloat(26)),
            (alignmentIcon,   alignmentButton,   CGFloat(26)),
            (lineSpacingIcon, lineSpacingButton, CGFloat(26)),
            (pinIcon,         pinButton,         CGFloat(26))
        ] {
            let clamped = min(sz, parent.bounds.width - 6, parent.bounds.height - 6)
            iv.frame = CGRect(
                x: (parent.bounds.width - clamped) * 0.5,
                y: (parent.bounds.height - clamped) * 0.5,
                width: clamped, height: clamped
            )
        }

        let boxS: CGFloat = min(28, boxStyleButton.bounds.width - 6, boxStyleButton.bounds.height - 6)
        boxStylePreview.frame = CGRect(
            x: (boxStyleButton.bounds.width - boxS) * 0.5,
            y: (boxStyleButton.bounds.height - boxS) * 0.5,
            width: boxS, height: boxS
        )
    }

    private func layoutHorizontal() {
        let w = bounds.width
        let h = bounds.height
        let pillH: CGFloat = max(32, h - 10) // Exact EraserModeButton vertical margin (5pt)
        let btnSide: CGFloat = 36            // Exact PenDockView thickness button size
        let swatchSide: CGFloat = 34         // Exact PenDockView swatch button size
        let pillY = (h - pillH) * 0.5
        let btnY = (h - btnSide) * 0.5
        let swatchY = (h - swatchSide) * 0.5
        let divH: CGFloat = h - 14
        let divY = (h - divH) * 0.5

        let scale = min(1.0, max(0.72, w / Self.horizontalPreferredWidth))
        let colorW = floor(swatchSide * scale)
        let fontW = floor(128 * scale)
        let sizeW = floor(74 * scale)
        let iconW = floor(btnSide * scale)
        let gap = floor(5 * scale)
        let divGap = floor(7 * scale)

        let totalW = colorW + gap + fontW + gap + sizeW +
            divGap + 1 + divGap +
            iconW * 4 + gap * 3 +
            divGap + 1 + divGap +
            iconW
        var x = max(6, (w - totalW) * 0.5)

        // Exact order: Farbe, Schriftart, Schriftgröße | Format, Ausrichtung, Zeilenabstand, Stil | Stecknadel
        colorButton.frame = CGRect(x: x, y: swatchY, width: colorW, height: swatchSide)
        x += colorW + gap
        fontFamilyButton.frame = CGRect(x: x, y: pillY, width: fontW, height: pillH)
        x += fontW + gap
        fontSizeButton.frame = CGRect(x: x, y: pillY, width: sizeW, height: pillH)
        x += sizeW + divGap

        div1.frame = CGRect(x: x, y: divY, width: 1, height: divH)
        x += 1 + divGap

        formattingButton.frame = CGRect(x: x, y: btnY, width: iconW, height: btnSide)
        x += iconW + gap
        alignmentButton.frame = CGRect(x: x, y: btnY, width: iconW, height: btnSide)
        x += iconW + gap
        lineSpacingButton.frame = CGRect(x: x, y: btnY, width: iconW, height: btnSide)
        x += iconW + gap
        boxStyleButton.frame = CGRect(x: x, y: btnY, width: iconW, height: btnSide)
        x += iconW + divGap

        div2.frame = CGRect(x: x, y: divY, width: 1, height: divH)
        x += 1 + divGap

        pinButton.frame = CGRect(x: x, y: btnY, width: iconW, height: btnSide)
    }

    private func layoutVertical() {
        let w = bounds.width
        let h = bounds.height
        let scale = min(1.0, max(0.72, h / Self.verticalPreferredHeight))
        let pillSide: CGFloat = max(36, w - 10) // Exact EraserModeButton compact square
        let btnSide: CGFloat = min(36, max(32, w - 12))
        let swatchSide: CGFloat = 34
        let pillH = floor(pillSide * scale)
        let iconH = floor(btnSide * scale)
        let colorH = floor(swatchSide * scale)
        let gap = floor(5 * scale)
        let divGap = floor(7 * scale)
        let divW: CGFloat = w - 14
        let divX = (w - divW) * 0.5

        let totalH = colorH + gap + pillH + gap + pillH +
            divGap + 1 + divGap +
            iconH * 4 + gap * 3 +
            divGap + 1 + divGap +
            iconH
        var y = max(6, (h - totalH) * 0.5)

        colorButton.frame = CGRect(x: (w - swatchSide) * 0.5, y: y, width: swatchSide, height: colorH)
        y += colorH + gap
        fontFamilyButton.frame = CGRect(x: (w - pillSide) * 0.5, y: y, width: pillSide, height: pillH)
        y += pillH + gap
        fontSizeButton.frame = CGRect(x: (w - pillSide) * 0.5, y: y, width: pillSide, height: pillH)
        y += pillH + divGap

        div1.frame = CGRect(x: divX, y: y, width: divW, height: 1)
        y += 1 + divGap

        formattingButton.frame = CGRect(x: (w - btnSide) * 0.5, y: y, width: btnSide, height: iconH)
        y += iconH + gap
        alignmentButton.frame = CGRect(x: (w - btnSide) * 0.5, y: y, width: btnSide, height: iconH)
        y += iconH + gap
        lineSpacingButton.frame = CGRect(x: (w - btnSide) * 0.5, y: y, width: btnSide, height: iconH)
        y += iconH + gap
        boxStyleButton.frame = CGRect(x: (w - btnSide) * 0.5, y: y, width: btnSide, height: iconH)
        y += iconH + divGap

        div2.frame = CGRect(x: divX, y: y, width: divW, height: 1)
        y += 1 + divGap

        pinButton.frame = CGRect(x: (w - btnSide) * 0.5, y: y, width: btnSide, height: iconH)
    }
}

/// Renders the live preview of the current `TextBoxStyle` inside Bar 3 and Selection Bar buttons.
final class TextBoxStyleSwatchView: UIView {
    var boxStyle: TextBoxStyle = .none {
        didSet { setNeedsDisplay() }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        TextBoxGeometry.drawStyleSwatch(boxStyle, in: ctx, rect: bounds, scaleFactor: 1.0)
    }
}
