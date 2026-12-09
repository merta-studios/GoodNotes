import UIKit

/// Dropdown pill button mirroring `EraserModeButton` 1:1 so the ENTIRE button
/// (surface + icon + label + chevron) animates its press scale atomically without
/// parent `layoutSubviews()` ever interfering with its `transform`.
private final class TextDropdownPillButton: AccessoryButton {
    let iconView = UIImageView()
    let titleLabelView = UILabel()
    let chevronView = UIImageView()
    var showsIcon = false { didSet { setNeedsLayout() } }
    var compact = false { didSet { setNeedsLayout() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        restingColor = AppTheme.modeRest
        selectedSurfaceColor = AppTheme.penSelection
        layer.cornerRadius = 11

        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        addSubview(iconView)

        titleLabelView.textColor = AppTheme.ink
        titleLabelView.lineBreakMode = .byTruncatingTail
        titleLabelView.isUserInteractionEnabled = false
        addSubview(titleLabelView)

        chevronView.image = UIImage(
            systemName: "chevron.down",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        )
        chevronView.tintColor = AppTheme.muted
        chevronView.contentMode = .scaleAspectFit
        chevronView.isUserInteractionEnabled = false
        addSubview(chevronView)
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width, h = bounds.height
        guard w > 1, h > 1 else { return }
        if compact {
            chevronView.frame = CGRect(x: max(1, w - 13), y: (h - 10) * 0.5, width: 10, height: 10)
            if showsIcon {
                let iconS: CGFloat = min(20, h - 10)
                iconView.isHidden = false
                titleLabelView.isHidden = true
                iconView.frame = CGRect(x: 3, y: (h - iconS) * 0.5, width: iconS, height: iconS)
            } else {
                iconView.isHidden = true
                titleLabelView.isHidden = false
                titleLabelView.frame = CGRect(x: 2, y: 0, width: max(1, w - 15), height: h)
            }
        } else {
            chevronView.frame = CGRect(x: max(1, w - 22), y: (h - 15) * 0.5, width: 16, height: 15)
            if showsIcon {
                let iconS: CGFloat = 24
                iconView.isHidden = false
                titleLabelView.isHidden = false
                iconView.frame = CGRect(x: 6, y: (h - iconS) * 0.5, width: iconS, height: iconS)
                titleLabelView.frame = CGRect(x: 33, y: 0, width: max(1, w - 57), height: h)
            } else {
                iconView.isHidden = true
                titleLabelView.isHidden = false
                titleLabelView.frame = CGRect(x: 10, y: 0, width: max(1, w - 33), height: h)
            }
        }
    }
}

/// V92 Bar 3 dock displayed when the Text Tool (`.text`) is active.
/// - Exact order: Farbe | Schriftart | Schriftgröße | Divider | Format | Ausrichtung | Zeilenabstand | Stil | Divider | Stecknadel.
/// - Wider horizontal layout (`498 pt`) so the Pin button has comfortable breathing room on top/bottom edges.
/// - Color button uses `PenSwatchButton` with `bounds`/`center` layout so its dot & outer selection ring
///   animate straight toward each other — 100% identical to Pen Bar 3's selected swatch animation.
/// - Font Family & Font Size use `TextDropdownPillButton` (exact mirror of `EraserModeButton`) so the
///   entire button scales smoothly as one unit on click.
/// - Box Style button live-updates to match any custom `TextBoxStyle` change immediately.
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
        /// V200 (#20): insert the system clipboard at the caret.
        case paste = 8
        /// V200 (#20): copy the whole text box (all text + formatting) to the system clipboard.
        case copyBox = 9
    }

    // V200 (#20): two extra buttons (Einfügen / Textfeld kopieren) widen the horizontal bar.
    static let horizontalPreferredWidth: CGFloat = 596
    static let verticalPreferredHeight: CGFloat = 460

    var onSelectControl: ((Control, UIView, Bool) -> Void)?

    private var vertical = false
    private var formatting = TextFormatting()
    private var isPinned = false
    private var activeControl: Control?
    private var lastLaidOutBounds: CGRect = .zero
    private var lastLaidOutVertical: Bool?

    // Exact Pen Bar selected-color swatch button with downward arrow
    private let colorButton = PenSwatchButton(frame: CGRect(x: 0, y: 0, width: 34, height: 34))
    private let colorDot = UIView(frame: CGRect(x: 7, y: 7, width: 20, height: 20))
    private let colorArrow = UIImageView(image: UIImage(systemName: "chevron.down"))

    // Exact EraserModeButton-styled dropdown pills
    private let fontFamilyButton = TextDropdownPillButton(frame: .zero)
    private let fontSizeButton = TextDropdownPillButton(frame: .zero)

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

    // V200 (#20): clipboard actions live inside the text bar itself.
    private let pasteButton = AccessoryButton(frame: .zero)
    private let pasteIcon = UIImageView()
    private let copyBoxButton = AccessoryButton(frame: .zero)
    private let copyBoxIcon = UIImageView()
    private let div3 = UIView()
    private var pasteAvailable = false
    /// Whether the active text box currently has any text to copy.
    private var hasCopyableText = false

    func updateCopyableText(_ hasText: Bool) {
        guard hasText != hasCopyableText else { return }
        hasCopyableText = hasText
        refreshVisuals()
    }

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

        // 2. Font Family & Font Size buttons (exact EraserModeButton subclass)
        fontFamilyButton.tag = Control.fontFamily.rawValue
        fontFamilyButton.accessibilityLabel = "Schriftart"
        fontFamilyButton.showsIcon = true
        fontFamilyButton.addTarget(self, action: #selector(controlPressed(_:)), for: .touchUpInside)
        addSubview(fontFamilyButton)

        fontSizeButton.tag = Control.fontSize.rawValue
        fontSizeButton.accessibilityLabel = "Schriftgröße"
        fontSizeButton.showsIcon = false
        fontSizeButton.addTarget(self, action: #selector(controlPressed(_:)), for: .touchUpInside)
        addSubview(fontSizeButton)

        // 3. Right-side normal buttons (matching PenDockView's 3 thickness buttons)
        let normalSpecs: [(Control, AccessoryButton, String)] = [
            (.formatting,  formattingButton,  "Textformat"),
            (.alignment,   alignmentButton,   "Ausrichtung"),
            (.lineSpacing, lineSpacingButton, "Zeilenabstand"),
            (.boxStyle,    boxStyleButton,    "Textfeld-Stil"),
            (.pin,         pinButton,         "Textwerkzeug fixieren"),
            (.paste,       pasteButton,       "Einfügen"),
            (.copyBox,     copyBoxButton,     "Textfeld kopieren")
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
            (pinIcon,         pinButton),
            (pasteIcon,       pasteButton),
            (copyBoxIcon,     copyBoxButton)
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

    func update(formatting: TextFormatting, isPinned: Bool,
                activeControl: Control?, vertical: Bool) {
        let orientationChanged = (self.vertical != vertical)
        self.formatting = formatting
        self.isPinned = isPinned
        self.activeControl = activeControl
        self.vertical = vertical
        refreshVisuals()
        if orientationChanged || lastLaidOutVertical != vertical {
            setNeedsLayout()
        }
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
        case .paste:       return pasteButton
        case .copyBox:     return copyBoxButton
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
            boxStyleButton, pinButton, pasteButton, copyBoxButton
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

    /// V200 (#20): the "Einfügen" button only lights up while the pasteboard really holds text.
    func updatePasteAvailability(_ available: Bool) {
        guard available != pasteAvailable else { return }
        pasteAvailable = available
        refreshVisuals()
    }

    private func refreshVisuals() {
        let isDark = traitCollection.userInterfaceStyle == .dark

        // 1. Color swatch (exact PenSwatchButton look + light/dark contrast arrow)
        colorDot.backgroundColor = PenPalette.color(formatting.colorHex)
        colorButton.isActiveSwatch = true
        colorArrow.tintColor = Self.isLightHex(formatting.colorHex) ? .black : .white

        // 2. Font Family button (exact EraserModeButton chrome; actual font with tail truncation)
        fontFamilyButton.compact = vertical
        fontFamilyButton.iconView.image = assetImage("B02FontGreen")
        fontFamilyButton.restingColor = AppTheme.modeRest
        fontFamilyButton.isSelectedMode = false
        fontFamilyButton.titleLabelView.textColor = AppTheme.ink
        fontFamilyButton.chevronView.tintColor = AppTheme.muted
        if !vertical {
            fontFamilyButton.titleLabelView.text = formatting.fontFamily == "System" ? "System" : formatting.fontFamily
            fontFamilyButton.titleLabelView.font = TextToolPreferences.resolveFont(
                family: formatting.fontFamily, size: 14, bold: false, italic: false
            )
            fontFamilyButton.titleLabelView.textAlignment = .left
        }

        // 3. Font Size button (exact EraserModeButton chrome)
        fontSizeButton.compact = vertical
        fontSizeButton.restingColor = AppTheme.modeRest
        fontSizeButton.isSelectedMode = false
        fontSizeButton.titleLabelView.textColor = AppTheme.ink
        fontSizeButton.chevronView.tintColor = AppTheme.muted
        if vertical {
            fontSizeButton.titleLabelView.text = "\(formatting.fontSize)"
            fontSizeButton.titleLabelView.font = AppTheme.futuraDemi(12.5)
            fontSizeButton.titleLabelView.textAlignment = .center
            fontSizeButton.titleLabelView.adjustsFontSizeToFitWidth = true
            fontSizeButton.titleLabelView.minimumScaleFactor = 0.7
        } else {
            fontSizeButton.titleLabelView.text = "\(formatting.fontSize) pt"
            fontSizeButton.titleLabelView.font = AppTheme.futuraDemi(13.5)
            fontSizeButton.titleLabelView.textAlignment = .left
            fontSizeButton.titleLabelView.adjustsFontSizeToFitWidth = false
        }

        // 4. Format, Alignment, Line Spacing, Style, Pin
        formattingIcon.image = assetImage("B02TextFormatGreen")
        alignmentIcon.image = formatting.alignment.iconImage(
            selected: false,
            traits: traitCollection
        )
        lineSpacingIcon.image = assetImage("B02LineSpacingGreen")
        boxStylePreview.boxStyle = formatting.boxStyle
        boxStylePreview.setNeedsDisplay()
        let pinName = isPinned ? "B03PinColor" : (isDark ? "B03PinWhite" : "B03PinBlack")
        pinIcon.image = assetImage(pinName)

        // V200 (#20): Einfügen only while text is really on the clipboard; Textfeld kopieren always.
        let clipIcon = "B01Paste"
        pasteIcon.image = assetImage(clipIcon)
        pasteButton.alpha = pasteAvailable ? 1.0 : 0.36
        pasteButton.isEnabled = pasteAvailable
        copyBoxIcon.image = assetImage("B01Copy")
        copyBoxButton.isEnabled = hasCopyableText
        copyBoxButton.alpha = hasCopyableText ? 1.0 : 0.36

        // Subtle Pen-thickness-button style selection state for open popovers (never green)
        formattingButton.isSelectedMode = (activeControl == .formatting)
        alignmentButton.isSelectedMode = (activeControl == .alignment)
        lineSpacingButton.isSelectedMode = (activeControl == .lineSpacing)
        boxStyleButton.isSelectedMode = (activeControl == .boxStyle)
        pinButton.isSelectedMode = false
    }

    /// Transform-safe layout: sets `bounds` and `center` so active press scale transforms
    /// (such as `AccessoryButton`'s 0.94 press scale and `PenSwatchButton`'s 1.25 dot scale)
    /// are NEVER corrupted by `.frame` assignments.
    private func place(_ view: UIView, rect: CGRect) {
        let size = CGSize(width: max(0, rect.width), height: max(0, rect.height))
        if view.bounds.size != size {
            view.bounds = CGRect(origin: .zero, size: size)
        }
        let targetCenter = CGPoint(x: rect.midX, y: rect.midY)
        if view.center != targetCenter {
            view.center = targetCenter
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 1, bounds.height > 1 else { return }
        if lastLaidOutBounds == bounds && lastLaidOutVertical == vertical {
            return
        }
        lastLaidOutBounds = bounds
        lastLaidOutVertical = vertical

        if vertical {
            layoutVertical()
        } else {
            layoutHorizontal()
        }

        // Transform-safe centering of colorDot & untransformed selectionRing inside PenSwatchButton
        let dotS: CGFloat = 20
        let dotRect = CGRect(
            x: (colorButton.bounds.width - dotS) * 0.5,
            y: (colorButton.bounds.height - dotS) * 0.5,
            width: dotS, height: dotS
        )
        place(colorDot, rect: dotRect)
        colorButton.selectionRing.path = UIBezierPath(
            roundedRect: dotRect.insetBy(dx: -3, dy: -3),
            cornerRadius: colorDot.layer.cornerRadius + 3
        ).cgPath
        colorArrow.frame = CGRect(x: (dotS - 8) * 0.5, y: (dotS - 6) * 0.5 + 0.5, width: 8, height: 6)

        // Enlarged crisp icons matching Pen Bar thickness button scale
        for (iv, parent, sz) in [
            (formattingIcon,  formattingButton,  CGFloat(26)),
            (alignmentIcon,   alignmentButton,   CGFloat(26)),
            (lineSpacingIcon, lineSpacingButton, CGFloat(26)),
            (pinIcon,         pinButton,         CGFloat(26)),
            (pasteIcon,       pasteButton,       CGFloat(24)),
            (copyBoxIcon,     copyBoxButton,     CGFloat(24))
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
        let btnSide: CGFloat = 36            // Exact PenDockView square icon button size
        let swatchSide: CGFloat = 34         // Exact PenDockView swatch button size
        let pillY = (h - pillH) * 0.5
        let btnY = (h - btnSide) * 0.5
        let swatchY = (h - swatchSide) * 0.5
        let divH: CGFloat = h - 14
        let divY = (h - divH) * 0.5

        // V104 (#4): Keep Font Family, Font Size, Color Swatch, and every right-side
        // square button (Format, Alignment, Line Spacing, Style, Pin) at full crisp size
        // without squashing into narrow rectangles, with clean breathing room between Color & Font.
        let colorW: CGFloat = swatchSide
        let fontW: CGFloat = 128
        let sizeW: CGFloat = 74
        let iconW: CGFloat = btnSide
        let colorToFontGap: CGFloat = 8
        let gap: CGFloat = 5
        let divGap: CGFloat = 8

        // V200 (#20): … | Format, Ausrichtung, Zeilenabstand, Stil | Einfügen, Textfeld kopieren | Pin
        let totalW = colorW + colorToFontGap + fontW + gap + sizeW +
            divGap + 1 + divGap +
            iconW * 4 + gap * 3 +
            divGap + 1 + divGap +
            iconW * 2 + gap +
            divGap + 1 + divGap +
            iconW
        var x = max(10, (w - totalW) * 0.5)

        // Exact order: Farbe, Schriftart, Schriftgröße | Format, Ausrichtung, Zeilenabstand, Stil | Stecknadel
        place(colorButton, rect: CGRect(x: x, y: swatchY, width: colorW, height: swatchSide))
        x += colorW + colorToFontGap
        place(fontFamilyButton, rect: CGRect(x: x, y: pillY, width: fontW, height: pillH))
        x += fontW + gap
        place(fontSizeButton, rect: CGRect(x: x, y: pillY, width: sizeW, height: pillH))
        x += sizeW + divGap

        div1.frame = CGRect(x: x, y: divY, width: 1, height: divH)
        x += 1 + divGap

        place(formattingButton, rect: CGRect(x: x, y: btnY, width: iconW, height: btnSide))
        x += iconW + gap
        place(alignmentButton, rect: CGRect(x: x, y: btnY, width: iconW, height: btnSide))
        x += iconW + gap
        place(lineSpacingButton, rect: CGRect(x: x, y: btnY, width: iconW, height: btnSide))
        x += iconW + gap
        place(boxStyleButton, rect: CGRect(x: x, y: btnY, width: iconW, height: btnSide))
        x += iconW + divGap

        div2.frame = CGRect(x: x, y: divY, width: 1, height: divH)
        x += 1 + divGap

        place(pasteButton, rect: CGRect(x: x, y: btnY, width: iconW, height: btnSide))
        x += iconW + gap
        place(copyBoxButton, rect: CGRect(x: x, y: btnY, width: iconW, height: btnSide))
        x += iconW + divGap

        div3.frame = CGRect(x: x, y: divY, width: 1, height: divH)
        x += 1 + divGap

        place(pinButton, rect: CGRect(x: x, y: btnY, width: iconW, height: btnSide))
    }

    private func layoutVertical() {
        let w = bounds.width
        let h = bounds.height
        let scale = min(1.0, max(0.72, (h - 14) / (Self.verticalPreferredHeight - 14)))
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
            iconH * 2 + gap +
            divGap + 1 + divGap +
            iconH
        var y = max(8, (h - totalH) * 0.5)

        place(colorButton, rect: CGRect(x: (w - swatchSide) * 0.5, y: y, width: swatchSide, height: colorH))
        y += colorH + gap
        place(fontFamilyButton, rect: CGRect(x: (w - pillSide) * 0.5, y: y, width: pillSide, height: pillH))
        y += pillH + gap
        place(fontSizeButton, rect: CGRect(x: (w - pillSide) * 0.5, y: y, width: pillSide, height: pillH))
        y += pillH + divGap

        div1.frame = CGRect(x: divX, y: y, width: divW, height: 1)
        y += 1 + divGap

        place(formattingButton, rect: CGRect(x: (w - btnSide) * 0.5, y: y, width: btnSide, height: iconH))
        y += iconH + gap
        place(alignmentButton, rect: CGRect(x: (w - btnSide) * 0.5, y: y, width: btnSide, height: iconH))
        y += iconH + gap
        place(lineSpacingButton, rect: CGRect(x: (w - btnSide) * 0.5, y: y, width: btnSide, height: iconH))
        y += iconH + gap
        place(boxStyleButton, rect: CGRect(x: (w - btnSide) * 0.5, y: y, width: btnSide, height: iconH))
        y += iconH + divGap

        div2.frame = CGRect(x: divX, y: y, width: divW, height: 1)
        y += 1 + divGap

        place(pasteButton, rect: CGRect(x: (w - btnSide) * 0.5, y: y, width: btnSide, height: iconH))
        y += iconH + gap
        place(copyBoxButton, rect: CGRect(x: (w - btnSide) * 0.5, y: y, width: btnSide, height: iconH))
        y += iconH + divGap

        div3.frame = CGRect(x: divX, y: y, width: divW, height: 1)
        y += 1 + divGap

        place(pinButton, rect: CGRect(x: (w - btnSide) * 0.5, y: y, width: btnSide, height: iconH))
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
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
            (view: Self, _: UITraitCollection) in
            view.setNeedsDisplay()
        }
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        TextBoxGeometry.drawStyleSwatch(boxStyle, in: ctx, rect: bounds, scaleFactor: 1.0)
    }
}
