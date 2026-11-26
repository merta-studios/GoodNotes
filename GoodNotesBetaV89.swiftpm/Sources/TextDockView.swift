import UIKit

/// V89 Redesigned Bar 3 dock displayed when the Text Tool (`.text`) is active.
/// - Font Family & Font Size controls adopt the exact `EraserModeButton` pill chrome
///   (rounded `AppTheme.modeRest` surface, crisp artwork, Futura Demi label, chevron).
/// - Dedicated Line Spacing (`Zeilenabstand`) button added alongside Alignment, Format,
///   Text Box Style, Pin (`Stecknadel`), and Favorites.
/// - Uses all new V89 BlattwerkIcons assets (including Light/Dark unselected variants).
/// - Supports both horizontal (top/bottom) and vertical (left/right) Bar 3 orientations.
final class TextDockView: UIView {
    enum Control: Int, CaseIterable {
        case fontFamily = 0
        case fontSize = 1
        case color = 2
        case alignment = 3
        case lineSpacing = 4
        case formatting = 5
        case boxStyle = 6
        case pin = 7
        case favorites = 8
    }

    static let horizontalPreferredWidth: CGFloat = 556
    static let verticalPreferredHeight: CGFloat = 436

    var onSelectControl: ((Control, UIView, Bool) -> Void)?

    private var vertical = false
    private var formatting = TextFormatting()
    private var isPinned = false
    private var isFavoriteMatch = false
    private var activeControl: Control?

    private let fontFamilyButton = AccessoryButton(frame: .zero)
    private let fontFamilyIcon = UIImageView()
    private let fontFamilyLabel = UILabel()
    private let fontFamilyChevron = UIImageView()

    private let fontSizeButton = AccessoryButton(frame: .zero)
    private let fontSizeLabel = UILabel()
    private let fontSizeChevron = UIImageView()

    private let colorButton = AccessoryButton(frame: .zero)
    private let colorDot = UIView()

    private let alignmentButton = AccessoryButton(frame: .zero)
    private let alignmentIcon = UIImageView()

    private let lineSpacingButton = AccessoryButton(frame: .zero)
    private let lineSpacingIcon = UIImageView()

    private let formattingButton = AccessoryButton(frame: .zero)
    private let formattingIcon = UIImageView()

    private let boxStyleButton = AccessoryButton(frame: .zero)
    private let boxStylePreview = TextBoxStyleSwatchView(frame: .zero)

    private let pinButton = AccessoryButton(frame: .zero)
    private let pinIcon = UIImageView()

    private let favoritesButton = AccessoryButton(frame: .zero)
    private let favoritesIcon = UIImageView()

