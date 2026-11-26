import UIKit

/// Bar 3 dock displayed when the Text Tool (`.text`) is active (V88 #15).
/// Supports both horizontal (top/bottom) and vertical (left/right) Bar 3 docks.
final class TextDockView: UIView {
    enum Control: String, CaseIterable {
        case fontFamily
        case fontSize
        case color
        case alignment
        case formatting
        case boxStyle
        case pin
        case favorites
    }

    var onSelectControl: ((Control, UIView, Bool) -> Void)?

    private var vertical = false
    private var formatting = TextFormatting()
    private var isPinned = false
    private var isFavoriteMatch = false
    private var activeControl: Control?

    private let fontFamilyButton = AccessoryButton()
    private let fontFamilyLabel = UILabel()
    private let fontFamilyChevron = UIImageView()
    private let fontSizeButton = AccessoryButton()
    private let fontSizeLabel = UILabel()
    private let fontSizeChevron = UIImageView()
    private let colorButton = AccessoryButton()
    private let colorDot = UIView()
    private let alignmentButton = AccessoryButton()
    private let formattingButton = AccessoryButton()
    private let boxStyleButton = AccessoryButton()
    private let pinButton = AccessoryButton()
    private let favoritesButton = AccessoryButton()

    private let div1 = UIView()
    private let div2 = UIView()
    private let div3 = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        configureButtons()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func configureButtons() {
        let all: [(Control, AccessoryButton, String)] = [
            (.fontFamily, fontFamilyButton, "Schriftart"),
            (.fontSize, fontSizeButton, "Schriftgröße"),
            (.color, colorButton, "Textfarbe"),
            (.alignment, alignmentButton, "Ausrichtung"),
            (.formatting, formattingButton, "Textstil"),
            (.boxStyle, boxStyleButton, "Textfeld-Stil"),
            (.pin, pinButton, "Textwerkzeug fixieren"),
            (.favorites, favoritesButton, "Favoriten")
        ]
        for (control, button, label) in all {
            button.accessibilityLabel = label
            button.tintColor = AppTheme.ink
            button.setTitleColor(AppTheme.ink, for: .normal)
            button.layer.cornerRadius = 11
            button.addAction(UIAction { [weak self, weak button] _ in
                guard let self, let button else { return }
                self.onSelectControl?(control, button, button.wasPressedByPencil)
            }, for: .touchUpInside)
            addSubview(button)
        }

        let chevronImg = UIImage(systemName: "chevron.down",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold))
        for (lbl, chev, parent) in [
            (fontFamilyLabel, fontFamilyChevron, fontFamilyButton),
            (fontSizeLabel, fontSizeChevron, fontSizeButton)
        ] {
            lbl.textColor = AppTheme.ink
            lbl.lineBreakMode = .byTruncatingTail
            lbl.isUserInteractionEnabled = false
            parent.addSubview(lbl)
            chev.image = chevronImg
            chev.tintColor = AppTheme.muted
            chev.contentMode = .scaleAspectFit
            chev.isUserInteractionEnabled = false
            parent.addSubview(chev)
        }

        // Color swatch dot inside colorButton
        colorDot.isUserInteractionEnabled = false
        colorDot.layer.cornerRadius = 11
        colorDot.layer.borderWidth = 1.2
        colorDot.layer.borderColor = UIColor.black.withAlphaComponent(0.18).cgColor
        colorButton.addSubview(colorDot)