    private let div1 = UIView()
    private let div2 = UIView()
    private let div3 = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        configureButtons()
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    private func configureButtons() {
        let specs: [(Control, AccessoryButton, String)] = [
            (.fontFamily,  fontFamilyButton,  "Schriftart"),
            (.fontSize,    fontSizeButton,    "Schriftgröße"),
            (.color,       colorButton,       "Textfarbe"),
            (.alignment,   alignmentButton,   "Ausrichtung"),
            (.lineSpacing, lineSpacingButton, "Zeilenabstand"),
            (.formatting,  formattingButton,  "Textformat"),
            (.boxStyle,    boxStyleButton,    "Textfeld-Stil"),
            (.pin,         pinButton,         "Textwerkzeug fixieren"),
            (.favorites,   favoritesButton,   "Favoriten")
        ]
        for (control, button, label) in specs {
            button.tag = control.rawValue
            button.accessibilityLabel = label
            button.tintColor = AppTheme.ink
            button.layer.cornerRadius = 11
            button.addTarget(self, action: #selector(controlPressed(_:)), for: .touchUpInside)
            addSubview(button)
        }

        // Match EraserModeButton chrome for Font Family & Font Size pills
        let chevronImg = UIImage(
            systemName: "chevron.down",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
        )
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

            chev.image = chevronImg
            chev.tintColor = AppTheme.ink.withAlphaComponent(0.72)
            chev.contentMode = .scaleAspectFit
            chev.isUserInteractionEnabled = false
            parent.addSubview(chev)
        }

        // Color swatch dot
        colorDot.isUserInteractionEnabled = false
        colorDot.layer.cornerRadius = 11.5
        colorDot.layer.borderWidth = 1.25
        colorDot.layer.borderColor = UIColor.black.withAlphaComponent(0.20).cgColor
        colorButton.addSubview(colorDot)

        // Crisp fixed-size artwork containers (avoids UIButton image-state scaling quirks)
        for (iv, parent) in [
            (alignmentIcon, alignmentButton),
            (lineSpacingIcon, lineSpacingButton),
            (formattingIcon, formattingButton),
            (pinIcon, pinButton),
            (favoritesIcon, favoritesButton)
        ] {
            iv.contentMode = .scaleAspectFit
            iv.isUserInteractionEnabled = false
            parent.addSubview(iv)
        }

        boxStylePreview.isUserInteractionEnabled = false
        boxStyleButton.addSubview(boxStylePreview)

        for div in [div1, div2, div3] {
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

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.hasDifferentColorAppearance(comparedTo: traitCollection) == true {
            refreshVisuals()
        }
    }

    func update(formatting: TextFormatting, isPinned: Bool,
                isFavoriteMatch: Bool, activeControl: Control?,
                vertical: Bool) {
        self.formatting = formatting
        self.isPinned = isPinned
        self.isFavoriteMatch = isFavoriteMatch
        self.activeControl = activeControl
        self.vertical = vertical
        refreshVisuals()
        setNeedsLayout()
    }

    func anchorView(for control: Control) -> UIView {
        switch control {
        case .fontFamily:  return fontFamilyButton
        case .fontSize:    return fontSizeButton
        case .color:       return colorButton
        case .alignment:   return alignmentButton
        case .lineSpacing: return lineSpacingButton
        case .formatting:  return formattingButton
        case .boxStyle:    return boxStyleButton
        case .pin:         return pinButton
        case .favorites:   return favoritesButton
        }
    }

    func preferredSize(vertical: Bool) -> CGSize {
        vertical
            ? CGSize(width: 52, height: Self.verticalPreferredHeight)
            : CGSize(width: Self.horizontalPreferredWidth, height: 48)
    }

    private func assetImage(_ name: String) -> UIImage? {
        UIImage(named: name, in: .module, compatibleWith: traitCollection)?
            .withRenderingMode(.alwaysOriginal)
    }

    private func refreshVisuals() {
        let isDark = traitCollection.userInterfaceStyle == .dark

        // 1. Font Family pill (EraserModeButton style + B02FontGreen icon)
        fontFamilyIcon.image = assetImage("B02FontGreen")
        if vertical {
            fontFamilyIcon.isHidden = false
            fontFamilyLabel.isHidden = true
            fontFamilyChevron.isHidden = true
        } else {
            fontFamilyIcon.isHidden = false
            fontFamilyLabel.isHidden = false
            fontFamilyLabel.text = Self.shortFontName(formatting.fontFamily)
            fontFamilyLabel.font = AppTheme.futuraDemi(13)
            fontFamilyLabel.textAlignment = .left
            fontFamilyChevron.isHidden = false
        }
        fontFamilyLabel.textColor = (activeControl == .fontFamily) ? AppTheme.selected : AppTheme.ink

        // 2. Font Size pill (EraserModeButton style)
        if vertical {
            fontSizeLabel.text = "\(formatting.fontSize)"
            fontSizeLabel.font = AppTheme.futuraDemi(14)
            fontSizeLabel.textAlignment = .center
            fontSizeChevron.isHidden = true
        } else {
            fontSizeLabel.text = "\(formatting.fontSize) pt"
            fontSizeLabel.font = AppTheme.futuraDemi(13)
            fontSizeLabel.textAlignment = .left
            fontSizeChevron.isHidden = false
        }
        fontSizeLabel.textColor = (activeControl == .fontSize) ? AppTheme.selected : AppTheme.ink

        // 3. Color swatch
        colorDot.backgroundColor = PenPalette.color(formatting.colorHex)

        // 4. Alignment (green when popover active, black/white Light/Dark otherwise)
        alignmentIcon.image = formatting.alignment.iconImage(
            selected: activeControl == .alignment,
            traits: traitCollection
        )

        // 5. Line spacing (NEW dedicated button)
        lineSpacingIcon.image = assetImage("B02LineSpacingGreen")

        // 6. Format (B02TextFormatGreen)
        formattingIcon.image = assetImage("B02TextFormatGreen")

        // 7. Text Box Style (crisp live preview swatch)
        boxStylePreview.boxStyle = formatting.boxStyle

        // 8. Pin (color when pinned, black/white Light/Dark when unpinned)
        let pinName = isPinned ? "B03PinColor" : (isDark ? "B03PinWhite" : "B03PinBlack")
        pinIcon.image = assetImage(pinName)

        // 9. Favorites
        let starCfg = UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)
        favoritesIcon.image = UIImage(systemName: isFavoriteMatch ? "star.fill" : "star",
                                      withConfiguration: starCfg)
        favoritesIcon.tintColor = isFavoriteMatch ? UIColor.systemOrange : AppTheme.ink

        // Surface highlights matching EraserModeButton chrome
        let buttons: [(Control, AccessoryButton)] = [
            (.fontFamily,  fontFamilyButton),
            (.fontSize,    fontSizeButton),
            (.color,       colorButton),
            (.alignment,   alignmentButton),
            (.lineSpacing, lineSpacingButton),
            (.formatting,  formattingButton),
            (.boxStyle,    boxStyleButton),
            (.pin,         pinButton),
            (.favorites,   favoritesButton)
        ]
        for (ctrl, btn) in buttons {
            let isOpen = (activeControl == ctrl)
            let isPill = (ctrl == .fontFamily || ctrl == .fontSize)
            if isOpen {
                btn.restingColor = AppTheme.selected.withAlphaComponent(0.16)
            } else if isPill {
                btn.restingColor = AppTheme.modeRest
            } else if ctrl == .formatting && formatting.hasAnyFormatToggle {
                btn.restingColor = AppTheme.selected.withAlphaComponent(0.11)
            } else {
                btn.restingColor = .clear
            }
        }
    }

    private static func shortFontName(_ name: String) -> String {
        switch name {
        case "Helvetica Neue":  return "Helvetica"
        case "Avenir Next":     return "Avenir"
        case "Chalkboard SE":   return "Chalkboard"
        case "Snell Roundhand": return "Snell"
        default:                return name
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 1, bounds.height > 1 else { return }
        if vertical {
            layoutVertical()
            let fw = fontFamilyButton.bounds.width, fh = fontFamilyButton.bounds.height
            let iconS: CGFloat = min(22, min(fw, fh) - 10)
            fontFamilyIcon.frame = CGRect(x: (fw - iconS) * 0.5, y: (fh - iconS) * 0.5,
                                          width: iconS, height: iconS)
            fontSizeLabel.frame = fontSizeButton.bounds
        } else {
            layoutHorizontal()
            let fw = fontFamilyButton.bounds.width, fh = fontFamilyButton.bounds.height
            let iconS: CGFloat = 19
            fontFamilyIcon.frame = CGRect(x: 8, y: (fh - iconS) * 0.5, width: iconS, height: iconS)
            fontFamilyLabel.frame = CGRect(x: 31, y: 0, width: max(1, fw - 48), height: fh)
            fontFamilyChevron.frame = CGRect(x: max(1, fw - 17), y: (fh - 11) * 0.5, width: 11, height: 11)

            let sw = fontSizeButton.bounds.width, sh = fontSizeButton.bounds.height
            fontSizeLabel.frame = CGRect(x: 10, y: 0, width: max(1, sw - 26), height: sh)
            fontSizeChevron.frame = CGRect(x: max(1, sw - 16), y: (sh - 11) * 0.5, width: 11, height: 11)
        }

        let dotS: CGFloat = 23
        colorDot.frame = CGRect(
            x: (colorButton.bounds.width - dotS) * 0.5,
            y: (colorButton.bounds.height - dotS) * 0.5,
            width: dotS, height: dotS
        )

        for (iv, parent, sz) in [
            (alignmentIcon,   alignmentButton,   CGFloat(22)),
            (lineSpacingIcon, lineSpacingButton, CGFloat(22)),
            (formattingIcon,  formattingButton,  CGFloat(22)),
            (pinIcon,         pinButton,         CGFloat(22)),
            (favoritesIcon,   favoritesButton,   CGFloat(20))
        ] {
            iv.frame = CGRect(
                x: (parent.bounds.width - sz) * 0.5,
                y: (parent.bounds.height - sz) * 0.5,
                width: sz, height: sz
            )
        }

        let boxS: CGFloat = 26
        boxStylePreview.frame = CGRect(
            x: (boxStyleButton.bounds.width - boxS) * 0.5,
            y: (boxStyleButton.bounds.height - boxS) * 0.5,
            width: boxS, height: boxS
        )
    }

    private func layoutHorizontal() {
        let w = bounds.width
        let h = bounds.height
        let pillH: CGFloat = max(32, h - 10) // Exact EraserModeButton vertical margin (5pt top/bottom)
        let btnH: CGFloat = 34
        let pillY = (h - pillH) * 0.5
        let btnY = (h - btnH) * 0.5
        let divH: CGFloat = 22
        let divY = (h - divH) * 0.5

        // Scale gracefully if docked bar is narrower than preferred width
        let scale = min(1.0, max(0.72, w / Self.horizontalPreferredWidth))
        let fontW = floor(124 * scale)
        let sizeW = floor(68 * scale)
        let iconW = floor(36 * scale)
        let gap = floor(4 * scale)
        let divGap = floor(5 * scale)

        let totalW = fontW + sizeW + iconW * 7 + gap * 8 + divGap * 6 + 3
        var x = max(5, (w - totalW) * 0.5)

        fontFamilyButton.frame = CGRect(x: x, y: pillY, width: fontW, height: pillH)
        x += fontW + gap
        fontSizeButton.frame = CGRect(x: x, y: pillY, width: sizeW, height: pillH)
        x += sizeW + gap
        colorButton.frame = CGRect(x: x, y: btnY, width: iconW, height: btnH)
        x += iconW + divGap

        div1.frame = CGRect(x: x, y: divY, width: 1, height: divH)
        x += 1 + divGap

        alignmentButton.frame = CGRect(x: x, y: btnY, width: iconW, height: btnH)
        x += iconW + gap
        lineSpacingButton.frame = CGRect(x: x, y: btnY, width: iconW, height: btnH)
        x += iconW + gap
        formattingButton.frame = CGRect(x: x, y: btnY, width: iconW, height: btnH)
        x += iconW + gap
        boxStyleButton.frame = CGRect(x: x, y: btnY, width: iconW, height: btnH)
        x += iconW + divGap

        div2.frame = CGRect(x: x, y: divY, width: 1, height: divH)
        x += 1 + divGap

        pinButton.frame = CGRect(x: x, y: btnY, width: iconW, height: btnH)
        x += iconW + divGap

        div3.frame = CGRect(x: x, y: divY, width: 1, height: divH)
        x += 1 + divGap

        favoritesButton.frame = CGRect(x: x, y: btnY, width: iconW, height: btnH)
    }

    private func layoutVertical() {
        let w = bounds.width
        let h = bounds.height
        let scale = min(1.0, max(0.72, h / Self.verticalPreferredHeight))
        let btnW: CGFloat = max(34, w - 10)
        let x = (w - btnW) * 0.5
        let btnH = floor(38 * scale)
        let gap = floor(4 * scale)
        let divGap = floor(5 * scale)
        let divW: CGFloat = 24
        let divX = (w - divW) * 0.5

        let totalH = btnH * 9 + gap * 5 + divGap * 6 + 3
        var y = max(6, (h - totalH) * 0.5)

        fontFamilyButton.frame = CGRect(x: x, y: y, width: btnW, height: btnH)
        y += btnH + gap
        fontSizeButton.frame = CGRect(x: x, y: y, width: btnW, height: btnH)
        y += btnH + gap
        colorButton.frame = CGRect(x: x, y: y, width: btnW, height: btnH)
        y += btnH + divGap

        div1.frame = CGRect(x: divX, y: y, width: divW, height: 1)
        y += 1 + divGap

        alignmentButton.frame = CGRect(x: x, y: y, width: btnW, height: btnH)
        y += btnH + gap
        lineSpacingButton.frame = CGRect(x: x, y: y, width: btnW, height: btnH)
        y += btnH + gap
        formattingButton.frame = CGRect(x: x, y: y, width: btnW, height: btnH)
        y += btnH + gap
        boxStyleButton.frame = CGRect(x: x, y: y, width: btnW, height: btnH)
        y += btnH + divGap

        div2.frame = CGRect(x: divX, y: y, width: divW, height: 1)
        y += 1 + divGap

        pinButton.frame = CGRect(x: x, y: y, width: btnW, height: btnH)
        y += btnH + divGap

        div3.frame = CGRect(x: divX, y: y, width: divW, height: 1)
        y += 1 + divGap

        favoritesButton.frame = CGRect(x: x, y: y, width: btnW, height: btnH)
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