        for div in [div1, div2, div3] {
            div.backgroundColor = AppTheme.border
            div.isUserInteractionEnabled = false
            addSubview(div)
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
        case .fontFamily: return fontFamilyButton
        case .fontSize:   return fontSizeButton
        case .color:      return colorButton
        case .alignment:  return alignmentButton
        case .formatting: return formattingButton
        case .boxStyle:   return boxStyleButton
        case .pin:        return pinButton
        case .favorites:  return favoritesButton
        }
    }

    func preferredSize(vertical: Bool) -> CGSize {
        if vertical {
            return CGSize(width: 52, height: 394)
        }
        return CGSize(width: 506, height: 48)
    }

    private func refreshVisuals() {
        let iconCfg = UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)

        // Font family button
        if vertical {
            fontFamilyLabel.text = "Aa"
            fontFamilyLabel.font = UIFont.systemFont(ofSize: 15, weight: .semibold)
            fontFamilyLabel.textAlignment = .center
            fontFamilyChevron.isHidden = true
        } else {
            fontFamilyLabel.text = Self.shortFontName(formatting.fontFamily)
            fontFamilyLabel.font = UIFont.systemFont(ofSize: 13, weight: .medium)
            fontFamilyLabel.textAlignment = .left
            fontFamilyChevron.isHidden = false
        }
        fontFamilyLabel.textColor = (activeControl == .fontFamily) ? AppTheme.selected : AppTheme.ink

        // Font size button
        let ptText = "\(formatting.fontSize)"
        if vertical {
            fontSizeLabel.text = ptText
            fontSizeLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
            fontSizeLabel.textAlignment = .center
            fontSizeChevron.isHidden = true
        } else {
            fontSizeLabel.text = "\(ptText) pt"
            fontSizeLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium)
            fontSizeLabel.textAlignment = .left
            fontSizeChevron.isHidden = false
        }
        fontSizeLabel.textColor = (activeControl == .fontSize) ? AppTheme.selected : AppTheme.ink

        // Color swatch
        colorDot.backgroundColor = PenPalette.color(formatting.colorHex)

        // Alignment icon
        let alignSymbol: String
        switch formatting.alignment {
        case .left:   alignSymbol = "text.alignleft"
        case .center: alignSymbol = "text.aligncenter"
        case .right:  alignSymbol = "text.alignright"
        }
        alignmentButton.setImage(UIImage(systemName: alignSymbol, withConfiguration: iconCfg), for: .normal)

        // Formatting (B/I/U/S)
        let hasStyleFlag = formatting.isBold || formatting.isItalic ||
            formatting.isUnderline || formatting.isStrikethrough
        formattingButton.setImage(UIImage(systemName: "bold.italic.underline", withConfiguration: iconCfg),
                                  for: .normal)
        formattingButton.tintColor = (activeControl == .formatting || hasStyleFlag)
            ? AppTheme.selected : AppTheme.ink

        // Text Box Style
        let hasBoxStyle = !formatting.boxStyle.isNone
        boxStyleButton.setImage(
            UIImage(systemName: hasBoxStyle ? "square.fill.text.grid.1x2" : "square.dashed",
                    withConfiguration: iconCfg),
            for: .normal)
        boxStyleButton.tintColor = (activeControl == .boxStyle || hasBoxStyle)
            ? AppTheme.selected : AppTheme.ink

        // Pin button
        pinButton.setImage(
            UIImage(systemName: isPinned ? "pin.fill" : "pin", withConfiguration: iconCfg),
            for: .normal)
        pinButton.tintColor = isPinned ? AppTheme.selected : AppTheme.ink

        // Favorites / Star button
        favoritesButton.setImage(
            UIImage(systemName: isFavoriteMatch ? "star.fill" : "star", withConfiguration: iconCfg),
            for: .normal)
        favoritesButton.tintColor = isFavoriteMatch ? UIColor.systemOrange : AppTheme.ink

        // Active popover highlight pill
        let buttons: [(Control, AccessoryButton)] = [
            (.fontFamily, fontFamilyButton),
            (.fontSize, fontSizeButton),
            (.color, colorButton),
            (.alignment, alignmentButton),
            (.formatting, formattingButton),
            (.boxStyle, boxStyleButton),
            (.pin, pinButton),
            (.favorites, favoritesButton)
        ]
        for (ctrl, btn) in buttons {
            let isOpen = (activeControl == ctrl)
            let isSubtlePill = (ctrl == .fontFamily || ctrl == .fontSize)
            if isOpen {
                btn.restingColor = AppTheme.selected.withAlphaComponent(0.16)
                if ctrl != .favorites && ctrl != .pin {
                    btn.tintColor = AppTheme.selected
                }
            } else if isSubtlePill {
                btn.restingColor = AppTheme.modeRest.withAlphaComponent(0.7)
                btn.tintColor = AppTheme.ink
            } else {
                btn.restingColor = .clear
                if ctrl != .formatting && ctrl != .boxStyle && ctrl != .pin && ctrl != .favorites {
                    btn.tintColor = AppTheme.ink
                }
            }
        }
    }

    private static func shortFontName(_ name: String) -> String {
        switch name {
        case "Helvetica Neue": return "Helvetica"
        case "Avenir Next":    return "Avenir"
        case "Chalkboard SE":  return "Chalkboard"
        case "Snell Roundhand": return "Snell"
        default:               return name
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if vertical {
            layoutVertical()
            fontFamilyLabel.frame = fontFamilyButton.bounds
            fontSizeLabel.frame = fontSizeButton.bounds
        } else {
            layoutHorizontal()
            let fw = fontFamilyButton.bounds.width
            let fh = fontFamilyButton.bounds.height
            fontFamilyLabel.frame = CGRect(x: 9, y: 0, width: max(1, fw - 26), height: fh)
            fontFamilyChevron.frame = CGRect(x: fw - 17, y: (fh - 11) * 0.5, width: 11, height: 11)
            let sw = fontSizeButton.bounds.width
            let sh = fontSizeButton.bounds.height
            fontSizeLabel.frame = CGRect(x: 8, y: 0, width: max(1, sw - 24), height: sh)
            fontSizeChevron.frame = CGRect(x: sw - 16, y: (sh - 11) * 0.5, width: 11, height: 11)
        }
        colorDot.frame = CGRect(
            x: (colorButton.bounds.width - 22) * 0.5,
            y: (colorButton.bounds.height - 22) * 0.5,
            width: 22, height: 22)
    }

    private func layoutHorizontal() {
        let h = bounds.height
        let btnH: CGFloat = 34
        let y = (h - btnH) * 0.5
        let divH: CGFloat = 22
        let divY = (h - divH) * 0.5
        var x: CGFloat = 6

        fontFamilyButton.frame = CGRect(x: x, y: y, width: 108, height: btnH)
        x += 112
        fontSizeButton.frame = CGRect(x: x, y: y, width: 68, height: btnH)
        x += 72
        colorButton.frame = CGRect(x: x, y: y, width: 38, height: btnH)
        x += 42

        div1.frame = CGRect(x: x, y: divY, width: 1, height: divH)
        x += 7

        alignmentButton.frame = CGRect(x: x, y: y, width: 38, height: btnH)
        x += 42
        formattingButton.frame = CGRect(x: x, y: y, width: 42, height: btnH)
        x += 46
        boxStyleButton.frame = CGRect(x: x, y: y, width: 38, height: btnH)
        x += 42

        div2.frame = CGRect(x: x, y: divY, width: 1, height: divH)
        x += 7

        pinButton.frame = CGRect(x: x, y: y, width: 38, height: btnH)
        x += 42

        div3.frame = CGRect(x: x, y: divY, width: 1, height: divH)
        x += 7

        favoritesButton.frame = CGRect(x: x, y: y, width: 38, height: btnH)
    }

    private func layoutVertical() {
        let w = bounds.width
        let btnW: CGFloat = 40
        let x = (w - btnW) * 0.5
        let btnH: CGFloat = 38
        let divW: CGFloat = 24
        let divX = (w - divW) * 0.5
        var y: CGFloat = 8

        fontFamilyButton.frame = CGRect(x: x, y: y, width: btnW, height: btnH)
        y += 42
        fontSizeButton.frame = CGRect(x: x, y: y, width: btnW, height: btnH)
        y += 42
        colorButton.frame = CGRect(x: x, y: y, width: btnW, height: btnH)
        y += 44

        div1.frame = CGRect(x: divX, y: y, width: divW, height: 1)
        y += 7

        alignmentButton.frame = CGRect(x: x, y: y, width: btnW, height: btnH)
        y += 42
        formattingButton.frame = CGRect(x: x, y: y, width: btnW, height: btnH)
        y += 42
        boxStyleButton.frame = CGRect(x: x, y: y, width: btnW, height: btnH)
        y += 44

        div2.frame = CGRect(x: divX, y: y, width: divW, height: 1)
        y += 7

        pinButton.frame = CGRect(x: x, y: y, width: btnW, height: btnH)
        y += 44

        div3.frame = CGRect(x: divX, y: y, width: divW, height: 1)
        y += 7

        favoritesButton.frame = CGRect(x: x, y: y, width: btnW, height: btnH)
    }
}
