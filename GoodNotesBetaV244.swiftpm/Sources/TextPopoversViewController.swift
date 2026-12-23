import UIKit

// MARK: - Shared Zero-Flicker Page Slide Helper (V91)
// Matches `PenSettingsViewController.transitionContent`: keeps both real UIKit
// pages alive inside `pageWindow`, never sets `.frame` while transformed, and
// uses bounds/center geometry so the slide never jumps or flickers.
private func animateTextPageTransition(in pageWindow: UIView,
                                       outgoing: UIView,
                                       incoming: UIView,
                                       forward: Bool,
                                       targetWindowSize: CGSize,
                                       onBegin: (() -> Void)? = nil,
                                       onComplete: (() -> Void)? = nil) {
    let shift = max(200, max(pageWindow.bounds.width, targetWindowSize.width)) * (forward ? 1 : -1)
    outgoing.layer.removeAllAnimations()
    incoming.layer.removeAllAnimations()

    incoming.transform = .identity
    incoming.bounds = CGRect(origin: .zero, size: targetWindowSize)
    incoming.center = CGPoint(x: targetWindowSize.width * 0.5, y: targetWindowSize.height * 0.5)
    incoming.setNeedsLayout()
    incoming.layoutIfNeeded()

    outgoing.isHidden = false
    incoming.isHidden = false
    incoming.transform = CGAffineTransform(translationX: shift, y: 0)

    onBegin?()

    UIView.animate(withDuration: 0.34, delay: 0,
                   options: [.curveEaseInOut, .beginFromCurrentState, .allowUserInteraction]) {
        outgoing.transform = CGAffineTransform(translationX: -shift, y: 0)
        incoming.transform = .identity
    } completion: { _ in
        outgoing.isHidden = true
        outgoing.transform = .identity
        incoming.transform = .identity
        onComplete?()
    }
}

// MARK: - Shared Connected Round Stepper Pill (Minus | Plus, zero gap)

private final class ConnectedPillStepper: UIView {
    let minusButton = AccessoryButton(frame: .zero)
    let plusButton = AccessoryButton(frame: .zero)
    private let divider = UIView()
    var onDecrement: ((AccessoryButton) -> Void)?
    var onIncrement: ((AccessoryButton) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = AppTheme.modeRest
        layer.borderWidth = 0.8
        layer.borderColor = AppTheme.border.cgColor
        clipsToBounds = true

        let cfg = UIImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
        minusButton.restingColor = .clear
        minusButton.setImage(UIImage(systemName: "minus", withConfiguration: cfg), for: .normal)
        minusButton.tintColor = AppTheme.ink
        minusButton.accessibilityLabel = "Verringern"
        minusButton.addTarget(self, action: #selector(minusTapped), for: .touchUpInside)
        addSubview(minusButton)

        plusButton.restingColor = .clear
        plusButton.setImage(UIImage(systemName: "plus", withConfiguration: cfg), for: .normal)
        plusButton.tintColor = AppTheme.ink
        plusButton.accessibilityLabel = "Erhöhen"
        plusButton.addTarget(self, action: #selector(plusTapped), for: .touchUpInside)
        addSubview(plusButton)

        divider.backgroundColor = AppTheme.border
        divider.isUserInteractionEnabled = false
        addSubview(divider)
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    @objc private func minusTapped() { onDecrement?(minusButton) }
    @objc private func plusTapped() { onIncrement?(plusButton) }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let h = bounds.height
        layer.cornerRadius = h * 0.5
        let halfW = floor((w - 1) * 0.5)
        minusButton.frame = CGRect(x: 0, y: 0, width: halfW, height: h)
        divider.frame = CGRect(x: halfW, y: 0, width: 1, height: h)
        plusButton.frame = CGRect(x: halfW + 1, y: 0, width: max(1, w - halfW - 1), height: h)
    }
}

// MARK: - V198 (#7): Tick marks under the hover-preview delay slider (7 discrete positions)

private final class HoverDelayTicksView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), bounds.width > 10 else { return }
        // Track inset matches the UISlider thumb radius (~15.5 pt on both ends).
        let inset: CGFloat = 15.5
        let usable = max(1, bounds.width - inset * 2)
        ctx.setStrokeColor(AppTheme.muted.withAlphaComponent(0.55).cgColor)
        ctx.setLineWidth(1.4)
        for i in 0..<7 {
            let x = inset + usable * CGFloat(i) / 6
            ctx.move(to: CGPoint(x: x, y: 1))
            ctx.addLine(to: CGPoint(x: x, y: 8))
        }
        ctx.strokePath()
    }
}

// MARK: - Shared Horizontal Value Pill + Slider + Connected Stepper (Font Size & Line Spacing)

private final class TextValueSliderRow: UIView, UITextFieldDelegate {
    let pillContainer = UIView()
    let textField = UITextField()
    let slider = UISlider()
    let stepper = ConnectedPillStepper(frame: .zero)

    let minValue: Int
    let maxValue: Int
    let suffix: String
    var onValueChange: ((Int) -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?

    private(set) var value: Int
    private var isEditingField = false

    init(value: Int, minValue: Int, maxValue: Int, suffix: String) {
        self.minValue = minValue
        self.maxValue = maxValue
        self.suffix = suffix
        self.value = max(minValue, min(maxValue, value))
        super.init(frame: .zero)

        pillContainer.backgroundColor = AppTheme.modeRest
        pillContainer.layer.borderWidth = 0.8
        pillContainer.layer.borderColor = AppTheme.border.cgColor
        pillContainer.clipsToBounds = true
        let tap = UITapGestureRecognizer(target: self, action: #selector(focusTextField))
        pillContainer.addGestureRecognizer(tap)
        addSubview(pillContainer)

        textField.font = AppTheme.futuraDemi(14.5)
        textField.textColor = AppTheme.ink
        textField.textAlignment = .center
        textField.keyboardType = .numberPad
        textField.returnKeyType = .done
        textField.autocorrectionType = .no
        textField.spellCheckingType = .no
        textField.delegate = self
        textField.addTarget(self, action: #selector(textDidChange), for: .editingChanged)
        let toolbar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 42))
        toolbar.items = [
            UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil),
            UIBarButtonItem(title: "Fertig", style: .done, target: self, action: #selector(doneKeyboard))
        ]
        textField.inputAccessoryView = toolbar
        pillContainer.addSubview(textField)

        slider.minimumValue = Float(minValue)
        slider.maximumValue = Float(maxValue)
        slider.tintColor = AppTheme.selected
        slider.addTarget(self, action: #selector(sliderMoved), for: .valueChanged)
        addSubview(slider)

        stepper.onDecrement = { [weak self] btn in
            guard let self else { return }
            self.onInteraction?(btn, btn.wasPressedByPencil)
            self.setValue(self.value - 1, notify: true)
        }
        stepper.onIncrement = { [weak self] btn in
            guard let self else { return }
            self.onInteraction?(btn, btn.wasPressedByPencil)
            self.setValue(self.value + 1, notify: true)
        }
        addSubview(stepper)
        syncDisplay()
    }
    required init?(coder: NSCoder) { fatalError("Use init(value:minValue:maxValue:suffix:)") }

    func setValue(_ newValue: Int, notify: Bool) {
        let clamped = max(minValue, min(maxValue, newValue))
        value = clamped
        syncDisplay()
        if notify { onValueChange?(clamped) }
    }

    private func syncDisplay() {
        slider.value = Float(value)
        if !isEditingField {
            textField.text = suffix.isEmpty ? "\(value)" : "\(value) \(suffix)"
        }
        stepper.minusButton.isEnabled = value > minValue
        stepper.minusButton.alpha = value > minValue ? 1 : 0.35
        stepper.plusButton.isEnabled = value < maxValue
        stepper.plusButton.alpha = value < maxValue ? 1 : 0.35
    }

    @objc private func focusTextField() {
        textField.becomeFirstResponder()
    }

    @objc private func doneKeyboard() {
        textField.resignFirstResponder()
    }

    @objc private func sliderMoved() {
        if isEditingField { textField.resignFirstResponder() }
        let rounded = Int(slider.value.rounded())
        if rounded != value { setValue(rounded, notify: true) }
    }

    @objc private func textDidChange() {
        let raw = textField.text ?? ""
        let digitsOnly = raw.filter { $0.isASCII && $0.isNumber }
        if digitsOnly != raw {
            textField.text = digitsOnly
        }
        guard !digitsOnly.isEmpty, let parsed = Int(digitsOnly) else { return }
        let clamped = max(minValue, min(maxValue, parsed))
        if parsed > maxValue {
            textField.text = "\(maxValue)"
        } else if parsed < minValue && digitsOnly.count >= "\(minValue)".count {
            textField.text = "\(minValue)"
        }
        if clamped != value {
            value = clamped
            slider.value = Float(clamped)
            onValueChange?(clamped)
        }
    }

    func textFieldDidBeginEditing(_ textField: UITextField) {
        isEditingField = true
        textField.text = "\(value)"
        DispatchQueue.main.async { [weak textField] in
            textField?.selectAll(nil)
        }
    }

    func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange,
                   replacementString string: String) -> Bool {
        if string.isEmpty { return true }
        let filtered = string.filter { $0.isASCII && $0.isNumber }
        if filtered.isEmpty { return false }
        let current = (textField.text ?? "") as NSString
        let proposed = current.replacingCharacters(in: range, with: filtered)
        if let parsed = Int(proposed), parsed > maxValue {
            textField.text = "\(maxValue)"
            textDidChange()
            return false
        }
        return filtered == string
    }

    func textFieldDidEndEditing(_ textField: UITextField) {
        isEditingField = false
        let digitsOnly = (textField.text ?? "").filter { $0.isASCII && $0.isNumber }
        if let parsed = Int(digitsOnly) {
            setValue(parsed, notify: true)
        } else {
            syncDisplay()
        }
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let h = bounds.height
        let pillH: CGFloat = min(38, h)
        let y = (h - pillH) * 0.5
        let pillW: CGFloat = suffix.isEmpty ? 54 : 68
        let stepperW: CGFloat = 82
        let gap: CGFloat = 10

        pillContainer.frame = CGRect(x: 0, y: y, width: pillW, height: pillH)
        pillContainer.layer.cornerRadius = pillH * 0.5
        textField.frame = pillContainer.bounds.insetBy(dx: 6, dy: 0)

        stepper.frame = CGRect(x: max(0, w - stepperW), y: y, width: stepperW, height: pillH)

        let sliderX = pillW + gap
        let sliderW = max(40, stepper.frame.minX - gap - sliderX)
        slider.frame = CGRect(x: sliderX, y: (h - 32) * 0.5, width: sliderW, height: 32)
    }
}

// MARK: - Shared Pen-Thickness-Matched Settings Glass Button (V92)

private func makeTextSettingsGlassButton() -> GlassBackButton {
    let button = GlassBackButton(frame: .zero)
    button.setImage(UIImage(systemName: "slider.horizontal.3"), for: .normal)
    button.accessibilityLabel = "Einstellungen"
    return button
}

// MARK: - 1. Font Family Popover + Font Manager Modal (V92)

final class TextFontFamilyPopoverViewController: UIViewController, BubbleHostedPanel {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?
    var onSelectFont: ((String) -> Void)?
    var onResetFont: (() -> Void)?
    var onFontListChanged: (() -> Void)?
    /// Hidden when opened from the Lasso Selection Bar; visible only in Text Tool Bar 3.
    var hideSettingsButton: Bool = false {
        didSet { if isViewLoaded { syncState(notifySize: false) } }
    }

    private var selectedFamily: String
    private let defaultFamily: String
    private var showingSettings = false
    private var isTransitioning = false

    private let titleLabel = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let backButton = GlassBackButton(frame: .zero)
    private let settingsButton = makeTextSettingsGlassButton()
    private let pageWindow = UIView()
    private let mainContainer = UIView()
    private let settingsContainer = UIView()
    private let manageButton = RoundedActionButton(frame: .zero)
    private let manageTitle = UILabel()
    private let manageCount = UILabel()
    private let manageChevron = UIImageView()
    private let settingsDivider = UIView()
    private let resetButton = RoundedActionButton(frame: .zero)

    private var fontRows: [(family: String, button: RoundedActionButton, label: UILabel, check: UIImageView, divider: UIView?)] = []

    init(selectedFamily: String, defaultFamily: String = TextToolPreferences.defaultFonts[0]) {
        self.selectedFamily = selectedFamily
        self.defaultFamily = defaultFamily
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = desiredSize(forSettings: false)
    }
    required init?(coder: NSCoder) { fatalError("Use init(selectedFamily:)") }

    private func desiredSize(forSettings: Bool) -> CGSize {
        if forSettings {
            return CGSize(width: 296, height: 186)
        }
        let count = max(TextToolPreferences.minFonts, TextToolPreferences.shared.fontList.count)
        let rowH: CGFloat = 50
        return CGSize(width: 296, height: 74 + CGFloat(count) * rowH + 14)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        titleLabel.font = AppTheme.futuraDemi(19)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        view.addSubview(titleLabel)

        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        view.addSubview(closeButton)

        backButton.addTarget(self, action: #selector(backTapped), for: .touchUpInside)
        view.addSubview(backButton)

        settingsButton.addTarget(self, action: #selector(settingsTapped), for: .touchUpInside)
        view.addSubview(settingsButton)

        pageWindow.clipsToBounds = true
        view.addSubview(pageWindow)
        pageWindow.addSubview(mainContainer)

        settingsContainer.isHidden = true
        pageWindow.addSubview(settingsContainer)

        // Stacked RoundedActionButton list matching PenPaletteViewController "Optionen" style
        manageButton.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        manageButton.setTitle(nil, for: .normal)
        manageButton.accessibilityLabel = "Schriftarten verwalten"
        manageButton.addTarget(self, action: #selector(manageFontsTapped), for: .touchUpInside)
        settingsContainer.addSubview(manageButton)

        manageTitle.text = "Schriftarten verwalten"
        manageTitle.font = AppTheme.futuraDemi(15)
        manageTitle.textColor = AppTheme.ink
        manageTitle.isUserInteractionEnabled = false
        manageButton.addSubview(manageTitle)

        manageCount.font = AppTheme.futuraDemi(13)
        manageCount.textColor = AppTheme.muted
        manageCount.textAlignment = .right
        manageCount.isUserInteractionEnabled = false
        manageButton.addSubview(manageCount)

        manageChevron.image = UIImage(systemName: "chevron.right",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
        manageChevron.tintColor = AppTheme.muted
        manageChevron.contentMode = .scaleAspectFit
        manageChevron.isUserInteractionEnabled = false
        manageButton.addSubview(manageChevron)

        settingsDivider.backgroundColor = AppTheme.border
        settingsDivider.isUserInteractionEnabled = false
        settingsContainer.addSubview(settingsDivider)

        resetButton.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        resetButton.setLabel("Schriftarten zurücksetzen", destructive: true)
        resetButton.addTarget(self, action: #selector(resetTapped), for: .touchUpInside)
        settingsContainer.addSubview(resetButton)

        rebuildFontRows()
        syncState(notifySize: false)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
            (panel: Self, _: UITraitCollection) in
            panel.settingsDivider.backgroundColor = AppTheme.border
            for item in panel.fontRows {
                item.divider?.backgroundColor = AppTheme.border
            }
            panel.syncState(notifySize: false)
        }
    }

    private func rebuildFontRows() {
        mainContainer.subviews.forEach { $0.removeFromSuperview() }
        fontRows.removeAll()
        let fonts = TextToolPreferences.shared.fontList
        let checkCfg = UIImage.SymbolConfiguration(pointSize: 19, weight: .semibold)
        for (i, family) in fonts.enumerated() {
            let row = RoundedActionButton(frame: .zero)
            row.tag = i
            if fonts.count == 1 {
                row.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner,
                                           .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            } else if i == 0 {
                row.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            } else if i == fonts.count - 1 {
                row.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            } else {
                row.layer.maskedCorners = []
            }
            row.addTarget(self, action: #selector(fontRowTapped(_:)), for: .touchUpInside)

            let lbl = UILabel()
            lbl.text = family == "System" ? "System (SF Pro)" : family
            lbl.font = TextToolPreferences.resolveFont(family: family, size: 17, bold: false, italic: false)
            lbl.lineBreakMode = .byTruncatingTail
            lbl.isUserInteractionEnabled = false
            row.addSubview(lbl)

            let check = UIImageView(image: UIImage(systemName: "checkmark.circle.fill", withConfiguration: checkCfg))
            check.tintColor = AppTheme.penSelection
            check.contentMode = .scaleAspectFit
            check.isUserInteractionEnabled = false
            row.addSubview(check)

            mainContainer.addSubview(row)
            var divider: UIView?
            if i > 0 {
                let d = UIView()
                d.backgroundColor = AppTheme.border
                d.isUserInteractionEnabled = false
                mainContainer.addSubview(d)
                divider = d
            }
            fontRows.append((family, row, lbl, check, divider))
        }
    }

    private func layoutMainContent(for size: CGSize) {
        let rowH: CGFloat = 50
        let gw = max(1, size.width - 4)
        for (i, item) in fontRows.enumerated() {
            let y = CGFloat(i) * rowH + 4
            item.button.frame = CGRect(x: 2, y: y, width: gw, height: rowH)
            item.label.frame = CGRect(x: 16, y: 0, width: max(1, gw - 56), height: rowH)
            item.check.frame = CGRect(x: max(1, gw - 36), y: (rowH - 22) * 0.5, width: 22, height: 22)
            item.divider?.frame = CGRect(x: 2, y: y, width: gw, height: 1)
        }
    }

    private func layoutSettingsContent(for size: CGSize) {
        let rowH: CGFloat = 50
        let gw = max(1, size.width - 4)
        manageButton.frame = CGRect(x: 2, y: 4, width: gw, height: rowH)
        manageChevron.frame = CGRect(x: gw - 26, y: (rowH - 14) * 0.5, width: 14, height: 14)
        manageCount.frame = CGRect(x: gw - 62, y: 0, width: 32, height: rowH)
        manageTitle.frame = CGRect(x: 16, y: 0, width: max(1, gw - 84), height: rowH)
        settingsDivider.frame = CGRect(x: 2, y: 4 + rowH, width: gw, height: 1)
        resetButton.frame = CGRect(x: 2, y: 4 + rowH, width: gw, height: rowH)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        let h = view.bounds.height
        guard w > 1, h > 1 else { return }

        titleLabel.frame = CGRect(x: 66, y: 15, width: max(1, w - 132), height: 38)
        closeButton.frame = CGRect(x: w - 64, y: 10, width: 50, height: 50)
        backButton.frame = CGRect(x: 14, y: 10, width: 50, height: 50)
        settingsButton.frame = CGRect(x: 14, y: 10, width: 50, height: 50)
        pageWindow.frame = CGRect(x: 12, y: 66, width: max(1, w - 24), height: max(1, h - 76))

        guard !isTransitioning else { return }
        let pw = pageWindow.bounds.width
        let ph = pageWindow.bounds.height
        mainContainer.bounds = CGRect(origin: .zero, size: CGSize(width: pw, height: ph))
        mainContainer.center = CGPoint(x: pw * 0.5, y: ph * 0.5)
        settingsContainer.bounds = CGRect(origin: .zero, size: CGSize(width: pw, height: ph))
        settingsContainer.center = CGPoint(x: pw * 0.5, y: ph * 0.5)
        layoutMainContent(for: CGSize(width: pw, height: ph))
        layoutSettingsContent(for: CGSize(width: pw, height: ph))
    }

    private func syncState(notifySize: Bool) {
        titleLabel.text = showingSettings ? "Einstellungen" : "Schriftart"
        settingsButton.isHidden = hideSettingsButton || showingSettings
        backButton.isHidden = !showingSettings
        if !isTransitioning {
            mainContainer.isHidden = showingSettings
            settingsContainer.isHidden = !showingSettings
        }
        manageCount.text = "\(TextToolPreferences.shared.fontList.count)/\(TextToolPreferences.maxFonts)"
        for item in fontRows {
            let isSelected = (item.family == selectedFamily)
            item.button.restingColor = isSelected ? AppTheme.penSelection.withAlphaComponent(0.14) : AppTheme.modeRest
            item.label.textColor = isSelected ? AppTheme.selected : AppTheme.ink
            item.check.isHidden = !isSelected
        }
        let canReset = !TextToolPreferences.shared.isFontListDefault || selectedFamily != defaultFamily
        resetButton.isEnabled = canReset
        resetButton.alpha = canReset ? 1 : 0.42
        preferredContentSize = desiredSize(forSettings: showingSettings)
        if notifySize && isViewLoaded && view.window != nil {
            onBubbleSizeChange?()
        }
    }

    private func switchPage(toSettings: Bool) {
        guard showingSettings != toSettings else { return }
        view.layoutIfNeeded()
        showingSettings = toSettings
        let targetSize = desiredSize(forSettings: toSettings)
        let targetPageSize = CGSize(width: max(1, targetSize.width - 24),
                                    height: max(1, targetSize.height - 76))
        if toSettings { layoutSettingsContent(for: targetPageSize) }
        else { layoutMainContent(for: targetPageSize) }

        isTransitioning = true
        syncState(notifySize: false)
        animateTextPageTransition(
            in: pageWindow,
            outgoing: toSettings ? mainContainer : settingsContainer,
            incoming: toSettings ? settingsContainer : mainContainer,
            forward: toSettings,
            targetWindowSize: targetPageSize,
            onBegin: { [weak self] in self?.onBubbleSizeChange?() },
            onComplete: { [weak self] in
                guard let self else { return }
                self.isTransitioning = false
                self.view.setNeedsLayout()
            }
        )
    }

    @objc private func fontRowTapped(_ sender: AccessoryButton) {
        let fonts = TextToolPreferences.shared.fontList
        guard fonts.indices.contains(sender.tag) else { return }
        onInteraction?(sender, sender.wasPressedByPencil)
        selectedFamily = fonts[sender.tag]
        onSelectFont?(selectedFamily)
        syncState(notifySize: false)
    }

    @objc private func settingsTapped() {
        onInteraction?(settingsButton, settingsButton.wasPressedByPencil)
        switchPage(toSettings: true)
    }

    @objc private func backTapped() {
        onInteraction?(backButton, backButton.wasPressedByPencil)
        switchPage(toSettings: false)
    }

    @objc private func manageFontsTapped() {
        onInteraction?(manageButton, manageButton.wasPressedByPencil)
        let manager = FontManagerViewController()
        manager.onDidChange = { [weak self] in
            guard let self else { return }
            let list = TextToolPreferences.shared.fontList
            if !list.contains(self.selectedFamily), let first = list.first {
                self.selectedFamily = first
                self.onSelectFont?(first)
            }
            self.rebuildFontRows()
            self.syncState(notifySize: true)
            self.view.setNeedsLayout()
            self.onFontListChanged?()
        }
        let presenter = view.window?.rootViewController ?? self
        if let existing = presenter.presentedViewController {
            existing.dismiss(animated: false) { presenter.present(manager, animated: true) }
        } else {
            presenter.present(manager, animated: true)
        }
    }

    @objc private func resetTapped() {
        onInteraction?(resetButton, resetButton.wasPressedByPencil)
        let alert = UIAlertController(title: "Schriftarten zurücksetzen?",
                                      message: "Stellt die 3 Standard-Schriftarten wieder her.",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Zurücksetzen", style: .destructive) { [weak self] _ in
            guard let self else { return }
            TextToolPreferences.shared.resetFonts()
            self.selectedFamily = self.defaultFamily
            self.rebuildFontRows()
            self.onResetFont?()
            self.onFontListChanged?()
            self.switchPage(toSettings: false)
        })
        present(alert, animated: true)
    }

    @objc private func closeTapped() {
        onInteraction?(closeButton, closeButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
    }
}

// MARK: - Centered Modal Font Manager ("Schriftarten verwalten", min 3 / max 6)

final class FontManagerViewController: UIViewController, UITableViewDataSource, UITableViewDelegate, UISearchBarDelegate {
    var onDidChange: (() -> Void)?

    private let headerTitle = UILabel()
    private let subtitleLabel = UILabel()
    private let doneButton = UIButton(type: .system)
    private let searchBar = UISearchBar()
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let resetAllButton = UIButton(type: .system)

    private let allSystemFonts: [String] = {
        let curated = [
            "Helvetica", "Georgia", "Chalkboard SE", "Helvetica Neue", "Avenir Next",
            "Futura", "Baskerville", "Palatino", "Menlo", "Marker Felt", "Noteworthy",
            "Snell Roundhand", "Courier New", "Times New Roman", "Verdana", "Trebuchet MS",
            "Gill Sans", "Optima", "Didot", "American Typewriter", "Copperplate", "Zapfino"
        ]
        var seen = Set<String>()
        var result: [String] = []
        for name in curated + UIFont.familyNames.sorted() {
            if seen.insert(name).inserted { result.append(name) }
        }
        return result
    }()
    private var searchQuery = ""

    private var activeFonts: [String] { TextToolPreferences.shared.fontList }
    private var availableToAdd: [String] {
        let activeSet = Set(activeFonts)
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return allSystemFonts.filter { name in
            !activeSet.contains(name) && (q.isEmpty || name.lowercased().contains(q))
        }
    }

    init() {
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .formSheet
        preferredContentSize = CGSize(width: 460, height: 580)
    }
    required init?(coder: NSCoder) { fatalError("Use init()") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground

        headerTitle.text = "Meine Schriftarten verwalten"
        headerTitle.font = AppTheme.futuraDemi(20)
        headerTitle.textColor = AppTheme.ink
        view.addSubview(headerTitle)

        subtitleLabel.font = UIFont.systemFont(ofSize: 13, weight: .regular)
        subtitleLabel.textColor = AppTheme.muted
        view.addSubview(subtitleLabel)

        doneButton.setTitle("Fertig", for: .normal)
        doneButton.titleLabel?.font = AppTheme.futuraDemi(17)
        doneButton.tintColor = AppTheme.selected
        doneButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        view.addSubview(doneButton)

        searchBar.placeholder = "System-Schriftart suchen…"
        searchBar.searchBarStyle = .minimal
        searchBar.delegate = self
        view.addSubview(searchBar)

        tableView.dataSource = self
        tableView.delegate = self
        tableView.isEditing = true
        tableView.allowsSelectionDuringEditing = true
        tableView.keyboardDismissMode = .onDrag
        view.addSubview(tableView)

        resetAllButton.setTitle("Alle zurücksetzen", for: .normal)
        resetAllButton.titleLabel?.font = AppTheme.futuraDemi(15)
        resetAllButton.setTitleColor(.systemRed, for: .normal)
        resetAllButton.addTarget(self, action: #selector(resetAllTapped), for: .touchUpInside)
        view.addSubview(resetAllButton)

        refreshHeader()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        let h = view.bounds.height
        headerTitle.frame = CGRect(x: 20, y: 18, width: w - 110, height: 26)
        subtitleLabel.frame = CGRect(x: 20, y: 45, width: w - 110, height: 18)
        doneButton.frame = CGRect(x: w - 86, y: 16, width: 70, height: 36)
        searchBar.frame = CGRect(x: 8, y: 68, width: w - 16, height: 44)
        let footerH: CGFloat = 52
        tableView.frame = CGRect(x: 0, y: 114, width: w, height: max(100, h - 114 - footerH))
        resetAllButton.frame = CGRect(x: 20, y: h - footerH + 6, width: w - 40, height: 38)
    }

    private func refreshHeader() {
        let count = activeFonts.count
        subtitleLabel.text = "\(count) von \(TextToolPreferences.maxFonts) Schriftarten"
        let isDefault = TextToolPreferences.shared.isFontListDefault
        resetAllButton.isEnabled = !isDefault
        resetAllButton.alpha = isDefault ? 0.4 : 1
    }

    @objc private func closeTapped() { dismiss(animated: true) }

    @objc private func resetAllTapped() {
        let alert = UIAlertController(title: "Alle Schriftarten zurücksetzen?",
                                      message: "Stellt Helvetica, Georgia und Chalkboard SE wieder her.",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Zurücksetzen", style: .destructive) { [weak self] _ in
            guard let self else { return }
            TextToolPreferences.shared.resetFonts()
            self.refreshHeader()
            self.tableView.reloadData()
            self.onDidChange?()
        })
        present(alert, animated: true)
    }

    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        searchQuery = searchText
        tableView.reloadSections(IndexSet(integer: 1), with: .none)
    }

    func numberOfSections(in tableView: UITableView) -> Int { 2 }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 0 ? "Meine hinzugefügten Schriftarten:" : "Neue Schriftarten hinzufügen"
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? activeFonts.count : availableToAdd.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "FontCell")
            ?? UITableViewCell(style: .default, reuseIdentifier: "FontCell")
        let family = indexPath.section == 0 ? activeFonts[indexPath.row] : availableToAdd[indexPath.row]
        var content = cell.defaultContentConfiguration()
        content.text = family
        content.textProperties.font = TextToolPreferences.resolveFont(family: family, size: 17, bold: false, italic: false)
        let atCap = activeFonts.count >= TextToolPreferences.maxFonts
        content.textProperties.color = (indexPath.section == 1 && atCap) ? AppTheme.unavailableInk : AppTheme.ink
        cell.contentConfiguration = content
        cell.selectionStyle = (indexPath.section == 1 && !atCap) ? .default : .none
        return cell
    }

    func tableView(_ tableView: UITableView, editingStyleForRowAt indexPath: IndexPath) -> UITableViewCell.EditingStyle {
        if indexPath.section == 0 {
            return activeFonts.count > TextToolPreferences.minFonts ? .delete : .none
        }
        return activeFonts.count < TextToolPreferences.maxFonts ? .insert : .none
    }

    func tableView(_ tableView: UITableView, canMoveRowAt indexPath: IndexPath) -> Bool {
        indexPath.section == 0
    }

    func tableView(_ tableView: UITableView, targetIndexPathForMoveFromRowAt sourceIndexPath: IndexPath,
                   toProposedIndexPath proposedDestinationIndexPath: IndexPath) -> IndexPath {
        if proposedDestinationIndexPath.section != 0 {
            return IndexPath(row: max(0, activeFonts.count - 1), section: 0)
        }
        return proposedDestinationIndexPath
    }

    func tableView(_ tableView: UITableView, moveRowAt sourceIndexPath: IndexPath, to destinationIndexPath: IndexPath) {
        guard sourceIndexPath.section == 0, destinationIndexPath.section == 0 else { return }
        TextToolPreferences.shared.moveFont(from: sourceIndexPath.row, to: destinationIndexPath.row)
        refreshHeader()
        onDidChange?()
    }

    private func animateAddFont(at sourceIndexPath: IndexPath) {
        let candidates = availableToAdd
        guard sourceIndexPath.section == 1,
              activeFonts.count < TextToolPreferences.maxFonts,
              candidates.indices.contains(sourceIndexPath.row) else { return }
        let family = candidates[sourceIndexPath.row]
        let prevCount = activeFonts.count
        let destIndexPath = IndexPath(row: prevCount, section: 0)
        guard TextToolPreferences.shared.addFont(family) else { return }
        refreshHeader()

        tableView.performBatchUpdates({
            tableView.moveRow(at: sourceIndexPath, to: destIndexPath)
        }, completion: { [weak self] _ in
            guard let self else { return }
            // Refresh editing/cap visuals cleanly without jumping scroll position.
            let wasAtMin = (prevCount == TextToolPreferences.minFonts)
            let nowAtCap = (self.activeFonts.count >= TextToolPreferences.maxFonts)
            if wasAtMin || nowAtCap {
                UIView.performWithoutAnimation {
                    self.tableView.beginUpdates()
                    if wasAtMin {
                        let s0Paths = (0..<self.activeFonts.count).map { IndexPath(row: $0, section: 0) }
                        self.tableView.reloadRows(at: s0Paths, with: .none)
                    }
                    if nowAtCap, let visible = self.tableView.indexPathsForVisibleRows {
                        let s1Visible = visible.filter { $0.section == 1 }
                        if !s1Visible.isEmpty {
                            self.tableView.reloadRows(at: s1Visible, with: .none)
                        }
                    }
                    self.tableView.endUpdates()
                }
            }
        })

        // Smoothly scroll upward along with the font sliding into "Meine hinzugefügten Schriftarten:".
        UIView.animate(withDuration: 0.42, delay: 0.02,
                       usingSpringWithDamping: 0.90, initialSpringVelocity: 0.1,
                       options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.tableView.scrollToRow(at: destIndexPath, at: .top, animated: false)
        }
        onDidChange?()
    }

    private func animateRemoveFont(at sourceIndexPath: IndexPath) {
        guard sourceIndexPath.section == 0,
              activeFonts.indices.contains(sourceIndexPath.row) else { return }
        let family = activeFonts[sourceIndexPath.row]
        let prevAtCap = (activeFonts.count >= TextToolPreferences.maxFonts)
        guard TextToolPreferences.shared.removeFont(at: sourceIndexPath.row) else { return }
        refreshHeader()

        let updatedAvailable = availableToAdd
        tableView.performBatchUpdates({
            if let destRow = updatedAvailable.firstIndex(of: family) {
                tableView.moveRow(at: sourceIndexPath, to: IndexPath(row: destRow, section: 1))
            } else {
                tableView.deleteRows(at: [sourceIndexPath], with: .automatic)
            }
        }, completion: { [weak self] _ in
            guard let self else { return }
            let nowAtMin = (self.activeFonts.count <= TextToolPreferences.minFonts)
            if prevAtCap || nowAtMin {
                UIView.performWithoutAnimation {
                    self.tableView.beginUpdates()
                    if nowAtMin {
                        let s0Paths = (0..<self.activeFonts.count).map { IndexPath(row: $0, section: 0) }
                        self.tableView.reloadRows(at: s0Paths, with: .none)
                    }
                    if prevAtCap, let visible = self.tableView.indexPathsForVisibleRows {
                        let s1Visible = visible.filter { $0.section == 1 }
                        if !s1Visible.isEmpty {
                            self.tableView.reloadRows(at: s1Visible, with: .none)
                        }
                    }
                    self.tableView.endUpdates()
                }
            }
        })
        onDidChange?()
    }

    func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle,
                   forRowAt indexPath: IndexPath) {
        if editingStyle == .delete, indexPath.section == 0 {
            animateRemoveFont(at: indexPath)
        } else if editingStyle == .insert, indexPath.section == 1 {
            animateAddFont(at: indexPath)
        }
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard indexPath.section == 1 else { return }
        animateAddFont(at: indexPath)
    }
}

// MARK: - 2. Font Size Popover (V91 #17, #18, #21 — Compact Wide Horizontal Row)

final class TextFontSizePopoverViewController: UIViewController, BubbleHostedPanel {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?
    var onChangeSize: ((Int) -> Void)?
    var onResetSize: (() -> Void)?
    var hideSettingsButton: Bool = false {
        didSet { if isViewLoaded { syncState() } }
    }

    private var fontSize: Int
    private let defaultSize: Int
    private var showingSettings = false
    private var isTransitioning = false

    private let titleLabel = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let backButton = GlassBackButton(frame: .zero)
    private let settingsButton = makeTextSettingsGlassButton()
    private let pageWindow = UIView()
    private let mainContainer = UIView()
    private let settingsContainer = UIView()
    private let valueRow: TextValueSliderRow
    private let resetButton = RoundedActionButton(frame: .zero)

    init(fontSize: Int, defaultSize: Int = TextToolPreferences.defaultFontSize) {
        let clamped = max(TextToolPreferences.minFontSize, min(TextToolPreferences.maxFontSize, fontSize))
        self.fontSize = clamped
        self.defaultSize = defaultSize
        self.valueRow = TextValueSliderRow(
            value: clamped,
            minValue: TextToolPreferences.minFontSize,
            maxValue: TextToolPreferences.maxFontSize,
            suffix: "pt"
        )
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = desiredSize(forSettings: false)
    }
    required init?(coder: NSCoder) { fatalError("Use init(fontSize:)") }

    private func desiredSize(forSettings: Bool) -> CGSize {
        forSettings ? CGSize(width: 368, height: 132) : CGSize(width: 368, height: 122)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        titleLabel.font = AppTheme.futuraDemi(19)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        view.addSubview(titleLabel)

        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        view.addSubview(closeButton)

        backButton.addTarget(self, action: #selector(backTapped), for: .touchUpInside)
        view.addSubview(backButton)

        settingsButton.addTarget(self, action: #selector(settingsTapped), for: .touchUpInside)
        view.addSubview(settingsButton)

        pageWindow.clipsToBounds = true
        view.addSubview(pageWindow)
        pageWindow.addSubview(mainContainer)
        settingsContainer.isHidden = true
        pageWindow.addSubview(settingsContainer)

        valueRow.onInteraction = { [weak self] v, p in self?.onInteraction?(v, p) }
        valueRow.onValueChange = { [weak self] newValue in
            guard let self else { return }
            self.fontSize = newValue
            self.onChangeSize?(newValue)
            self.syncResetState()
        }
        mainContainer.addSubview(valueRow)

        resetButton.layer.cornerRadius = 12
        resetButton.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner,
                                           .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        resetButton.setLabel("Schriftgröße zurücksetzen", destructive: true)
        resetButton.addTarget(self, action: #selector(resetTapped), for: .touchUpInside)
        settingsContainer.addSubview(resetButton)

        syncState()
    }

    private func layoutMainContent(for size: CGSize) {
        valueRow.frame = CGRect(x: 0, y: max(0, (size.height - 40) * 0.5), width: size.width, height: 40)
    }

    private func layoutSettingsContent(for size: CGSize) {
        resetButton.frame = CGRect(x: 0, y: 6, width: size.width, height: 48)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        let h = view.bounds.height
        guard w > 1, h > 1 else { return }
        titleLabel.frame = CGRect(x: 66, y: 15, width: max(1, w - 132), height: 38)
        closeButton.frame = CGRect(x: w - 64, y: 10, width: 50, height: 50)
        backButton.frame = CGRect(x: 14, y: 10, width: 50, height: 50)
        settingsButton.frame = CGRect(x: 14, y: 10, width: 50, height: 50)
        pageWindow.frame = CGRect(x: 14, y: 66, width: max(1, w - 28), height: max(1, h - 76))

        guard !isTransitioning else { return }
        let pw = pageWindow.bounds.width
        let ph = pageWindow.bounds.height
        mainContainer.bounds = CGRect(origin: .zero, size: CGSize(width: pw, height: ph))
        mainContainer.center = CGPoint(x: pw * 0.5, y: ph * 0.5)
        settingsContainer.bounds = CGRect(origin: .zero, size: CGSize(width: pw, height: ph))
        settingsContainer.center = CGPoint(x: pw * 0.5, y: ph * 0.5)
        layoutMainContent(for: CGSize(width: pw, height: ph))
        layoutSettingsContent(for: CGSize(width: pw, height: ph))
    }

    private func syncResetState() {
        let canReset = (fontSize != defaultSize)
        resetButton.isEnabled = canReset
        resetButton.alpha = canReset ? 1 : 0.42
    }

    private func syncState() {
        titleLabel.text = showingSettings ? "Einstellungen" : "Schriftgröße"
        settingsButton.isHidden = hideSettingsButton || showingSettings
        backButton.isHidden = !showingSettings
        if !isTransitioning {
            mainContainer.isHidden = showingSettings
            settingsContainer.isHidden = !showingSettings
        }
        syncResetState()
        preferredContentSize = desiredSize(forSettings: showingSettings)
    }

    private func switchPage(toSettings: Bool) {
        guard showingSettings != toSettings else { return }
        view.endEditing(true)
        view.layoutIfNeeded()
        showingSettings = toSettings
        let targetSize = desiredSize(forSettings: toSettings)
        let targetPageSize = CGSize(width: max(1, targetSize.width - 28),
                                    height: max(1, targetSize.height - 76))
        if toSettings { layoutSettingsContent(for: targetPageSize) }
        else { layoutMainContent(for: targetPageSize) }

        isTransitioning = true
        syncState()
        animateTextPageTransition(
            in: pageWindow,
            outgoing: toSettings ? mainContainer : settingsContainer,
            incoming: toSettings ? settingsContainer : mainContainer,
            forward: toSettings,
            targetWindowSize: targetPageSize,
            onBegin: { [weak self] in self?.onBubbleSizeChange?() },
            onComplete: { [weak self] in
                guard let self else { return }
                self.isTransitioning = false
                self.view.setNeedsLayout()
            }
        )
    }

    @objc private func settingsTapped() {
        onInteraction?(settingsButton, settingsButton.wasPressedByPencil)
        switchPage(toSettings: true)
    }
    @objc private func backTapped() {
        onInteraction?(backButton, backButton.wasPressedByPencil)
        switchPage(toSettings: false)
    }
    @objc private func resetTapped() {
        onInteraction?(resetButton, resetButton.wasPressedByPencil)
        let alert = UIAlertController(title: "Schriftgröße zurücksetzen?",
                                      message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Zurücksetzen", style: .destructive) { [weak self] _ in
            guard let self else { return }
            self.fontSize = self.defaultSize
            self.valueRow.setValue(self.defaultSize, notify: false)
            self.onResetSize?()
            self.switchPage(toSettings: false)
        })
        present(alert, animated: true)
    }
    @objc private func closeTapped() {
        view.endEditing(true)
        onInteraction?(closeButton, closeButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
    }
}

// MARK: - 3. Text Alignment Popover (V91 #19 — Larger Icons, Taller Type-Selector Buttons)

final class TextAlignmentPopoverViewController: UIViewController, BubbleHostedPanel {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?
    var onSelectAlignment: ((TextAlignmentMode) -> Void)?

    private var alignment: TextAlignmentMode
    private let titleLabel = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)
    private var items: [(mode: TextAlignmentMode, button: AccessoryButton, icon: UIImageView)] = []

    init(alignment: TextAlignmentMode) {
        self.alignment = alignment
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 262, height: 140)
    }
    required init?(coder: NSCoder) { fatalError("Use init(alignment:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        titleLabel.text = "Ausrichtung"
        titleLabel.font = AppTheme.futuraDemi(19)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        view.addSubview(titleLabel)

        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        view.addSubview(closeButton)

        for (index, mode) in TextAlignmentMode.allCases.enumerated() {
            let btn = AccessoryButton(frame: .zero)
            btn.tag = index
            btn.restingColor = AppTheme.modeRest
            btn.selectedSurfaceColor = AppTheme.penSelection
            btn.layer.cornerRadius = 12
            btn.accessibilityLabel = mode.title
            btn.addTarget(self, action: #selector(alignmentTapped(_:)), for: .touchUpInside)

            let iv = UIImageView()
            iv.contentMode = .scaleAspectFit
            iv.isUserInteractionEnabled = false
            btn.addSubview(iv)

            view.addSubview(btn)
            items.append((mode, btn, iv))
        }
        refresh()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
            (panel: Self, _: UITraitCollection) in
            panel.refresh()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        guard w > 1 else { return }
        titleLabel.frame = CGRect(x: 48, y: 15, width: max(1, w - 96), height: 30)
        closeButton.frame = CGRect(x: w - 58, y: 8, width: 46, height: 46)
        let pad: CGFloat = 14
        let gap: CGFloat = 8
        let btnW = max(1, (w - pad * 2 - gap * 2) / 3)
        let btnH: CGFloat = 60
        let iconS: CGFloat = 32
        for (i, item) in items.enumerated() {
            item.button.frame = CGRect(x: pad + CGFloat(i) * (btnW + gap), y: 62, width: btnW, height: btnH)
            item.icon.frame = CGRect(x: (btnW - iconS) * 0.5, y: (btnH - iconS) * 0.5, width: iconS, height: iconS)
        }
    }

    private func refresh() {
        for item in items {
            let active = (item.mode == alignment)
            item.button.selectedSurfaceColor = AppTheme.penSelection
            item.button.isSelectedMode = active // Prevents hover from turning selected gray!
            if active {
                // High-contrast white artwork on the dark green type-selector surface (matching LassoModeChoice)
                let whiteName: String
                switch item.mode {
                case .left:   whiteName = "B02TextLeftWhite"
                case .center: whiteName = "B02TextCenterWhite"
                case .right:  whiteName = "B02TextRightWhite"
                }
                item.icon.image = UIImage(named: whiteName, in: .module, compatibleWith: traitCollection)?
                    .withRenderingMode(.alwaysOriginal)
            } else {
                item.icon.image = item.mode.iconImage(selected: false, traits: traitCollection)
            }
            item.button.accessibilityTraits = active ? [.button, .selected] : .button
        }
    }

    @objc private func alignmentTapped(_ sender: AccessoryButton) {
        guard TextAlignmentMode.allCases.indices.contains(sender.tag) else { return }
        onInteraction?(sender, sender.wasPressedByPencil)
        alignment = TextAlignmentMode.allCases[sender.tag]
        onSelectAlignment?(alignment)
        refresh()
    }

    @objc private func closeTapped() {
        onInteraction?(closeButton, closeButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
    }
}

// MARK: - 4. Line Spacing Popover (V91 #17, #18, #22 — Exact Same Compact Horizontal Redesign)

final class TextLineSpacingPopoverViewController: UIViewController, BubbleHostedPanel {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?
    var onChangeLineSpacing: ((Int) -> Void)?
    var onResetLineSpacing: (() -> Void)?
    var hideSettingsButton: Bool = false {
        didSet { if isViewLoaded { syncState() } }
    }

    private var lineSpacing: Int
    private let defaultLineSpacing: Int
    private var showingSettings = false
    private var isTransitioning = false

    private let titleLabel = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let backButton = GlassBackButton(frame: .zero)
    private let settingsButton = makeTextSettingsGlassButton()
    private let pageWindow = UIView()
    private let mainContainer = UIView()
    private let settingsContainer = UIView()
    private let valueRow: TextValueSliderRow
    private let resetButton = RoundedActionButton(frame: .zero)

    init(lineSpacing: Int, defaultLineSpacing: Int = TextToolPreferences.defaultLineSpacing) {
        let clamped = max(TextToolPreferences.minLineSpacing, min(TextToolPreferences.maxLineSpacing, lineSpacing))
        self.lineSpacing = clamped
        self.defaultLineSpacing = defaultLineSpacing
        self.valueRow = TextValueSliderRow(
            value: clamped,
            minValue: TextToolPreferences.minLineSpacing,
            maxValue: TextToolPreferences.maxLineSpacing,
            suffix: ""
        )
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = desiredSize(forSettings: false)
    }
    required init?(coder: NSCoder) { fatalError("Use init(lineSpacing:)") }

    private func desiredSize(forSettings: Bool) -> CGSize {
        forSettings ? CGSize(width: 368, height: 132) : CGSize(width: 368, height: 122)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        titleLabel.font = AppTheme.futuraDemi(19)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        view.addSubview(titleLabel)

        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        view.addSubview(closeButton)

        backButton.addTarget(self, action: #selector(backTapped), for: .touchUpInside)
        view.addSubview(backButton)

        settingsButton.addTarget(self, action: #selector(settingsTapped), for: .touchUpInside)
        view.addSubview(settingsButton)

        pageWindow.clipsToBounds = true
        view.addSubview(pageWindow)
        pageWindow.addSubview(mainContainer)
        settingsContainer.isHidden = true
        pageWindow.addSubview(settingsContainer)

        valueRow.onInteraction = { [weak self] v, p in self?.onInteraction?(v, p) }
        valueRow.onValueChange = { [weak self] newValue in
            guard let self else { return }
            self.lineSpacing = newValue
            self.onChangeLineSpacing?(newValue)
            self.syncResetState()
        }
        mainContainer.addSubview(valueRow)

        resetButton.layer.cornerRadius = 12
        resetButton.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner,
                                           .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        resetButton.setLabel("Zeilenabstand zurücksetzen", destructive: true)
        resetButton.addTarget(self, action: #selector(resetTapped), for: .touchUpInside)
        settingsContainer.addSubview(resetButton)

        syncState()
    }

    private func layoutMainContent(for size: CGSize) {
        valueRow.frame = CGRect(x: 0, y: max(0, (size.height - 40) * 0.5), width: size.width, height: 40)
    }

    private func layoutSettingsContent(for size: CGSize) {
        resetButton.frame = CGRect(x: 0, y: 6, width: size.width, height: 48)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        let h = view.bounds.height
        guard w > 1, h > 1 else { return }
        titleLabel.frame = CGRect(x: 66, y: 15, width: max(1, w - 132), height: 38)
        closeButton.frame = CGRect(x: w - 64, y: 10, width: 50, height: 50)
        backButton.frame = CGRect(x: 14, y: 10, width: 50, height: 50)
        settingsButton.frame = CGRect(x: 14, y: 10, width: 50, height: 50)
        pageWindow.frame = CGRect(x: 14, y: 66, width: max(1, w - 28), height: max(1, h - 76))

        guard !isTransitioning else { return }
        let pw = pageWindow.bounds.width
        let ph = pageWindow.bounds.height
        mainContainer.bounds = CGRect(origin: .zero, size: CGSize(width: pw, height: ph))
        mainContainer.center = CGPoint(x: pw * 0.5, y: ph * 0.5)
        settingsContainer.bounds = CGRect(origin: .zero, size: CGSize(width: pw, height: ph))
        settingsContainer.center = CGPoint(x: pw * 0.5, y: ph * 0.5)
        layoutMainContent(for: CGSize(width: pw, height: ph))
        layoutSettingsContent(for: CGSize(width: pw, height: ph))
    }

    private func syncResetState() {
        let canReset = (lineSpacing != defaultLineSpacing)
        resetButton.isEnabled = canReset
        resetButton.alpha = canReset ? 1 : 0.42
    }

    private func syncState() {
        titleLabel.text = showingSettings ? "Einstellungen" : "Zeilenabstand"
        settingsButton.isHidden = hideSettingsButton || showingSettings
        backButton.isHidden = !showingSettings
        if !isTransitioning {
            mainContainer.isHidden = showingSettings
            settingsContainer.isHidden = !showingSettings
        }
        syncResetState()
        preferredContentSize = desiredSize(forSettings: showingSettings)
    }

    private func switchPage(toSettings: Bool) {
        guard showingSettings != toSettings else { return }
        view.endEditing(true)
        view.layoutIfNeeded()
        showingSettings = toSettings
        let targetSize = desiredSize(forSettings: toSettings)
        let targetPageSize = CGSize(width: max(1, targetSize.width - 28),
                                    height: max(1, targetSize.height - 76))
        if toSettings { layoutSettingsContent(for: targetPageSize) }
        else { layoutMainContent(for: targetPageSize) }

        isTransitioning = true
        syncState()
        animateTextPageTransition(
            in: pageWindow,
            outgoing: toSettings ? mainContainer : settingsContainer,
            incoming: toSettings ? settingsContainer : mainContainer,
            forward: toSettings,
            targetWindowSize: targetPageSize,
            onBegin: { [weak self] in self?.onBubbleSizeChange?() },
            onComplete: { [weak self] in
                guard let self else { return }
                self.isTransitioning = false
                self.view.setNeedsLayout()
            }
        )
    }

    @objc private func settingsTapped() {
        onInteraction?(settingsButton, settingsButton.wasPressedByPencil)
        switchPage(toSettings: true)
    }
    @objc private func backTapped() {
        onInteraction?(backButton, backButton.wasPressedByPencil)
        switchPage(toSettings: false)
    }
    @objc private func resetTapped() {
        onInteraction?(resetButton, resetButton.wasPressedByPencil)
        let alert = UIAlertController(title: "Zeilenabstand zurücksetzen?",
                                      message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Zurücksetzen", style: .destructive) { [weak self] _ in
            guard let self else { return }
            self.lineSpacing = self.defaultLineSpacing
            self.valueRow.setValue(self.defaultLineSpacing, notify: false)
            self.onResetLineSpacing?()
            self.switchPage(toSettings: false)
        })
        present(alert, animated: true)
    }
    @objc private func closeTapped() {
        view.endEditing(true)
        onInteraction?(closeButton, closeButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
    }
}

// MARK: - 5. Text Format (B / I / U / S) Popover (V91 #23 — Taller Buttons, No Hover Gray When Selected)

final class TextFormattingPopoverViewController: UIViewController, BubbleHostedPanel {
    enum FormatFlag: Int, CaseIterable {
        case bold = 0
        case italic = 1
        case underline = 2
        case strikethrough = 3
    }

    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?
    var onToggleFlag: ((FormatFlag, Bool) -> Void)?

    private var boldState: Bool?
    private var italicState: Bool?
    private var underlineState: Bool?
    private var strikeState: Bool?

    private let titleLabel = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let boldButton = AccessoryButton(frame: .zero)
    private let italicButton = AccessoryButton(frame: .zero)
    private let underlineButton = AccessoryButton(frame: .zero)
    private let strikeButton = AccessoryButton(frame: .zero)

    init(bold: Bool?, italic: Bool?, underline: Bool?, strikethrough: Bool?) {
        self.boldState = bold
        self.italicState = italic
        self.underlineState = underline
        self.strikeState = strikethrough
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 284, height: 140)
    }

    convenience init(formatting: TextFormatting) {
        self.init(bold: formatting.isBold,
                  italic: formatting.isItalic,
                  underline: formatting.isUnderline,
                  strikethrough: formatting.isStrikethrough)
    }

    required init?(coder: NSCoder) { fatalError("Use init(bold:italic:underline:strikethrough:)") }

    func updateStates(bold: Bool?, italic: Bool?, underline: Bool?, strikethrough: Bool?) {
        boldState = bold
        italicState = italic
        underlineState = underline
        strikeState = strikethrough
        if isViewLoaded { refresh() }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        titleLabel.text = "Format"
        titleLabel.font = AppTheme.futuraDemi(19)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        view.addSubview(titleLabel)

        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        view.addSubview(closeButton)

        let cfg = UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)
        let setup: [(FormatFlag, AccessoryButton, String, String)] = [
            (.bold,          boldButton,      "bold",          "Fett"),
            (.italic,        italicButton,    "italic",        "Kursiv"),
            (.underline,     underlineButton, "underline",     "Unterstrichen"),
            (.strikethrough, strikeButton,    "strikethrough", "Durchgestrichen")
        ]
        for (flag, btn, sym, label) in setup {
            btn.tag = flag.rawValue
            btn.restingColor = AppTheme.modeRest
            btn.selectedSurfaceColor = AppTheme.penSelection
            btn.layer.cornerRadius = 12
            btn.accessibilityLabel = label
            btn.setImage(UIImage(systemName: sym, withConfiguration: cfg), for: .normal)
            btn.addTarget(self, action: #selector(flagTapped(_:)), for: .touchUpInside)
            view.addSubview(btn)
        }
        refresh()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        guard w > 1 else { return }
        titleLabel.frame = CGRect(x: 48, y: 15, width: max(1, w - 96), height: 30)
        closeButton.frame = CGRect(x: w - 58, y: 8, width: 46, height: 46)
        let pad: CGFloat = 14
        let gap: CGFloat = 8
        let all = [boldButton, italicButton, underlineButton, strikeButton]
        let btnW = max(1, (w - pad * 2 - gap * CGFloat(all.count - 1)) / CGFloat(all.count))
        for (i, btn) in all.enumerated() {
            btn.frame = CGRect(x: pad + CGFloat(i) * (btnW + gap), y: 62, width: btnW, height: 60)
        }
    }

    private func refresh() {
        let pairs: [(AccessoryButton, Bool?)] = [
            (boldButton, boldState),
            (italicButton, italicState),
            (underlineButton, underlineState),
            (strikeButton, strikeState)
        ]
        for (btn, state) in pairs {
            let selected = (state == true)
            btn.selectedSurfaceColor = AppTheme.penSelection
            btn.isSelectedMode = selected // Never turns gray again on hover when selected!
            btn.tintColor = selected ? .white : AppTheme.ink
            btn.accessibilityTraits = selected ? [.button, .selected] : .button
        }
    }

    @objc private func flagTapped(_ sender: AccessoryButton) {
        guard let flag = FormatFlag(rawValue: sender.tag) else { return }
        onInteraction?(sender, sender.wasPressedByPencil)
        let nextValue: Bool
        switch flag {
        case .bold:
            nextValue = !(boldState ?? false)
            boldState = nextValue
        case .italic:
            nextValue = !(italicState ?? false)
            italicState = nextValue
        case .underline:
            nextValue = !(underlineState ?? false)
            underlineState = nextValue
        case .strikethrough:
            nextValue = !(strikeState ?? false)
            strikeState = nextValue
        }
        onToggleFlag?(flag, nextValue)
        refresh()
    }

    @objc private func closeTapped() {
        onInteraction?(closeButton, closeButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
    }
}

// MARK: - 6. Textfeld-Stil Popover (V93 — Fixed Width, Transparency Steppers, Shadow Switch, Min 5 / Max 10 + Delete & Pencil Pro Haptics)

final class TextBoxStylePopoverViewController: UIViewController, BubbleHostedPanel {
    private enum Page {
        case tabs
        case settings
    }

    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?
    var onChangeBoxStyle: ((TextBoxStyle) -> Void)?
    var onResetBoxStyle: (() -> Void)?
    /// Hidden when opened from the Lasso Selection Bar; visible only in Text Tool Bar 3.
    var hideSettingsButton: Bool = false {
        didSet { if isViewLoaded { syncAll() } }
    }

    private var formatting: TextFormatting
    private let penStore: PenSettingsStore
    private var page: Page = .tabs
    private var isTransitioning = false

    private let titleLabel = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let backButton = GlassBackButton(frame: .zero)
    private let settingsButton = makeTextSettingsGlassButton()
    private let tabsControl = UISegmentedControl(items: ["Voreinstellungen", "Erweitert"])
    private let pageWindow = UIView()

    // Tabs host (holds Voreinstellungen & Erweitert smoothly)
    private let tabsContentView = UIView()
    private let presetsGridContainer = UIView()
    private var presetButtons: [AccessoryButton] = []
    private var presetSelectionRings: [CAShapeLayer] = []
    private var reorderCanvasStorage: UIFeedbackGenerator?
    @available(iOS 17.5, *)
    private var reorderCanvas: UICanvasFeedbackGenerator {
        if let cached = reorderCanvasStorage as? UICanvasFeedbackGenerator { return cached }
        let generator = UICanvasFeedbackGenerator(view: presetsGridContainer)
        reorderCanvasStorage = generator
        return generator
    }
    private lazy var reorderFeedback: UISelectionFeedbackGenerator = {
        if #available(iOS 17.5, *) { return UISelectionFeedbackGenerator(view: presetsGridContainer) }
        return UISelectionFeedbackGenerator()
    }()
    private var draggingPresetIndex: Int?
    private weak var draggingPresetButton: AccessoryButton?
    private var dragOutsidePopover = false
    private var dragGhost: UIView?
    private var dragGhostSwatch: TextBoxStyleSwatchView?
    private var dragGhostTrashIcon: UIImageView?
    private weak var detachedHint: UIView?

    // Settings page
    private let settingsView = UIView()
    private let removeStylesButton = RoundedActionButton(frame: .zero)
    private let settingsDivider = UIView()
    private let resetButton = RoundedActionButton(frame: .zero)

    // Advanced tab ("Erweitert"): 8 stacked rows + Save Preset
    private let advancedView = UIView()
    private let advGroupCard = UIView()
    private let bgColorRow = AccessoryButton(frame: .zero)
    private let bgSwatch = UIView()
    private let bgSlash = CAShapeLayer()
    private let bgAlphaRowView = UIView()
    private let bgAlphaValueLabel = UILabel()
    private let bgAlphaStepper = ConnectedPillStepper(frame: .zero)
    private let borderColorRow = AccessoryButton(frame: .zero)
    private let borderSwatch = UIView()
    private let borderSlash = CAShapeLayer()
    private let borderAlphaRowView = UIView()
    private let borderAlphaValueLabel = UILabel()
    private let borderAlphaStepper = ConnectedPillStepper(frame: .zero)
    private let radiusRowView = UIView()
    private let radiusValueLabel = UILabel()
    private let radiusStepper = ConnectedPillStepper(frame: .zero)
    private let shadowRowView = UIView()
    private let shadowSwitch = PencilSwitch()
    private let borderWidthRowView = UIView()
    private let borderWidthValueLabel = UILabel()
    private let borderWidthStepper = ConnectedPillStepper(frame: .zero)
    private let paddingRowView = UIView()
    private let paddingValueLabel = UILabel()
    private let paddingStepper = ConnectedPillStepper(frame: .zero)
    private let savePresetButton = RoundedActionButton(frame: .zero)
    private var advDividers: [UIView] = []
    private var advRowTitles: [UILabel] = []

    private static let fixedWidth: CGFloat = 356

    init(formatting: TextFormatting, penStore: PenSettingsStore) {
        self.formatting = formatting
        self.penStore = penStore
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = desiredSize(for: .tabs, segment: 0)
    }
    required init?(coder: NSCoder) { fatalError("Use init(formatting:penStore:)") }

    deinit {
        dragGhost?.removeFromSuperview()
        detachedHint?.removeFromSuperview()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        dragGhost?.removeFromSuperview()
        dragGhost = nil
        detachedHint?.removeFromSuperview()
        detachedHint = nil
    }

    private func presetRowCount() -> Int {
        max(1, (TextToolPreferences.shared.boxStylePresets.count + 4) / 5)
    }

    private func desiredSize(for p: Page, segment: Int) -> CGSize {
        if p == .settings {
            return CGSize(width: Self.fixedWidth, height: 196)
        }
        if segment == 0 {
            let rows = max(2, presetRowCount())
            let gridH = CGFloat(rows) * 52 + CGFloat(max(0, rows - 1)) * 12 + 12
            return CGSize(width: Self.fixedWidth, height: 112 + gridH + 10)
        }
        let hasSaveButton = TextToolPreferences.shared.boxStylePresets.count < TextToolPreferences.maxBoxStylePresets
        return CGSize(width: Self.fixedWidth, height: 112 + 8 * 46 + (hasSaveButton ? 60 : 14))
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        titleLabel.font = AppTheme.futuraDemi(19)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        view.addSubview(titleLabel)

        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        view.addSubview(closeButton)

        backButton.addTarget(self, action: #selector(backTapped), for: .touchUpInside)
        view.addSubview(backButton)

        settingsButton.addTarget(self, action: #selector(settingsTapped), for: .touchUpInside)
        view.addSubview(settingsButton)

        tabsControl.selectedSegmentIndex = 0
        tabsControl.addTarget(self, action: #selector(segmentChanged), for: .valueChanged)
        view.addSubview(tabsControl)

        pageWindow.clipsToBounds = true
        view.addSubview(pageWindow)

        setupMainPage()
        setupSettingsPage()
        setupAdvancedPage()
        syncAll()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
            (panel: Self, _: UITraitCollection) in
            panel.advGroupCard.layer.borderColor = AppTheme.border.cgColor
            panel.bgSwatch.layer.borderColor = AppTheme.border.cgColor
            panel.borderSwatch.layer.borderColor = AppTheme.border.cgColor
            panel.syncAll()
        }
    }

    private func setupMainPage() {
        pageWindow.addSubview(tabsContentView)
        presetsGridContainer.backgroundColor = .clear
        presetsGridContainer.clipsToBounds = false
        tabsContentView.addSubview(presetsGridContainer)
        rebuildPresetGrid()
    }

    private func rebuildPresetGrid() {
        presetsGridContainer.subviews.forEach { $0.removeFromSuperview() }
        presetButtons.removeAll()
        presetSelectionRings.removeAll()
        let presets = TextToolPreferences.shared.boxStylePresets
        for (index, style) in presets.enumerated() {
            let btn = AccessoryButton(frame: .zero)
            btn.tag = index
            btn.restingColor = .clear
            btn.highlightsSurface = false
            btn.layer.cornerRadius = style.isNone || style.cornerRadiusPt > 0 ? 10 : 0
            btn.clipsToBounds = false
            btn.accessibilityLabel = index == 0 ? "Kein Stil" : "Stil \(index)"
            btn.addTarget(self, action: #selector(presetTapped(_:)), for: .touchUpInside)

            let swatch = TextBoxStyleSwatchView(frame: .zero)
            swatch.boxStyle = style
            swatch.tag = 500
            swatch.isUserInteractionEnabled = false
            btn.addSubview(swatch)

            let ring = CAShapeLayer()
            ring.fillColor = UIColor.clear.cgColor
            ring.strokeColor = AppTheme.penSelection.cgColor
            ring.lineWidth = 2.4
            ring.isHidden = true
            btn.layer.addSublayer(ring)

            if index > 0 {
                let drag = UILongPressGestureRecognizer(target: self, action: #selector(handlePresetDrag(_:)))
                drag.minimumPressDuration = 0.28
                btn.addGestureRecognizer(drag)
            }
            presetsGridContainer.addSubview(btn)
            presetButtons.append(btn)
            presetSelectionRings.append(ring)
        }
    }

    private func setupSettingsPage() {
        settingsView.isHidden = true
        pageWindow.addSubview(settingsView)

        removeStylesButton.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        removeStylesButton.setLabel("Textfeldstile entfernen", destructive: true)
        removeStylesButton.addTarget(self, action: #selector(removeStylesHintTapped(_:)), for: .touchUpInside)
        settingsView.addSubview(removeStylesButton)

        settingsDivider.backgroundColor = AppTheme.border
        settingsDivider.isUserInteractionEnabled = false
        settingsView.addSubview(settingsDivider)

        resetButton.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        resetButton.setLabel("Alle Textfeldstile zurücksetzen", destructive: true)
        resetButton.addTarget(self, action: #selector(resetTapped), for: .touchUpInside)
        settingsView.addSubview(resetButton)
    }

    /// V187 (#19): Displays the exact same red speech bubble hint as "Farben entfernen".
    @objc private func removeStylesHintTapped(_ sender: RoundedActionButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
        guard let window = view.window else { return }
        detachedHint?.removeFromSuperview()
        let message = "Ziehe Textfeldstile von den Voreinstellungen ganz einfach aus dem Fenster, um sie zu löschen!"
        let bubbleW: CGFloat = min(292, window.bounds.width - 16)
        let bodyH: CGFloat = 58
        let tailH: CGFloat = 9
        let totalH = bodyH + tailH
        let source = sender.convert(sender.bounds, to: window)
        let aboveY = source.minY - totalH - 6
        let placeAbove = aboveY >= window.safeAreaInsets.top + 8
        let y = placeAbove ? aboveY : min(window.bounds.maxY - totalH - 8, source.maxY + 6)
        let x = max(8, min(source.midX - bubbleW * 0.5, window.bounds.maxX - bubbleW - 8))

        let container = UIView(frame: CGRect(x: x, y: y, width: bubbleW, height: totalH))
        container.isUserInteractionEnabled = false
        let arrowX = max(16, min(bubbleW - 16, source.midX - x))
        let tail = CAShapeLayer()
        let tri = UIBezierPath()
        if placeAbove {
            tri.move(to: CGPoint(x: arrowX - 10, y: bodyH - 1))
            tri.addLine(to: CGPoint(x: arrowX, y: totalH))
            tri.addLine(to: CGPoint(x: arrowX + 10, y: bodyH - 1))
        } else {
            tri.move(to: CGPoint(x: arrowX - 10, y: tailH + 1))
            tri.addLine(to: CGPoint(x: arrowX, y: 0))
            tri.addLine(to: CGPoint(x: arrowX + 10, y: tailH + 1))
        }
        tri.close()
        tail.path = tri.cgPath
        tail.fillColor = UIColor.systemRed.cgColor
        container.layer.addSublayer(tail)

        let bg = UIView(frame: CGRect(x: 0, y: placeAbove ? 0 : tailH, width: bubbleW, height: bodyH))
        bg.backgroundColor = .systemRed
        bg.layer.cornerRadius = 10
        bg.clipsToBounds = true
        container.addSubview(bg)

        let label = UILabel(frame: bg.bounds.insetBy(dx: 12, dy: 6))
        label.text = message
        label.textColor = .white
        label.textAlignment = .center
        label.numberOfLines = 0
        label.font = AppTheme.futuraDemi(12.5)
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.85
        bg.addSubview(label)

        container.alpha = 0
        container.transform = CGAffineTransform(scaleX: 0.92, y: 0.92)
        window.addSubview(container)
        detachedHint = container
        UIView.animate(withDuration: 0.18, delay: 0, options: [.curveEaseOut]) {
            container.alpha = 1
            container.transform = .identity
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) { [weak self, weak container] in
            guard let container else { return }
            UIView.animate(withDuration: 0.24, animations: {
                container.alpha = 0
            }, completion: { _ in
                container.removeFromSuperview()
                if self?.detachedHint === container { self?.detachedHint = nil }
            })
        }
    }

    private func setupAdvancedPage() {
        advancedView.isHidden = true
        tabsContentView.addSubview(advancedView)

        advGroupCard.backgroundColor = AppTheme.modeRest
        advGroupCard.layer.cornerRadius = 14
        advGroupCard.layer.borderWidth = 1.0
        advGroupCard.layer.borderColor = AppTheme.border.cgColor
        advGroupCard.clipsToBounds = true
        advancedView.addSubview(advGroupCard)

        func configureColorRow(_ row: AccessoryButton, title: String, swatch: UIView,
                               slash: CAShapeLayer, action: Selector) {
            row.restingColor = .clear
            row.layer.cornerRadius = 0
            row.addTarget(self, action: action, for: .touchUpInside)
            let lbl = UILabel()
            lbl.text = title
            lbl.font = AppTheme.futuraDemi(14)
            lbl.textColor = AppTheme.ink
            lbl.tag = 700
            lbl.isUserInteractionEnabled = false
            row.addSubview(lbl)
            advRowTitles.append(lbl)

            swatch.layer.cornerRadius = 12
            swatch.layer.borderWidth = 1
            swatch.layer.borderColor = AppTheme.border.cgColor
            swatch.clipsToBounds = true
            swatch.isUserInteractionEnabled = false
            slash.strokeColor = UIColor.systemRed.cgColor
            slash.lineWidth = 1.6
            slash.lineCap = .round
            swatch.layer.addSublayer(slash)
            row.addSubview(swatch)

            let chev = UIImageView(image: UIImage(systemName: "chevron.right",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 12.5, weight: .semibold)))
            chev.tintColor = AppTheme.muted
            chev.contentMode = .scaleAspectFit
            chev.tag = 701
            chev.isUserInteractionEnabled = false
            row.addSubview(chev)
            advGroupCard.addSubview(row)
        }

        func configureStepperRow(_ container: UIView, title: String, valueLabel: UILabel,
                                 stepper: ConnectedPillStepper,
                                 onDec: @escaping () -> Void, onInc: @escaping () -> Void) {
            container.backgroundColor = .clear
            let lbl = UILabel()
            lbl.text = title
            lbl.font = AppTheme.futuraDemi(14)
            lbl.textColor = AppTheme.ink
            lbl.tag = 700
            container.addSubview(lbl)
            advRowTitles.append(lbl)

            valueLabel.font = AppTheme.futuraDemi(13)
            valueLabel.textColor = AppTheme.muted
            valueLabel.textAlignment = .right
            container.addSubview(valueLabel)

            stepper.onDecrement = { [weak self] btn in
                self?.onInteraction?(btn, btn.wasPressedByPencil)
                onDec()
            }
            stepper.onIncrement = { [weak self] btn in
                self?.onInteraction?(btn, btn.wasPressedByPencil)
                onInc()
            }
            container.addSubview(stepper)
            advGroupCard.addSubview(container)
        }

        // Exact 8-row order:
        // 1. Hintergrundfarbe, 2. Hintergrund Transparenz,
        // 3. Rahmenfarbe, 4. Rahmen Transparenz,
        // 5. Abgerundete Ecken, 6. Schatten, 7. Rahmen, 8. Rahmenabstand
        configureColorRow(bgColorRow, title: "Hintergrundfarbe", swatch: bgSwatch,
                          slash: bgSlash, action: #selector(pickBackgroundColorTapped))
        configureStepperRow(bgAlphaRowView, title: "Hintergrund Transparenz",
                            valueLabel: bgAlphaValueLabel, stepper: bgAlphaStepper,
                            onDec: { [weak self] in self?.stepBackgroundTransparency(-10) },
                            onInc: { [weak self] in self?.stepBackgroundTransparency(10) })

        configureColorRow(borderColorRow, title: "Rahmenfarbe", swatch: borderSwatch,
                          slash: borderSlash, action: #selector(pickBorderColorTapped))
        configureStepperRow(borderAlphaRowView, title: "Rahmen Transparenz",
                            valueLabel: borderAlphaValueLabel, stepper: borderAlphaStepper,
                            onDec: { [weak self] in self?.stepBorderTransparency(-10) },
                            onInc: { [weak self] in self?.stepBorderTransparency(10) })

        configureStepperRow(radiusRowView, title: "Abgerundete Ecken",
                            valueLabel: radiusValueLabel, stepper: radiusStepper,
                            onDec: { [weak self] in self?.stepRadius(-1) },
                            onInc: { [weak self] in self?.stepRadius(1) })

        shadowRowView.backgroundColor = .clear
        let shadowTitle = UILabel()
        shadowTitle.text = "Schatten"
        shadowTitle.font = AppTheme.futuraDemi(14)
        shadowTitle.textColor = AppTheme.ink
        shadowTitle.tag = 700
        shadowRowView.addSubview(shadowTitle)
        advRowTitles.append(shadowTitle)
        shadowSwitch.onTintColor = AppTheme.selected
        shadowSwitch.addTarget(self, action: #selector(shadowToggled), for: .valueChanged)
        shadowRowView.addSubview(shadowSwitch)
        advGroupCard.addSubview(shadowRowView)

        configureStepperRow(borderWidthRowView, title: "Rahmen",
                            valueLabel: borderWidthValueLabel, stepper: borderWidthStepper,
                            onDec: { [weak self] in self?.stepBorderWidth(-1) },
                            onInc: { [weak self] in self?.stepBorderWidth(1) })

        configureStepperRow(paddingRowView, title: "Rahmenabstand",
                            valueLabel: paddingValueLabel, stepper: paddingStepper,
                            onDec: { [weak self] in self?.stepPadding(-1) },
                            onInc: { [weak self] in self?.stepPadding(1) })

        for _ in 0..<7 {
            let d = UIView()
            d.backgroundColor = AppTheme.border
            d.isUserInteractionEnabled = false
            advGroupCard.addSubview(d)
            advDividers.append(d)
        }

        savePresetButton.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner,
                                                .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        savePresetButton.setLabel("Als Voreinstellung speichern", destructive: false)
        savePresetButton.addTarget(self, action: #selector(addPresetTapped(_:)), for: .touchUpInside)
        advancedView.addSubview(savePresetButton)
    }

    private func presetSlotFrame(index: Int, containerWidth: CGFloat) -> CGRect {
        let cols = 5
        let gap: CGFloat = 10
        let padX: CGFloat = 4
        let availW = max(1, containerWidth - padX * 2)
        let cellSide = min(52, floor((availW - gap * CGFloat(cols - 1)) / CGFloat(cols)))
        let totalRowW = cellSide * CGFloat(cols) + gap * CGFloat(cols - 1)
        let startX = (containerWidth - totalRowW) * 0.5
        let col = index % cols
        let row = index / cols
        return CGRect(x: startX + CGFloat(col) * (cellSide + gap),
                      y: 4 + CGFloat(row) * (cellSide + gap + 2),
                      width: cellSide, height: cellSide)
    }

    private func layoutPresetTiles(for size: CGSize, skipDragging: Bool = false) {
        presetsGridContainer.frame = CGRect(origin: .zero, size: size)
        let presets = TextToolPreferences.shared.boxStylePresets
        for (i, btn) in presetButtons.enumerated() {
            if skipDragging && btn === draggingPresetButton { continue }
            let slot = presetSlotFrame(index: i, containerWidth: size.width)
            btn.bounds = CGRect(origin: .zero, size: slot.size)
            btn.center = CGPoint(x: slot.midX, y: slot.midY)
            btn.viewWithTag(500)?.frame = btn.bounds
            if presetSelectionRings.indices.contains(i), presets.indices.contains(i) {
                let style = presets[i]
                let inset = btn.bounds.insetBy(dx: 3.0, dy: 3.0)
                let t = max(0, min(1, style.cornerRadiusPt / 20.0))
                let smoothT = t * t * 0.45 + t * 0.55
                let maxR = min(inset.width, inset.height) * 0.38
                let baseR: CGFloat = style.isNone
                    ? min(10, inset.width * 0.24)
                    : (style.cornerRadiusPt <= 0.05 ? 0 : smoothT * maxR)
                let ringRect = inset.insetBy(dx: -3.2, dy: -3.2)
                let ringR = baseR > 0 ? baseR + 3.2 : 2.5
                presetSelectionRings[i].path = UIBezierPath(roundedRect: ringRect, cornerRadius: ringR).cgPath
            }
        }
    }

    private func layoutSettingsContent(for size: CGSize) {
        let gw = max(1, size.width - 4)
        let rowH: CGFloat = 50
        removeStylesButton.frame = CGRect(x: 2, y: 6, width: gw, height: rowH)
        settingsDivider.frame = CGRect(x: 2, y: 6 + rowH - 0.5, width: gw, height: 1)
        resetButton.frame = CGRect(x: 2, y: 6 + rowH, width: gw, height: rowH)
        let canRemove = TextToolPreferences.shared.boxStylePresets.count > TextToolPreferences.minBoxStylePresets
        removeStylesButton.isEnabled = canRemove
        removeStylesButton.alpha = canRemove ? 1.0 : 0.42
    }

    private func layoutAdvancedContent(for size: CGSize) {
        advancedView.frame = CGRect(origin: .zero, size: size)
        let rowH: CGFloat = 46
        let totalH = rowH * 8
        advGroupCard.frame = CGRect(x: 0, y: 2, width: size.width, height: totalH)
        let gw = advGroupCard.bounds.width

        let orderedRows: [UIView] = [
            bgColorRow, bgAlphaRowView,
            borderColorRow, borderAlphaRowView,
            radiusRowView, shadowRowView,
            borderWidthRowView, paddingRowView
        ]
        for (i, row) in orderedRows.enumerated() {
            let y = CGFloat(i) * rowH
            row.frame = CGRect(x: 0, y: y, width: gw, height: rowH)
            if i < advDividers.count {
                advDividers[i].frame = CGRect(x: 12, y: y + rowH - 0.5, width: max(1, gw - 24), height: 0.5)
            }
        }

        for (row, swatch, slash) in [
            (bgColorRow, bgSwatch, bgSlash),
            (borderColorRow, borderSwatch, borderSlash)
        ] {
            row.viewWithTag(700)?.frame = CGRect(x: 14, y: 0, width: max(1, gw - 74), height: rowH)
            swatch.frame = CGRect(x: gw - 54, y: (rowH - 24) * 0.5, width: 24, height: 24)
            let p = UIBezierPath()
            p.move(to: CGPoint(x: 4, y: 20))
            p.addLine(to: CGPoint(x: 20, y: 4))
            slash.path = p.cgPath
            row.viewWithTag(701)?.frame = CGRect(x: gw - 24, y: (rowH - 14) * 0.5, width: 14, height: 14)
        }

        for (container, valueLbl, stepper) in [
            (bgAlphaRowView, bgAlphaValueLabel, bgAlphaStepper),
            (borderAlphaRowView, borderAlphaValueLabel, borderAlphaStepper),
            (radiusRowView, radiusValueLabel, radiusStepper),
            (borderWidthRowView, borderWidthValueLabel, borderWidthStepper),
            (paddingRowView, paddingValueLabel, paddingStepper)
        ] {
            let stepperW: CGFloat = 76
            let stepperH: CGFloat = 30
            stepper.frame = CGRect(x: gw - stepperW - 12, y: (rowH - stepperH) * 0.5,
                                   width: stepperW, height: stepperH)
            let valW: CGFloat = 44
            valueLbl.frame = CGRect(x: stepper.frame.minX - valW - 6, y: 0, width: valW, height: rowH)
            container.viewWithTag(700)?.frame = CGRect(x: 14, y: 0,
                                                       width: max(1, valueLbl.frame.minX - 16),
                                                       height: rowH)
        }

        // V93: Explicit 58x34 size for PencilSwitch (sizeThatFits(.zero) returns .zero).
        shadowRowView.viewWithTag(700)?.frame = CGRect(x: 14, y: 0, width: max(1, gw - 84), height: rowH)
        let swSize = CGSize(width: 58, height: 34)
        shadowSwitch.frame = CGRect(x: gw - swSize.width - 12, y: (rowH - swSize.height) * 0.5,
                                    width: swSize.width, height: swSize.height)

        let canSave = TextToolPreferences.shared.boxStylePresets.count < TextToolPreferences.maxBoxStylePresets
        savePresetButton.isHidden = !canSave
        savePresetButton.frame = CGRect(x: 0, y: advGroupCard.frame.maxY + 10, width: size.width, height: 44)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        let h = view.bounds.height
        guard w > 1, h > 1 else { return }

        titleLabel.frame = CGRect(x: 66, y: 15, width: max(1, w - 132), height: 38)
        closeButton.frame = CGRect(x: w - 64, y: 10, width: 50, height: 50)
        backButton.frame = CGRect(x: 14, y: 10, width: 50, height: 50)
        settingsButton.frame = CGRect(x: 14, y: 10, width: 50, height: 50)
        tabsControl.frame = CGRect(x: 14, y: 66, width: max(1, w - 28), height: 32)
        let contentTop: CGFloat = (page == .settings) ? 66 : 110
        pageWindow.frame = CGRect(x: 14, y: contentTop,
                                  width: max(1, w - 28), height: max(1, h - contentTop - 10))

        guard !isTransitioning else { return }
        let pw = pageWindow.bounds.width
        let ph = pageWindow.bounds.height
        for container in [tabsContentView, settingsView] {
            container.bounds = CGRect(origin: .zero, size: CGSize(width: pw, height: ph))
            container.center = CGPoint(x: pw * 0.5, y: ph * 0.5)
        }
        layoutPresetTiles(for: CGSize(width: pw, height: ph), skipDragging: draggingPresetButton != nil)
        layoutSettingsContent(for: CGSize(width: pw, height: ph))
        layoutAdvancedContent(for: CGSize(width: pw, height: ph))
    }

    private func syncAll() {
        let onSettings = (page == .settings)
        titleLabel.text = onSettings ? "Einstellungen" : "Textfeld-Stil"
        settingsButton.isHidden = hideSettingsButton || onSettings
        backButton.isHidden = !onSettings
        tabsControl.isHidden = onSettings
        let showPresets = (tabsControl.selectedSegmentIndex == 0)
        if !isTransitioning {
            tabsContentView.isHidden = onSettings
            settingsView.isHidden = !onSettings
            presetsGridContainer.isHidden = !showPresets
            advancedView.isHidden = showPresets
        }

        let style = formatting.boxStyle
        let presets = TextToolPreferences.shared.boxStylePresets
        for (i, btn) in presetButtons.enumerated() where presets.indices.contains(i) {
            let match = style.matchesVisually(presets[i])
            if presetSelectionRings.indices.contains(i) {
                presetSelectionRings[i].isHidden = !match
                presetSelectionRings[i].strokeColor = AppTheme.penSelection.cgColor
            }
            btn.accessibilityTraits = match ? [.button, .selected] : .button
        }

        // Background color & transparency interdependence
        let hasBgColor = !style.isNone && style.backgroundColorHex != nil
        if hasBgColor, let bg = style.backgroundColorHex {
            bgSwatch.backgroundColor = PenPalette.color(bg).withAlphaComponent(style.effectiveBackgroundAlpha)
            bgSlash.isHidden = true
        } else {
            bgSwatch.backgroundColor = AppTheme.surface
            bgSlash.isHidden = false
        }
        let bgAlphaPct = hasBgColor ? style.backgroundTransparencyPct : 100
        bgAlphaValueLabel.text = "\(bgAlphaPct)%"
        bgAlphaRowView.alpha = hasBgColor ? 1.0 : 0.38
        bgAlphaRowView.isUserInteractionEnabled = hasBgColor
        bgAlphaStepper.minusButton.isEnabled = hasBgColor && bgAlphaPct > 0
        bgAlphaStepper.minusButton.alpha = (hasBgColor && bgAlphaPct > 0) ? 1 : 0.35
        bgAlphaStepper.plusButton.isEnabled = hasBgColor && bgAlphaPct < 100
        bgAlphaStepper.plusButton.alpha = (hasBgColor && bgAlphaPct < 100) ? 1 : 0.35

        // Border color & (transparency / thickness / padding) interdependence
        let hasBorderColor = !style.isNone && style.borderColorHex != nil
        if hasBorderColor, let bc = style.borderColorHex {
            borderSwatch.backgroundColor = PenPalette.color(bc).withAlphaComponent(style.effectiveBorderAlpha)
            borderSlash.isHidden = true
        } else {
            borderSwatch.backgroundColor = AppTheme.surface
            borderSlash.isHidden = false
        }
        let borderAlphaPct = hasBorderColor ? style.borderTransparencyPct : 100
        borderAlphaValueLabel.text = "\(borderAlphaPct)%"
        borderAlphaRowView.alpha = hasBorderColor ? 1.0 : 0.38
        borderAlphaRowView.isUserInteractionEnabled = hasBorderColor
        borderAlphaStepper.minusButton.isEnabled = hasBorderColor && borderAlphaPct > 0
        borderAlphaStepper.minusButton.alpha = (hasBorderColor && borderAlphaPct > 0) ? 1 : 0.35
        borderAlphaStepper.plusButton.isEnabled = hasBorderColor && borderAlphaPct < 100
        borderAlphaStepper.plusButton.alpha = (hasBorderColor && borderAlphaPct < 100) ? 1 : 0.35

        let radInt = Int((style.isNone ? 0 : style.cornerRadiusPt).rounded())
        radiusValueLabel.text = "\(radInt) pt"
        radiusStepper.minusButton.isEnabled = radInt > 0
        radiusStepper.minusButton.alpha = radInt > 0 ? 1 : 0.35
        radiusStepper.plusButton.isEnabled = radInt < 20
        radiusStepper.plusButton.alpha = radInt < 20 ? 1 : 0.35

        shadowSwitch.isOn = !style.isNone && style.hasShadow

        let bwInt = Int((hasBorderColor ? style.borderWidthPt : 0).rounded())
        borderWidthValueLabel.text = "\(bwInt) pt"
        borderWidthRowView.alpha = hasBorderColor ? 1.0 : 0.38
        borderWidthRowView.isUserInteractionEnabled = hasBorderColor
        borderWidthStepper.minusButton.isEnabled = hasBorderColor && bwInt > 0
        borderWidthStepper.minusButton.alpha = (hasBorderColor && bwInt > 0) ? 1 : 0.35
        borderWidthStepper.plusButton.isEnabled = hasBorderColor && bwInt < 20
        borderWidthStepper.plusButton.alpha = (hasBorderColor && bwInt < 20) ? 1 : 0.35

        let padInt = Int(style.paddingPt.rounded())
        paddingValueLabel.text = "\(padInt) pt"
        paddingRowView.alpha = hasBorderColor ? 1.0 : 0.38
        paddingRowView.isUserInteractionEnabled = hasBorderColor
        paddingStepper.minusButton.isEnabled = hasBorderColor && padInt > 0
        paddingStepper.minusButton.alpha = (hasBorderColor && padInt > 0) ? 1 : 0.35
        paddingStepper.plusButton.isEnabled = hasBorderColor && padInt < 20
        paddingStepper.plusButton.alpha = (hasBorderColor && padInt < 20) ? 1 : 0.35

        let canReset = !TextToolPreferences.shared.areBoxStylesDefault || !style.isNone
        resetButton.isEnabled = canReset
        resetButton.alpha = canReset ? 1 : 0.42
        preferredContentSize = desiredSize(for: page, segment: tabsControl.selectedSegmentIndex)
    }

    private func navigate(to next: Page, forward: Bool) {
        guard next != page else { return }
        view.layoutIfNeeded()
        let outgoing = (page == .tabs) ? tabsContentView : settingsView
        let incoming = (next == .tabs) ? tabsContentView : settingsView
        page = next
        let targetSize = desiredSize(for: next, segment: tabsControl.selectedSegmentIndex)
        let contentTop: CGFloat = (next == .settings) ? 66 : 110
        let targetPageSize = CGSize(width: max(1, targetSize.width - 28),
                                    height: max(1, targetSize.height - contentTop - 10))
        if next == .settings {
            layoutSettingsContent(for: targetPageSize)
        } else {
            layoutPresetTiles(for: targetPageSize)
            layoutAdvancedContent(for: targetPageSize)
        }

        isTransitioning = true
        syncAll()
        animateTextPageTransition(
            in: pageWindow,
            outgoing: outgoing,
            incoming: incoming,
            forward: forward,
            targetWindowSize: targetPageSize,
            onBegin: { [weak self] in self?.onBubbleSizeChange?() },
            onComplete: { [weak self] in
                guard let self else { return }
                self.isTransitioning = false
                self.view.setNeedsLayout()
            }
        )
    }

    @objc private func segmentChanged() {
        onInteraction?(tabsControl, false)
        let toAdvanced = (tabsControl.selectedSegmentIndex == 1)
        presetsGridContainer.isHidden = toAdvanced
        advancedView.isHidden = !toAdvanced
        syncAll()
        onBubbleSizeChange?()
        view.setNeedsLayout()
    }

    private func mutateStyle(_ block: (inout TextBoxStyle) -> Void) {
        var st = formatting.boxStyle
        st.isNone = false
        block(&st)
        formatting.boxStyle = st
        onChangeBoxStyle?(st)
        syncAll()
    }

    private func stepBackgroundTransparency(_ delta: Int) {
        guard !formatting.boxStyle.isNone, formatting.boxStyle.backgroundColorHex != nil else { return }
        let next = max(0, min(100, formatting.boxStyle.backgroundTransparencyPct + delta))
        mutateStyle {
            $0.backgroundTransparencyPct = next
            if next >= 100 {
                $0.backgroundColorHex = nil
            }
        }
    }

    private func stepBorderTransparency(_ delta: Int) {
        guard !formatting.boxStyle.isNone, formatting.boxStyle.borderColorHex != nil else { return }
        let next = max(0, min(100, formatting.boxStyle.borderTransparencyPct + delta))
        mutateStyle {
            $0.borderTransparencyPct = next
            if next >= 100 {
                $0.borderColorHex = nil
            }
        }
    }

    private func stepRadius(_ delta: Int) {
        let cur = Int((formatting.boxStyle.isNone ? 0 : formatting.boxStyle.cornerRadiusPt).rounded())
        let next = max(0, min(20, cur + delta))
        mutateStyle { $0.cornerRadiusPt = CGFloat(next) }
    }

    private func stepBorderWidth(_ delta: Int) {
        guard !formatting.boxStyle.isNone, formatting.boxStyle.borderColorHex != nil else { return }
        let cur = Int(formatting.boxStyle.borderWidthPt.rounded())
        let next = max(0, min(20, cur + delta))
        mutateStyle {
            $0.borderWidthPt = CGFloat(next)
            if next <= 0 {
                $0.borderColorHex = nil
            }
        }
    }

    private func stepPadding(_ delta: Int) {
        guard !formatting.boxStyle.isNone, formatting.boxStyle.borderColorHex != nil else { return }
        let cur = Int(formatting.boxStyle.paddingPt.rounded())
        let next = max(0, min(20, cur + delta))
        mutateStyle { $0.paddingPt = CGFloat(next) }
    }

    @objc private func presetTapped(_ sender: AccessoryButton) {
        let presets = TextToolPreferences.shared.boxStylePresets
        guard presets.indices.contains(sender.tag) else { return }
        onInteraction?(sender, sender.wasPressedByPencil)
        formatting.boxStyle = presets[sender.tag]
        onChangeBoxStyle?(presets[sender.tag])
        syncAll()
    }

    @objc private func addPresetTapped(_ sender: AccessoryButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
        var current = formatting.boxStyle
        if current.isNone {
            current = TextBoxStyle(isNone: false, backgroundColorHex: "FFFFFF",
                                   borderColorHex: "C7C7CC", cornerRadiusPt: 10,
                                   hasShadow: false, borderWidthPt: 1.5, paddingPt: 10)
            formatting.boxStyle = current
            onChangeBoxStyle?(current)
        }
        TextToolPreferences.shared.formatting.boxStyle = current
        if TextToolPreferences.shared.addCurrentStyleToPresets() {
            rebuildPresetGrid()
            tabsControl.selectedSegmentIndex = 0
            syncAll()
            onBubbleSizeChange?()
            view.setNeedsLayout()
        }
    }

    /// V187 (#19): Smooth drag-to-reorder presets across slots 1...N (Slot 0 fixed) AND
    /// drag-out-of-window delete matching `PenPaletteViewController` 1:1 (NO long-press delete!).
    private func animatePresetSlotCollapse(collapsedIndex: Int, collapsed: Bool) {
        let w = presetsGridContainer.bounds.width
        UIView.animate(withDuration: 0.18, delay: 0,
                       usingSpringWithDamping: 0.84, initialSpringVelocity: 0.1,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            var visualSlot = 0
            for (i, b) in self.presetButtons.enumerated() {
                if collapsed && i == collapsedIndex { continue }
                let slot = self.presetSlotFrame(index: visualSlot, containerWidth: w)
                b.bounds = CGRect(origin: .zero, size: slot.size)
                b.center = CGPoint(x: slot.midX, y: slot.midY)
                visualSlot += 1
            }
        }
    }

    @objc private func handlePresetDrag(_ gesture: UILongPressGestureRecognizer) {
        guard let btn = gesture.view as? AccessoryButton else { return }
        let loc = gesture.location(in: presetsGridContainer)
        let canDelete = TextToolPreferences.shared.boxStylePresets.count > TextToolPreferences.minBoxStylePresets
        switch gesture.state {
        case .began:
            guard let idx = presetButtons.firstIndex(where: { $0 === btn }), idx > 0 else { return }
            let presets = TextToolPreferences.shared.boxStylePresets
            guard presets.indices.contains(idx) else { return }
            draggingPresetIndex = idx
            draggingPresetButton = btn
            dragOutsidePopover = false
            if btn.wasPressedByPencil, #available(iOS 17.5, *) {
                reorderCanvas.prepare()
            } else {
                reorderFeedback.prepare()
            }
            if let host = view.window {
                let slotSize = btn.bounds.size
                let ghostW = max(40, slotSize.width)
                let ghostH = max(40, slotSize.height)
                let ghost = UIView(frame: CGRect(x: 0, y: 0, width: ghostW, height: ghostH))
                ghost.backgroundColor = .clear
                ghost.layer.cornerRadius = 12
                ghost.layer.shadowColor = UIColor.black.cgColor
                ghost.layer.shadowOpacity = 0.26
                ghost.layer.shadowRadius = 6
                ghost.layer.shadowOffset = CGSize(width: 0, height: 2)
                ghost.center = gesture.location(in: host)

                let swatch = TextBoxStyleSwatchView(frame: ghost.bounds)
                swatch.boxStyle = presets[idx]
                swatch.isUserInteractionEnabled = false
                ghost.addSubview(swatch)
                dragGhostSwatch = swatch

                let trashIcon = UIImageView(frame: CGRect(x: (ghostW - 22) * 0.5,
                                                          y: (ghostH - 22) * 0.5,
                                                          width: 22, height: 22))
                trashIcon.contentMode = .scaleAspectFit
                trashIcon.image = UIImage(named: "B01Delete", in: .module, compatibleWith: nil)?
                    .withRenderingMode(.alwaysOriginal)
                trashIcon.alpha = 0
                trashIcon.isUserInteractionEnabled = false
                ghost.addSubview(trashIcon)
                dragGhostTrashIcon = trashIcon

                host.addSubview(ghost)
                dragGhost = ghost
                btn.alpha = 0
            }
        case .changed:
            guard let fromIdx = draggingPresetIndex, draggingPresetButton === btn else { return }
            var isOutside = false
            if let host = view.window {
                let hostPoint = gesture.location(in: host)
                dragGhost?.center = hostPoint
                let bubbleHost: UIView = view.superview?.superview ?? view
                let popoverRect = bubbleHost.convert(bubbleHost.bounds, to: host)
                isOutside = canDelete && !popoverRect.contains(hostPoint)
            }
            if isOutside != dragOutsidePopover {
                dragOutsidePopover = isOutside
                animatePresetSlotCollapse(collapsedIndex: fromIdx, collapsed: isOutside)
                if let ghost = dragGhost {
                    let targetBG: UIColor = isOutside ? .systemGray3 : .clear
                    let targetTransform = isOutside
                        ? CGAffineTransform(scaleX: 1.24, y: 1.24)
                        : .identity
                    UIView.animate(withDuration: 0.18, delay: 0,
                                   usingSpringWithDamping: 0.78, initialSpringVelocity: 0.2,
                                   options: [.beginFromCurrentState, .allowUserInteraction]) {
                        ghost.backgroundColor = targetBG
                        ghost.transform = targetTransform
                        self.dragGhostSwatch?.alpha = isOutside ? 0 : 1
                        self.dragGhostTrashIcon?.alpha = isOutside ? 1 : 0
                    }
                }
                if btn.wasPressedByPencil, #available(iOS 17.5, *) {
                    reorderCanvas.alignmentOccurred(at: loc)
                    reorderCanvas.prepare()
                } else {
                    reorderFeedback.selectionChanged()
                    reorderFeedback.prepare()
                }
            }
            guard !isOutside else { return }
            let count = presetButtons.count
            var bestIdx = fromIdx
            var bestDist = CGFloat.greatestFiniteMagnitude
            for slotIdx in 1..<count {
                let f = presetSlotFrame(index: slotIdx, containerWidth: presetsGridContainer.bounds.width)
                let d = hypot(loc.x - f.midX, loc.y - f.midY)
                if d < bestDist {
                    bestDist = d
                    bestIdx = slotIdx
                }
            }
            if bestIdx != fromIdx && bestIdx > 0 {
                TextToolPreferences.shared.movePreset(from: fromIdx, to: bestIdx)
                let movedBtn = presetButtons.remove(at: fromIdx)
                presetButtons.insert(movedBtn, at: bestIdx)
                let movedRing = presetSelectionRings.remove(at: fromIdx)
                presetSelectionRings.insert(movedRing, at: bestIdx)
                for (i, b) in presetButtons.enumerated() { b.tag = i }
                draggingPresetIndex = bestIdx
                let slot = presetSlotFrame(index: bestIdx, containerWidth: presetsGridContainer.bounds.width)
                if btn.wasPressedByPencil, #available(iOS 17.5, *) {
                    reorderCanvas.alignmentOccurred(at: CGPoint(x: slot.midX, y: slot.midY))
                    reorderCanvas.prepare()
                } else {
                    reorderFeedback.selectionChanged()
                    reorderFeedback.prepare()
                }
                UIView.animate(withDuration: 0.22, delay: 0,
                               usingSpringWithDamping: 0.82, initialSpringVelocity: 0,
                               options: [.beginFromCurrentState, .allowUserInteraction]) {
                    self.layoutPresetTiles(for: self.presetsGridContainer.bounds.size, skipDragging: true)
                }
            }
        case .ended, .cancelled, .failed:
            guard let idx = draggingPresetIndex, draggingPresetButton === btn else { return }
            let shouldDelete = (gesture.state == .ended) && dragOutsidePopover && canDelete
            let ghost = dragGhost
            dragGhost = nil
            dragGhostSwatch = nil
            dragGhostTrashIcon = nil
            draggingPresetIndex = nil
            draggingPresetButton = nil
            dragOutsidePopover = false

            if shouldDelete {
                if let ghost {
                    UIView.animate(withDuration: 0.16, animations: {
                        ghost.alpha = 0
                        ghost.transform = CGAffineTransform(scaleX: 0.45, y: 0.45)
                    }, completion: { _ in ghost.removeFromSuperview() })
                }
                if TextToolPreferences.shared.removePreset(at: idx) {
                    formatting.boxStyle = TextToolPreferences.shared.formatting.boxStyle
                    onChangeBoxStyle?(formatting.boxStyle)
                    rebuildPresetGrid()
                    syncAll()
                    preferredContentSize = desiredSize(for: page, segment: tabsControl.selectedSegmentIndex)
                    onBubbleSizeChange?()
                    view.setNeedsLayout()
                }
            } else {
                let targetSlot = presetSlotFrame(index: idx, containerWidth: presetsGridContainer.bounds.width)
                btn.bounds = CGRect(origin: .zero, size: targetSlot.size)
                btn.center = CGPoint(x: targetSlot.midX, y: targetSlot.midY)
                if let ghost, let host = view.window {
                    let targetCenter = presetsGridContainer.convert(btn.center, to: host)
                    UIView.animate(withDuration: 0.20, delay: 0,
                                   usingSpringWithDamping: 0.82, initialSpringVelocity: 0,
                                   options: [.beginFromCurrentState, .allowUserInteraction],
                                   animations: {
                        ghost.center = targetCenter
                        ghost.transform = .identity
                        ghost.backgroundColor = .clear
                        ghost.alpha = 0.9
                    }, completion: { _ in
                        ghost.removeFromSuperview()
                        btn.alpha = 1
                        self.layoutPresetTiles(for: self.presetsGridContainer.bounds.size)
                        self.syncAll()
                    })
                } else {
                    ghost?.removeFromSuperview()
                    btn.alpha = 1
                    layoutPresetTiles(for: presetsGridContainer.bounds.size)
                    syncAll()
                }
            }
        default:
            break
        }
    }

    @objc private func settingsTapped() {
        onInteraction?(settingsButton, settingsButton.wasPressedByPencil)
        navigate(to: .settings, forward: true)
    }

    @objc private func backTapped() {
        onInteraction?(backButton, backButton.wasPressedByPencil)
        navigate(to: .tabs, forward: false)
    }

    /// V93: Centered custom color picker for Hintergrundfarbe; selecting a color resets
    /// `backgroundTransparencyPct` from 100% back to 0%; clearing sets `backgroundColorHex = nil`.
    @objc private func pickBackgroundColorTapped() {
        onInteraction?(bgColorRow, bgColorRow.wasPressedByPencil)
        let current = formatting.boxStyle.backgroundColorHex.map { PenPalette.color($0) } ?? .white
        let picker = LassoColorPickerViewController(color: current)
        picker.heading = "Hintergrundfarbe"
        picker.allowsClearColor = true
        picker.onChange = { [weak self] color in
            let hex = PenPalette.hex(color)
            self?.mutateStyle {
                $0.backgroundColorHex = hex
                if $0.backgroundTransparencyPct >= 100 {
                    $0.backgroundTransparencyPct = 0
                }
            }
        }
        picker.onClearColor = { [weak self] in
            self?.mutateStyle {
                $0.backgroundColorHex = nil
            }
        }
        let presenter = view.window?.rootViewController ?? self
        if let existing = presenter.presentedViewController {
            existing.dismiss(animated: false) { presenter.present(picker, animated: true) }
        } else {
            presenter.present(picker, animated: true)
        }
    }

    /// V93: Centered custom color picker for Rahmenfarbe; selecting a color resets
    /// `borderTransparencyPct` from 100% -> 0% and `borderWidthPt` from 0 pt -> 10 pt!
    @objc private func pickBorderColorTapped() {
        onInteraction?(borderColorRow, borderColorRow.wasPressedByPencil)
        let current = formatting.boxStyle.borderColorHex.map { PenPalette.color($0) } ?? .black
        let picker = LassoColorPickerViewController(color: current)
        picker.heading = "Rahmenfarbe"
        picker.allowsClearColor = true
        picker.onChange = { [weak self] color in
            let hex = PenPalette.hex(color)
            self?.mutateStyle {
                $0.borderColorHex = hex
                if $0.borderTransparencyPct >= 100 {
                    $0.borderTransparencyPct = 0
                }
                if $0.borderWidthPt <= 0 {
                    $0.borderWidthPt = 10
                }
            }
        }
        picker.onClearColor = { [weak self] in
            self?.mutateStyle {
                $0.borderColorHex = nil
            }
        }
        let presenter = view.window?.rootViewController ?? self
        if let existing = presenter.presentedViewController {
            existing.dismiss(animated: false) { presenter.present(picker, animated: true) }
        } else {
            presenter.present(picker, animated: true)
        }
    }

    @objc private func shadowToggled() {
        onInteraction?(shadowSwitch, shadowSwitch.wasPressedByPencil)
        let enabled = shadowSwitch.isOn
        mutateStyle { $0.hasShadow = enabled }
    }

    @objc private func resetTapped() {
        onInteraction?(resetButton, resetButton.wasPressedByPencil)
        let alert = UIAlertController(
            title: "Alle Textfeldstile zurücksetzen?",
            message: "Setzt alle Textfeldstile und Voreinstellungen auf die Standardwerte zurück.",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Zurücksetzen", style: .destructive) { [weak self] _ in
            guard let self else { return }
            TextToolPreferences.shared.resetBoxStyles()
            self.formatting.boxStyle = .none
            self.tabsControl.selectedSegmentIndex = 0
            self.rebuildPresetGrid()
            self.onResetBoxStyle?()
            self.navigate(to: .tabs, forward: false)
        })
        present(alert, animated: true)
    }

    @objc private func closeTapped() {
        onInteraction?(closeButton, closeButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
    }
}

// MARK: - 7. Bar 2 Rightmost "..." ("Mehr") Popover (V93 / V105 #24)

enum PageRotationDirection {
    case clockwise90
    case counterClockwise90
    case rotate180
}

/// V234 (#7e): „Mehr“-Fenster für Handschrift-Tabs — gleicher Stil wie das
/// normale Dokument-„Mehr“ (Titel + gruppierte Aktions-Zeilen), aber nur mit
/// den vier Handschrift-Aktionen. Öffnet wie andere Dokumente nach unten aus
/// dem „...“-Knopf (keine Standard-Apple-Auswahl).
final class HandwritingMorePopoverViewController: UIViewController, BubbleHostedPanel {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?
    /// Extrahiert die Glyphen, persistiert die Handschrift und schließt den Tab.
    var onFinish: (() -> Void)?
    var onRename: (() -> Void)?
    /// Prompts confirmation and clears the practice page (undoable).
    var onClearPage: (() -> Void)?
    /// Shows the discard confirmation for the active handwriting tab.
    var onDiscard: (() -> Void)?

    private let titleLabel = UILabel()
    private let finishButton = RoundedActionButton(frame: .zero)
    private let renameButton = RoundedActionButton(frame: .zero)
    private let clearPageButton = RoundedActionButton(frame: .zero)
    private let discardButton = RoundedActionButton(frame: .zero)
    private let divider1 = UIView()
    private let divider2 = UIView()
    private let divider3 = UIView()

    init() {
        super.init(nibName: nil, bundle: nil)
        // Titel (24) + 4 Zeilen à 50 + 3 Trenner + Abstände.
        preferredContentSize = CGSize(width: 300, height: 48 + 4 * 50 + 3 + 14)
    }
    required init?(coder: NSCoder) { fatalError("Use init()") }

    private func makeRowIcon(assetName: String, fallbackSymbol: String, size: CGFloat = 22) -> UIImage? {
        if let raw = UIImage(named: assetName, in: .module, compatibleWith: nil) {
            return UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { _ in
                raw.draw(in: CGRect(x: 0, y: 0, width: size, height: size))
            }.withRenderingMode(.alwaysOriginal)
        }
        return UIImage(systemName: fallbackSymbol,
                       withConfiguration: UIImage.SymbolConfiguration(pointSize: size * 0.72, weight: .medium))?
            .withTintColor(AppTheme.penSelection, renderingMode: .alwaysOriginal)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        titleLabel.text = "Mehr"
        titleLabel.font = AppTheme.futuraDemi(20)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.68
        view.addSubview(titleLabel)

        finishButton.setLabel("Handschrift fertig stellen")
        finishButton.setLeadingIcon(makeRowIcon(assetName: "B01FinishHandwritingGreen", fallbackSymbol: "checkmark.circle"))
        finishButton.usesFullPillCorners = false
        finishButton.customCornerRadius = 18
        finishButton.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        finishButton.showsArrow = false
        finishButton.addTarget(self, action: #selector(finishTapped), for: .touchUpInside)
        view.addSubview(finishButton)

        renameButton.setLabel("Handschrift umbenennen")
        renameButton.setLeadingIcon(makeRowIcon(assetName: "B01RenameHandwritingGreen", fallbackSymbol: "pencil"))
        renameButton.usesFullPillCorners = false
        renameButton.customCornerRadius = 18
        renameButton.layer.maskedCorners = []
        renameButton.showsArrow = false
        renameButton.addTarget(self, action: #selector(renameTapped), for: .touchUpInside)
        view.addSubview(renameButton)

        clearPageButton.setLabel("Seite leeren", destructive: true)
        clearPageButton.setLeadingIcon(makeRowIcon(assetName: "B01ClearPageRed", fallbackSymbol: "xmark.bin"))
        clearPageButton.usesFullPillCorners = false
        clearPageButton.customCornerRadius = 18
        clearPageButton.layer.maskedCorners = []
        clearPageButton.showsArrow = false
        clearPageButton.addTarget(self, action: #selector(clearPageTapped), for: .touchUpInside)
        view.addSubview(clearPageButton)

        discardButton.setLabel("Handschrift verwerfen")
        discardButton.setLeadingIcon(makeRowIcon(assetName: "B01Delete", fallbackSymbol: "trash"))
        discardButton.usesFullPillCorners = false
        discardButton.customCornerRadius = 18
        discardButton.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        discardButton.showsArrow = false
        discardButton.addTarget(self, action: #selector(discardTapped), for: .touchUpInside)
        view.addSubview(discardButton)

        for divider in [divider1, divider2, divider3] {
            divider.backgroundColor = AppTheme.border
            view.addSubview(divider)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        let pad: CGFloat = 12
        let listW = max(60, w - pad * 2)
        // V235 (#3f): Zeilenhöhe 50 pt wie die übrigen Menüs.
        let rowH: CGFloat = 50
        titleLabel.frame = CGRect(x: pad, y: 12, width: listW, height: 24)
        let firstY: CGFloat = 48
        finishButton.setRestingFrame(CGRect(x: pad, y: firstY, width: listW, height: rowH))
        divider1.frame = CGRect(x: pad + 16, y: firstY + rowH, width: max(0, listW - 32), height: 1)
        renameButton.setRestingFrame(CGRect(x: pad, y: firstY + rowH + 1, width: listW, height: rowH))
        divider2.frame = CGRect(x: pad + 16, y: firstY + rowH * 2 + 1, width: max(0, listW - 32), height: 1)
        clearPageButton.setRestingFrame(CGRect(x: pad, y: firstY + rowH * 2 + 2, width: listW, height: rowH))
        divider3.frame = CGRect(x: pad + 16, y: firstY + rowH * 3 + 2, width: max(0, listW - 32), height: 1)
        discardButton.setRestingFrame(CGRect(x: pad, y: firstY + rowH * 3 + 3, width: listW, height: rowH))
    }

    @objc private func finishTapped() {
        onInteraction?(finishButton, finishButton.wasPressedByPencil)
        let cb = onFinish
        onBubbleDismiss?()
        cb?()
    }

    @objc private func renameTapped() {
        onInteraction?(renameButton, renameButton.wasPressedByPencil)
        let cb = onRename
        onBubbleDismiss?()
        cb?()
    }

    @objc private func clearPageTapped() {
        onInteraction?(clearPageButton, clearPageButton.wasPressedByPencil)
        let cb = onClearPage
        onBubbleDismiss?()
        cb?()
    }

    @objc private func discardTapped() {
        onInteraction?(discardButton, discardButton.wasPressedByPencil)
        let cb = onDiscard
        onBubbleDismiss?()
        cb?()
    }
}

final class MorePopoverViewController: UIViewController, BubbleHostedPanel, UITextFieldDelegate {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?
    /// Copies the active page onto the app's page clipboard, closes the menu, and shows "Kopiert".
    var onCopyPage: (() -> Void)?
    /// V105 (#22): Opens "Mehr Vorlagen" to change the active page's template.
    var onChangeTemplate: (() -> Void)?
    /// V108 (#11): Rotates the active page + all its strokes/objects by 90° CW, 90° CCW, or 180° (undoable).
    var onRotatePage: ((PageRotationDirection) -> Void)?
    /// Jumps smoothly to the entered 0-based page index.
    var onGoToPage: ((Int) -> Void)?
    /// Immediately (and undoably) deletes all objects matching the chosen categories on the active page.
    var onDeleteSelectedObjectCategories: ((Set<PageObjectCategory>) -> Void)?
    /// Prompts confirmation and clears all objects on the active page.
    var onClearPage: (() -> Void)?
    /// Moves the active page to trash (same undoable delete as sidebar).
    var onDeletePage: (() -> Void)?
    /// Hides the top navigation bars (along with any open sidebar).
    var onHideTopBars: (() -> Void)?
    /// V203 (#5d): "Seite in neuem Fenster öffnen" — real iPadOS multi-window.
    var onOpenInNewWindow: (() -> Void)?
    /// Prompts adding/editing the active page's outline entry ("Gliederung").
    var onAddToOutline: (() -> Void)?
    /// V109 (#11): Opens the large centered square `"Einstellungen"` modal window.
    var onOpenSettings: (() -> Void)?
    /// Toggles bookmark state of the active page without closing the More popover.
    var onToggleBookmark: (() -> Bool)?

    private enum SubPage {
        case main
        case rotate
        case deleteObjects
    }

    private let currentPageNumber: Int
    private let totalPages: Int
    private let pagePreviewImage: UIImage?
    private let pageAspectRatio: CGFloat
    private let objectCountsByCategory: [PageObjectCategory: Int]
    private let maxAvailableHeight: CGFloat
    private var isPageBookmarked: Bool
    private var currentSubPage: SubPage = .main
    private var isTearingDown = false

    private let titleLabel = UILabel()
    private let backButton = GlassBackButton(frame: .zero)
    private let closeButton = GlassCloseButton(frame: .zero)
    private let selectAllObjectsButton = UIButton(type: .system)
    private let pageClipContainer = UIView()

    // Main subpage (scrollable when needed on smaller viewports)
    private let mainContainer = BubbleScrollView()
    private let pageNumberRow = UIView()
    private let pagePreviewShadowWrap = UIView()
    private let pagePreviewImageView = UIImageView()
    private let pageNumberLabel = UILabel()

    private let mainDivider0 = UIView()
    private let bookmarkButton = RoundedActionButton(frame: .zero)
    private let mainDividerBookmark = UIView()
    private let copyPageButton = RoundedActionButton(frame: .zero)
    private let mainDivider1 = UIView()
    private let rotatePageButton = RoundedActionButton(frame: .zero)
    private let mainDivider2 = UIView()
    private let addToOutlineButton = RoundedActionButton(frame: .zero)
    private let mainDivider3 = UIView()
    private let changeTemplateButton = RoundedActionButton(frame: .zero)
    private let mainDivider4 = UIView()

    // "Gehe zu Seite" non-animated input row
    private let goToPageRow = UIView()
    private let goToPageIconView = UIImageView()
    private let goToPageTitleLabel = UILabel()
    private let goToPageField = UITextField()
    private let mainDivider5 = UIView()
    private let openInNewWindowButton = RoundedActionButton(frame: .zero)

    private let clearSectionLabel = UILabel()
    private let deleteObjectsButton = RoundedActionButton(frame: .zero)
    private let clearDivider1 = UIView()
    private let clearPageButton = RoundedActionButton(frame: .zero)
    private let clearDivider2 = UIView()
    private let trashPageButton = RoundedActionButton(frame: .zero)

    private let settingsSectionLabel = UILabel()
    private let settingsButton = RoundedActionButton(frame: .zero)
    private let settingsDivider = UIView()
    private let hideTopBarsButton = RoundedActionButton(frame: .zero)

    // "Seite drehen" subpage
    private let rotateContainer = UIView()
    private let rotateRightButton = RoundedActionButton(frame: .zero)
    private let rotateDivider1 = UIView()
    private let rotateLeftButton = RoundedActionButton(frame: .zero)
    private let rotateDivider2 = UIView()
    private let rotate180Button = RoundedActionButton(frame: .zero)

    // "Bestimmte Objekte löschen" subpage
    private let deleteObjectsContainer = BubbleScrollView()
    private var categoryRows: [UIView] = []
    private var lastContentLayoutSize: CGSize = .zero
    private var categoryIcons: [UIImageView] = []
    private var categoryLabels: [UILabel] = []
    private var categorySwitches: [PencilSwitch] = []
    private var categoryDividers: [UIView] = []
    private let deleteObjectsActionButton = AccessoryButton(frame: .zero)
    private let noObjectsFoundLabel = UILabel()

    init(height: CGFloat,
         currentPageNumber: Int = 1,
         totalPages: Int = 1,
         pagePreviewImage: UIImage? = nil,
         pageAspectRatio: CGFloat = 1.414,
         isBookmarked: Bool = false,
         objectCountsByCategory: [PageObjectCategory: Int] = [:]) {
        self.currentPageNumber = max(1, currentPageNumber)
        self.totalPages = max(1, totalPages)
        self.maxAvailableHeight = max(260, height)
        self.pagePreviewImage = pagePreviewImage
        self.pageAspectRatio = max(0.35, min(2.6, pageAspectRatio))
        self.isPageBookmarked = isBookmarked
        self.objectCountsByCategory = objectCountsByCategory
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 348, height: targetHeight(for: .main))
    }
    required init?(coder: NSCoder) { fatalError("Use init(height:currentPageNumber:totalPages:pagePreviewImage:pageAspectRatio:isBookmarked:objectCountsByCategory:)") }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isTearingDown = true
        if goToPageField.isFirstResponder {
            goToPageField.resignFirstResponder()
        }
    }

    private var mainContentHeight: CGFloat {
        let rowH: CGFloat = 50
        let pageHeaderH: CGFloat = rowH * 2
        // Top header (100) + 7 rows in Group 1 (350) + section gap (14) + header (22) +
        // 3 rows in Group 2 (150) + section gap (14) + header (22) + 2 rows in Group 3 (100) + bottom pad (16)
        return 4 + pageHeaderH + rowH * 7 + 14 + 22 + rowH * 3 + 14 + 22 + rowH * 2 + 16
    }

    private var deleteObjectsContentHeight: CGFloat {
        let rowH: CGFloat = 46
        // 9 category rows + gap (16) + CTA button (46) + status message space (28) + bottom pad (14)
        return 4 + rowH * CGFloat(PageObjectCategory.allCases.count) + 16 + 46 + 28 + 14
    }

    private func targetHeight(for subPage: SubPage) -> CGFloat {
        switch subPage {
        case .main:
            return min(maxAvailableHeight, 68 + mainContentHeight)
        case .rotate:
            return min(maxAvailableHeight, 240)
        case .deleteObjects:
            return min(maxAvailableHeight, 68 + deleteObjectsContentHeight)
        }
    }

    private func makeRowIcon(assetName: String, fallbackSymbol: String, size: CGFloat = 22) -> UIImage? {
        if let raw = UIImage(named: assetName, in: .module, compatibleWith: nil) {
            return UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { _ in
                raw.draw(in: CGRect(x: 0, y: 0, width: size, height: size))
            }.withRenderingMode(.alwaysOriginal)
        }
        return UIImage(systemName: fallbackSymbol,
                       withConfiguration: UIImage.SymbolConfiguration(pointSize: size * 0.72, weight: .medium))?
            .withTintColor(AppTheme.penSelection, renderingMode: .alwaysOriginal)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        titleLabel.text = "Mehr"
        titleLabel.font = AppTheme.futuraDemi(20)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.68
        view.addSubview(titleLabel)

        backButton.isHidden = true
        backButton.alpha = 0
        backButton.addTarget(self, action: #selector(backTapped), for: .touchUpInside)
        view.addSubview(backButton)

        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        view.addSubview(closeButton)

        selectAllObjectsButton.titleLabel?.font = AppTheme.futuraDemi(13)
        selectAllObjectsButton.setTitle("Alle auswählen", for: .normal)
        selectAllObjectsButton.setTitleColor(AppTheme.penSelection, for: .normal)
        selectAllObjectsButton.contentHorizontalAlignment = .right
        selectAllObjectsButton.isHidden = true
        selectAllObjectsButton.alpha = 0
        selectAllObjectsButton.addTarget(self, action: #selector(toggleSelectAllObjectsTapped), for: .touchUpInside)
        view.addSubview(selectAllObjectsButton)

        pageClipContainer.backgroundColor = .clear
        pageClipContainer.clipsToBounds = true
        view.addSubview(pageClipContainer)

        // --- Main Subpage ---
        mainContainer.backgroundColor = .clear
        mainContainer.showsHorizontalScrollIndicator = false
        mainContainer.alwaysBounceVertical = false
        mainContainer.delaysContentTouches = false
        mainContainer.canCancelContentTouches = true
        pageClipContainer.addSubview(mainContainer)

        pageNumberRow.backgroundColor = AppTheme.modeRest
        pageNumberRow.layer.cornerRadius = 22
        pageNumberRow.layer.cornerCurve = .continuous
        pageNumberRow.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        pageNumberRow.isUserInteractionEnabled = true
        mainContainer.addSubview(pageNumberRow)

        pagePreviewShadowWrap.backgroundColor = .clear
        pagePreviewShadowWrap.layer.shadowColor = UIColor.black.cgColor
        pagePreviewShadowWrap.layer.shadowOpacity = 0.16
        pagePreviewShadowWrap.layer.shadowRadius = 6
        pagePreviewShadowWrap.layer.shadowOffset = CGSize(width: 0, height: 2)
        pagePreviewShadowWrap.isUserInteractionEnabled = false
        pageNumberRow.addSubview(pagePreviewShadowWrap)

        pagePreviewImageView.image = pagePreviewImage
        pagePreviewImageView.backgroundColor = .white
        pagePreviewImageView.contentMode = .scaleToFill
        pagePreviewImageView.layer.cornerRadius = 4.5
        pagePreviewImageView.layer.borderWidth = 0.5
        pagePreviewImageView.layer.borderColor = UIColor.black.withAlphaComponent(0.12).cgColor
        pagePreviewImageView.clipsToBounds = true
        pagePreviewImageView.isUserInteractionEnabled = false
        pagePreviewShadowWrap.addSubview(pagePreviewImageView)

        pageNumberLabel.text = "Seite \(currentPageNumber)"
        pageNumberLabel.font = AppTheme.futuraDemi(16)
        pageNumberLabel.textColor = AppTheme.ink
        pageNumberLabel.textAlignment = .left
        pageNumberRow.addSubview(pageNumberLabel)

        for btn in [bookmarkButton, copyPageButton, rotatePageButton, addToOutlineButton,
                    changeTemplateButton, openInNewWindowButton, deleteObjectsButton,
                    clearPageButton, trashPageButton, hideTopBarsButton, settingsButton,
                    rotateRightButton, rotateLeftButton, rotate180Button] {
            btn.usesFullPillCorners = false
            btn.customCornerRadius = 22
            btn.layer.cornerCurve = .continuous
        }

        // Group 1 (V169 order: Bookmark row directly below page preview header)
        bookmarkButton.layer.maskedCorners = []
        bookmarkButton.addTarget(self, action: #selector(toggleBookmarkTapped), for: .touchUpInside)
        mainContainer.addSubview(bookmarkButton)
        refreshBookmarkRow()

        copyPageButton.setLabel("Seite kopieren")
        copyPageButton.setLeadingIcon(makeRowIcon(assetName: "B01Copy", fallbackSymbol: "doc.on.doc"))
        copyPageButton.layer.maskedCorners = []
        copyPageButton.addTarget(self, action: #selector(copyPageTapped), for: .touchUpInside)
        mainContainer.addSubview(copyPageButton)

        rotatePageButton.setLabel("Seite drehen")
        rotatePageButton.setLeadingIcon(makeRowIcon(assetName: "G13RotatePageGreen", fallbackSymbol: "rotate.right"))
        rotatePageButton.showsArrow = true
        rotatePageButton.arrowTintColor = AppTheme.muted
        rotatePageButton.layer.maskedCorners = []
        rotatePageButton.addTarget(self, action: #selector(openRotateSubpage), for: .touchUpInside)
        mainContainer.addSubview(rotatePageButton)

        addToOutlineButton.setLabel("Seite zur Gliederung hinzufügen")
        addToOutlineButton.setLeadingIcon(makeRowIcon(assetName: "B02AddToOutlineGreen", fallbackSymbol: "list.bullet.indent"))
        addToOutlineButton.layer.maskedCorners = []
        addToOutlineButton.addTarget(self, action: #selector(addToOutlineTapped), for: .touchUpInside)
        mainContainer.addSubview(addToOutlineButton)

        changeTemplateButton.setLabel("Vorlage wechseln")
        changeTemplateButton.setLeadingIcon(makeRowIcon(assetName: "G14ChangeTemplateGreen", fallbackSymbol: "doc.plaintext"))
        changeTemplateButton.layer.maskedCorners = []
        changeTemplateButton.addTarget(self, action: #selector(changeTemplateTapped), for: .touchUpInside)
        mainContainer.addSubview(changeTemplateButton)

        // "Gehe zu Seite": NO button animations!
        goToPageRow.backgroundColor = AppTheme.modeRest
        goToPageRow.isUserInteractionEnabled = true
        let goTap = UITapGestureRecognizer(target: self, action: #selector(goToPageRowTapped))
        goToPageRow.addGestureRecognizer(goTap)
        mainContainer.addSubview(goToPageRow)

        goToPageIconView.image = makeRowIcon(assetName: "B01GoToPageGreen", fallbackSymbol: "arrow.right.doc.on.clipboard")
        goToPageIconView.contentMode = .scaleAspectFit
        goToPageIconView.isUserInteractionEnabled = false
        goToPageRow.addSubview(goToPageIconView)

        goToPageTitleLabel.text = "Gehe zu Seite"
        goToPageTitleLabel.font = AppTheme.futuraDemi(16)
        goToPageTitleLabel.textColor = AppTheme.ink
        goToPageTitleLabel.adjustsFontSizeToFitWidth = true
        goToPageTitleLabel.minimumScaleFactor = 0.8
        goToPageTitleLabel.isUserInteractionEnabled = false
        goToPageRow.addSubview(goToPageTitleLabel)

        goToPageField.delegate = self
        goToPageField.keyboardType = .numberPad
        goToPageField.returnKeyType = .go
        goToPageField.textAlignment = .right
        goToPageField.font = AppTheme.futuraMedium(15)
        goToPageField.textColor = AppTheme.ink
        goToPageField.tintColor = AppTheme.penSelection
        goToPageField.borderStyle = .none
        goToPageField.backgroundColor = .clear
        goToPageField.attributedPlaceholder = NSAttributedString(
            string: "(1-\(totalPages))",
            attributes: [
                .foregroundColor: UIColor.tertiaryLabel,
                .font: AppTheme.futuraMedium(14.5)
            ]
        )
        let kbBar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 42))
        kbBar.items = [
            UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil),
            UIBarButtonItem(title: "Fertig", style: .done, target: self, action: #selector(goToPageDoneTapped))
        ]
        goToPageField.inputAccessoryView = kbBar
        goToPageRow.addSubview(goToPageField)

        openInNewWindowButton.setLabel("Seite in neuem Fenster öffnen")
        openInNewWindowButton.setLeadingIcon(makeRowIcon(assetName: "B01OpenInNewWindowGreen", fallbackSymbol: "rectangle.badge.plus"))
        openInNewWindowButton.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        openInNewWindowButton.addTarget(self, action: #selector(openInNewWindowTapped),
                                        for: .touchUpInside) // V203 (#5d)
        mainContainer.addSubview(openInNewWindowButton)

        // Category: Seite leeren oder löschen
        clearSectionLabel.text = "Seite leeren oder löschen"
        clearSectionLabel.font = AppTheme.futuraDemi(13)
        clearSectionLabel.textColor = AppTheme.muted
        mainContainer.addSubview(clearSectionLabel)

        deleteObjectsButton.setLabel("Bestimmte Objekte löschen")
        deleteObjectsButton.setLeadingIcon(makeRowIcon(assetName: "B01DeleteObjectsGreen", fallbackSymbol: "eraser"))
        deleteObjectsButton.showsArrow = true
        deleteObjectsButton.arrowTintColor = AppTheme.muted
        deleteObjectsButton.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        deleteObjectsButton.addTarget(self, action: #selector(openDeleteObjectsSubpage), for: .touchUpInside)
        mainContainer.addSubview(deleteObjectsButton)

        clearPageButton.setLabel("Seite leeren", destructive: true)
        clearPageButton.setLeadingIcon(makeRowIcon(assetName: "B01ClearPageRed", fallbackSymbol: "xmark.bin"))
        clearPageButton.layer.maskedCorners = []
        clearPageButton.addTarget(self, action: #selector(clearPageTapped), for: .touchUpInside)
        mainContainer.addSubview(clearPageButton)

        let canDeletePage = totalPages > 1
        trashPageButton.setLabel("Seite in den Papierkorb legen", destructive: true)
        trashPageButton.setLeadingIcon(makeRowIcon(assetName: "B01Delete", fallbackSymbol: "trash"))
        trashPageButton.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        trashPageButton.isEnabled = canDeletePage
        trashPageButton.alpha = canDeletePage ? 1.0 : 0.42
        trashPageButton.addTarget(self, action: #selector(deletePageTapped), for: .touchUpInside)
        mainContainer.addSubview(trashPageButton)

        // Category: Einstellungen
        settingsSectionLabel.text = "Einstellungen"
        settingsSectionLabel.font = AppTheme.futuraDemi(13)
        settingsSectionLabel.textColor = AppTheme.muted
        mainContainer.addSubview(settingsSectionLabel)

        hideTopBarsButton.setLabel("Obere Leisten ausblenden")
        hideTopBarsButton.setLeadingIcon(makeRowIcon(assetName: "G17CollapseGreen", fallbackSymbol: "arrow.up.left.and.arrow.down.right"))
        hideTopBarsButton.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        hideTopBarsButton.addTarget(self, action: #selector(hideTopBarsTapped), for: .touchUpInside)
        // V203 (#5d): target added above (`openInNewWindowTapped`)
        mainContainer.addSubview(hideTopBarsButton)

        settingsButton.setLabel("Einstellungen")
        settingsButton.setLeadingIcon(makeRowIcon(assetName: "G15SettingsGreen", fallbackSymbol: "gearshape"))
        settingsButton.showsArrow = true
        settingsButton.arrowTintColor = AppTheme.muted
        settingsButton.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        settingsButton.addTarget(self, action: #selector(openSettingsTapped), for: .touchUpInside)
        mainContainer.addSubview(settingsButton)

        for div in [mainDivider0, mainDividerBookmark, mainDivider1, mainDivider2, mainDivider3, mainDivider4, mainDivider5,
                    clearDivider1, clearDivider2, settingsDivider, rotateDivider1, rotateDivider2] {
            div.backgroundColor = AppTheme.border
            div.isUserInteractionEnabled = false
        }
        for div in [mainDivider0, mainDividerBookmark, mainDivider1, mainDivider2, mainDivider3, mainDivider4, mainDivider5,
                    clearDivider1, clearDivider2, settingsDivider] {
            mainContainer.addSubview(div)
        }

        // --- "Seite drehen" Subpage ---
        rotateContainer.backgroundColor = .clear
        rotateContainer.isHidden = true
        pageClipContainer.addSubview(rotateContainer)

        rotateRightButton.setLabel("90° nach rechts drehen")
        rotateRightButton.setLeadingIcon(makeRowIcon(assetName: "G13RotateRightGreen", fallbackSymbol: "rotate.right"))
        rotateRightButton.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        rotateRightButton.addTarget(self, action: #selector(rotateRightTapped), for: .touchUpInside)
        rotateContainer.addSubview(rotateRightButton)

        rotateLeftButton.setLabel("90° nach links drehen")
        rotateLeftButton.setLeadingIcon(makeRowIcon(assetName: "G13RotateLeftGreen", fallbackSymbol: "rotate.left"))
        rotateLeftButton.layer.maskedCorners = []
        rotateLeftButton.addTarget(self, action: #selector(rotateLeftTapped), for: .touchUpInside)
        rotateContainer.addSubview(rotateLeftButton)

        rotate180Button.setLabel("Um 180° drehen")
        rotate180Button.setLeadingIcon(makeRowIcon(assetName: "G13Rotate180Green", fallbackSymbol: "arrow.triangle.2.circlepath"))
        rotate180Button.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        rotate180Button.addTarget(self, action: #selector(rotate180Tapped), for: .touchUpInside)
        rotateContainer.addSubview(rotate180Button)

        rotateContainer.addSubview(rotateDivider1)
        rotateContainer.addSubview(rotateDivider2)

        // --- "Bestimmte Objekte löschen" Subpage ---
        deleteObjectsContainer.backgroundColor = .clear
        deleteObjectsContainer.isHidden = true
        deleteObjectsContainer.showsHorizontalScrollIndicator = false
        deleteObjectsContainer.alwaysBounceVertical = false
        deleteObjectsContainer.delaysContentTouches = false
        deleteObjectsContainer.canCancelContentTouches = true
        pageClipContainer.addSubview(deleteObjectsContainer)

        let cats = PageObjectCategory.allCases
        for (i, cat) in cats.enumerated() {
            let row = UIView()
            row.backgroundColor = AppTheme.modeRest
            row.layer.cornerRadius = 22
            row.layer.cornerCurve = .continuous
            if i == 0 {
                row.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            } else if i + 1 == cats.count {
                row.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            } else {
                row.layer.maskedCorners = []
            }
            deleteObjectsContainer.addSubview(row)
            categoryRows.append(row)

            let iconView = UIImageView()
            let (assetName, fallbackSym) = categoryIconSpec(for: cat)
            iconView.image = makeRowIcon(assetName: assetName, fallbackSymbol: fallbackSym, size: 22)
            iconView.contentMode = .scaleAspectFit
            iconView.isUserInteractionEnabled = false
            row.addSubview(iconView)
            categoryIcons.append(iconView)

            let lbl = UILabel()
            lbl.text = cat.title
            lbl.font = AppTheme.futuraDemi(15.5)
            lbl.textColor = AppTheme.ink
            row.addSubview(lbl)
            categoryLabels.append(lbl)

            let sw = PencilSwitch(frame: CGRect(x: 0, y: 0, width: 58, height: 34))
            sw.isOn = false
            sw.tag = i
            sw.onTintColor = AppTheme.penSelection
            sw.addTarget(self, action: #selector(categorySwitchChanged), for: .valueChanged)
            row.addSubview(sw)
            categorySwitches.append(sw)

            if i + 1 < cats.count {
                let div = UIView()
                div.backgroundColor = AppTheme.border
                div.isUserInteractionEnabled = false
                deleteObjectsContainer.addSubview(div)
                categoryDividers.append(div)
            }
        }

        deleteObjectsActionButton.animatePressScale = true
        deleteObjectsActionButton.titleLabel?.font = AppTheme.futuraDemi(15.5)
        deleteObjectsActionButton.layer.cornerRadius = 22
        deleteObjectsActionButton.layer.cornerCurve = .continuous
        deleteObjectsActionButton.addTarget(self, action: #selector(confirmDeleteObjectsTapped), for: .touchUpInside)
        deleteObjectsContainer.addSubview(deleteObjectsActionButton)

        noObjectsFoundLabel.text = "Keine Objekte gefunden"
        noObjectsFoundLabel.font = AppTheme.futuraMedium(13)
        noObjectsFoundLabel.textColor = AppTheme.muted
        noObjectsFoundLabel.textAlignment = .center
        noObjectsFoundLabel.isHidden = true
        deleteObjectsContainer.addSubview(noObjectsFoundLabel)

        refreshDeleteObjectsUI()
    }

    private func container(for subPage: SubPage) -> UIView {
        switch subPage {
        case .main: return mainContainer
        case .rotate: return rotateContainer
        case .deleteObjects: return deleteObjectsContainer
        }
    }

    private func headerTitle(for subPage: SubPage) -> String {
        switch subPage {
        case .main: return "Mehr"
        case .rotate: return "Seite drehen"
        case .deleteObjects: return "Bestimmte Objekte löschen"
        }
    }

    private func navigate(to target: SubPage, forward: Bool) {
        guard target != currentSubPage else { return }
        if goToPageField.isFirstResponder {
            goToPageField.resignFirstResponder()
        }
        let outgoing = container(for: currentSubPage)
        let incoming = container(for: target)
        currentSubPage = target
        if target == .deleteObjects {
            for sw in categorySwitches { sw.isOn = false }
            refreshDeleteObjectsUI()
            deleteObjectsContainer.contentOffset = .zero
        }
        let width = max(1, pageClipContainer.bounds.width)
        let offset = forward ? width : -width

        incoming.isHidden = false
        incoming.alpha = 0
        incoming.transform = CGAffineTransform(translationX: offset, y: 0)
        let showBack = (target != .main)
        let showSelectAll = (target == .deleteObjects)
        if showBack { backButton.isHidden = false }
        if showSelectAll { selectAllObjectsButton.isHidden = false }
        else { closeButton.isHidden = false }
        titleLabel.text = headerTitle(for: target)
        titleLabel.font = target == .deleteObjects ? AppTheme.futuraDemi(15.5) : AppTheme.futuraDemi(20)

        preferredContentSize = CGSize(width: 348, height: targetHeight(for: target))
        onBubbleSizeChange?()

        UIView.animate(
            withDuration: 0.28,
            delay: 0,
            usingSpringWithDamping: 0.90,
            initialSpringVelocity: 0.12,
            options: [.beginFromCurrentState, .allowUserInteraction]
        ) {
            outgoing.transform = CGAffineTransform(translationX: -offset * 0.45, y: 0)
            outgoing.alpha = 0
            incoming.transform = .identity
            incoming.alpha = 1
            self.backButton.alpha = showBack ? 1 : 0
            self.selectAllObjectsButton.alpha = showSelectAll ? 1 : 0
            self.closeButton.alpha = showSelectAll ? 0 : 1
        } completion: { _ in
            outgoing.isHidden = true
            outgoing.transform = .identity
            outgoing.alpha = 1
            if !showBack { self.backButton.isHidden = true }
            if !showSelectAll { self.selectAllObjectsButton.isHidden = true }
            else { self.closeButton.isHidden = true }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        let h = view.bounds.height
        guard w > 1, h > 1 else { return }

        backButton.frame = CGRect(x: 14, y: 10, width: 50, height: 50)
        if currentSubPage == .deleteObjects {
            selectAllObjectsButton.frame = CGRect(x: w - 122, y: 16, width: 110, height: 38)
            titleLabel.frame = CGRect(x: 64, y: 15, width: max(60, w - 188), height: 38)
        } else {
            titleLabel.frame = CGRect(x: 68, y: 15, width: max(1, w - 136), height: 38)
        }
        closeButton.frame = CGRect(x: w - 64, y: 10, width: 50, height: 50)

        let clipY: CGFloat = 68
        let clipFrame = CGRect(x: 0, y: clipY, width: w, height: max(1, h - clipY))
        if pageClipContainer.frame != clipFrame {
            pageClipContainer.frame = clipFrame
        }
        let targetCenter = CGPoint(x: clipFrame.width * 0.5, y: clipFrame.height * 0.5)
        for sub in [mainContainer, rotateContainer, deleteObjectsContainer] as [UIView] {
            if sub.bounds.size != clipFrame.size {
                let preservedOrigin = (sub as? UIScrollView)?.contentOffset ?? .zero
                sub.bounds = CGRect(origin: preservedOrigin, size: clipFrame.size)
            }
            if sub.center != targetCenter {
                sub.center = targetCenter
            }
        }

        // V175: Never re-apply scroll contentSize / resting button frames during active
        // UIScrollView deceleration/panning when the container dimensions have not changed!
        guard lastContentLayoutSize != clipFrame.size else { return }
        lastContentLayoutSize = clipFrame.size

        let rowH: CGFloat = 50
        let pageHeaderH: CGFloat = rowH * 2
        let listW = max(120, w - 24)
        let topY: CGFloat = 4

        // Main subpage layout
        pageNumberRow.frame = CGRect(x: 12, y: topY, width: listW, height: pageHeaderH)
        let previewSlot = CGRect(x: 16, y: 10, width: 66, height: pageHeaderH - 20)
        let fitW: CGFloat
        let fitH: CGFloat
        if previewSlot.width * pageAspectRatio <= previewSlot.height {
            fitW = previewSlot.width
            fitH = round(fitW * pageAspectRatio)
        } else {
            fitH = previewSlot.height
            fitW = round(fitH / pageAspectRatio)
        }
        pagePreviewShadowWrap.frame = CGRect(
            x: round(previewSlot.midX - fitW * 0.5),
            y: round(previewSlot.midY - fitH * 0.5),
            width: fitW,
            height: fitH)
        pagePreviewImageView.frame = pagePreviewShadowWrap.bounds
        pagePreviewShadowWrap.layer.shadowPath = UIBezierPath(
            roundedRect: pagePreviewShadowWrap.bounds, cornerRadius: 4.5).cgPath

        let labelX = previewSlot.maxX + 14
        pageNumberLabel.frame = CGRect(
            x: labelX,
            y: 0,
            width: max(60, listW - labelX - 16),
            height: pageHeaderH)

        let g1Start = topY + pageHeaderH
        mainDivider0.frame = CGRect(x: 12, y: g1Start - 0.5, width: listW, height: 1)
        bookmarkButton.setRestingFrame(CGRect(x: 12, y: g1Start, width: listW, height: rowH))
        mainDividerBookmark.frame = CGRect(x: 12, y: g1Start + rowH - 0.5, width: listW, height: 1)
        copyPageButton.setRestingFrame(CGRect(x: 12, y: g1Start + rowH, width: listW, height: rowH))
        mainDivider1.frame = CGRect(x: 12, y: g1Start + rowH * 2 - 0.5, width: listW, height: 1)
        rotatePageButton.setRestingFrame(CGRect(x: 12, y: g1Start + rowH * 2, width: listW, height: rowH))
        mainDivider2.frame = CGRect(x: 12, y: g1Start + rowH * 3 - 0.5, width: listW, height: 1)
        addToOutlineButton.setRestingFrame(CGRect(x: 12, y: g1Start + rowH * 3, width: listW, height: rowH))
        mainDivider3.frame = CGRect(x: 12, y: g1Start + rowH * 4 - 0.5, width: listW, height: 1)
        changeTemplateButton.setRestingFrame(CGRect(x: 12, y: g1Start + rowH * 4, width: listW, height: rowH))
        mainDivider4.frame = CGRect(x: 12, y: g1Start + rowH * 5 - 0.5, width: listW, height: 1)

        goToPageRow.frame = CGRect(x: 12, y: g1Start + rowH * 5, width: listW, height: rowH)
        goToPageIconView.frame = CGRect(x: 16, y: round((rowH - 22) * 0.5), width: 22, height: 22)
        let fieldW: CGFloat = 92
        goToPageField.frame = CGRect(x: listW - fieldW - 17, y: 0, width: fieldW, height: rowH)
        goToPageTitleLabel.frame = CGRect(x: 50, y: 0, width: max(60, goToPageField.frame.minX - 56), height: rowH)

        mainDivider5.frame = CGRect(x: 12, y: g1Start + rowH * 6 - 0.5, width: listW, height: 1)
        openInNewWindowButton.setRestingFrame(CGRect(x: 12, y: g1Start + rowH * 6, width: listW, height: rowH))

        let clearHeaderY = g1Start + rowH * 7 + 14
        clearSectionLabel.frame = CGRect(x: 18, y: clearHeaderY, width: listW - 12, height: 18)
        let g2Start = clearHeaderY + 22
        deleteObjectsButton.setRestingFrame(CGRect(x: 12, y: g2Start, width: listW, height: rowH))
        clearDivider1.frame = CGRect(x: 12, y: g2Start + rowH - 0.5, width: listW, height: 1)
        clearPageButton.setRestingFrame(CGRect(x: 12, y: g2Start + rowH, width: listW, height: rowH))
        clearDivider2.frame = CGRect(x: 12, y: g2Start + rowH * 2 - 0.5, width: listW, height: 1)
        trashPageButton.setRestingFrame(CGRect(x: 12, y: g2Start + rowH * 2, width: listW, height: rowH))

        let settingsHeaderY = g2Start + rowH * 3 + 14
        settingsSectionLabel.frame = CGRect(x: 18, y: settingsHeaderY, width: listW - 12, height: 18)
        let g3Start = settingsHeaderY + 22
        hideTopBarsButton.setRestingFrame(CGRect(x: 12, y: g3Start, width: listW, height: rowH))
        settingsDivider.frame = CGRect(x: 12, y: g3Start + rowH - 0.5, width: listW, height: 1)
        settingsButton.setRestingFrame(CGRect(x: 12, y: g3Start + rowH, width: listW, height: rowH))

        let mainTotalH = g3Start + rowH * 2 + 16
        mainContainer.contentSize = CGSize(width: w, height: mainTotalH)
        mainContainer.isScrollEnabled = mainTotalH > clipFrame.height + 1

        // Rotate subpage rows
        rotateRightButton.setRestingFrame(CGRect(x: 12, y: topY, width: listW, height: rowH))
        rotateDivider1.frame = CGRect(x: 12, y: topY + rowH - 0.5, width: listW, height: 1)
        rotateLeftButton.setRestingFrame(CGRect(x: 12, y: topY + rowH, width: listW, height: rowH))
        rotateDivider2.frame = CGRect(x: 12, y: topY + rowH * 2 - 0.5, width: listW, height: 1)
        rotate180Button.setRestingFrame(CGRect(x: 12, y: topY + rowH * 2, width: listW, height: rowH))

        // Delete objects subpage rows
        let objRowH: CGFloat = 46
        for (i, row) in categoryRows.enumerated() {
            let y = topY + CGFloat(i) * objRowH
            row.frame = CGRect(x: 12, y: y, width: listW, height: objRowH)
            categoryIcons[i].frame = CGRect(x: 16, y: round((objRowH - 22) * 0.5), width: 22, height: 22)
            let sw = categorySwitches[i]
            sw.frame = CGRect(
                x: listW - 58 - 14,
                y: round((objRowH - 34) * 0.5),
                width: 58,
                height: 34)
            categoryLabels[i].frame = CGRect(x: 50, y: 0, width: max(60, sw.frame.minX - 58), height: objRowH)
            if i < categoryDividers.count {
                categoryDividers[i].frame = CGRect(x: 12, y: y + objRowH - 0.5, width: listW, height: 1)
            }
        }
        let ctaY = topY + CGFloat(categoryRows.count) * objRowH + 16
        deleteObjectsActionButton.setRestingFrame(CGRect(x: 12, y: ctaY, width: listW, height: 46))
        noObjectsFoundLabel.frame = CGRect(x: 12, y: ctaY + 52, width: listW, height: 20)
        let delTotalH = ctaY + 46 + 28 + 14
        deleteObjectsContainer.contentSize = CGSize(width: w, height: delTotalH)
        deleteObjectsContainer.isScrollEnabled = delTotalH > clipFrame.height + 1
    }

    // MARK: - Actions

    @objc private func copyPageTapped() {
        onInteraction?(copyPageButton, copyPageButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onCopyPage?()
    }

    @objc private func addToOutlineTapped() {
        onInteraction?(addToOutlineButton, addToOutlineButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onAddToOutline?()
    }

    @objc private func changeTemplateTapped() {
        onInteraction?(changeTemplateButton, changeTemplateButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onChangeTemplate?()
    }

    @objc private func openRotateSubpage() {
        onInteraction?(rotatePageButton, rotatePageButton.wasPressedByPencil)
        navigate(to: .rotate, forward: true)
    }

    @objc private func openDeleteObjectsSubpage() {
        onInteraction?(deleteObjectsButton, deleteObjectsButton.wasPressedByPencil)
        navigate(to: .deleteObjects, forward: true)
    }

    @objc private func clearPageTapped() {
        onInteraction?(clearPageButton, clearPageButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onClearPage?()
    }

    @objc private func deletePageTapped() {
        guard totalPages > 1 else { return }
        onInteraction?(trashPageButton, trashPageButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onDeletePage?()
    }

    @objc private func openSettingsTapped() {
        onInteraction?(settingsButton, settingsButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onOpenSettings?()
    }

    @objc private func backTapped() {
        onInteraction?(backButton, backButton.wasPressedByPencil)
        navigate(to: .main, forward: false)
    }

    @objc private func rotateRightTapped() {
        onInteraction?(rotateRightButton, rotateRightButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onRotatePage?(.clockwise90)
    }

    @objc private func rotateLeftTapped() {
        onInteraction?(rotateLeftButton, rotateLeftButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onRotatePage?(.counterClockwise90)
    }

    @objc private func rotate180Tapped() {
        onInteraction?(rotate180Button, rotate180Button.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onRotatePage?(.rotate180)
    }

    private func categoryIconSpec(for category: PageObjectCategory) -> (String, String) {
        switch category {
        case .pen: return ("BWPenColor", "pencil.tip")
        case .highlighter: return ("BWHighlighterColor", "highlighter")
        case .crayon: return ("BWPencilColor", "pencil")
        case .tape: return ("BWTapeColor", "bandage")
        case .shapes: return ("BWFormsToolColor", "square.on.circle")
        case .text: return ("BWTextColor", "textformat")
        case .images: return ("BWImagesColor", "photo")
        case .notes: return ("BWNoteColor", "note.text")
        case .tables: return ("B01TableColor", "tablecells")
        }
    }

    private func refreshBookmarkRow() {
        let title = isPageBookmarked ? "Lesezeichen entfernen" : "Lesezeichen hinzufügen"
        let iconName = isPageBookmarked ? "B01BookmarkDeleteRed" : "B01BookmarkGreen"
        let fallback = isPageBookmarked ? "bookmark.slash.fill" : "bookmark.fill"
        bookmarkButton.setLabel(title, destructive: isPageBookmarked)
        bookmarkButton.setLeadingIcon(makeRowIcon(assetName: iconName, fallbackSymbol: fallback, size: 22))
    }

    @objc private func toggleBookmarkTapped() {
        onInteraction?(bookmarkButton, bookmarkButton.wasPressedByPencil)
        if let updated = onToggleBookmark?() {
            isPageBookmarked = updated
        } else {
            isPageBookmarked.toggle()
        }
        refreshBookmarkRow()
    }

    @objc private func goToPageRowTapped() {
        goToPageField.becomeFirstResponder()
    }

    @objc private func goToPageDoneTapped() {
        goToPageField.resignFirstResponder()
    }

    func textField(_ textField: UITextField,
                   shouldChangeCharactersIn range: NSRange,
                   replacementString string: String) -> Bool {
        if string.isEmpty { return true }
        guard string.unicodeScalars.allSatisfy({ CharacterSet.decimalDigits.contains($0) }) else {
            return false
        }
        let current = textField.text ?? ""
        return current.count - range.length + string.count <= 5
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    func textFieldDidEndEditing(_ textField: UITextField) {
        let raw = (textField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        guard let pageNumber = Int(raw), pageNumber >= 1, pageNumber <= totalPages else {
            textField.text = ""
            return
        }
        if !isTearingDown {
            PopoverChrome.dismiss(self)
            onGoToPage?(pageNumber - 1)
        }
    }

    private var selectedObjectCategories: Set<PageObjectCategory> {
        let cats = PageObjectCategory.allCases
        var selected = Set<PageObjectCategory>()
        for (i, sw) in categorySwitches.enumerated() where sw.isOn && cats.indices.contains(i) {
            selected.insert(cats[i])
        }
        return selected
    }

    private func refreshDeleteObjectsUI() {
        let selected = selectedObjectCategories
        let allSelected = selected.count == PageObjectCategory.allCases.count
        selectAllObjectsButton.setTitle(allSelected ? "Alle abwählen" : "Alle auswählen", for: .normal)

        let matchedCount = selected.reduce(0) { $0 + (objectCountsByCategory[$1] ?? 0) }
        if !selected.isEmpty && matchedCount > 0 {
            deleteObjectsActionButton.isEnabled = true
            deleteObjectsActionButton.restingColor = AppTheme.penSelection
            deleteObjectsActionButton.hoverSurfaceColor = AppTheme.penSelection.withAlphaComponent(0.88)
            deleteObjectsActionButton.pressedSurfaceColor = AppTheme.penSelection.withAlphaComponent(0.76)
            deleteObjectsActionButton.setTitleColor(.white, for: .normal)
            let label = matchedCount == 1 ? "1 Seitenobjekt löschen" : "\(matchedCount) Seitenobjekte löschen"
            deleteObjectsActionButton.setTitle(label, for: .normal)
            noObjectsFoundLabel.isHidden = true
        } else {
            deleteObjectsActionButton.isEnabled = false
            deleteObjectsActionButton.restingColor = AppTheme.modeRest
            deleteObjectsActionButton.hoverSurfaceColor = AppTheme.modeRest
            deleteObjectsActionButton.pressedSurfaceColor = AppTheme.modeRest
            deleteObjectsActionButton.setTitleColor(AppTheme.muted, for: .normal)
            deleteObjectsActionButton.setTitle("Seitenobjekte löschen", for: .normal)
            noObjectsFoundLabel.isHidden = selected.isEmpty
        }
    }

    @objc private func categorySwitchChanged() {
        refreshDeleteObjectsUI()
    }

    @objc private func toggleSelectAllObjectsTapped() {
        onInteraction?(selectAllObjectsButton, false)
        let allOn = categorySwitches.allSatisfy(\.isOn)
        let next = !allOn
        for sw in categorySwitches {
            sw.isOn = next
        }
        refreshDeleteObjectsUI()
    }

    @objc private func confirmDeleteObjectsTapped() {
        let selected = selectedObjectCategories
        let matchedCount = selected.reduce(0) { $0 + (objectCountsByCategory[$1] ?? 0) }
        guard !selected.isEmpty, matchedCount > 0 else { return }
        onInteraction?(deleteObjectsActionButton, deleteObjectsActionButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onDeleteSelectedObjectCategories?(selected)
    }

    @objc private func closeTapped() {
        onInteraction?(closeButton, closeButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
    }

    // V203 (#5d): real iPadOS multi-window — a new, smaller app window opens the page.
    @objc private func openInNewWindowTapped() {
        onInteraction?(openInNewWindowButton, openInNewWindowButton.wasPressedByPencil)
        let cb = onOpenInNewWindow
        onBubbleDismiss?()
        cb?()
    }

    @objc private func hideTopBarsTapped() {
        onInteraction?(hideTopBarsButton, hideTopBarsButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onHideTopBars?()
    }
}

// MARK: - 7b. Sidebar Page Card Chevron Speech-Bubble Menu (V169 #13)

final class SidebarPageMenuPopoverViewController: UIViewController, BubbleHostedPanel {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?

    var onPasteAbove: (() -> Void)?
    var onPasteBelow: (() -> Void)?
    var onCopyPage: (() -> Void)?
    var onDuplicatePage: (() -> Void)?
    var onRotateRight: (() -> Void)?
    var onMovePage: (() -> Void)?
    var onAddToOutline: (() -> Void)?
    var onExportPage: (() -> Void)?
    var onClearPage: (() -> Void)?
    var onTrashPage: (() -> Void)?

    // V228 (#4b): kein `let` mehr — die Zwischenablage wird erst asynchron
    // (im Hintergrund) geprüft; die Paste-Zeilen starten deaktiviert und
    // werden per `setPasteEnabled` nachträglich scharf geschaltet.
    private var canPastePage: Bool
    private let canDeletePage: Bool
    private let maxAvailableHeight: CGFloat

    private let scrollView = BubbleScrollView()
    private var rowButtons: [RoundedActionButton] = []
    private var dividers: [UIView] = []
    private var groupRanges: [Range<Int>] = []

    init(canPastePage: Bool, canDeletePage: Bool, maxAvailableHeight: CGFloat = 620) {
        self.canPastePage = canPastePage
        self.canDeletePage = canDeletePage
        self.maxAvailableHeight = max(240, maxAvailableHeight)
        super.init(nibName: nil, bundle: nil)
        let rowH: CGFloat = 46
        // 11 rows (506) + 2 group gaps (20) + top/bottom padding (24) = 550 pt
        let idealH = rowH * 11 + 20 + 24
        preferredContentSize = CGSize(width: 286, height: min(self.maxAvailableHeight, idealH))
    }

    required init?(coder: NSCoder) { fatalError("Use init(canPastePage:canDeletePage:maxAvailableHeight:)") }

    /// V228 (#4b): Paste-Zeilen nachträglich aktivieren/deaktivieren, sobald
    /// die Hintergrund-Prüfung der Zwischenablage abgeschlossen ist. Vorher
    /// wurde beim Öffnen synchron auf dem Main-Thread geprüft — die App
    /// konnte an einer komplexen Zwischenablage hängen. Solange die Prüfung
    /// läuft, bleiben die Zeilen abgedunkelt deaktiviert.
    func setPasteEnabled(_ enabled: Bool) {
        canPastePage = enabled
        // Die erste Gruppe (groupRanges[0]) sind die beiden Paste-Zeilen.
        guard let range = groupRanges.first else { return }
        for idx in range where rowButtons.indices.contains(idx) {
            rowButtons[idx].isEnabled = enabled
            rowButtons[idx].alpha = enabled ? 1.0 : 0.42
        }
    }

    private func makeRowIcon(assetName: String, fallbackSymbol: String, size: CGFloat = 20) -> UIImage? {
        if let raw = UIImage(named: assetName, in: .module, compatibleWith: nil) {
            return UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { _ in
                raw.draw(in: CGRect(x: 0, y: 0, width: size, height: size))
            }.withRenderingMode(.alwaysOriginal)
        }
        return UIImage(systemName: fallbackSymbol,
                       withConfiguration: UIImage.SymbolConfiguration(pointSize: size * 0.72, weight: .medium))?
            .withTintColor(AppTheme.penSelection, renderingMode: .alwaysOriginal)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        scrollView.backgroundColor = .clear
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.alwaysBounceVertical = false
        scrollView.delaysContentTouches = false
        scrollView.canCancelContentTouches = true
        view.addSubview(scrollView)

        struct RowSpec {
            let title: String
            let icon: UIImage?
            let destructive: Bool
            let enabled: Bool
            let action: Selector?
        }

        let specs: [[RowSpec]] = [
            [
                RowSpec(title: "Seite oberhalb einfügen",
                        icon: makeRowIcon(assetName: "B01InsertPageAboveGreen", fallbackSymbol: "doc.badge.plus"),
                        destructive: false,
                        enabled: canPastePage, action: #selector(pasteAboveTapped)),
                RowSpec(title: "Seite unterhalb einfügen",
                        icon: makeRowIcon(assetName: "B01InsertPageBelowGreen", fallbackSymbol: "doc.badge.plus"),
                        destructive: false,
                        enabled: canPastePage, action: #selector(pasteBelowTapped))
            ],
            [
                RowSpec(title: "Kopieren",
                        icon: makeRowIcon(assetName: "B01Copy", fallbackSymbol: "doc.on.doc"),
                        destructive: false, enabled: true, action: #selector(copyTapped)),
                RowSpec(title: "Duplizieren",
                        icon: makeRowIcon(assetName: "B01DuplicateGreen", fallbackSymbol: "plus.square.on.square"),
                        destructive: false, enabled: true, action: #selector(duplicateTapped)),
                RowSpec(title: "Drehen",
                        icon: makeRowIcon(assetName: "G13RotateRightGreen", fallbackSymbol: "rotate.right"),
                        destructive: false, enabled: true, action: #selector(rotateTapped)),
                RowSpec(title: "Bewegen",
                        icon: makeRowIcon(assetName: "B04MoveBookGreen", fallbackSymbol: "folder"),
                        destructive: false, enabled: true, action: #selector(moveTapped)),
                RowSpec(title: "Seite zur Gliederung hinzufügen",
                        icon: makeRowIcon(assetName: "B02AddToOutlineGreen", fallbackSymbol: "list.bullet.indent"),
                        destructive: false, enabled: true, action: #selector(addToOutlineTapped)),
                RowSpec(title: "Exportieren",
                        icon: makeRowIcon(assetName: "G15ExportPageGreen", fallbackSymbol: "square.and.arrow.up"),
                        destructive: false, enabled: true, action: #selector(exportTapped)),
                RowSpec(title: "In neuem Fenster öffnen",
                        icon: makeRowIcon(assetName: "B01OpenInNewWindowGreen", fallbackSymbol: "rectangle.badge.plus"),
                        destructive: false, enabled: true, action: nil)
            ],
            [
                RowSpec(title: "Seite leeren",
                        icon: makeRowIcon(assetName: "B01ClearPageRed", fallbackSymbol: "xmark.bin"),
                        destructive: true, enabled: true, action: #selector(clearTapped)),
                RowSpec(title: "In den Papierkorb",
                        icon: makeRowIcon(assetName: "B01Delete", fallbackSymbol: "trash"),
                        destructive: true, enabled: canDeletePage, action: #selector(trashTapped))
            ]
        ]

        for group in specs {
            let startIdx = rowButtons.count
            for (i, item) in group.enumerated() {
                let btn = RoundedActionButton(frame: .zero)
                btn.usesFullPillCorners = false
                btn.customCornerRadius = 22
                btn.layer.cornerCurve = .continuous
                btn.setLabel(item.title, destructive: item.destructive)
                btn.setLeadingIcon(item.icon)
                btn.isEnabled = item.enabled
                btn.alpha = item.enabled ? 1.0 : 0.42
                if group.count == 1 {
                    btn.layer.maskedCorners = [
                        .layerMinXMinYCorner, .layerMaxXMinYCorner,
                        .layerMinXMaxYCorner, .layerMaxXMaxYCorner
                    ]
                } else if i == 0 {
                    btn.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
                } else if i + 1 == group.count {
                    btn.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
                } else {
                    btn.layer.maskedCorners = []
                }
                if let action = item.action {
                    btn.addTarget(self, action: action, for: .touchUpInside)
                }
                scrollView.addSubview(btn)
                rowButtons.append(btn)

                if i + 1 < group.count {
                    let div = UIView()
                    div.backgroundColor = AppTheme.border
                    div.isUserInteractionEnabled = false
                    scrollView.addSubview(div)
                    dividers.append(div)
                }
            }
            groupRanges.append(startIdx..<rowButtons.count)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        let h = view.bounds.height
        guard w > 1, h > 1 else { return }

        scrollView.frame = view.bounds
        let pad: CGFloat = 14
        let listW = max(120, w - pad * 2)
        let rowH: CGFloat = 46
        var y: CGFloat = 12
        var divIdx = 0

        for (gIdx, range) in groupRanges.enumerated() {
            for idx in range {
                rowButtons[idx].setRestingFrame(CGRect(x: pad, y: y, width: listW, height: rowH))
                y += rowH
                if idx + 1 < range.upperBound && divIdx < dividers.count {
                    dividers[divIdx].frame = CGRect(x: pad, y: y - 0.5, width: listW, height: 1)
                    divIdx += 1
                }
            }
            if gIdx + 1 < groupRanges.count {
                y += 10
            }
        }
        let totalH = y + 12
        scrollView.contentSize = CGSize(width: w, height: totalH)
        scrollView.isScrollEnabled = totalH > h + 1
    }

    @objc private func pasteAboveTapped(_ sender: RoundedActionButton) {
        guard canPastePage else { return }
        onInteraction?(sender, sender.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onPasteAbove?()
    }

    @objc private func pasteBelowTapped(_ sender: RoundedActionButton) {
        guard canPastePage else { return }
        onInteraction?(sender, sender.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onPasteBelow?()
    }

    @objc private func copyTapped(_ sender: RoundedActionButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onCopyPage?()
    }

    @objc private func duplicateTapped(_ sender: RoundedActionButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onDuplicatePage?()
    }

    @objc private func rotateTapped(_ sender: RoundedActionButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onRotateRight?()
    }

    @objc private func moveTapped(_ sender: RoundedActionButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onMovePage?()
    }

    @objc private func addToOutlineTapped(_ sender: RoundedActionButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onAddToOutline?()
    }

    @objc private func exportTapped(_ sender: RoundedActionButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
        let cb = onExportPage
        PopoverChrome.dismiss(self)
        cb?()
    }

    @objc private func clearTapped(_ sender: RoundedActionButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onClearPage?()
    }

    @objc private func trashTapped(_ sender: RoundedActionButton) {
        guard canDeletePage else { return }
        onInteraction?(sender, sender.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onTrashPage?()
    }
}

// MARK: - 8. Bar 2 "Teilen" Export & Share Popover (V175)

final class SharePopoverViewController: UIViewController, BubbleHostedPanel {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?
    var onExportCurrentPage: ((UIView) -> Void)?
    var onExportAllPages: ((UIView) -> Void)?

    private let titleLabel = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let exportCurrentButton = RoundedActionButton(frame: .zero)
    private let divider1 = UIView()
    private let exportAllButton = RoundedActionButton(frame: .zero)

    init(currentPageNumber: Int = 1, totalPages: Int = 1) {
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 316, height: 186)
    }
    required init?(coder: NSCoder) { fatalError("Use init(currentPageNumber:totalPages:)") }

    private func makeRowIcon(assetName: String, fallbackSymbol: String, size: CGFloat = 22) -> UIImage? {
        if let raw = UIImage(named: assetName, in: .module, compatibleWith: nil) {
            return UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { _ in
                raw.draw(in: CGRect(x: 0, y: 0, width: size, height: size))
            }.withRenderingMode(.alwaysOriginal)
        }
        return UIImage(systemName: fallbackSymbol,
                       withConfiguration: UIImage.SymbolConfiguration(pointSize: size * 0.72, weight: .medium))?
            .withTintColor(AppTheme.penSelection, renderingMode: .alwaysOriginal)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        titleLabel.text = "Teilen & Exportieren"
        titleLabel.font = AppTheme.futuraDemi(18.5)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.75
        view.addSubview(titleLabel)

        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        view.addSubview(closeButton)

        exportCurrentButton.setLabel("Seite exportieren")
        exportCurrentButton.setLeadingIcon(makeRowIcon(assetName: "G15ExportPageGreen", fallbackSymbol: "doc.richtext"))
        exportCurrentButton.usesFullPillCorners = false
        exportCurrentButton.customCornerRadius = 20
        exportCurrentButton.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        exportCurrentButton.showsArrow = false
        exportCurrentButton.addTarget(self, action: #selector(exportCurrentTapped), for: .touchUpInside)
        view.addSubview(exportCurrentButton)

        divider1.backgroundColor = AppTheme.border
        view.addSubview(divider1)

        exportAllButton.setLabel("Alles exportieren")
        exportAllButton.setLeadingIcon(makeRowIcon(assetName: "G15ExportAllGreen", fallbackSymbol: "square.stack"))
        exportAllButton.usesFullPillCorners = false
        exportAllButton.customCornerRadius = 20
        exportAllButton.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        exportAllButton.showsArrow = false
        exportAllButton.addTarget(self, action: #selector(exportAllTapped), for: .touchUpInside)
        view.addSubview(exportAllButton)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        guard w > 1 else { return }
        titleLabel.frame = CGRect(x: 60, y: 15, width: max(1, w - 120), height: 38)
        closeButton.frame = CGRect(x: w - 64, y: 10, width: 50, height: 50)

        let pad: CGFloat = 14
        let listW = max(120, w - pad * 2)
        let rowH: CGFloat = 52
        let y0: CGFloat = 68
        exportCurrentButton.setRestingFrame(CGRect(x: pad, y: y0, width: listW, height: rowH))
        divider1.frame = CGRect(x: pad, y: y0 + rowH - 0.5, width: listW, height: 0.6)
        exportAllButton.setRestingFrame(CGRect(x: pad, y: y0 + rowH, width: listW, height: rowH))
    }

    @objc private func exportCurrentTapped() {
        onInteraction?(exportCurrentButton, exportCurrentButton.wasPressedByPencil)
        let anchor = exportCurrentButton
        let cb = onExportCurrentPage
        PopoverChrome.dismiss(self)
        cb?(anchor)
    }

    @objc private func exportAllTapped() {
        onInteraction?(exportAllButton, exportAllButton.wasPressedByPencil)
        let anchor = exportAllButton
        let cb = onExportAllPages
        PopoverChrome.dismiss(self)
        cb?(anchor)
    }

    @objc private func closeTapped() {
        onInteraction?(closeButton, closeButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
    }
}

// MARK: - 8a2. V181 (#9) Export Progress Overlay ("Wird exportiert…")

/// Full-screen dim + centered black card shown while the export runs.
/// The export window stays visible underneath, but darkened.
/// V216 (#1): Generisches Lade-Fenster — EXAKT das Export-Fenster (Karte, Titel,
/// Statuszeile, Ladebalken), das erscheint, sobald ein Apple-Spinner mit abgedunkeltem
/// Hintergrund länger als 3 Sekunden läuft („überall wo dieser Apple Spin mit
/// abgedunkelten Hintergrund dreht"). Ohne Kreuz-Button — außer bei Sachen wie dem
/// Import (dort bricht der Knopf den Import ab).
final class LoadingStatusWindowView: UIView {
    var onClose: (() -> Void)?

    private let dimView = UIView()
    private let card = UIView()
    private let closeButton = UIButton(type: .system)
    private let titleLabel = UILabel()
    private let statusLabel = UILabel()
    private let track = UIView()
    private let fill = UIView()
    private let showsClose: Bool
    private var sweepLink: CADisplayLink?
    private var sweepStart: CFTimeInterval = 0
    /// V218 (#4): ECHTER Fortschritt (0…1) — nil = unbekannt (KEIN Fake-Sweep mehr).
    private var realProgress: CGFloat?

    init(frame: CGRect, title: String, showsCloseButton: Bool) {
        self.showsClose = showsCloseButton
        super.init(frame: frame)
        backgroundColor = .clear
        isMultipleTouchEnabled = true

        dimView.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        dimView.isUserInteractionEnabled = true
        addSubview(dimView)

        card.backgroundColor = UIColor(white: 0.08, alpha: 0.97)
        card.layer.cornerRadius = 22
        card.layer.cornerCurve = .continuous
        card.layer.shadowColor = UIColor.black.cgColor
        card.layer.shadowOpacity = 0.5
        card.layer.shadowRadius = 30
        card.layer.shadowOffset = CGSize(width: 0, height: 12)
        addSubview(card)

        if showsCloseButton {
            let xCfg = UIImage.SymbolConfiguration(pointSize: 15, weight: .bold)
            closeButton.setImage(UIImage(systemName: "xmark", withConfiguration: xCfg), for: .normal)
            closeButton.tintColor = .white
            closeButton.backgroundColor = .systemRed
            closeButton.layer.cornerCurve = .continuous
            closeButton.accessibilityLabel = "Abbrechen"
            closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
            card.addSubview(closeButton)
        }

        titleLabel.text = title
        titleLabel.font = AppTheme.futuraDemi(19)
        titleLabel.textColor = .white
        titleLabel.textAlignment = .center
        card.addSubview(titleLabel)

        statusLabel.text = "Einen Moment bitte…"
        statusLabel.font = AppTheme.futuraMedium(13.5)
        statusLabel.textColor = UIColor.white.withAlphaComponent(0.72)
        statusLabel.textAlignment = .center
        card.addSubview(statusLabel)

        track.backgroundColor = UIColor.white.withAlphaComponent(0.16)
        track.layer.cornerCurve = .continuous
        track.clipsToBounds = true
        card.addSubview(track)

        fill.backgroundColor = .systemGreen
        fill.layer.cornerCurve = .continuous
        track.addSubview(fill)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:title:showsCloseButton:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        dimView.frame = bounds
        let cardW: CGFloat = 330
        let cardH: CGFloat = 184
        card.frame = CGRect(x: round((bounds.width - cardW) * 0.5),
                            y: round((bounds.height - cardH) * 0.5),
                            width: cardW, height: cardH)
        card.layer.cornerRadius = 22
        let btnSide: CGFloat = 32
        closeButton.frame = CGRect(x: cardW - 12 - btnSide, y: 12, width: btnSide, height: btnSide)
        closeButton.layer.cornerRadius = btnSide * 0.5
        titleLabel.frame = CGRect(x: 20, y: 26, width: cardW - 40, height: 30)
        statusLabel.frame = CGRect(x: 20, y: 60, width: cardW - 40, height: 22)
        let trackH: CGFloat = 8
        let trackY: CGFloat = cardH - 34
        track.frame = CGRect(x: 26, y: trackY, width: cardW - 52, height: trackH)
        track.layer.cornerRadius = trackH * 0.5
        // V219 (#1): „Das menschliche Gehirn muss Bewegung sehen, einen Ladebalken
        // und 'nen Text" — die Bar ist IMMER sichtbar: MIT echten Werten = echte
        // Fortschrittsbreite, OHNE Werte = sanft animierter Lauf-Balken (Sweep).
        track.isHidden = false
        if let frac = realProgress {
            let w = max(0, min(1, frac)) * track.bounds.width
            fill.frame = CGRect(x: 0, y: 0, width: w, height: trackH)
        } else {
            let sweepW = max(24, track.bounds.width * 0.32)
            fill.frame = CGRect(x: sweepX(width: track.bounds.width, sweepW: sweepW),
                                y: 0, width: sweepW, height: trackH)
        }
        fill.layer.cornerRadius = trackH * 0.5
    }

    private func sweepX(width: CGFloat, sweepW: CGFloat) -> CGFloat {
        guard width > sweepW else { return 0 }
        let t = Date().timeIntervalSinceReferenceDate
        let phase = (t.truncatingRemainder(dividingBy: 1.6)) / 1.6 // 0…1
        let eased = 0.5 - 0.5 * cos(phase * .pi * 2) // sanft hin und her
        return eased * (width - sweepW)
    }

    /// Statuszeile live aktualisieren (z. B. „Seite 7 von 24…").
    func setStatus(_ text: String) {
        statusLabel.text = text
    }

    /// ECHTER Fortschritt (0…1) + Status (z. B. „Seite 7 von 24"). `nil` = unbekannt
    /// → animierter Lauf-Balken (Bewegung!) statt leerer Fläche.
    func setProgress(_ fraction: CGFloat?, status: String?) {
        realProgress = fraction.map { max(0, min(1, $0)) }
        if let status { statusLabel.text = status }
        setNeedsLayout()
        layoutIfNeeded()
    }

    /// V219 (#1): Bewegung! — der Display-Link treibt den Sweep, solange keine echten
    /// Werte vorliegen; bei echten Werten bleibt die Bar stehen (echte Breite).
    func beginSweeping() {
        sweepLink?.invalidate()
        sweepLink = nil
        let link = CADisplayLink(target: self, selector: #selector(sweepTick))
        link.add(to: .main, forMode: .common)
        sweepLink = link
    }

    @objc private func sweepTick() {
        setNeedsLayout()
    }

    @objc private func closeTapped() {
        onClose?()
    }

    /// V221 (#1): Nachgerüstetes Escape-Kreuz — das Fenster erscheint zunächst ohne Kreuz
    /// (normaler Lade-Fall), im Notfall-Dauer-Ladezustand kann sich der Nutzer befreien,
    /// während der Hintergrund-Retry weiterläuft (kein Stuck-Screen, nie eine leere
    //  Seite als scheinbarer Dokument-Inhalt).
    func attachCloseButton() {
        guard closeButton.superview == nil else { return }
        let xCfg = UIImage.SymbolConfiguration(pointSize: 15, weight: .bold)
        closeButton.setImage(UIImage(systemName: "xmark", withConfiguration: xCfg), for: .normal)
        closeButton.tintColor = .white
        closeButton.backgroundColor = .systemRed
        closeButton.layer.cornerCurve = .continuous
        closeButton.accessibilityLabel = "Abbrechen"
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        card.addSubview(closeButton)
        setNeedsLayout()
    }

    func dismissView() {
        sweepLink?.invalidate()
        sweepLink = nil
        UIView.animate(withDuration: 0.22, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseIn]) {
            self.alpha = 0
        } completion: { _ in
            self.removeFromSuperview()
        }
    }
}

final class ExportProgressOverlayView: UIView {
    var onCancel: (() -> Void)?

    private let dimView = UIView()
    private let card = UIView()
    private let cancelButton = UIButton(type: .system)
    private let titleLabel = UILabel()
    private let pageLabel = UILabel()
    private let track = UIView()
    private let fill = UIView()
    private let totalPages: Int
    private var cancelled = false

    init(frame: CGRect, pageCount: Int) {
        self.totalPages = max(1, pageCount)
        super.init(frame: frame)
        backgroundColor = .clear
        isMultipleTouchEnabled = true

        dimView.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        dimView.isUserInteractionEnabled = true
        addSubview(dimView)

        card.backgroundColor = UIColor(white: 0.08, alpha: 0.97)
        card.layer.cornerRadius = 22
        card.layer.cornerCurve = .continuous
        card.layer.shadowColor = UIColor.black.cgColor
        card.layer.shadowOpacity = 0.5
        card.layer.shadowRadius = 30
        card.layer.shadowOffset = CGSize(width: 0, height: 12)
        addSubview(card)

        let xCfg = UIImage.SymbolConfiguration(pointSize: 15, weight: .bold)
        cancelButton.setImage(UIImage(systemName: "xmark", withConfiguration: xCfg), for: .normal)
        cancelButton.tintColor = .white
        cancelButton.backgroundColor = .systemRed
        cancelButton.layer.cornerCurve = .continuous
        cancelButton.accessibilityLabel = "Export abbrechen"
        cancelButton.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
        card.addSubview(cancelButton)

        titleLabel.text = "Wird exportiert…"
        titleLabel.font = AppTheme.futuraDemi(19)
        titleLabel.textColor = .white
        titleLabel.textAlignment = .center
        card.addSubview(titleLabel)

        pageLabel.text = totalPages > 1 ? "1 von \(totalPages) Seiten" : ""
        pageLabel.isHidden = totalPages <= 1
        pageLabel.font = AppTheme.futuraMedium(13.5)
        pageLabel.textColor = UIColor.white.withAlphaComponent(0.72)
        pageLabel.textAlignment = .center
        card.addSubview(pageLabel)

        track.backgroundColor = UIColor.white.withAlphaComponent(0.16)
        track.layer.cornerCurve = .continuous
        track.clipsToBounds = true
        card.addSubview(track)

        fill.backgroundColor = .systemGreen
        fill.layer.cornerCurve = .continuous
        track.addSubview(fill)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:pageCount:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        dimView.frame = bounds
        let cardW: CGFloat = 330
        let cardH: CGFloat = 184
        card.frame = CGRect(x: round((bounds.width - cardW) * 0.5),
                            y: round((bounds.height - cardH) * 0.5),
                            width: cardW, height: cardH)
        card.layer.cornerRadius = 22
        let btnSide: CGFloat = 32
        cancelButton.frame = CGRect(x: cardW - 12 - btnSide, y: 12, width: btnSide, height: btnSide)
        cancelButton.layer.cornerRadius = btnSide * 0.5
        titleLabel.frame = CGRect(x: 20, y: 26, width: cardW - 40, height: 30)
        // V186 (#2): Always lay out `pageLabel` for both single-page and multi-page exports
        // so live phase status text ("Vorbereiten…", "PDF wird erstellt…", "Fertig") is visible.
        pageLabel.frame = CGRect(x: 20, y: 60, width: cardW - 40, height: 22)
        let trackH: CGFloat = 8
        let trackY: CGFloat = cardH - 34
        track.frame = CGRect(x: 26, y: trackY, width: cardW - 52, height: trackH)
        track.layer.cornerRadius = trackH * 0.5
        fill.frame = CGRect(x: 0, y: 0, width: track.bounds.width * progress, height: trackH)
        fill.layer.cornerRadius = trackH * 0.5
    }

    private var progress: CGFloat = 0

    /// Updates the progress bar (animated) and the "x von n Seiten" label.
    func setProgress(completed: Int, total: Int) {
        let clamped = max(0, min(total, completed))
        let frac: CGFloat = total > 0 ? CGFloat(clamped) / CGFloat(total) : 1
        let text: String? = totalPages > 1 ? "\(clamped) von \(total) Seiten" : nil
        setProgress(fraction: frac, statusText: text)
    }

    /// V185 (#5): Genuine phase-weighted progress update (`0...1`) with optional live status label.
    func setProgress(fraction: CGFloat, statusText: String? = nil) {
        progress = max(0, min(1, fraction))
        if let statusText {
            pageLabel.text = statusText
            pageLabel.isHidden = false
        }
        let trackW = track.bounds.width
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseOut]) {
            self.fill.frame.size.width = trackW * self.progress
        }
    }

    var isCancelled: Bool { cancelled }

    func finish(completion: @escaping () -> Void) {
        UIView.animate(withDuration: 0.22, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseIn]) {
            self.alpha = 0
        } completion: { _ in
            self.removeFromSuperview()
            completion()
        }
    }

    @objc private func cancelTapped() {
        cancelled = true
        onCancel?()
    }
}

// MARK: - 8b. V175 Centered Square "Ausgewählte Seiten exportieren" Modal Window

private final class ExportFormatOptionCard: UIControl {
    let option: ExportFormatOption
    var wasPressedByPencil = false
    var isSelectedOption = false {
        didSet {
            if oldValue != isSelectedOption {
                updateAppearance(animated: window != nil)
            }
        }
    }
    private var isHovered = false
    private let titleLabel = UILabel()
    private let iconView = UIImageView()

    private let selectedIconImage: UIImage?
    private let unselectedIconImage: UIImage?

    init(option: ExportFormatOption) {
        self.option = option
        // V205 (#10): GRÖSSERE Icons (36 statt 28/22) für alle vier Typen; nicht ausgewählte
        // Typen sind IMMER grau (auch „Bild" — die alte Graustufen-Malerei ließ Gelb
        // hartkodiert); „GoodNotes"/„GoodNotes Advanced" nutzen die neuen
        // BlattwerkIcons-JPEGs statt Apple-Symbole.
        let big = CGSize(width: 36, height: 36)
        if option == .pdf {
            let tpl = Self.makePDFRibbonIcon(size: big)
            self.selectedIconImage = tpl
            self.unselectedIconImage = tpl
        } else if option == .image {
            let photo = Self.makeExportPhotoIcon(size: big, grayscale: false)
            self.selectedIconImage = photo
            self.unselectedIconImage = Self.grayScaled(photo) ?? photo
        } else {
            let assetName = (option == .goodnotesAdvanced)
                ? "B07ExportGoodNotesAdvanced" : "B07ExportGoodNotes"
            let img = UIImage(named: assetName, in: .module, compatibleWith: nil)?
                .withRenderingMode(.alwaysOriginal)
            self.selectedIconImage = img
            self.unselectedIconImage = img.flatMap { Self.grayScaled($0) } ?? img
        }
        super.init(frame: .zero)
        layer.cornerRadius = 22
        layer.cornerCurve = .continuous
        layer.borderWidth = 1.6

        titleLabel.text = option.title
        titleLabel.font = AppTheme.futuraDemi(14.5)
        titleLabel.textAlignment = .left
        titleLabel.numberOfLines = 2
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.76
        titleLabel.isUserInteractionEnabled = false
        addSubview(titleLabel)

        iconView.image = unselectedIconImage
        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        addSubview(iconView)

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        addGestureRecognizer(hover)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateAppearance(animated: false)
        }
        updateAppearance(animated: false)
    }

    required init?(coder: NSCoder) { fatalError("Use init(option:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let h = bounds.height
        guard w > 1, h > 1 else { return }
        let padX: CGFloat = 15
        let padY: CGFloat = 13
        // V205 (#10): alle vier Export-Icons größer.
        let iconSize: CGFloat = 36
        let maxTitleW = max(40, w - padX * 2)
        let titleFit = titleLabel.sizeThatFits(CGSize(width: maxTitleW, height: max(20, h - padY * 2 - 12)))
        let titleH = min(max(18, ceil(titleFit.height)), max(20, h - padY * 2 - 12))
        titleLabel.frame = CGRect(x: padX, y: padY, width: maxTitleW, height: titleH)
        iconView.frame = CGRect(x: w - padX - iconSize + 1, y: h - padY - iconSize + 2,
                                width: iconSize, height: iconSize)
    }

    /// V190 (#7): Sleek Adobe Acrobat-inspired looping trefoil ribbon icon (template-rendered
    /// so unselected export cards tint cleanly to neutral gray and selected cards tint vibrant red).
    private static func makePDFRibbonIcon(size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = UIScreen.main.scale
        format.opaque = false
        let img = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let w = size.width
            let h = size.height
            let s = min(w, h)
            let p = { (x: CGFloat, y: CGFloat) in CGPoint(x: x * w, y: y * h) }

            let path = UIBezierPath()
            let apex = p(0.485, 0.105)
            path.move(to: apex)
            // Left flank of smooth, narrow symmetrical top teardrop loop
            path.addCurve(to: p(0.460, 0.425),
                          controlPoint1: p(0.405, 0.115),
                          controlPoint2: p(0.415, 0.285))
            // Sweep down-left toward bottom-left tip
            path.addCurve(to: p(0.155, 0.855),
                          controlPoint1: p(0.405, 0.600),
                          controlPoint2: p(0.275, 0.785))
            // Tight graceful turnaround at bottom-left loop
            path.addCurve(to: p(0.170, 0.715),
                          controlPoint1: p(0.085, 0.885),
                          controlPoint2: p(0.075, 0.775))
            // Gently arched crossbar sweeping across bottom toward right loop
            path.addCurve(to: p(0.825, 0.595),
                          controlPoint1: p(0.365, 0.615),
                          controlPoint2: p(0.640, 0.565))
            // Rounded turnaround on the right horizontal loop
            path.addCurve(to: p(0.805, 0.720),
                          controlPoint1: p(0.925, 0.615),
                          controlPoint2: p(0.915, 0.725))
            // Return diagonal curving upward-left through spine crossing
            path.addCurve(to: p(0.510, 0.395),
                          controlPoint1: p(0.645, 0.705),
                          controlPoint2: p(0.545, 0.545))
            // Right flank of narrow top teardrop loop rising cleanly into apex
            path.addCurve(to: apex,
                          controlPoint1: p(0.545, 0.265),
                          controlPoint2: p(0.555, 0.115))
            path.close()

            let cg = ctx.cgContext
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            cg.setStrokeColor(UIColor.label.cgColor)
            cg.setLineWidth(s * 0.064)
            cg.addPath(path.cgPath)
            cg.strokePath()
        }
        return img.withRenderingMode(.alwaysTemplate)
    }

    /// V189 (#15) / V190 (#7): Refined layered gallery photo icon — warm amber-gold when selected,
    /// neutral gray when unselected.
    /// V205 (#10): echte Graustufen-Variante eines beliebigen Icons (CoreImage Mono) —
    /// ungewählte Export-Typen sind damit garantiert grau.
    private static func grayScaled(_ image: UIImage) -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        let ci = CIImage(cgImage: cg)
        guard let filter = CIFilter(name: "CIPhotoEffectMono") else { return nil }
        filter.setValue(ci, forKey: kCIInputImageKey)
        guard let out = filter.outputImage else { return nil }
        let context = CIContext(options: nil)
        guard let outCG = context.createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: outCG, scale: image.scale, orientation: image.imageOrientation)
    }

    private static func makeExportPhotoIcon(size: CGSize, grayscale: Bool = false) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = UIScreen.main.scale
        format.opaque = false
        let img = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let w = size.width
            let h = size.height
            let s = min(w, h)
            let cg = ctx.cgContext

            let goldDark = grayscale
                ? UIColor(white: 0.48, alpha: 1.0)
                : UIColor(red: 0.74, green: 0.49, blue: 0.02, alpha: 1.0)
            let goldMid = grayscale
                ? UIColor(white: 0.64, alpha: 1.0)
                : UIColor(red: 0.93, green: 0.67, blue: 0.08, alpha: 1.0)
            let goldLight = grayscale
                ? UIColor(white: 0.84, alpha: 1.0)
                : UIColor(red: 1.00, green: 0.89, blue: 0.56, alpha: 1.0)
            let backCardFill = UIColor(red: 0.94, green: 0.73, blue: 0.20, alpha: 0.34)

            // Back slightly rotated card (subtle layered depth)
            cg.saveGState()
            cg.translateBy(x: w * 0.52, y: h * 0.48)
            cg.rotate(by: -0.14)
            let backRect = CGRect(x: -w * 0.37, y: -h * 0.31, width: w * 0.74, height: h * 0.62)
            let backPath = UIBezierPath(roundedRect: backRect, cornerRadius: s * 0.14)
            backCardFill.setFill()
            backPath.fill()
            goldMid.withAlphaComponent(0.65).setStroke()
            backPath.lineWidth = s * 0.048
            backPath.stroke()
            cg.restoreGState()

            // Front main framed photo card
            let cardRect = CGRect(x: w * 0.13, y: h * 0.23, width: w * 0.76, height: h * 0.61)
            let cardRadius = s * 0.14
            let cardPath = UIBezierPath(roundedRect: cardRect, cornerRadius: cardRadius)

            cg.saveGState()
            cardPath.addClip()
            // Soft warm sky gradient inside card
            let colors = [goldLight.cgColor, UIColor(red: 0.99, green: 0.80, blue: 0.32, alpha: 1.0).cgColor] as CFArray
            if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                cg.drawLinearGradient(grad,
                                      start: CGPoint(x: cardRect.midX, y: cardRect.minY),
                                      end: CGPoint(x: cardRect.midX, y: cardRect.maxY),
                                      options: [])
            }
            // Radiant sun disc in upper-right
            let sunR = s * 0.085
            let sunRect = CGRect(x: cardRect.maxX - sunR * 2.9, y: cardRect.minY + sunR * 1.15,
                                 width: sunR * 2, height: sunR * 2)
            UIColor.white.withAlphaComponent(0.92).setFill()
            UIBezierPath(ovalIn: sunRect).fill()

            // Rear gentler mountain peak (right)
            let backMtn = UIBezierPath()
            backMtn.move(to: CGPoint(x: cardRect.minX + cardRect.width * 0.34, y: cardRect.maxY + 1))
            backMtn.addLine(to: CGPoint(x: cardRect.minX + cardRect.width * 0.69, y: cardRect.minY + cardRect.height * 0.44))
            backMtn.addLine(to: CGPoint(x: cardRect.maxX + 1, y: cardRect.minY + cardRect.height * 0.76))
            backMtn.addLine(to: CGPoint(x: cardRect.maxX + 1, y: cardRect.maxY + 1))
            backMtn.close()
            goldMid.setFill()
            backMtn.fill()

            // Foreground bold mountain peak (left)
            let frontMtn = UIBezierPath()
            frontMtn.move(to: CGPoint(x: cardRect.minX - 1, y: cardRect.maxY + 1))
            frontMtn.addLine(to: CGPoint(x: cardRect.minX + cardRect.width * 0.34, y: cardRect.minY + cardRect.height * 0.36))
            frontMtn.addLine(to: CGPoint(x: cardRect.minX + cardRect.width * 0.72, y: cardRect.maxY + 1))
            frontMtn.close()
            goldDark.setFill()
            frontMtn.fill()
            cg.restoreGState()

            // Crisp frame stroke
            goldDark.setStroke()
            cardPath.lineWidth = s * 0.06
            cardPath.stroke()
        }
        return img.withRenderingMode(.alwaysOriginal)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        wasPressedByPencil = touches.contains { $0.type == .pencil }
        super.touchesBegan(touches, with: event)
        UIView.animate(withDuration: 0.12, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.transform = CGAffineTransform(scaleX: 0.975, y: 0.975)
        }
        updateAppearance(animated: true)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        UIView.animate(withDuration: 0.18, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.transform = .identity
        }
        updateAppearance(animated: true)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.transform = .identity
        }
        updateAppearance(animated: true)
    }

    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        let hovered = gesture.state == .began || gesture.state == .changed
        guard hovered != isHovered else { return }
        isHovered = hovered
        updateAppearance(animated: true)
    }

    private func updateAppearance(animated: Bool) {
        let accent = option.accentColor
        let selectedInk: UIColor = (option == .image)
            ? UIColor(red: 0.52, green: 0.36, blue: 0.0, alpha: 1)
            : accent
        let pdfSelectedTint = UIColor { tc in
            tc.userInterfaceStyle == .dark
                ? UIColor(red: 0.96, green: 0.27, blue: 0.27, alpha: 1.0)
                : UIColor(red: 0.89, green: 0.12, blue: 0.14, alpha: 1.0)
        }
        let unselectedGray = UIColor.systemGray
        let apply = {
            if self.isSelectedOption {
                let fillAlpha: CGFloat = self.isHighlighted ? 0.30 : 0.20
                self.backgroundColor = accent.withAlphaComponent(fillAlpha)
                self.layer.borderColor = accent.cgColor
                self.titleLabel.textColor = selectedInk
                self.iconView.image = self.selectedIconImage
                self.iconView.tintColor = (self.option == .pdf) ? pdfSelectedTint : selectedInk
            } else {
                let bg: UIColor = self.isHighlighted
                    ? accent.withAlphaComponent(0.12)
                    : (self.isHovered ? AppTheme.hover.withAlphaComponent(0.65) : .clear)
                self.backgroundColor = bg
                self.layer.borderColor = AppTheme.ink.resolvedColor(with: self.traitCollection)
                    .withAlphaComponent(0.45).cgColor
                self.titleLabel.textColor = AppTheme.ink
                // V190 (#7): Unselected export type icons are strictly neutral gray.
                self.iconView.image = self.unselectedIconImage
                self.iconView.tintColor = unselectedGray
            }
        }
        if animated {
            UIView.animate(withDuration: 0.18, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: apply)
        } else {
            apply()
        }
    }
}

/// V181 (#9): Payload handed from the export modal to the caller when the green ✓ is tapped.
struct ExportJobRequest {
    let format: ExportFormatOption
    let fileName: String
    let keepTemplate: Bool
    let asZip: Bool
    let pageCount: Int
}

final class ExportPagesModalOverlayView: UIView, UITextFieldDelegate {
    var onDismiss: (() -> Void)?
    var onConfirm: ((ExportJobRequest) -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?

    private let selectedPageCount: Int
    private let backdropView = UIView()
    private let panel = UIView()
    private let panelClip = UIView()
    private let headerBar = UIView()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let confirmButton = GlassCloseButton(frame: .zero)
    private let titleLabel = UILabel()
    private let headerDivider = UIView()
    private var formatCards: [ExportFormatOptionCard] = []
    /// V191 (#4a): Never persist export options — always start completely fresh on PDF defaults.
    private var selectedFormat: ExportFormatOption = .pdf
    /// V188 (#20): Re-entrancy guard preventing checkmark spam from spawning parallel exports.
    private var isExportInProgress = false

    func setExportInProgress(_ running: Bool) {
        isExportInProgress = running
        confirmButton.isEnabled = !running
        confirmButton.alpha = running ? 0.55 : 1.0
        closeButton.isEnabled = !running
    }

    private let infoGroupContainer = UIView()
    private let selectedPagesRow = UIView()
    private let selectedPagesTitleLabel = UILabel()
    private let selectedPagesCountLabel = UILabel()
    private let infoDivider = UIView()
    private let fileNameRow = UIView()
    private let fileNameTitleLabel = UILabel()
    private let fileNameField = UITextField()
    // V181 (#9): Options that appear under "Dateiname" for PDF / Bild
    private let keepTemplateDivider = UIView()
    private let keepTemplateRow = UIView()
    private let keepTemplateTitleLabel = UILabel()
    private let keepTemplateSwitch = PencilSwitch()
    private let asZipDivider = UIView()
    private let asZipRow = UIView()
    private let asZipTitleLabel = UILabel()
    private let asZipSwitch = PencilSwitch()
    // V181 (#9): GoodNotes / GoodNotes Advanced — noch nicht verfügbar
    private let unavailableDivider = UIView()
    private let unavailableRow = UIView()
    private let unavailableIconView = UIImageView()
    private let unavailableTitleLabel = UILabel()
    private let unavailableDetailLabel = UILabel()

    init(frame: CGRect, selectedPageCount: Int = 1, defaultFileName: String? = nil) {
        self.selectedPageCount = max(1, selectedPageCount)
        super.init(frame: frame)
        if let defaultFileName, !defaultFileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            fileNameField.text = defaultFileName
        }
        backgroundColor = .clear
        isMultipleTouchEnabled = true

        backdropView.backgroundColor = UIColor.black.withAlphaComponent(0.42)
        backdropView.isUserInteractionEnabled = true
        addSubview(backdropView)

        panel.backgroundColor = .clear
        panel.layer.cornerRadius = 24
        panel.layer.shadowColor = UIColor.black.cgColor
        panel.layer.shadowOpacity = 0.24
        panel.layer.shadowRadius = 28
        panel.layer.shadowOffset = CGSize(width: 0, height: 14)
        panel.clipsToBounds = false
        addSubview(panel)

        panelClip.backgroundColor = AppTheme.surface
        panelClip.layer.cornerRadius = 24
        panelClip.layer.cornerCurve = .continuous
        panelClip.layer.borderWidth = 0.8
        panelClip.layer.borderColor = AppTheme.border.cgColor
        panelClip.clipsToBounds = true
        panel.addSubview(panelClip)

        headerBar.backgroundColor = AppTheme.surface
        panelClip.addSubview(headerBar)

        closeButton.setSymbol(name: "xmark", pointSize: 13.5, weight: .semibold)
        closeButton.accessibilityLabel = "Export schließen"
        closeButton.addTarget(self, action: #selector(closeButtonTapped), for: .touchUpInside)
        headerBar.addSubview(closeButton)

        confirmButton.setSymbol(name: "checkmark", pointSize: 13.5, weight: .bold)
        confirmButton.applyTintedGlass(background: AppTheme.penSelection, foreground: .white)
        confirmButton.accessibilityLabel = "Export bestätigen"
        confirmButton.addTarget(self, action: #selector(confirmButtonTapped), for: .touchUpInside)
        headerBar.addSubview(confirmButton)

        titleLabel.text = "Ausgewählte Seiten exportieren"
        titleLabel.font = AppTheme.futuraDemi(18.5)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.72
        headerBar.addSubview(titleLabel)

        headerDivider.backgroundColor = AppTheme.border
        panelClip.addSubview(headerDivider)

        for opt in ExportFormatOption.allCases {
            let card = ExportFormatOptionCard(option: opt)
            card.isSelectedOption = (opt == selectedFormat)
            card.addTarget(self, action: #selector(formatCardTapped(_:)), for: .touchUpInside)
            panelClip.addSubview(card)
            formatCards.append(card)
        }

        infoGroupContainer.backgroundColor = AppTheme.modeRest
        infoGroupContainer.layer.cornerRadius = 22
        infoGroupContainer.layer.cornerCurve = .continuous
        infoGroupContainer.clipsToBounds = true
        panelClip.addSubview(infoGroupContainer)

        // Row 1: "Ausgewählte Seiten" (purely read-only, non-interactive)
        selectedPagesRow.backgroundColor = .clear
        selectedPagesRow.isUserInteractionEnabled = false
        infoGroupContainer.addSubview(selectedPagesRow)

        selectedPagesTitleLabel.text = "Ausgewählte Seiten"
        selectedPagesTitleLabel.font = AppTheme.futuraDemi(16)
        selectedPagesTitleLabel.textColor = AppTheme.ink
        selectedPagesTitleLabel.adjustsFontSizeToFitWidth = true
        selectedPagesTitleLabel.minimumScaleFactor = 0.8
        selectedPagesRow.addSubview(selectedPagesTitleLabel)

        selectedPagesCountLabel.text = "\(self.selectedPageCount)"
        selectedPagesCountLabel.font = AppTheme.futuraMedium(15)
        selectedPagesCountLabel.textColor = AppTheme.muted
        selectedPagesCountLabel.textAlignment = .right
        selectedPagesRow.addSubview(selectedPagesCountLabel)

        infoDivider.backgroundColor = AppTheme.border
        infoDivider.isUserInteractionEnabled = false
        infoGroupContainer.addSubview(infoDivider)

        // Row 2: "Dateiname" (matches Bar 2 Mehr -> "Gehe zu Seite" exactly: no animations, tap focuses field)
        fileNameRow.backgroundColor = .clear
        fileNameRow.isUserInteractionEnabled = true
        let fileTap = UITapGestureRecognizer(target: self, action: #selector(fileNameRowTapped))
        fileNameRow.addGestureRecognizer(fileTap)
        infoGroupContainer.addSubview(fileNameRow)

        fileNameTitleLabel.text = "Dateiname"
        fileNameTitleLabel.font = AppTheme.futuraDemi(16)
        fileNameTitleLabel.textColor = AppTheme.ink
        fileNameTitleLabel.adjustsFontSizeToFitWidth = true
        fileNameTitleLabel.minimumScaleFactor = 0.8
        fileNameTitleLabel.isUserInteractionEnabled = false
        fileNameRow.addSubview(fileNameTitleLabel)

        fileNameField.delegate = self
        fileNameField.returnKeyType = .done
        fileNameField.textAlignment = .right
        fileNameField.font = AppTheme.futuraMedium(15)
        fileNameField.textColor = AppTheme.ink
        fileNameField.tintColor = AppTheme.penSelection
        fileNameField.borderStyle = .none
        fileNameField.backgroundColor = .clear
        fileNameField.autocorrectionType = .no
        fileNameField.attributedPlaceholder = NSAttributedString(
            string: "Dokument",
            attributes: [
                .foregroundColor: UIColor.tertiaryLabel,
                .font: AppTheme.futuraMedium(14.5)
            ]
        )
        let kbBar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 42))
        kbBar.items = [
            UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil),
            UIBarButtonItem(title: "Fertig", style: .done, target: self, action: #selector(fileNameDoneTapped))
        ]
        fileNameField.inputAccessoryView = kbBar
        fileNameRow.addSubview(fileNameField)

        // V181 (#9): "Seitenhintergrund behalten" (PDF & Bild, Standard: an)
        keepTemplateDivider.backgroundColor = AppTheme.border
        keepTemplateDivider.isUserInteractionEnabled = false
        infoGroupContainer.addSubview(keepTemplateDivider)

        keepTemplateRow.isUserInteractionEnabled = true
        infoGroupContainer.addSubview(keepTemplateRow)

        keepTemplateTitleLabel.text = "Seitenhintergrund behalten"
        keepTemplateTitleLabel.font = AppTheme.futuraDemi(16)
        keepTemplateTitleLabel.textColor = AppTheme.ink
        keepTemplateTitleLabel.adjustsFontSizeToFitWidth = true
        keepTemplateTitleLabel.minimumScaleFactor = 0.78
        keepTemplateTitleLabel.isUserInteractionEnabled = false
        keepTemplateRow.addSubview(keepTemplateTitleLabel)

        keepTemplateSwitch.onTintColor = .systemGreen
        keepTemplateSwitch.accessibilityLabel = "Seitenhintergrund behalten"
        // V190 (#7): Never persist export switches — always reset to clean defaults.
        keepTemplateSwitch.isOn = true
        keepTemplateSwitch.addTarget(self, action: #selector(keepTemplateSwitchChanged(_:)), for: .valueChanged)
        keepTemplateRow.addSubview(keepTemplateSwitch)

        // V181 (#9): "Als Zip-Datei" (nur Bild)
        asZipDivider.backgroundColor = AppTheme.border
        asZipDivider.isUserInteractionEnabled = false
        infoGroupContainer.addSubview(asZipDivider)

        asZipRow.isUserInteractionEnabled = true
        infoGroupContainer.addSubview(asZipRow)

        asZipTitleLabel.text = "Als Zip-Datei"
        asZipTitleLabel.font = AppTheme.futuraDemi(16)
        asZipTitleLabel.textColor = AppTheme.ink
        asZipTitleLabel.isUserInteractionEnabled = false
        asZipRow.addSubview(asZipTitleLabel)

        asZipSwitch.onTintColor = .systemGreen
        asZipSwitch.accessibilityLabel = "Als Zip-Datei"
        asZipSwitch.isOn = false
        asZipSwitch.addTarget(self, action: #selector(asZipSwitchChanged(_:)), for: .valueChanged)
        asZipRow.addSubview(asZipSwitch)

        // V181 (#9): GoodNotes / GoodNotes Advanced — noch nicht verfügbar
        unavailableDivider.backgroundColor = AppTheme.border
        unavailableDivider.isUserInteractionEnabled = false
        infoGroupContainer.addSubview(unavailableDivider)

        unavailableRow.isUserInteractionEnabled = false
        infoGroupContainer.addSubview(unavailableRow)

        unavailableIconView.image = UIImage(systemName: "clock", withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .medium))
        unavailableIconView.tintColor = AppTheme.muted
        unavailableIconView.contentMode = .scaleAspectFit
        unavailableIconView.isUserInteractionEnabled = false
        unavailableRow.addSubview(unavailableIconView)

        unavailableTitleLabel.text = "Noch nicht verfügbar"
        unavailableTitleLabel.font = AppTheme.futuraDemi(15.5)
        unavailableTitleLabel.textColor = AppTheme.ink
        unavailableTitleLabel.isUserInteractionEnabled = false
        unavailableRow.addSubview(unavailableTitleLabel)

        unavailableDetailLabel.text = "GoodNotes-Export wird bald verfügbar sein."
        unavailableDetailLabel.font = AppTheme.futuraMedium(12.5)
        unavailableDetailLabel.textColor = AppTheme.muted
        unavailableDetailLabel.adjustsFontSizeToFitWidth = true
        unavailableDetailLabel.minimumScaleFactor = 0.8
        unavailableDetailLabel.isUserInteractionEnabled = false
        unavailableRow.addSubview(unavailableDetailLabel)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.panelClip.backgroundColor = AppTheme.surface
            self.panelClip.layer.borderColor = AppTheme.border.cgColor
            self.headerBar.backgroundColor = AppTheme.surface
            self.headerDivider.backgroundColor = AppTheme.border
            self.infoGroupContainer.backgroundColor = AppTheme.modeRest
            self.infoDivider.backgroundColor = AppTheme.border
            self.keepTemplateDivider.backgroundColor = AppTheme.border
            self.asZipDivider.backgroundColor = AppTheme.border
            self.unavailableDivider.backgroundColor = AppTheme.border
        }
    }

    @objc private func keepTemplateSwitchChanged(_ sender: PencilSwitch) {
        onInteraction?(sender, sender.wasPressedByPencil)
    }

    @objc private func asZipSwitchChanged(_ sender: PencilSwitch) {
        onInteraction?(sender, sender.wasPressedByPencil)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:selectedPageCount:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdropView.frame = bounds

        let side = min(min(bounds.width - 56, bounds.height - 72), 620)
        let clampedSide = max(280, round(side))
        panel.frame = CGRect(
            x: round((bounds.width - clampedSide) * 0.5),
            y: round((bounds.height - clampedSide) * 0.5),
            width: clampedSide,
            height: clampedSide)
        panelClip.frame = panel.bounds
        panel.layer.shadowPath = UIBezierPath(roundedRect: panel.bounds, cornerRadius: 24).cgPath

        let headerH: CGFloat = 58
        let divH: CGFloat = 1.0
        headerBar.frame = CGRect(x: 0, y: 0, width: clampedSide, height: headerH)
        let btnSide: CGFloat = 38
        closeButton.frame = CGRect(x: 14, y: (headerH - btnSide) * 0.5, width: btnSide, height: btnSide)
        confirmButton.frame = CGRect(x: clampedSide - 14 - btnSide, y: (headerH - btnSide) * 0.5, width: btnSide, height: btnSide)
        titleLabel.frame = CGRect(x: 62, y: 0, width: max(100, clampedSide - 124), height: headerH)
        headerDivider.frame = CGRect(x: 0, y: headerH - divH, width: clampedSide, height: divH)

        let pad: CGFloat = 24
        let availW = max(120, clampedSide - pad * 2)
        let gap: CGFloat = 16
        // V185 (#5): Uniform height across every row & crisp edge-to-edge 1pt dividers
        // at exact integer Y coordinates so no row or hairline varies in thickness.
        let rowH: CGFloat = 50
        let unavailableRowH: CGFloat = 56
        let showKeep = (selectedFormat == .pdf || selectedFormat == .image)
        let showZip = (selectedFormat == .image)
        // V222 (#8): „die Option ‚noch nicht verfügbar‘ entfernen" bei GoodNotes
        // Advanced — JETZT verfügbar. Übrig bleibt die Zeile nur beim normalen
        // GoodNotes-Typ („den normalen GodNotes-Typ sollst du noch nicht vorbereiten").
        let showUnavailable = (selectedFormat == .goodnotes)
        var optionH: CGFloat = 0
        if showKeep { optionH += divH + rowH }
        if showZip { optionH += divH + rowH }
        if showUnavailable { optionH += divH + unavailableRowH }
        let infoH = rowH + divH + rowH + optionH
        let infoGap: CGFloat = 18
        // V180: keep the format cards as compact as they were in V178
        // (V179 had stretched them to fill the square window).
        // V181 (#9): The four format types now sit at the TOP of the window.
        // V187 (#1): Slightly narrower cards shifted toward the center while keeping the same gap.
        let baseCardW = min(240, floor((availW - gap) * 0.5))
        let totalW = baseCardW * 2 + gap
        let cardW = max(120, baseCardW - 22)
        let cardH: CGFloat = 94
        let cardsTotalW = cardW * 2 + gap
        let gridH = cardH * 2 + gap
        let startX = round((clampedSide - totalW) * 0.5)
        let cardsStartX = round((clampedSide - cardsTotalW) * 0.5)
        let startY = round(headerH + 18)
        for (idx, card) in formatCards.enumerated() {
            let col = idx % 2
            let row = idx / 2
            let x = cardsStartX + CGFloat(col) * (cardW + gap)
            let y = startY + CGFloat(row) * (cardH + gap)
            card.frame = CGRect(x: x, y: y, width: cardW, height: cardH)
        }

        let infoY = startY + gridH + infoGap
        infoGroupContainer.frame = CGRect(x: startX, y: infoY, width: totalW, height: infoH)
        selectedPagesRow.frame = CGRect(x: 0, y: 0, width: totalW, height: rowH)
        let countW: CGFloat = 64
        selectedPagesTitleLabel.frame = CGRect(x: 17, y: 0, width: max(60, totalW - 34 - countW - 8), height: rowH)
        selectedPagesCountLabel.frame = CGRect(x: totalW - 17 - countW, y: 0, width: countW, height: rowH)
        infoDivider.frame = CGRect(x: 0, y: rowH, width: totalW, height: divH)
        let fileNameY = rowH + divH
        fileNameRow.frame = CGRect(x: 0, y: fileNameY, width: totalW, height: rowH)
        let fieldW = max(110, round(totalW * 0.52))
        fileNameTitleLabel.frame = CGRect(x: 17, y: 0, width: max(60, totalW - 34 - fieldW - 8), height: rowH)
        fileNameField.frame = CGRect(x: totalW - 17 - fieldW, y: 0, width: fieldW, height: rowH)

        // V181 (#9) / V185 (#5): Option rows under "Dateiname" — identical height (`rowH`)
        // and uniform full-width `1 pt` dividers reaching both container edges cleanly.
        var optY: CGFloat = fileNameY + rowH
        let switchW: CGFloat = 58
        let switchH: CGFloat = 34
        if showKeep {
            keepTemplateDivider.frame = CGRect(x: 0, y: optY, width: totalW, height: divH)
            optY += divH
            keepTemplateRow.frame = CGRect(x: 0, y: optY, width: totalW, height: rowH)
            keepTemplateTitleLabel.frame = CGRect(x: 17, y: 0, width: max(60, totalW - 34 - switchW - 16), height: rowH)
            keepTemplateSwitch.frame = CGRect(x: totalW - 14 - switchW, y: round((rowH - switchH) * 0.5), width: switchW, height: switchH)
            keepTemplateDivider.alpha = 1
            keepTemplateRow.alpha = 1
            keepTemplateSwitch.isEnabled = true
            keepTemplateRow.isUserInteractionEnabled = true
            optY += rowH
        } else {
            keepTemplateDivider.alpha = 0
            keepTemplateRow.alpha = 0
            keepTemplateSwitch.isEnabled = false
            keepTemplateRow.isUserInteractionEnabled = false
            keepTemplateDivider.frame = CGRect(x: 0, y: optY, width: totalW, height: 0)
            keepTemplateRow.frame = CGRect(x: 0, y: optY, width: totalW, height: 0)
        }
        if showZip {
            asZipDivider.frame = CGRect(x: 0, y: optY, width: totalW, height: divH)
            optY += divH
            asZipRow.frame = CGRect(x: 0, y: optY, width: totalW, height: rowH)
            asZipTitleLabel.frame = CGRect(x: 17, y: 0, width: max(60, totalW - 34 - switchW - 16), height: rowH)
            asZipSwitch.frame = CGRect(x: totalW - 14 - switchW, y: round((rowH - switchH) * 0.5), width: switchW, height: switchH)
            asZipDivider.alpha = 1
            asZipRow.alpha = 1
            asZipSwitch.isEnabled = true
            asZipRow.isUserInteractionEnabled = true
            optY += rowH
        } else {
            asZipDivider.alpha = 0
            asZipRow.alpha = 0
            asZipSwitch.isEnabled = false
            asZipRow.isUserInteractionEnabled = false
            asZipRow.frame = CGRect(x: 0, y: optY, width: totalW, height: 0)
            asZipDivider.frame = CGRect(x: 0, y: optY, width: totalW, height: 0)
        }
        if showUnavailable {
            unavailableDivider.frame = CGRect(x: 0, y: optY, width: totalW, height: divH)
            optY += divH
            unavailableRow.frame = CGRect(x: 0, y: optY, width: totalW, height: unavailableRowH)
            let iconSize: CGFloat = 20
            unavailableIconView.frame = CGRect(x: 17, y: round((unavailableRowH - iconSize) * 0.5), width: iconSize, height: iconSize)
            unavailableTitleLabel.frame = CGRect(x: 47, y: 9, width: max(60, totalW - 64), height: 20)
            unavailableDetailLabel.frame = CGRect(x: 47, y: 29, width: max(60, totalW - 64), height: 18)
            unavailableDivider.alpha = 1
            unavailableRow.alpha = 1
        } else {
            unavailableDivider.alpha = 0
            unavailableRow.alpha = 0
            unavailableRow.frame = CGRect(x: 0, y: optY, width: totalW, height: 0)
            unavailableDivider.frame = CGRect(x: 0, y: optY, width: totalW, height: 0)
        }
    }

    @objc private func fileNameRowTapped() {
        fileNameField.becomeFirstResponder()
    }

    @objc private func fileNameDoneTapped() {
        fileNameField.resignFirstResponder()
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    @objc private func formatCardTapped(_ sender: ExportFormatOptionCard) {
        onInteraction?(sender, sender.wasPressedByPencil)
        selectedFormat = sender.option
        for card in formatCards {
            card.isSelectedOption = (card.option == sender.option)
        }
        // V181 (#9): Animate the appearing/disappearing option rows below "Dateiname".
        setNeedsLayout()
        UIView.animate(withDuration: 0.3, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseInOut]) {
            self.layoutIfNeeded()
        }
    }

    func presentAnimated() {
        backdropView.alpha = 0
        panel.alpha = 0
        panel.transform = .identity
        UIView.animate(withDuration: 0.22, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
            self.backdropView.alpha = 1
            self.panel.alpha = 1
        }
    }

    func dismissAnimated(completion: @escaping () -> Void) {
        if fileNameField.isFirstResponder {
            fileNameField.resignFirstResponder()
        }
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseIn]) {
            self.backdropView.alpha = 0
            self.panel.alpha = 0
        } completion: { _ in
            self.removeFromSuperview()
            completion()
        }
    }

    @objc private func closeButtonTapped() {
        onInteraction?(closeButton, closeButton.wasPressedByPencil)
        onDismiss?()
    }

    @objc private func confirmButtonTapped() {
        guard !isExportInProgress else { return }
        onInteraction?(confirmButton, confirmButton.wasPressedByPencil)
        let rawName = fileNameField.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let request = ExportJobRequest(
            format: selectedFormat,
            fileName: rawName.isEmpty ? "Dokument" : rawName,
            keepTemplate: keepTemplateSwitch.isOn,
            asZip: asZipSwitch.isOn,
            pageCount: selectedPageCount)
        if selectedFormat == .pdf || selectedFormat == .image || selectedFormat == .goodnotesAdvanced {
            setExportInProgress(true)
        }
        onConfirm?(request)
    }
}

// MARK: - 8c. V177 Bar 2 Overflow Popover ("Werkzeuge" / "Zubehör")

final class Bar2OverflowPopoverViewController: UIViewController, BubbleHostedPanel {
    enum Mode {
        case normalTools(items: [Bar2NormalTool], active: Bar2NormalTool?, onSelect: (Bar2NormalTool, Bool) -> Void)
        case accessories(items: [Bar2AccessoryTool], activeSet: Set<Bar2AccessoryTool>, onSelect: (Bar2AccessoryTool, Bool) -> Void)
        /// V182 (#9) / V184 (#6): „Stifte“ — entfernte Stift-Werkzeuge temporär auswählbar
        /// (analog zu Werkzeuge & Zubehör, ohne sie dauerhaft wieder hinzuzufügen).
        case penTools(items: [PenFamily], active: PenFamily?, onSelect: (PenFamily, Bool) -> Void)
    }

    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onFeedback: ((UIView, Bool) -> Void)?

    private var mode: Mode
    private let titleLabel = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let scrollView = BubbleScrollView()
    private var rows: [(button: AccessoryButton, icon: UIImageView, label: UILabel, check: UIImageView, divider: UIView?)] = []

    init(mode: Mode) {
        self.mode = mode
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = desiredSize()
    }

    required init?(coder: NSCoder) { fatalError("Use init(mode:)") }

    func update(mode: Mode) {
        self.mode = mode
        rebuildRows()
        preferredContentSize = desiredSize()
        if isViewLoaded && view.window != nil {
            view.setNeedsLayout()
            onBubbleSizeChange?()
        }
    }

    private var rowCount: Int {
        switch mode {
        case .normalTools(let items, _, _): return items.count
        case .accessories(let items, _, _): return items.count
        case .penTools(let items, _, _): return items.count
        }
    }

    private func desiredSize() -> CGSize {
        let count = max(1, rowCount)
        let contentH = CGFloat(count) * 50 + 8
        return CGSize(width: 248, height: min(370, 68 + contentH + 8))
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppTheme.surface

        switch mode {
        case .normalTools: titleLabel.text = "Werkzeuge"
        case .accessories: titleLabel.text = "Zubehör"
        case .penTools: titleLabel.text = "Stifte"
        }
        titleLabel.font = AppTheme.futuraDemi(20)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        view.addSubview(titleLabel)

        closeButton.setSymbol(name: "xmark", pointSize: 13.5, weight: .semibold)
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        view.addSubview(closeButton)

        scrollView.showsVerticalScrollIndicator = true
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.alwaysBounceVertical = false
        scrollView.backgroundColor = .clear
        view.addSubview(scrollView)

        rebuildRows()
    }

    private func rebuildRows() {
        for r in rows {
            r.button.removeFromSuperview()
            r.divider?.removeFromSuperview()
        }
        rows.removeAll()

        let checkCfg = UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        let items: [(title: String, assetName: String, isSelected: Bool, tag: Int)] = {
            switch mode {
            case .normalTools(let list, let active, _):
                titleLabel.text = "Werkzeuge"
                return list.enumerated().map { ($0.element.title, $0.element.assetName, $0.element == active, $0.offset) }
            case .accessories(let list, let activeSet, _):
                titleLabel.text = "Zubehör"
                return list.enumerated().map { ($0.element.title, $0.element.assetName, activeSet.contains($0.element), $0.offset) }
            case .penTools(let list, let active, _):
                titleLabel.text = "Stifte"
                return list.enumerated().map { ($0.element.listTitle, $0.element.overflowAsset, $0.element == active, $0.offset) }
            }
        }()

        for (i, entry) in items.enumerated() {
            let row = AccessoryButton(frame: .zero)
            row.tag = entry.tag
            row.restingColor = entry.isSelected ? AppTheme.penSelection.withAlphaComponent(0.14) : AppTheme.modeRest
            row.hoverSurfaceColor = AppTheme.hover
            row.pressedSurfaceColor = AppTheme.pressed
            row.layer.cornerRadius = 16
            if #available(iOS 13.0, *) {
                var mask: CACornerMask = []
                if i == 0 { mask.formUnion([.layerMinXMinYCorner, .layerMaxXMinYCorner]) }
                if i == items.count - 1 { mask.formUnion([.layerMinXMaxYCorner, .layerMaxXMaxYCorner]) }
                row.layer.maskedCorners = mask
            }
            row.addTarget(self, action: #selector(rowTapped(_:)), for: .touchUpInside)

            let iconImg: UIImage?
            if entry.assetName == "B09ZoomView" {
                iconImg = BlattwerkArtwork.image(entry.assetName, selected: false, traits: traitCollection)?
                    .withTintColor(AppTheme.penSelection, renderingMode: .alwaysOriginal)
            } else {
                iconImg = BlattwerkArtwork.image(entry.assetName, selected: true, traits: traitCollection)?
                    .withRenderingMode(.alwaysOriginal)
            }
            let icon = UIImageView(image: iconImg)
            icon.contentMode = .scaleAspectFit
            icon.isUserInteractionEnabled = false
            row.addSubview(icon)

            let lbl = UILabel()
            lbl.text = entry.title
            lbl.font = AppTheme.futuraMedium(15.5)
            lbl.textColor = entry.isSelected ? AppTheme.selected : AppTheme.ink
            lbl.isUserInteractionEnabled = false
            row.addSubview(lbl)

            let check = UIImageView(image: UIImage(systemName: "checkmark.circle.fill", withConfiguration: checkCfg))
            check.tintColor = AppTheme.penSelection
            check.contentMode = .scaleAspectFit
            check.isUserInteractionEnabled = false
            check.isHidden = !entry.isSelected
            row.addSubview(check)

            scrollView.addSubview(row)

            var divider: UIView?
            if i > 0 {
                let d = UIView()
                d.backgroundColor = AppTheme.border
                d.isUserInteractionEnabled = false
                scrollView.addSubview(d)
                divider = d
            }
            rows.append((row, icon, lbl, check, divider))
        }
        view.setNeedsLayout()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        let h = view.bounds.height
        guard w > 1, h > 1 else { return }
        titleLabel.frame = CGRect(x: 56, y: 15, width: max(1, w - 112), height: 38)
        closeButton.frame = CGRect(x: w - 64, y: 10, width: 50, height: 50)
        scrollView.frame = CGRect(x: 12, y: 66, width: max(1, w - 24), height: max(1, h - 76))

        let rowH: CGFloat = 50
        let gw = max(1, scrollView.bounds.width - 4)
        for (i, r) in rows.enumerated() {
            let y = CGFloat(i) * rowH + 4
            // V184 (#10): Transform-safe frame update so Apple Pencil hover/press scaling never inflates rows.
            r.button.setRestingFrame(CGRect(x: 2, y: y, width: gw, height: rowH))
            r.icon.frame = CGRect(x: 14, y: (rowH - 24) * 0.5, width: 24, height: 24)
            r.label.frame = CGRect(x: 48, y: 0, width: max(1, gw - 84), height: rowH)
            r.check.frame = CGRect(x: max(1, gw - 34), y: (rowH - 22) * 0.5, width: 22, height: 22)
            r.divider?.frame = CGRect(x: 2, y: y, width: gw, height: 1)
        }
        scrollView.contentSize = CGSize(width: scrollView.bounds.width,
                                        height: CGFloat(rows.count) * rowH + 8)
    }

    @objc private func rowTapped(_ sender: AccessoryButton) {
        onFeedback?(sender, sender.wasPressedByPencil)
        let idx = sender.tag
        let wasPencil = sender.wasPressedByPencil
        switch mode {
        case .normalTools(let items, _, let onSelect):
            guard items.indices.contains(idx) else { return }
            let picked = items[idx]
            PopoverChrome.dismiss(self)
            onSelect(picked, wasPencil)
        case .accessories(let items, _, let onSelect):
            guard items.indices.contains(idx) else { return }
            let picked = items[idx]
            PopoverChrome.dismiss(self)
            onSelect(picked, wasPencil)
        case .penTools(let items, _, let onSelect):
            guard items.indices.contains(idx) else { return }
            let picked = items[idx]
            PopoverChrome.dismiss(self)
            onSelect(picked, wasPencil)
        }
    }

    @objc private func closeTapped() {
        onFeedback?(closeButton, closeButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
    }
}

// MARK: - 9. V109 (#11) / V176 / V177 App-Wide "Einstellungen" Modal Window

/// V235 (#3g): Zeile der Handschriften-Liste („Eigene Handschrift“ in den
/// Einstellungen) — Name + Glyphen-Stand, dazu Bearbeiten (öffnet das
/// Übungsdokument), Umbenennen, Löschen und Drag-&-Drop-Sortierung per Griff.
private final class HandwritingListRowView: UIView {
    var onEdit: (() -> Void)?
    var onRename: (() -> Void)?
    var onDelete: (() -> Void)?
    var onDragBegan: ((UIPanGestureRecognizer) -> Void)?
    var onDragChanged: ((UIPanGestureRecognizer) -> Void)?
    var onDragEnded: ((UIPanGestureRecognizer) -> Void)?

    private let backgroundPill = UIView()
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private let editButton = UIButton(type: .system)
    private let renameButton = UIButton(type: .system)
    private let deleteButton = UIButton(type: .system)
    private let dragHandle = UIImageView()
    private let dragTouchArea = UIView()

    init(title: String, detail: String, cornerMask: CACornerMask) {
        super.init(frame: .zero)
        backgroundPill.backgroundColor = AppTheme.modeRest
        backgroundPill.layer.cornerRadius = 25
        backgroundPill.layer.cornerCurve = .continuous
        backgroundPill.layer.maskedCorners = cornerMask
        addSubview(backgroundPill)

        titleLabel.text = title
        titleLabel.font = AppTheme.futuraDemi(15)
        titleLabel.textColor = AppTheme.ink
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.75
        backgroundPill.addSubview(titleLabel)

        detailLabel.text = detail
        detailLabel.font = AppTheme.futuraMedium(11.5)
        detailLabel.textColor = AppTheme.muted
        backgroundPill.addSubview(detailLabel)

        editButton.setTitle("Bearbeiten", for: .normal)
        editButton.titleLabel?.font = AppTheme.futuraDemi(13.5)
        editButton.setTitleColor(AppTheme.penSelection, for: .normal)
        editButton.addTarget(self, action: #selector(editTapped), for: .touchUpInside)
        backgroundPill.addSubview(editButton)

        let pencilCfg = UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        renameButton.setImage(UIImage(systemName: "pencil", withConfiguration: pencilCfg), for: .normal)
        renameButton.tintColor = AppTheme.muted
        renameButton.accessibilityLabel = "Handschrift umbenennen"
        renameButton.addTarget(self, action: #selector(renameTapped), for: .touchUpInside)
        backgroundPill.addSubview(renameButton)

        let trashCfg = UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        deleteButton.setImage(UIImage(systemName: "trash", withConfiguration: trashCfg), for: .normal)
        deleteButton.tintColor = .systemRed
        deleteButton.accessibilityLabel = "Handschrift löschen"
        deleteButton.addTarget(self, action: #selector(deleteTapped), for: .touchUpInside)
        backgroundPill.addSubview(deleteButton)

        dragHandle.image = UIImage(systemName: "line.3.horizontal",
                                   withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        dragHandle.tintColor = AppTheme.muted
        dragHandle.contentMode = .scaleAspectFit
        dragHandle.isUserInteractionEnabled = false
        backgroundPill.addSubview(dragHandle)

        dragTouchArea.backgroundColor = .clear
        backgroundPill.addSubview(dragTouchArea)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        dragTouchArea.addGestureRecognizer(pan)
    }

    required init?(coder: NSCoder) { fatalError("Use init(title:detail:cornerMask:)") }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began: onDragBegan?(gesture)
        case .changed: onDragChanged?(gesture)
        case .ended, .cancelled, .failed: onDragEnded?(gesture)
        default: break
        }
    }

    @objc private func editTapped() { onEdit?() }
    @objc private func renameTapped() { onRename?() }
    @objc private func deleteTapped() { onDelete?() }

    /// Transform-sicheres Setzen des Ruhe-Frames (bounds+center statt frame).
    func setRestingFrame(_ rect: CGRect) {
        if bounds.size != rect.size {
            bounds = CGRect(origin: .zero, size: rect.size)
        }
        let newCenter = CGPoint(x: rect.midX, y: rect.midY)
        if center != newCenter { center = newCenter }
    }

    func setDragging(_ dragging: Bool) {
        UIView.animate(withDuration: 0.14, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.transform = dragging ? CGAffineTransform(scaleX: 1.02, y: 1.02) : .identity
            self.backgroundPill.backgroundColor = dragging ? AppTheme.surface : AppTheme.modeRest
            self.layer.shadowOpacity = dragging ? 0.18 : 0
            self.layer.shadowRadius = dragging ? 10 : 0
            self.layer.shadowOffset = CGSize(width: 0, height: 4)
            self.layer.shadowColor = UIColor.black.cgColor
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let h = bounds.height
        backgroundPill.frame = bounds
        dragTouchArea.frame = CGRect(x: w - 44, y: 0, width: 44, height: h)
        dragHandle.frame = CGRect(x: w - 31, y: (h - 18) * 0.5, width: 18, height: 18)
        renameButton.frame = CGRect(x: w - 44 - 34, y: (h - 34) * 0.5, width: 34, height: 34)
        deleteButton.frame = CGRect(x: w - 44 - 68, y: (h - 34) * 0.5, width: 34, height: 34)
        editButton.frame = CGRect(x: w - 44 - 68 - 86, y: (h - 36) * 0.5, width: 86, height: 36)
        let textW = max(60, editButton.frame.minX - 12 - 16)
        titleLabel.frame = CGRect(x: 16, y: 6, width: textW, height: 19)
        detailLabel.frame = CGRect(x: 16, y: titleLabel.frame.maxY + 1, width: textW, height: 16)
    }
}

private final class ToolbarCustomizeRowView: UIView {
    enum ActionKind {
        case none
        case remove(enabled: Bool)
        case add
    }

    var onAction: ((Bool) -> Void)?
    var onTrailingAction: ((Bool) -> Void)?
    var onDragBegan: ((UIPanGestureRecognizer) -> Void)?
    var onDragChanged: ((UIPanGestureRecognizer) -> Void)?
    var onDragEnded: ((UIPanGestureRecognizer) -> Void)?
    /// V182 (#4): Stable identity for the settings row slide/grow/shrink animations.
    var rowKey: String = ""
    var currentTrailingText: String? { trailingText }
    /// V182 (#4): True while the settings-list row transition animation runs.
    var isAnimatingRowTransition = false
    /// V182 (#4): Full-row tap target used by „Hinzufügen“ rows (managed on reuse).
    private var rowAddTapGesture: UITapGestureRecognizer?

    private let backgroundPill = UIView()
    private let actionButton = UIButton(type: .system)
    private let trailingButton = RoundedActionButton(frame: .zero)
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let dragHandle = UIImageView()
    private let dragTouchArea = UIView()
    private var showsDragHandle = false
    private var actionKind: ActionKind = .none
    private var wasPressedByPencil = false
    private let trailingText: String?

    init(title: String,
         assetName: String?,
         action: ActionKind,
         showsDragHandle: Bool,
         interactiveRow: Bool,
         cornerMask: CACornerMask,
         trailingText: String? = nil) {
        self.actionKind = action
        self.showsDragHandle = showsDragHandle
        self.trailingText = trailingText
        super.init(frame: .zero)
        isUserInteractionEnabled = interactiveRow

        backgroundPill.backgroundColor = AppTheme.modeRest
        backgroundPill.layer.cornerRadius = 25 // V181 (#3): maximal rounding, but connected rows
        backgroundPill.layer.cornerCurve = .continuous   // only round the card-outer corners.
        backgroundPill.layer.maskedCorners = cornerMask
        addSubview(backgroundPill)

        switch action {
        case .none:
            actionButton.isHidden = true
        case .remove(let enabled):
            let cfg = UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)
            actionButton.setImage(UIImage(systemName: "minus.circle.fill", withConfiguration: cfg), for: .normal)
            actionButton.tintColor = .systemRed
            actionButton.isEnabled = enabled
            actionButton.alpha = enabled ? 1.0 : 0.28
        case .add:
            let cfg = UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)
            actionButton.setImage(UIImage(systemName: "plus.circle.fill", withConfiguration: cfg), for: .normal)
            actionButton.tintColor = AppTheme.penSelection
            actionButton.isEnabled = true
        }
        actionButton.addTarget(self, action: #selector(actionTapped), for: .touchUpInside)
        backgroundPill.addSubview(actionButton)

        if let assetName {
            if !interactiveRow {
                let baseName = assetName.hasSuffix("Black") ? String(assetName.dropLast(5)) : assetName
                let disabledImg = BlattwerkArtwork.image(baseName, selected: false, traits: traitCollection)?
                    .withTintColor(AppTheme.muted.withAlphaComponent(0.55), renderingMode: .alwaysOriginal)
                iconView.image = disabledImg
            } else if assetName == "B09ZoomView" {
                iconView.image = BlattwerkArtwork.image(assetName, selected: false, traits: traitCollection)?
                    .withTintColor(AppTheme.penSelection, renderingMode: .alwaysOriginal)
            } else {
                iconView.image = BlattwerkArtwork.image(assetName, selected: true, traits: traitCollection)?
                    .withRenderingMode(.alwaysOriginal)
            }
            iconView.contentMode = .scaleAspectFit
            iconView.isUserInteractionEnabled = false
            backgroundPill.addSubview(iconView)
        } else {
            iconView.isHidden = true
        }

        titleLabel.text = title
        titleLabel.font = AppTheme.futuraDemi(15)
        titleLabel.textColor = interactiveRow ? AppTheme.ink : AppTheme.muted
        titleLabel.isUserInteractionEnabled = false
        backgroundPill.addSubview(titleLabel)

        if let trailingText {
            // V184 (#5): Verwalten-Button — länger, grüner Hintergrund, weißer Text,
            // auch verfügbar wenn Stift von der Liste entfernt ist.
            trailingButton.setLabel(trailingText, color: .white)
            trailingButton.restingColor = UIColor.systemGreen
            trailingButton.hoverSurfaceColor = UIColor.systemGreen.withAlphaComponent(0.86)
            trailingButton.pressedSurfaceColor = UIColor.systemGreen.withAlphaComponent(0.72)
            trailingButton.showsArrow = false
            trailingButton.arrowTintColor = .white
            trailingButton.setDetailValue(nil)
            trailingButton.usesFullPillCorners = true
            trailingButton.addTarget(self, action: #selector(trailingTapped), for: .touchUpInside)
            backgroundPill.addSubview(trailingButton)
        } else {
            trailingButton.isHidden = true
        }

        let gripCfg = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        dragHandle.image = UIImage(systemName: "line.3.horizontal", withConfiguration: gripCfg)
        dragHandle.tintColor = AppTheme.muted
        dragHandle.contentMode = .scaleAspectFit
        dragHandle.isHidden = !showsDragHandle
        dragHandle.isUserInteractionEnabled = false
        backgroundPill.addSubview(dragHandle)

        dragTouchArea.backgroundColor = .clear
        dragTouchArea.isHidden = !showsDragHandle
        backgroundPill.addSubview(dragTouchArea)

        if showsDragHandle {
            let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
            pan.maximumNumberOfTouches = 1
            dragTouchArea.addGestureRecognizer(pan)
        } else if case .add = action {
            let tap = UITapGestureRecognizer(target: self, action: #selector(rowAddTapped))
            backgroundPill.addGestureRecognizer(tap)
            rowAddTapGesture = tap
        }

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.backgroundPill.backgroundColor = AppTheme.modeRest
            if let assetName {
                if !interactiveRow {
                    let baseName = assetName.hasSuffix("Black") ? String(assetName.dropLast(5)) : assetName
                    self.iconView.image = BlattwerkArtwork.image(baseName, selected: false, traits: self.traitCollection)?
                        .withTintColor(AppTheme.muted.withAlphaComponent(0.55), renderingMode: .alwaysOriginal)
                } else if assetName == "B09ZoomView" {
                    self.iconView.image = BlattwerkArtwork.image(assetName, selected: false, traits: self.traitCollection)?
                        .withTintColor(AppTheme.penSelection, renderingMode: .alwaysOriginal)
                } else {
                    self.iconView.image = BlattwerkArtwork.image(assetName, selected: true, traits: self.traitCollection)?
                        .withRenderingMode(.alwaysOriginal)
                }
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(...)") }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        wasPressedByPencil = touches.contains { $0.type == .pencil }
        super.touchesBegan(touches, with: event)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let h = bounds.height
        backgroundPill.frame = bounds
        var leftX: CGFloat = 16
        if !actionButton.isHidden {
            actionButton.frame = CGRect(x: 8, y: (h - 36) * 0.5, width: 36, height: 36)
            leftX = actionButton.frame.maxX + 6
        }
        if !iconView.isHidden {
            iconView.frame = CGRect(x: leftX, y: (h - 24) * 0.5, width: 24, height: 24)
            leftX = iconView.frame.maxX + 12
        }
        var rightEdge = w - 16
        if showsDragHandle {
            dragTouchArea.frame = CGRect(x: w - 48, y: 0, width: 48, height: h)
            dragHandle.frame = CGRect(x: w - 34, y: (h - 18) * 0.5, width: 18, height: 18)
            rightEdge = dragTouchArea.frame.minX - 6
        }
        if !trailingButton.isHidden {
            // V184 (#5): Longer green pill button for "Verwalten", transform-safe layout.
            let tw: CGFloat = 114
            let th: CGFloat = 30
            trailingButton.setRestingFrame(CGRect(x: rightEdge - tw, y: (h - th) * 0.5, width: tw, height: th))
            rightEdge = rightEdge - tw - 8
        }
        titleLabel.frame = CGRect(x: leftX, y: 0, width: max(20, rightEdge - leftX), height: h)
    }

    /// V182 (#4): Aktualisiert einen wiederverwendeten Result-Row in place,
    /// damit Listen-Add/Remove animiert statt komplett neu aufgebaut zu werden.
    func reconfigure(action: ActionKind, showsDragHandle: Bool, cornerMask: CACornerMask) {
        actionKind = action
        switch action {
        case .none:
            actionButton.isHidden = true
        case .remove(let enabled):
            let cfg = UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)
            actionButton.setImage(UIImage(systemName: "minus.circle.fill", withConfiguration: cfg), for: .normal)
            actionButton.tintColor = .systemRed
            actionButton.isEnabled = enabled
            actionButton.alpha = enabled ? 1.0 : 0.28
            actionButton.isHidden = false
        case .add:
            let cfg = UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)
            actionButton.setImage(UIImage(systemName: "plus.circle.fill", withConfiguration: cfg), for: .normal)
            actionButton.tintColor = AppTheme.penSelection
            actionButton.isEnabled = true
            actionButton.alpha = 1.0
            actionButton.isHidden = false
        }
        self.showsDragHandle = showsDragHandle
        dragHandle.isHidden = !showsDragHandle
        dragTouchArea.isHidden = !showsDragHandle
        backgroundPill.layer.maskedCorners = cornerMask
        // „Hinzufügen“ rows need the full-row tap target even after reuse.
        if case .add = action {
            if rowAddTapGesture == nil {
                let tap = UITapGestureRecognizer(target: self, action: #selector(rowAddTapped))
                backgroundPill.addGestureRecognizer(tap)
                rowAddTapGesture = tap
            }
        } else if let tap = rowAddTapGesture {
            backgroundPill.removeGestureRecognizer(tap)
            rowAddTapGesture = nil
        }
    }

    /// V182 (#4): Transform-safe resting-frame setter (same technique as AccessoryButton),
    /// suppressed while the row transition animation runs so frames stay hand-driven.
    func setRestingFrame(_ rect: CGRect) {
        guard !isAnimatingRowTransition else { return }
        let newSize = rect.size
        let newCenter = CGPoint(x: rect.midX, y: rect.midY)
        if bounds.size != newSize {
            bounds = CGRect(origin: .zero, size: newSize)
        }
        if center != newCenter {
            center = newCenter
        }
    }

    func setDragging(_ dragging: Bool) {
        UIView.animate(withDuration: 0.14, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.transform = dragging ? CGAffineTransform(scaleX: 1.02, y: 1.02) : .identity
            self.backgroundPill.backgroundColor = dragging ? AppTheme.surface : AppTheme.modeRest
            self.layer.shadowOpacity = dragging ? 0.18 : 0
            self.layer.shadowRadius = dragging ? 10 : 0
            self.layer.shadowOffset = CGSize(width: 0, height: 4)
            self.layer.shadowColor = UIColor.black.cgColor
        }
    }

    @objc private func actionTapped() {
        onAction?(wasPressedByPencil)
    }

    @objc private func trailingTapped() {
        onTrailingAction?(wasPressedByPencil)
    }

    @objc private func rowAddTapped() {
        onAction?(wasPressedByPencil)
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began: onDragBegan?(gesture)
        case .changed: onDragChanged?(gesture)
        case .ended, .cancelled, .failed: onDragEnded?(gesture)
        default: break
        }
    }
}

final class SettingsModalOverlayView: UIView, UITextViewDelegate {
    var onDismiss: (() -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?
    /// V187 (#10): Closes Settings immediately and opens "Mehr Vorlagen" directly in Edit mode.
    var onManageTemplates: (() -> Void)?
    /// V191 (#19): Closes Settings immediately and opens "Umschlag-Vorlagen" directly in Edit mode.
    var onManageCoverTemplates: (() -> Void)?
    /// V233 (#6): „Handschrift hinzufügen“ liefert den bestätigten Namen an den Host
    /// (der Editor erzeugt daraus einen nicht gespeicherten Sondertabs).
    var onAddHandwriting: ((String) -> Void)?
    /// V235 (#3g): „Bearbeiten“ an einer fertigen Handschrift — der Host öffnet
    /// das verknüpfte Übungsdokument als oberen Tab.
    var onOpenHandwritingDocument: ((UUID) -> Void)?

    private enum Route: Equatable {
        case root
        case documentEditing
        case toolbar
        case lasso
        case stylus
        case stylusSensitivity
        case hoverPreview
        case doubleTapAction
        case squeezeAction
        case paletteQuickActions
        case paletteTools
        case stylusTools
        case language
        case help
        /// V211 (#6): „Papierkorb INS Einstellungen-Fenster integriert" — eigene Route
        /// mit Rechts-nach-links-Slide wie alle Settings-Untermenüs.
        case trash
        case templatesManage
        /// V210 (#6): „Besondere Funktionen" → „Eigene Handschrift" (leeres Untermenü).
        case ownHandwriting
        /// V223 (#8f): „Besondere Funktionen" → „KI-Anbieter" (Groq/Keiner + API-Keys).
        case aiProvider
        case aiProviderChoice
        case aiKeys
        /// V227 (#7): „Personalität\" — große Textbox unter „KI-Anbieter\".
        case aiPersonality
        /// V238 (#5): Eigene (leere) Seite je Werkzeug-Eintrag unter
        /// „Werkzeuge" der Dokumentbearbeitung (vorher: alle zur Werkzeugleiste).
        case docEditTool(String)

        var title: String {
            switch self {
            case .root: return "Einstellungen"
            case .documentEditing: return "Editor"
            case .toolbar: return "Werkzeugleiste"
            case .lasso: return "Lasso"
            case .stylus: return "Stift"
            case .stylusSensitivity: return "Empfindlichkeit"
            case .hoverPreview: return "Strichvorschau beim Hovern"
            case .doubleTapAction: return "Doppeltippen auf den Stift"
            case .squeezeAction: return "Zusammendrücken des Stifts"
            case .paletteQuickActions: return "Schnellaktionen anpassen"
            case .paletteTools: return "Werkzeuge anpassen"
            case .stylusTools: return "Stiftwerkzeuge"
            case .language: return "Sprache"
            case .help: return "Hilfe"
            case .trash: return "Papierkorb"
            case .templatesManage: return "Vorlagen verwalten"
            case .ownHandwriting: return "Eigene Handschrift"
            case .aiProvider: return "KI-Anbieter"
            case .aiProviderChoice: return "Anbieter"
            case .aiKeys: return "API-Keys"
            case .aiPersonality: return "Personalität"
            case .docEditTool(let title): return title
            }
        }
    }

    private let backdropView = UIView()
    private let panel = UIView()
    private let panelClip = UIView()
    private let headerBar = UIView()
    private let backButton = GlassBackButton(frame: .zero)
    private let closeButton = GlassCloseButton(frame: .zero)
    private let titleLabel = UILabel()
    private let headerDivider = UIView()
    private let pageViewport = UIView()

    // Route Stack
    private var routeStack: [Route] = [.root]
    private var currentPageView: UIView?
    private var transitionEpoch: UInt64 = 0

    // Root Page Views
    private let rootScroll = BubbleScrollView()
    private let rootDocEditButton = RoundedActionButton(frame: .zero)
    private let rootDivider1 = UIView()
    private let rootStylusButton = RoundedActionButton(frame: .zero)
    private let rootDividerTemplates = UIView()
    private let rootManageTemplatesButton = RoundedActionButton(frame: .zero)
    private let rootDividerCoverTemplates = UIView()
    private let rootManageCoverTemplatesButton = RoundedActionButton(frame: .zero)
    // V200 (#9): "Vorlagen verwalten" sub-menu (Papier / Umschlag).
    private let templatesManageScroll = BubbleScrollView()
    private let templatesPaperButton = RoundedActionButton(frame: .zero)
    private let templatesCoverDivider = UIView()
    private let templatesCoverButton = RoundedActionButton(frame: .zero)
    private let rootDivider2 = UIView()
    private let rootLanguageButton = RoundedActionButton(frame: .zero)
    private let rootOtherSectionLabel = UILabel()
    // V210 (#6): „Besondere Funktionen" (über „Anderes") + „Papierkorb" (in „Anderes",
    // über „Hilfe") + leeres Untermenü „Eigene Handschrift" mit Beschreibungstext.
    private let specialSectionLabel = UILabel()
    private let ownHandwritingButton = RoundedActionButton(frame: .zero)
    private let trashButton = RoundedActionButton(frame: .zero)
    private let rootDividerTrash = UIView()
    private let trashContentView = TrashWindowView(frame: .zero)
    private let handwritingScroll = BubbleScrollView()
    private let handwritingDescriptionLabel = UILabel()
    /// V214 (#7): grüne Option „Handschrift hinzufügen" (Apple-Eingabe „Benenne deine
    /// Handschrift:") — Bestätigen/Abbrechen schließt nur die Eingabe.
    private let addHandwritingButton = RoundedActionButton(frame: .zero)
    /// V235 (#3g): Zähler über der Liste („X erstellte Handschriften“) + Leer-Zustand.
    private let handwritingCountLabel = UILabel()
    private let handwritingEmptyLabel = RoundedActionButton(frame: .zero)
    private var handwritingRows: [HandwritingListRowView] = []
    private var handwritingDividers: [UIView] = []
    // V223 (#8f): „Besondere Funktionen" → „KI-Anbieter" — Untermenü mit der Option
    // „Anbieter" (Groq/Keiner); bei Groq zusätzlich API-Key-Verwaltung (Keychain).
    private let aiProviderButton = RoundedActionButton(frame: .zero)
    private let aiProviderScroll = BubbleScrollView()
    private let aiProviderRowButton = RoundedActionButton(frame: .zero)
    private let aiProviderKeysDivider = UIView()
    private let aiProviderKeysRowButton = RoundedActionButton(frame: .zero)
    // V227 (#7): „Anbieter" ist eine eigene Option; darunter die verbundene
    // Gruppe [API-Keys | Personalität] (nur bei Groq).
    private let aiProviderPersonalityDivider = UIView()
    private let aiProviderPersonalityRowButton = RoundedActionButton(frame: .zero)
    private let aiProviderEmptyLabel = UILabel()
    private let aiProviderChoiceScroll = BubbleScrollView()
    private let aiProviderNoneButton = RoundedActionButton(frame: .zero)
    private let aiProviderGroqButton = RoundedActionButton(frame: .zero)
    // V225 (#5a): Trennlinie zwischen „Keiner" und „Groq".
    private let aiProviderChoiceDivider = UIView()
    // V225 (#5f): verbundene Gruppe „API-Key hinzufügen" + „Alle Keys löschen".
    private let aiAddDeleteDivider = UIView()
    private let aiKeysScroll = BubbleScrollView()
    private let aiKeysTutorialLabel = UILabel()
    private let aiAddKeyButton = RoundedActionButton(frame: .zero)
    private let aiKeysCountLabel = UILabel()
    private let aiDeleteAllKeysButton = RoundedActionButton(frame: .zero)
    // V224 (#6): Trennlinie „Eigene Handschrift" <-> „KI-Anbieter", Key-Namen-Liste
    // (Klick = Lösch-Bestätigung) + Limits-Hinweis. „Zurücksetzen" entfällt.
    private let aiHandwritingDivider = UIView()
    private var aiKeyListRows: [RoundedActionButton] = []
    /// V227 (#7): Haarlinien zwischen den verbundenen Key-Zeilen (2+ Cases =
    /// eine Gruppe mit Trennlinien statt getrennter Pills).
    private var aiKeyListDividers: [UIView] = []
    private var aiKeyListTransitionEpoch: UInt64 = 0
    private var isAIKeyListAnimating = false
    /// V226 (#6f): „Hinzugefügte Keys"-Titel über der Key-Liste.
    /// V227 (#7): Empty-State ist jetzt eine echte, nicht anklickbare Optionszeile
    /// („Noch keine Keys hinzugefügt") statt einer Fußzeilen-Beschriftung.
    private let aiKeyListTitleLabel = UILabel()
    private let aiKeyListEmptyLabel = RoundedActionButton(frame: .zero)
    // V227 (#7): Persönlichkeits-Seite (große Textbox + Zurücksetzen-Knopf).
    private let aiPersonalityScroll = BubbleScrollView()
    private let aiPersonalityTextView = UITextView(frame: .zero)
    private let aiPersonalityResetButton = RoundedActionButton(frame: .zero)
    // V229 (#4): „Alle Chatverläufe löschen" (rote Vollbreiten-Option unter
    // der Personalität) + kleiner, unveränderbarer System-Prompt daneben.
    private let aiDeleteAllChatsButton = RoundedActionButton(frame: .zero)
    private let aiSystemPromptLabel = UILabel()
    private let rootHelpButton = RoundedActionButton(frame: .zero)

    // Sprache Page Views
    private let languageScroll = BubbleScrollView()
    private let languageGermanButton = RoundedActionButton(frame: .zero)

    // Hilfe Page Views
    private let helpScroll = BubbleScrollView()
    private let helpResetButton = RoundedActionButton(frame: .zero)

    // Dokumentbearbeitung Page Views
    private let docEditScroll = BubbleScrollView()
    private let toolbarRowButton = RoundedActionButton(frame: .zero)
    private let docEditToolbarDivider = UIView()
    private let toolsSectionLabel = UILabel()
    private let lassoRowButton = RoundedActionButton(frame: .zero)
    /// V235 (#3i): Alle übrigen Werkzeuge/Zubehör als Einträge unter „Lasso“.
    private var docEditToolRows: [RoundedActionButton] = []
    private var docEditToolDividers: [UIView] = []
    /// V240 (#2): Trennlinie zwischen Lasso-Kopf und erstem Werkzeug-Eintrag
    /// (die Eintrags-Divider liegen nur UNTER den Einträgen selbst).
    private let docEditLassoDivider = UIView()

    // Werkzeugleiste Customization Page Views
    private let toolbarScroll = BubbleScrollView()
    private let toolbarHeaderLabel = UILabel()
    private let toolbarMandatoryLabel = UILabel()
    private var toolbarMandatoryRow: ToolbarCustomizeRowView?
    private let toolbarToolsLabel = UILabel()
    private var toolbarToolRows: [(tool: Bar2NormalTool, view: ToolbarCustomizeRowView, divider: UIView?)] = []
    private let toolbarAccessoriesLabel = UILabel()
    private var toolbarAccessoryRows: [(accessory: Bar2AccessoryTool, view: ToolbarCustomizeRowView, divider: UIView?)] = []
    private let toolbarEmptyAccessoriesLabel = UILabel()
    private let toolbarRestoreLabel = UILabel()
    private let toolbarAllAddedLabel = UILabel()
    private var toolbarRestoreRows: [(view: ToolbarCustomizeRowView, divider: UIView?)] = []
    private let toolbarResetButton = RoundedActionButton(frame: .zero)
    // V182 (#11): „Ziehen, um Seite hinzuzufügen“ combined option card (Standard: AUS)
    private let pullToAddCard = UIView()
    private let pullToAddTitle = UILabel()
    private let pullToAddSwitch = PencilSwitch(frame: .zero)

    // V182 (#9): Stiftwerkzeuge „Stifte“ Verwalten page views
    private let stylusToolsHeaderLabel = UILabel()
    private let stylusToolsListLabel = UILabel()
    private var stylusToolRows: [(tool: PenFamily, view: ToolbarCustomizeRowView, divider: UIView?)] = []
    private let stylusToolsRestoreLabel = UILabel()
    private let stylusToolsAllAddedLabel = UILabel()
    private var stylusToolRestoreRows: [(tool: PenFamily, view: ToolbarCustomizeRowView, divider: UIView?)] = []
    private let stylusToolsResetButton = RoundedActionButton(frame: .zero)

    /// V182 (#4) / V184 (#5): Set by settings actions right before they mutate the store —
    /// the store observer then rebuilds the lists with the slide/grow/shrink animation.
    private var pendingRebuildAnimation = false
    private var rowTransitionEpoch: UInt64 = 0

    private static func restingRect(of view: UIView) -> CGRect {
        let size = view.bounds.size
        return CGRect(x: view.center.x - size.width * 0.5,
                      y: view.center.y - size.height * 0.5,
                      width: size.width,
                      height: size.height)
    }

    private static func applyRestingRect(_ rect: CGRect, to view: UIView) {
        view.bounds = CGRect(origin: .zero, size: rect.size)
        view.center = CGPoint(x: rect.midX, y: rect.midY)
    }

    /// V184 (#5): Transform-safe slide/grow/shrink transition for settings customization rows.
    /// `oldFramesByKey` captures resting frames of ALL rows (including reused ones) BEFORE
    /// `makeOrReuseCustomizeRow` mutates the pool; `leftover` holds only removed rows.
    /// Always sets `bounds` + `center` instead of `frame` while scaled so rows NEVER inflate.
    private func animateRowTransition(scroll: BubbleScrollView,
                                      oldFramesByKey: [String: CGRect],
                                      leftover: [ToolbarCustomizeRowView],
                                      currentViews: [ToolbarCustomizeRowView],
                                      auxiliaryViews: [UIView] = [],
                                      oldAuxiliaryFrames: [ObjectIdentifier: CGRect] = [:],
                                      animated: Bool) {
        rowTransitionEpoch &+= 1
        let epoch = rowTransitionEpoch
        for view in currentViews {
            view.layer.removeAllAnimations()
            view.isAnimatingRowTransition = false
            view.transform = .identity
            view.alpha = 1
        }
        guard animated, window != nil else {
            for view in leftover {
                view.layer.removeAllAnimations()
                view.removeFromSuperview()
            }
            return
        }
        // Assign final resting frames synchronously (layout pass) while all transforms are identity.
        setNeedsLayout()
        layoutIfNeeded()
        var targets: [ObjectIdentifier: CGRect] = [:]
        for view in currentViews { targets[ObjectIdentifier(view)] = Self.restingRect(of: view) }
        var auxTargets: [ObjectIdentifier: CGRect] = [:]
        for aux in auxiliaryViews where !aux.isHidden {
            auxTargets[ObjectIdentifier(aux)] = Self.restingRect(of: aux)
        }
        UIView.performWithoutAnimation {
            for view in currentViews {
                let id = ObjectIdentifier(view)
                if let old = oldFramesByKey[view.rowKey], old.width > 1, old.height > 1 {
                    Self.applyRestingRect(old, to: view)
                    view.alpha = 1
                    view.transform = .identity
                } else if let target = targets[id] {
                    Self.applyRestingRect(target, to: view)
                    view.alpha = 0
                    view.transform = CGAffineTransform(scaleX: 0.78, y: 0.78)
                }
            }
            for aux in auxiliaryViews where !aux.isHidden {
                let id = ObjectIdentifier(aux)
                if let old = oldAuxiliaryFrames[id], old.width > 1, old.height > 1 {
                    Self.applyRestingRect(old, to: aux)
                }
            }
            // Removed rows sit behind the remaining ones and shrink smoothly away.
            for view in leftover {
                view.layer.removeAllAnimations()
                scroll.insertSubview(view, at: 0)
                if let old = oldFramesByKey[view.rowKey], old.width > 1, old.height > 1 {
                    Self.applyRestingRect(old, to: view)
                }
                view.alpha = 1
                view.transform = .identity
            }
        }
        for view in currentViews + leftover { view.isAnimatingRowTransition = true }
        UIView.animate(withDuration: 0.30, delay: 0,
                       usingSpringWithDamping: 0.88, initialSpringVelocity: 0.25,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            for view in currentViews {
                view.transform = .identity
                if let t = targets[ObjectIdentifier(view)] {
                    Self.applyRestingRect(t, to: view)
                }
                view.alpha = 1
            }
            for aux in auxiliaryViews where !aux.isHidden {
                if let t = auxTargets[ObjectIdentifier(aux)] {
                    Self.applyRestingRect(t, to: aux)
                }
            }
            for view in leftover {
                view.alpha = 0
                view.transform = CGAffineTransform(scaleX: 0.72, y: 0.72)
            }
        } completion: { [weak self] _ in
            for view in leftover {
                view.isAnimatingRowTransition = false
                view.transform = .identity
                view.removeFromSuperview()
            }
            guard let self, self.rowTransitionEpoch == epoch else { return }
            for view in currentViews { view.isAnimatingRowTransition = false }
        }
    }

    private func makeOrReuseCustomizeRow(key: String,
                                         oldViews: inout [String: ToolbarCustomizeRowView],
                                         title: String,
                                         assetName: String?,
                                         action: ToolbarCustomizeRowView.ActionKind,
                                         showsDragHandle: Bool,
                                         interactiveRow: Bool,
                                         cornerMask: CACornerMask,
                                         trailingText: String? = nil) -> ToolbarCustomizeRowView {
        if let old = oldViews.removeValue(forKey: key), old.currentTrailingText == trailingText {
            old.reconfigure(action: action, showsDragHandle: showsDragHandle, cornerMask: cornerMask)
            return old
        }
        let row = ToolbarCustomizeRowView(title: title, assetName: assetName,
                                          action: action, showsDragHandle: showsDragHandle,
                                          interactiveRow: interactiveRow, cornerMask: cornerMask,
                                          trailingText: trailingText)
        row.rowKey = key
        return row
    }

    // Drag state for Werkzeugleiste reordering
    private enum DragCategory {
        case handwriting
        case normalTools
        case accessories
        case squeezeTools
        case penTools
    }
    private var dragCategory: DragCategory?
    private var dragStartIndex: Int = 0
    private var dragCurrentIndex: Int = 0
    private var dragInitialCenterY: CGFloat = 0
    private var dragRowFrames: [CGRect] = []

    // Lasso Page Views
    private let lassoScroll = BubbleScrollView()
    private let lassoCardContainer = UIView()
    private let lassoRotationTitle = UILabel()
    private let lassoRotationSwitch = PencilSwitch(frame: .zero)
    /// V238 (#5): Fußzeile unter der Drehungs-Karte (Pencil-Pro-Hinweis) — die
    /// vorhandene `lassoFooterLabel` bleibt unter „Animierte Umrandung".
    private let lassoRotationFooterLabel = UILabel()
    private let lassoFooterLabel = UILabel()
    /// V235 (#3h): „Animierte Umrandung“-Umschalter (Standard aus).
    private let lassoAnimatedCard = UIView()
    private let lassoAnimatedTitle = UILabel()
    private let lassoAnimatedSwitch = PencilSwitch(frame: .zero)

    // Eingabestift Page Views
    private let stylusScroll = BubbleScrollView()
    private let stylusStatusButton = RoundedActionButton(frame: .zero)
    private let stylusStatusDivider = UIView()
    private let stylusFooterLabel = UILabel()
    private let stylusDisconnectButton = RoundedActionButton(frame: .zero)

    // Eingabestift - Für alle Eingabestifte
    private let stylusGeneralSectionLabel = UILabel()
    private let stylusSensitivityButton = RoundedActionButton(frame: .zero)

    // Eingabestift - Apple Pencil USB-C, 2 & Pro (NUR Strichvorschau beim Hovern)
    private let stylusHoverSectionContainer = UIView()
    private let stylusHoverSectionLabel = UILabel()
    private let stylusHoverPreviewCard = UIView()
    private let stylusHoverPreviewLabel = UILabel()
    private let stylusHoverPreviewSwitch = PencilSwitch(frame: .zero)
    // V199 (#7f): nav row into the structured sub-menu.
    private let stylusHoverPreviewButton = RoundedActionButton(frame: .zero)
    private let hoverPreviewScroll = BubbleScrollView()
    private let hoverVisCategoryLabel = UILabel()
    private let hoverDelayCategoryLabel = UILabel()
    private let hoverLookCategoryLabel = UILabel()
    private let stylusHoverDelayCard = UIView()
    private let stylusHoverLookCard = UIView()
    // V198 (#7): "Verzögerung beim Wiedereinblenden" slider + "Stifte halbtransparent" toggle,
    // living INSIDE the hover-preview card below the original master switch.
    private let stylusHoverDivider1 = UIView()
    private let stylusHoverDelayGroup = UIView()
    private let stylusHoverDelayTitle = UILabel()
    private let stylusHoverDelaySlider = UISlider()
    private let stylusHoverDelayTicks = HoverDelayTicksView()
    private let stylusHoverDelayValueLabel = UILabel()
    private let stylusHoverDivider2 = UIView()
    private let stylusHoverTranslucentGroup = UIView()
    private let stylusHoverTranslucentLabel = UILabel()
    private let stylusHoverTranslucentSwitch = PencilSwitch(frame: .zero)

    // Eingabestift - Apple Pencil 2 & Pro
    private let stylusDoubleTapSectionContainer = UIView()
    private let stylusDoubleTapSectionLabel = UILabel()
    private let stylusDoubleTapButton = RoundedActionButton(frame: .zero)

    // Eingabestift - Apple Pencil Pro
    private let stylusProSectionContainer = UIView()
    private let stylusProSectionLabel = UILabel()
    private let stylusSqueezeButton = RoundedActionButton(frame: .zero)

    // Eingabestift - Werkzeugpalette (unten)
    private let stylusPaletteSectionLabel = UILabel()
    private let stylusQuickActionsButton = RoundedActionButton(frame: .zero)
    private let stylusPaletteDivider = UIView()
    private let stylusPaletteToolsButton = RoundedActionButton(frame: .zero)

    // Eingabestift - Apple Pencil Pro Karten (Haptisches Feedback / Barrel-Roll-Drehung / Schatten)
    private let stylusShadowCard = UIView()
    private let stylusShadowTitle = UILabel()
    private let stylusShadowSwitch = PencilSwitch(frame: .zero)
    private let stylusProDivider1 = UIView()
    private let stylusProDivider2 = UIView()
    private let stylusProDivider3 = UIView()
    private let stylusHapticsCard = UIView()
    private let stylusHapticsTitle = UILabel()
    private let stylusHapticsSwitch = PencilSwitch(frame: .zero)
    private let stylusSqueezeRotationCard = UIView()
    private let stylusSqueezeRotationTitle = UILabel()
    private let stylusSqueezeRotationSwitch = PencilSwitch(frame: .zero)

    // Empfindlichkeit Subpage
    private let sensitivityScroll = BubbleScrollView()
    private var sensitivityButtons: [(value: StylusSensitivity, button: RoundedActionButton, divider: UIView?)] = []

    // Doppeltippen Subpage
    private let doubleTapScroll = BubbleScrollView()
    private var doubleTapButtons: [(value: PencilActionOption, button: RoundedActionButton, divider: UIView?)] = []

    // Zusammendrücken Subpage — V243 (#7): Kategorien „Einmaliges
    // Zusammendrücken:“ und „Zusammendrücken und halten:“
    private let squeezeScroll = BubbleScrollView()
    private let squeezeOnceCategoryLabel = UILabel()
    private let squeezeHoldCategoryLabel = UILabel()
    private let squeezePencilHintLabel = UILabel()
    private var squeezeButtons: [(value: PencilActionOption, button: RoundedActionButton, divider: UIView?)] = []
    private var squeezeHoldButtons: [(value: PencilSqueezeHoldAction, button: RoundedActionButton, divider: UIView?)] = []

    // V243 (#7): Dauerhaft sichtbarer Hinweis ohne gekoppelten Pencil
    private let hoverPencilHintLabel = UILabel()

    // Werkzeugpalette Empty Subpages
    private let paletteQuickActionsScroll = BubbleScrollView()
    private let paletteToolsScroll = BubbleScrollView()

    // Werkzeugpalette „Werkzeuge anpassen“ Page Views
    private let squeezeHeaderLabel = UILabel()
    private let squeezeListLabel = UILabel()
    private var squeezeToolRows: [(tool: SqueezeTool, view: ToolbarCustomizeRowView, divider: UIView?)] = []
    private let squeezeRestoreLabel = UILabel()
    private let squeezeAllAddedLabel = UILabel()
    private var squeezeRestoreRows: [(view: ToolbarCustomizeRowView, divider: UIView?)] = []
    private let squeezeResetButton = RoundedActionButton(frame: .zero)

    // Stiftwerkzeuge Empty Subpage (Dokumentbearbeitung > Werkzeugleiste > Stift → Verwalten)
    private let stylusToolsScroll = BubbleScrollView()

    private var storeObserver: NSObjectProtocol?
    /// V235 (#3g): Rebuild der Handschriften-Liste bei Store-Änderungen.
    private var handwritingObserver: NSObjectProtocol?
    /// V227 (#1): Der schwere Seiten-/Zeilenaufbau läuft NICHT mehr synchron im
    /// `init` (vor dem ersten Frame) — dadurch wirkte das Öffnen der Einstellungen
    /// gelegentlich um ~0,1 s verzögert. Die Hülle (Backdrop/Panel/Header) ist
    /// sofort da; `buildPages()` + alle `rebuild*Rows()` + `syncFromStore()` laufen
    /// erst nach einem Display-Durchlauf (siehe `presentAnimated`).
    private var isContentBuilt = false
    private var contentBuildWork: DispatchWorkItem?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isMultipleTouchEnabled = true

        backdropView.backgroundColor = UIColor.black.withAlphaComponent(0.42)
        backdropView.isUserInteractionEnabled = true
        addSubview(backdropView)

        panel.backgroundColor = .clear
        panel.layer.cornerRadius = 24
        panel.layer.shadowColor = UIColor.black.cgColor
        panel.layer.shadowOpacity = 0.24
        panel.layer.shadowRadius = 28
        panel.layer.shadowOffset = CGSize(width: 0, height: 14)
        panel.clipsToBounds = false
        addSubview(panel)

        panelClip.backgroundColor = AppTheme.surface
        panelClip.layer.cornerRadius = 24
        panelClip.layer.cornerCurve = .continuous
        panelClip.layer.borderWidth = 0.8
        panelClip.layer.borderColor = AppTheme.border.cgColor
        panelClip.clipsToBounds = true
        panel.addSubview(panelClip)

        pageViewport.backgroundColor = .clear
        pageViewport.clipsToBounds = true
        panelClip.addSubview(pageViewport)

        headerBar.backgroundColor = AppTheme.surface
        panelClip.addSubview(headerBar)

        backButton.isHidden = true
        backButton.alpha = 0
        backButton.addTarget(self, action: #selector(backButtonTapped), for: .touchUpInside)
        headerBar.addSubview(backButton)

        closeButton.setSymbol(name: "xmark", pointSize: 13.5, weight: .semibold)
        closeButton.accessibilityLabel = "Einstellungen schließen"
        closeButton.addTarget(self, action: #selector(closeButtonTapped), for: .touchUpInside)
        headerBar.addSubview(closeButton)

        titleLabel.text = Route.root.title
        titleLabel.font = AppTheme.futuraDemi(19)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.78
        headerBar.addSubview(titleLabel)

        headerDivider.backgroundColor = AppTheme.border
        panelClip.addSubview(headerDivider)

        // V227 (#1): KEIN `buildPages()`/`rebuild*Rows()`/`syncFromStore()` hier —
        // diese Aufbauten liefen synchron vor dem ersten Frame und verzögerten das
        // Öffnen. Sie laufen jetzt zeitversetzt nach dem ersten Display-Durchlauf
        // (`scheduleDeferredContentBuild`), während die Einblend-Animation läuft.
        storeObserver = NotificationCenter.default.addObserver(
            forName: AppSettingsStore.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.isContentBuilt else { return }
            let animated = self.pendingRebuildAnimation
            self.pendingRebuildAnimation = false
            self.rebuildToolbarCustomizationRows(animated: animated)
            self.rebuildSqueezeCustomizationRows(animated: animated)
            self.rebuildStylusToolsRows(animated: animated)
            self.syncFromStore()
        }

        handwritingObserver = NotificationCenter.default.addObserver(
            forName: HandwritingFontStore.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.isContentBuilt else { return }
            self.rebuildHandwritingRows()
        }

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.panelClip.backgroundColor = AppTheme.surface
            self.panelClip.layer.borderColor = AppTheme.border.cgColor
            self.headerBar.backgroundColor = AppTheme.surface
            self.headerDivider.backgroundColor = AppTheme.border
            self.rootDivider1.backgroundColor = AppTheme.border
            self.rootDivider2.backgroundColor = AppTheme.border
            self.stylusPaletteDivider.backgroundColor = AppTheme.border
            self.lassoCardContainer.backgroundColor = AppTheme.modeRest
            self.lassoAnimatedCard.backgroundColor = AppTheme.modeRest
            self.stylusHoverPreviewCard.backgroundColor = AppTheme.modeRest
            self.stylusHapticsCard.backgroundColor = AppTheme.modeRest
            self.stylusSqueezeRotationCard.backgroundColor = AppTheme.modeRest
            self.squeezeAllAddedLabel.backgroundColor = AppTheme.modeRest
            for item in self.sensitivityButtons { item.divider?.backgroundColor = AppTheme.border }
            for item in self.doubleTapButtons { item.divider?.backgroundColor = AppTheme.border }
            for item in self.squeezeButtons { item.divider?.backgroundColor = AppTheme.border }
            self.aiPersonalityTextView.backgroundColor = AppTheme.modeRest
            self.aiPersonalityTextView.layer.borderColor = AppTheme.border.cgColor
            for divider in self.aiKeyListDividers { divider.backgroundColor = AppTheme.border }
        }
    }

    /// V227 (#1): Baut alle Seiten/Zeilen genau einmal auf (idempotent) und gleicht
    /// den Inhalt mit dem Store ab.
    private func buildContentIfNeeded() {
        guard !isContentBuilt else { return }
        isContentBuilt = true
        contentBuildWork?.cancel()
        contentBuildWork = nil
        buildPages()
        rebuildHandwritingRows()
        rebuildToolbarCustomizationRows()
        rebuildSqueezeCustomizationRows()
        rebuildStylusToolsRows()
        syncFromStore()
        setNeedsLayout()
        layoutIfNeeded()
    }

    /// V227 (#1): Nach einem Display-Durchlauf aufbauen, damit die Hülle zuerst
    /// sichtbar wird (Back-/Panel-Fade läuft bereits, der Aufbau passiert darin).
    private func scheduleDeferredContentBuild() {
        guard !isContentBuilt, contentBuildWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.superview != nil, !self.isContentBuilt else { return }
            self.contentBuildWork = nil
            self.buildContentIfNeeded()
        }
        contentBuildWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03, execute: work)
    }

    deinit {
        contentBuildWork?.cancel()
        if let storeObserver {
            NotificationCenter.default.removeObserver(storeObserver)
        }
        if let handwritingObserver {
            NotificationCenter.default.removeObserver(handwritingObserver)
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    private func configureGroupedButton(_ button: RoundedActionButton,
                                        title: String,
                                        showsArrow: Bool,
                                        maskedCorners: CACornerMask?,
                                        multiLine: Bool = false) {
        button.setLabel(title)
        button.setLeadingIcon(nil)
        button.showsArrow = showsArrow
        button.arrowTintColor = AppTheme.muted
        button.usesFullPillCorners = true
        button.customCornerRadius = 22
        button.titleNumberOfLines = multiLine ? 2 : 1
        // V181 (#3): Connected rows inside one card keep the passed corner mask —
        // outer corners stay fully rounded (stadium), inner joins are square so the
        // divider reads as one continuous surface. Standalone rows pass nil and get
        // the full pill.
        button.layer.maskedCorners = maskedCorners ?? [.layerMinXMinYCorner, .layerMaxXMinYCorner,
                                                       .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
    }

    private func buildPages() {
        for scroll in [rootScroll, languageScroll, helpScroll,
                       docEditScroll, toolbarScroll, lassoScroll,
                       stylusScroll, sensitivityScroll, hoverPreviewScroll, doubleTapScroll, squeezeScroll,
                       paletteQuickActionsScroll, paletteToolsScroll, stylusToolsScroll,
                       templatesManageScroll, handwritingScroll,
                       aiProviderScroll, aiProviderChoiceScroll, aiKeysScroll, aiPersonalityScroll] {
            scroll.showsVerticalScrollIndicator = true
            scroll.showsHorizontalScrollIndicator = false
            scroll.alwaysBounceVertical = true
            scroll.backgroundColor = .clear
        }

        // 1. Root page
        configureGroupedButton(rootDocEditButton,
                               title: "Editor",
                               showsArrow: true,
                               maskedCorners: [.layerMinXMinYCorner, .layerMaxXMinYCorner])
        rootDocEditButton.addTarget(self, action: #selector(openDocumentEditing), for: .touchUpInside)
        rootScroll.addSubview(rootDocEditButton)

        rootDivider1.backgroundColor = AppTheme.border
        rootScroll.addSubview(rootDivider1)

        configureGroupedButton(rootStylusButton,
                               title: "Stift",
                               showsArrow: true,
                               maskedCorners: [])
        rootStylusButton.addTarget(self, action: #selector(openStylusPage), for: .touchUpInside)
        rootScroll.addSubview(rootStylusButton)

        rootDividerTemplates.backgroundColor = AppTheme.border
        rootScroll.addSubview(rootDividerTemplates)

        // V187 (#10) / V191 (#19): Directly under "Eingabestift" — manage Paper & Cover templates.
        configureGroupedButton(rootManageTemplatesButton,
                               title: "Vorlagen verwalten",
                               showsArrow: true,
                               maskedCorners: [])
        rootManageTemplatesButton.addTarget(self, action: #selector(openTemplatesManageSubpage), for: .touchUpInside)
        rootScroll.addSubview(rootManageTemplatesButton)

        rootDividerCoverTemplates.backgroundColor = AppTheme.border
        rootDividerCoverTemplates.isHidden = true
        rootScroll.addSubview(rootDividerCoverTemplates)

        configureGroupedButton(rootManageCoverTemplatesButton,
                               title: "Umschlag-Vorlagen verwalten",
                               showsArrow: true,
                               maskedCorners: [])
        rootManageCoverTemplatesButton.addTarget(self, action: #selector(manageCoverTemplatesTapped(_:)), for: .touchUpInside)
        rootManageCoverTemplatesButton.isHidden = true
        rootScroll.addSubview(rootManageCoverTemplatesButton)

        // V200 (#9): "Vorlagen verwalten" sub-menu content (Papier / Umschlag).
        configureGroupedButton(templatesPaperButton,
                               title: "Papiervorlagen verwalten",
                               showsArrow: true,
                               maskedCorners: [.layerMinXMinYCorner, .layerMaxXMinYCorner])
        templatesPaperButton.addTarget(self, action: #selector(manageTemplatesTapped(_:)), for: .touchUpInside)
        templatesManageScroll.addSubview(templatesPaperButton)

        templatesCoverDivider.backgroundColor = AppTheme.border
        templatesCoverDivider.isUserInteractionEnabled = false
        templatesManageScroll.addSubview(templatesCoverDivider)

        configureGroupedButton(templatesCoverButton,
                               title: "Umschlag-Vorlagen verwalten",
                               showsArrow: true,
                               maskedCorners: [.layerMinXMaxYCorner, .layerMaxXMaxYCorner])
        templatesCoverButton.addTarget(self, action: #selector(manageCoverTemplatesTapped(_:)), for: .touchUpInside)
        templatesManageScroll.addSubview(templatesCoverButton)

        rootDivider2.backgroundColor = AppTheme.border
        rootScroll.addSubview(rootDivider2)
        rootDividerTrash.backgroundColor = AppTheme.border

        configureGroupedButton(rootLanguageButton,
                               title: "Sprache",
                               showsArrow: true,
                               maskedCorners: [.layerMinXMaxYCorner, .layerMaxXMaxYCorner])
        rootLanguageButton.addTarget(self, action: #selector(openLanguagePage), for: .touchUpInside)
        rootScroll.addSubview(rootLanguageButton)

        rootOtherSectionLabel.text = "ANDERES"
        rootOtherSectionLabel.font = AppTheme.futuraDemi(11.5)
        rootOtherSectionLabel.textColor = AppTheme.muted
        rootScroll.addSubview(rootOtherSectionLabel)

        // V210 (#6): "Papierkorb" in "Anderes", ÜBER "Hilfe" (Blattwerk-Fenster).
        configureGroupedButton(trashButton,
                               title: "Papierkorb",
                               showsArrow: false,
                               maskedCorners: [.layerMinXMinYCorner, .layerMaxXMinYCorner])
        trashButton.addTarget(self, action: #selector(openTrashWindow(_:)), for: .touchUpInside)

        rootScroll.addSubview(trashButton)
        // V212 (#6): „zwischen Papierkorb und Hilfe ist keine Trennlinie" — die Linie lag
        // in der Z-Ordnung UNTER den opaken Zeilen und war unsichtbar. Jetzt wie bei den
        // anderen Gruppen ÜBER der oberen Zeile (Pattern rootDivider1).
        rootScroll.addSubview(rootDividerTrash)

        configureGroupedButton(rootHelpButton,
                               title: "Hilfe",
                               showsArrow: true,
                               maskedCorners: [.layerMinXMaxYCorner, .layerMaxXMaxYCorner])
        rootHelpButton.addTarget(self, action: #selector(openHelpPage), for: .touchUpInside)
        rootScroll.addSubview(rootHelpButton)

        // V210 (#6): Kategorie "Besondere Funktionen" ÜBER "Anderes" → "Eigene Handschrift".
        specialSectionLabel.text = "BESONDERE FUNKTIONEN"
        specialSectionLabel.font = AppTheme.futuraDemi(11.5)
        specialSectionLabel.textColor = AppTheme.muted
        rootScroll.addSubview(specialSectionLabel)

        // V223 (#8f): Gruppe „Besondere Funktionen" hat jetzt zwei Zeilen —
        // Eigene Handschrift (oben) + KI-Anbieter (unten).
        configureGroupedButton(ownHandwritingButton,
                               title: "Eigene Handschrift",
                               showsArrow: true,
                               maskedCorners: [.layerMinXMinYCorner, .layerMaxXMinYCorner])
        ownHandwritingButton.addTarget(self, action: #selector(openOwnHandwritingPage),
                                       for: .touchUpInside)
        rootScroll.addSubview(ownHandwritingButton)
        // V224 (#6b): Settings-Trennlinie zwischen „Eigene Handschrift" und „KI-Anbieter".
        aiHandwritingDivider.backgroundColor = AppTheme.border
        aiHandwritingDivider.isUserInteractionEnabled = false
        rootScroll.addSubview(aiHandwritingDivider)

        // Untermenü "Eigene Handschrift": grüne Option + Beschreibungstext.
        // V214 (#7): „grüne Option Handschrift hinzufügen" → Apple-Eingabe
        // „Benenne deine Handschrift:" — danach passiert vorerst nichts weiter.
        // V215 (#9): grau (nicht grün), mit Plus-Icon, UNTER der Beschreibung.
        addHandwritingButton.setLabel("Handschrift hinzufügen")
        addHandwritingButton.setLeadingIcon(UIImage(systemName: "plus",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)))
        addHandwritingButton.showsArrow = false
        addHandwritingButton.usesFullPillCorners = true
        addHandwritingButton.customCornerRadius = 22
        addHandwritingButton.addTarget(self, action: #selector(addHandwritingTapped),
                                       for: .touchUpInside)
        handwritingScroll.addSubview(addHandwritingButton)
        handwritingDescriptionLabel.text = "Füge deine eigene Handschrift hinzu, um zukünftig Text in deine Handschrift umwandeln zu lassen oder KI-Antworten als Handschrift importieren zu lassen."
        handwritingDescriptionLabel.font = AppTheme.futuraMedium(12.5)
        handwritingDescriptionLabel.textColor = AppTheme.muted
        handwritingDescriptionLabel.textAlignment = .center
        handwritingDescriptionLabel.numberOfLines = 0
        handwritingScroll.addSubview(handwritingDescriptionLabel)
        // V235 (#3g): Zähler („X erstellte Handschriften“) + Leer-Zeile; die
        // eigentlichen Einträge baut `rebuildHandwritingRows()`.
        handwritingCountLabel.font = AppTheme.futuraMedium(12.5)
        handwritingCountLabel.textColor = AppTheme.muted
        handwritingCountLabel.textAlignment = .center
        handwritingScroll.addSubview(handwritingCountLabel)
        configureGroupedButton(handwritingEmptyLabel,
                               title: "Noch keine Handschriften erstellt",
                               showsArrow: false,
                               maskedCorners: nil)
        handwritingEmptyLabel.setLabel("Noch keine Handschriften erstellt", color: AppTheme.muted)
        handwritingEmptyLabel.isUserInteractionEnabled = false
        handwritingEmptyLabel.accessibilityLabel = "Noch keine Handschriften erstellt"
        handwritingScroll.addSubview(handwritingEmptyLabel)

        // V223 (#8f): „Besondere Funktionen" → „KI-Anbieter".
        configureGroupedButton(aiProviderButton,
                               title: "KI-Anbieter",
                               showsArrow: true,
                               maskedCorners: [.layerMinXMaxYCorner, .layerMaxXMaxYCorner])
        aiProviderButton.addTarget(self, action: #selector(openAIProviderPage),
                                   for: .touchUpInside)
        rootScroll.addSubview(aiProviderButton)

        // V227 (#7): „Anbieter" als eigene, eigenständige Option (alle Ecken
        // gerundet, KEINE Trennlinie zur API-Keys-Option) — darunter die
        // verbundene Gruppe [API-Keys | Personalität] mit Trennlinie.
        configureGroupedButton(aiProviderRowButton,
                               title: "Anbieter",
                               showsArrow: true,
                               maskedCorners: nil)
        aiProviderRowButton.addTarget(self, action: #selector(openAIProviderChoicePage),
                                      for: .touchUpInside)
        aiProviderScroll.addSubview(aiProviderRowButton)
        configureGroupedButton(aiProviderKeysRowButton,
                               title: "API-Keys",
                               showsArrow: true,
                               maskedCorners: [.layerMinXMinYCorner, .layerMaxXMinYCorner])
        aiProviderKeysRowButton.addTarget(self, action: #selector(openAIKeysPage),
                                          for: .touchUpInside)
        aiProviderScroll.addSubview(aiProviderKeysRowButton)
        aiProviderKeysDivider.backgroundColor = AppTheme.border
        aiProviderKeysDivider.isUserInteractionEnabled = false
        aiProviderScroll.addSubview(aiProviderKeysDivider)
        configureGroupedButton(aiProviderPersonalityRowButton,
                               title: "Personalität",
                               showsArrow: true,
                               maskedCorners: [.layerMinXMaxYCorner, .layerMaxXMaxYCorner])
        aiProviderPersonalityRowButton.addTarget(self, action: #selector(openAIPersonalityPage),
                                                 for: .touchUpInside)
        aiProviderScroll.addSubview(aiProviderPersonalityRowButton)
        aiProviderPersonalityDivider.backgroundColor = AppTheme.border
        aiProviderPersonalityDivider.isUserInteractionEnabled = false
        aiProviderScroll.addSubview(aiProviderPersonalityDivider)
        aiProviderEmptyLabel.font = AppTheme.futuraMedium(12.5)
        aiProviderEmptyLabel.textColor = AppTheme.muted
        aiProviderEmptyLabel.textAlignment = .center
        aiProviderEmptyLabel.numberOfLines = 0
        aiProviderScroll.addSubview(aiProviderEmptyLabel)

        configureGroupedButton(aiProviderNoneButton,
                               title: "Keiner",
                               showsArrow: false,
                               maskedCorners: [.layerMinXMinYCorner, .layerMaxXMinYCorner])
        aiProviderNoneButton.showsCheckmark = true
        aiProviderNoneButton.addTarget(self, action: #selector(aiProviderNoneTapped(_:)),
                                       for: .touchUpInside)
        aiProviderChoiceScroll.addSubview(aiProviderNoneButton)
        configureGroupedButton(aiProviderGroqButton,
                               title: "Groq",
                               showsArrow: false,
                               maskedCorners: [.layerMinXMaxYCorner, .layerMaxXMaxYCorner])
        aiProviderGroqButton.showsCheckmark = true
        aiProviderGroqButton.addTarget(self, action: #selector(aiProviderGroqTapped(_:)),
                                       for: .touchUpInside)
        aiProviderChoiceScroll.addSubview(aiProviderGroqButton)
        // V225 (#5a): „Trennlinie ‚Keiner'/'Groq' fehlt" — Haarlinie wie zwischen
        // „Anbieter" und "API-Keys".
        aiProviderChoiceDivider.backgroundColor = AppTheme.border
        aiProviderChoiceDivider.isUserInteractionEnabled = false
        aiProviderChoiceScroll.addSubview(aiProviderChoiceDivider)

        aiKeysTutorialLabel.font = AppTheme.futuraMedium(12.5)
        aiKeysTutorialLabel.textColor = AppTheme.muted
        aiKeysTutorialLabel.textAlignment = .left
        aiKeysTutorialLabel.numberOfLines = 0
        // V225 (#5d): „kein Ablaufdatum = für immer benutzbar" (nicht „Das Ablaufdatum
        // ist egal"). V225 (#5e): „mehr KIs = mehr Nutzungs-Limit, verschlüsselt, nie
        // wieder angezeigt (auch FAQ oben darunter)" — neuer FAQ-Eintrag unter den
        // bestehenden.
        // V226 (#6): „die Hauptfragen alle fettgedruckt" + „der letzte Abschnitt
        // unten … ist ja eigentlich eine Wiederholung von allem … kannst du
        // löschen" — der Abschnitt „Brauche ich mehrere Keys?" ist raus; „mehr
        // Keys = mehr Limit" / „verschlüsselt, nie wieder angezeigt" stehen jetzt
        // NUR NOCH im Count-Label (nicht doppelt).
        let faqText = "Was ist ein API-Key?\nEin API-Key ist wie ein Passwort: Damit fragt die App bei Groq (deinem KI-Anbieter) Antworten für dich an. Den Key bekommst du kostenlos auf der Groq-Website.\n\nWas ist ein Ablaufdatum?\nEin API-Key kann ein Ablaufdatum haben. Lässt du das Feld frei, hat der Key KEIN Ablaufdatum – er ist dann für immer benutzbar.\n\nBrauche ich einen Namen?\nJa, ein Name ist nötig – egal welchen du wählst. So erkennst du deine Keys später in der Liste wieder."
        let faq = NSMutableAttributedString(string: faqText, attributes: [
            .font: AppTheme.futuraMedium(12.5),
            .foregroundColor: AppTheme.muted
        ])
        for q in ["Was ist ein API-Key?", "Was ist ein Ablaufdatum?", "Brauche ich einen Namen?"] {
            let r = (faqText as NSString).range(of: q)
            if r.location != NSNotFound {
                faq.addAttribute(.font, value: AppTheme.futuraDemi(12.5), range: r)
            }
        }
        aiKeysTutorialLabel.attributedText = faq
        aiKeysScroll.addSubview(aiKeysTutorialLabel)
        // V226 (#6f): „Hinzugefügte Keys" über der Liste, Empty-State „Noch keine
        // Keys hinzugefügt" (wie in typischen anderen Fenstern).
        aiKeyListTitleLabel.font = AppTheme.futuraDemi(13)
        aiKeyListTitleLabel.textColor = AppTheme.ink
        aiKeyListTitleLabel.textAlignment = .left
        aiKeyListTitleLabel.numberOfLines = 1
        aiKeyListTitleLabel.text = "Hinzugefügte Keys"
        aiKeysScroll.addSubview(aiKeyListTitleLabel)
        // V227 (#7): nicht anklickbare Optionszeile statt Fußzeile.
        configureGroupedButton(aiKeyListEmptyLabel,
                               title: "Noch keine Keys hinzugefügt",
                               showsArrow: false,
                               maskedCorners: nil)
        aiKeyListEmptyLabel.setLabel("Noch keine Keys hinzugefügt", color: AppTheme.muted)
        aiKeyListEmptyLabel.isUserInteractionEnabled = false
        aiKeyListEmptyLabel.accessibilityLabel = "Noch keine Keys hinzugefügt"
        aiKeysScroll.addSubview(aiKeyListEmptyLabel)
        // V225 (#5f): „‚Alle Keys löschen' unten nicht abgerundet + mit ‚API-Key
        // hinzufügen' kombiniert/verbunden" — beide sind JETZT eine verbundene Gruppe:
        // [API-Key hinzufügen (oben, gerundet)] / [Alle Keys löschen (unten, gerundet)]
        // mit Haarlinie dazwischen.
        aiAddKeyButton.setLabel("API-Key hinzufügen", destructive: false)
        aiAddKeyButton.setLeadingIcon(UIImage(systemName: "plus",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)))
        aiAddKeyButton.showsArrow = false
        aiAddKeyButton.usesFullPillCorners = true
        aiAddKeyButton.customCornerRadius = 22
        aiAddKeyButton.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        aiAddKeyButton.addTarget(self, action: #selector(aiAddKeyTapped(_:)),
                                 for: .touchUpInside)
        aiKeysScroll.addSubview(aiAddKeyButton)
        aiAddDeleteDivider.backgroundColor = AppTheme.border
        aiAddDeleteDivider.isUserInteractionEnabled = false
        aiKeysScroll.addSubview(aiAddDeleteDivider)
        aiKeysCountLabel.font = AppTheme.futuraMedium(12)
        aiKeysCountLabel.textColor = AppTheme.muted
        aiKeysCountLabel.textAlignment = .left
        aiKeysCountLabel.numberOfLines = 0
        aiKeysScroll.addSubview(aiKeysCountLabel)
        // V225 (#5f): Bottom-Zeile der verbundenen Gruppe — „unten nicht abgerundet"
        // war der Bug (alte Maskierung hatte nur oben gerundet); jetzt unten gerundet.
        configureGroupedButton(aiDeleteAllKeysButton,
                               title: "Alle Keys löschen",
                               showsArrow: false,
                               maskedCorners: [.layerMinXMaxYCorner, .layerMaxXMaxYCorner])
        aiDeleteAllKeysButton.setLabel("Alle Keys löschen", destructive: true)
        aiDeleteAllKeysButton.addTarget(self, action: #selector(aiDeleteAllKeysTapped(_:)),
                                        for: .touchUpInside)
        aiKeysScroll.addSubview(aiDeleteAllKeysButton)
        // V224 (#6e): "Zurücksetzen" entfernt ("Alle Keys löschen" reicht).
        // V227 (#7): Der Limits-Hinweis UNTER der Liste („Mehr API-Keys bringen
        // mehr Nutzungslimit") ist gestrichen.
        // V227 (#7): Persönlichkeits-Seite — große Textbox mit dem bereits
        // existierenden (persistierten) Text + kleiner Zurücksetzen-Knopf.
        aiPersonalityTextView.backgroundColor = AppTheme.modeRest
        aiPersonalityTextView.layer.cornerRadius = 22
        aiPersonalityTextView.layer.cornerCurve = .continuous
        aiPersonalityTextView.layer.borderWidth = 0.8
        aiPersonalityTextView.layer.borderColor = AppTheme.border.cgColor
        aiPersonalityTextView.clipsToBounds = true
        aiPersonalityTextView.font = AppTheme.futuraMedium(14.5)
        aiPersonalityTextView.textColor = AppTheme.ink
        aiPersonalityTextView.tintColor = AppTheme.penSelection
        aiPersonalityTextView.textContainerInset = UIEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)
        aiPersonalityTextView.text = AIProviderKeyStore.personality
        aiPersonalityTextView.delegate = self
        aiPersonalityTextView.accessibilityLabel = "Personalität"
        aiPersonalityScroll.addSubview(aiPersonalityTextView)
        // V229 (#4): Kleiner, UNVERÄNDERBARER System-Prompt direkt über der
        // Personalität (nur Anzeige — Inhalt: „Antworte in Markdown.").
        aiSystemPromptLabel.text = "System-Prompt · \(AIChatService.systemPrompt)"
        aiSystemPromptLabel.font = AppTheme.futuraMedium(11.5)
        aiSystemPromptLabel.textColor = .secondaryLabel
        aiPersonalityScroll.addSubview(aiSystemPromptLabel)
        // V229 (#4): Zurücksetzen als breite, rote Vollbreiten-Option.
        configureGroupedButton(aiPersonalityResetButton,
                               title: "Zurücksetzen",
                               showsArrow: false,
                               maskedCorners: nil)
        aiPersonalityResetButton.setLabel("Zurücksetzen", destructive: true)
        aiPersonalityResetButton.addTarget(self, action: #selector(aiPersonalityResetTapped(_:)),
                                           for: .touchUpInside)
        aiPersonalityScroll.addSubview(aiPersonalityResetButton)
        // V229 (#4): Rote Option „Alle Chatverläufe löschen" (Bestätigung).
        configureGroupedButton(aiDeleteAllChatsButton,
                               title: "Alle Chatverläufe löschen",
                               showsArrow: false,
                               maskedCorners: nil)
        aiDeleteAllChatsButton.setLabel("Alle Chatverläufe löschen", destructive: true)
        aiDeleteAllChatsButton.addTarget(self, action: #selector(aiDeleteAllChatsTapped(_:)),
                                         for: .touchUpInside)
        aiPersonalityScroll.addSubview(aiDeleteAllChatsButton)
        refreshAIProviderChrome()

        // 1b. Sprache page
        configureGroupedButton(languageGermanButton,
                               title: "Deutsch",
                               showsArrow: false,
                               maskedCorners: nil)
        languageGermanButton.showsCheckmark = true
        languageGermanButton.addTarget(self, action: #selector(languageGermanTapped(_:)), for: .touchUpInside)
        languageScroll.addSubview(languageGermanButton)

        // 1c. Hilfe page
        configureGroupedButton(helpResetButton,
                               title: "Alle Einstellungen zurücksetzen",
                               showsArrow: false,
                               maskedCorners: nil)
        helpResetButton.setLabel("Alle Einstellungen zurücksetzen", destructive: true)
        helpResetButton.addTarget(self, action: #selector(resetAllSettingsTapped(_:)), for: .touchUpInside)
        helpScroll.addSubview(helpResetButton)

        // 2. Dokumentbearbeitung page
        configureGroupedButton(toolbarRowButton,
                               title: "Werkzeugleiste",
                               showsArrow: true,
                               maskedCorners: [.layerMinXMinYCorner, .layerMaxXMinYCorner])
        toolbarRowButton.addTarget(self, action: #selector(openToolbarSettings), for: .touchUpInside)
        docEditScroll.addSubview(toolbarRowButton)

        docEditToolbarDivider.backgroundColor = AppTheme.border
        docEditToolbarDivider.isUserInteractionEnabled = false
        docEditScroll.addSubview(docEditToolbarDivider)

        // V184 (#11): „Ziehen, um Seite hinzuzufügen“ direkt unter Werkzeugleiste
        // (auf der Dokumentbearbeitung-Seite, NICHT in Werkzeugleiste), ohne Beschreibung.
        pullToAddTitle.text = "Ziehen, um Seite hinzuzufügen"
        pullToAddTitle.font = AppTheme.futuraDemi(15)
        pullToAddTitle.textColor = AppTheme.ink
        pullToAddTitle.adjustsFontSizeToFitWidth = true
        pullToAddTitle.minimumScaleFactor = 0.8
        pullToAddTitle.isUserInteractionEnabled = false
        pullToAddCard.backgroundColor = AppTheme.modeRest
        pullToAddCard.layer.cornerRadius = 22
        pullToAddCard.layer.cornerCurve = .continuous
        pullToAddCard.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        pullToAddCard.addSubview(pullToAddTitle)
        pullToAddSwitch.onTintColor = .systemGreen
        pullToAddSwitch.accessibilityLabel = "Ziehen, um Seite hinzuzufügen"
        pullToAddSwitch.isOn = AppSettingsStore.shared.pullToAddPageEnabled
        pullToAddSwitch.addTarget(self, action: #selector(pullToAddSwitchChanged(_:)), for: .valueChanged)
        pullToAddCard.addSubview(pullToAddSwitch)
        docEditScroll.addSubview(pullToAddCard)

        toolsSectionLabel.text = "WERKZEUGE"
        toolsSectionLabel.font = AppTheme.futuraDemi(11.5)
        toolsSectionLabel.textColor = AppTheme.muted
        docEditScroll.addSubview(toolsSectionLabel)

        configureGroupedButton(lassoRowButton,
                               title: "Lasso",
                               showsArrow: true,
                               maskedCorners: [.layerMinXMinYCorner, .layerMaxXMinYCorner])
        lassoRowButton.addTarget(self, action: #selector(openLassoSettings), for: .touchUpInside)
        docEditScroll.addSubview(lassoRowButton)
        docEditLassoDivider.backgroundColor = AppTheme.border
        docEditLassoDivider.isUserInteractionEnabled = false
        docEditScroll.addSubview(docEditLassoDivider)

        // V235 (#3i): Alle übrigen Werkzeuge + alles Zubehör als Einträge
        // unter „Lasso“ — verbundene Karte (Lasso = Kopf), Tippen führt in die
        // Werkzeugleiste-Einstellungen.
        let docEditEntryTitles: [String] =
            Bar2NormalTool.defaultOrder.map(\.title) + Bar2AccessoryTool.defaultOrder.map(\.title)
        let entryCount = docEditEntryTitles.count
        for (idx, title) in docEditEntryTitles.enumerated() {
            let btn = RoundedActionButton(frame: .zero)
            var mask: CACornerMask = []
            // V239 (#9): KEINE Top-Maske für idx 0 — die Einträge sitzen
            // lückenlos unter dem Lasso-Kopf (verbundene Karte); die frühere
            // Top-Rundung des Stift-Eintrags mitten in der Karte war falsch.
            // Nur die letzte Zeile trägt die unteren Ecken.
            if idx == entryCount - 1 { mask.formUnion([.layerMinXMaxYCorner, .layerMaxXMaxYCorner]) }
            configureGroupedButton(btn, title: title, showsArrow: true, maskedCorners: mask)
            btn.accessibilityLabel = title
            btn.addTarget(self, action: #selector(docEditToolEntryTapped(_:)), for: .touchUpInside)
            docEditScroll.addSubview(btn)
            docEditToolRows.append(btn)
            if idx < entryCount - 1 {
                let div = UIView()
                div.backgroundColor = AppTheme.border
                div.isUserInteractionEnabled = false
                docEditScroll.addSubview(div)
                docEditToolDividers.append(div)
            }
        }

        // 3. Werkzeugleiste customization page
        toolbarHeaderLabel.text = "Werkzeuge der Werkzeugleiste personalisieren:"
        toolbarHeaderLabel.font = AppTheme.futuraDemi(14.5)
        toolbarHeaderLabel.textColor = AppTheme.ink
        toolbarHeaderLabel.numberOfLines = 0
        toolbarScroll.addSubview(toolbarHeaderLabel)

        for (lbl, text) in [
            (toolbarMandatoryLabel, "PFLICHT"),
            (toolbarToolsLabel, "WERKZEUGE"),
            (toolbarAccessoriesLabel, "ZUBEHÖR"),
            (toolbarRestoreLabel, "WIEDER HINZUFÜGEN")
        ] {
            lbl.text = text
            lbl.font = AppTheme.futuraDemi(11.5)
            lbl.textColor = AppTheme.muted
            toolbarScroll.addSubview(lbl)
        }

        toolbarEmptyAccessoriesLabel.text = "Keine ausgewählt"
        toolbarEmptyAccessoriesLabel.font = AppTheme.futuraMedium(13.5)
        toolbarEmptyAccessoriesLabel.textColor = AppTheme.muted
        toolbarEmptyAccessoriesLabel.textAlignment = .center
        toolbarEmptyAccessoriesLabel.backgroundColor = AppTheme.modeRest
        toolbarEmptyAccessoriesLabel.layer.cornerRadius = 22
        toolbarEmptyAccessoriesLabel.layer.cornerCurve = .continuous
        toolbarEmptyAccessoriesLabel.clipsToBounds = true
        toolbarScroll.addSubview(toolbarEmptyAccessoriesLabel)

        toolbarAllAddedLabel.text = "Du hast bereits alles hinzugefügt!"
        toolbarAllAddedLabel.font = AppTheme.futuraMedium(13.5)
        toolbarAllAddedLabel.textColor = AppTheme.muted
        toolbarAllAddedLabel.textAlignment = .center
        toolbarAllAddedLabel.backgroundColor = AppTheme.modeRest
        toolbarAllAddedLabel.layer.cornerRadius = 22
        toolbarAllAddedLabel.layer.cornerCurve = .continuous
        toolbarAllAddedLabel.clipsToBounds = true
        toolbarScroll.addSubview(toolbarAllAddedLabel)

        configureGroupedButton(toolbarResetButton,
                               title: "Anordnung zurücksetzen",
                               showsArrow: false,
                               maskedCorners: nil)
        toolbarResetButton.setLabel("Anordnung zurücksetzen", destructive: true)
        toolbarResetButton.addTarget(self, action: #selector(resetToolbarTapped), for: .touchUpInside)
        toolbarScroll.addSubview(toolbarResetButton)

        // 4. Lasso settings page (matches PenSettingsViewController toggle style)
        lassoCardContainer.backgroundColor = AppTheme.modeRest
        lassoCardContainer.layer.cornerRadius = 22
        lassoCardContainer.layer.cornerCurve = .continuous
        lassoScroll.addSubview(lassoCardContainer)

        lassoRotationTitle.text = "Drehung des Apple Pencils gleichzeitig zum Drehen beim Verschieben nutzen"
        lassoRotationTitle.font = AppTheme.futuraDemi(15)
        lassoRotationTitle.textColor = AppTheme.ink
        lassoRotationTitle.numberOfLines = 0
        lassoCardContainer.addSubview(lassoRotationTitle)

        lassoRotationSwitch.onTintColor = .systemGreen
        lassoRotationSwitch.accessibilityLabel = "Drehung des Apple Pencils gleichzeitig zum Drehen beim Verschieben nutzen"
        lassoRotationSwitch.addTarget(self, action: #selector(lassoRotationSwitchChanged(_:)), for: .valueChanged)
        lassoCardContainer.addSubview(lassoRotationSwitch)

        lassoFooterLabel.text = "Die animierte Umrandung ist nur mit einem Apple Pencil Pro verfügbar!"
        lassoFooterLabel.font = AppTheme.futuraMedium(12.5)
        lassoFooterLabel.textColor = AppTheme.muted
        lassoFooterLabel.numberOfLines = 0
        lassoScroll.addSubview(lassoFooterLabel)

        // V238 (#5): Fußzeile unter der Drehungs-Karte (gleicher Pencil-Pro-
        // Hinweis) — die unter „Animierte Umrandung" bleibt bestehen.
        lassoRotationFooterLabel.text = "Diese Funktion ist nur für Nutzer mit einem Apple Pencil Pro verfügbar!"
        lassoRotationFooterLabel.font = AppTheme.futuraMedium(12.5)
        lassoRotationFooterLabel.textColor = AppTheme.muted
        lassoRotationFooterLabel.numberOfLines = 0
        lassoScroll.addSubview(lassoRotationFooterLabel)

        // V235 (#3h): „Animierte Umrandung“ — Schalter unter der Drehungs-Karte.
        lassoAnimatedCard.backgroundColor = AppTheme.modeRest
        lassoAnimatedCard.layer.cornerRadius = 22
        lassoAnimatedCard.layer.cornerCurve = .continuous
        lassoScroll.addSubview(lassoAnimatedCard)
        lassoAnimatedTitle.text = "Animierte Umrandung"
        lassoAnimatedTitle.font = AppTheme.futuraDemi(15)
        lassoAnimatedTitle.textColor = AppTheme.ink
        lassoAnimatedCard.addSubview(lassoAnimatedTitle)
        lassoAnimatedSwitch.onTintColor = .systemGreen
        lassoAnimatedSwitch.accessibilityLabel = "Animierte Umrandung"
        lassoAnimatedSwitch.addTarget(self, action: #selector(lassoAnimatedSwitchChanged(_:)), for: .valueChanged)
        lassoAnimatedCard.addSubview(lassoAnimatedSwitch)

        // 5. Eingabestift page
        // Top: Eingabestift status + description + disconnect button, combined into one card (V181)
        stylusStatusDivider.backgroundColor = AppTheme.border
        stylusStatusDivider.isUserInteractionEnabled = false
        stylusScroll.addSubview(stylusStatusDivider)

        configureGroupedButton(stylusStatusButton,
                               title: "Apple Pencil",
                               showsArrow: false,
                               maskedCorners: [.layerMinXMinYCorner, .layerMaxXMinYCorner])
        stylusStatusButton.isUserInteractionEnabled = false
        stylusScroll.addSubview(stylusStatusButton)

        stylusFooterLabel.text = "Wenn du einen Apple Pencil besitzt, nutze ihn einfach in der App. Er wird dann automatisch erkannt."
        stylusFooterLabel.font = AppTheme.futuraMedium(13)
        stylusFooterLabel.textColor = AppTheme.muted
        stylusFooterLabel.numberOfLines = 0
        stylusScroll.addSubview(stylusFooterLabel)

        configureGroupedButton(stylusDisconnectButton,
                               title: "Apple Pencil trennen",
                               showsArrow: false,
                               maskedCorners: [.layerMinXMaxYCorner, .layerMaxXMaxYCorner])
        stylusDisconnectButton.setLabel("Apple Pencil trennen", destructive: true)
        stylusDisconnectButton.addTarget(self, action: #selector(disconnectApplePencilTapped(_:)), for: .touchUpInside)
        stylusScroll.addSubview(stylusDisconnectButton)

        // Section: Für alle Eingabestifte
        stylusGeneralSectionLabel.text = "FÜR ALLE EINGABESTIFTE"
        stylusGeneralSectionLabel.font = AppTheme.futuraDemi(11.5)
        stylusGeneralSectionLabel.textColor = AppTheme.muted
        stylusScroll.addSubview(stylusGeneralSectionLabel)

        configureGroupedButton(stylusSensitivityButton,
                               title: "Empfindlichkeit",
                               showsArrow: true,
                               maskedCorners: nil)
        stylusSensitivityButton.addTarget(self, action: #selector(openSensitivitySubpage), for: .touchUpInside)
        stylusScroll.addSubview(stylusSensitivityButton)

        // Section: Apple Pencil USB-C, 2 & Pro (ONLY Strichvorschau beim Hovern)
        stylusScroll.addSubview(stylusHoverSectionContainer)
        stylusHoverSectionLabel.text = "APPLE PENCIL USB-C, 2 & PRO"
        stylusHoverSectionLabel.font = AppTheme.futuraDemi(11.5)
        stylusHoverSectionLabel.textColor = AppTheme.muted
        stylusHoverSectionContainer.addSubview(stylusHoverSectionLabel)

        stylusHoverPreviewCard.backgroundColor = AppTheme.modeRest
        stylusHoverPreviewCard.layer.cornerRadius = 22
        stylusHoverPreviewCard.layer.cornerCurve = .continuous
        // (Card is re-parented into `hoverPreviewScroll` below — V199 #7f.)

        stylusHoverPreviewLabel.text = "Strichvorschau beim Hovern"
        stylusHoverPreviewLabel.font = AppTheme.futuraDemi(15)
        stylusHoverPreviewLabel.textColor = AppTheme.ink
        stylusHoverPreviewLabel.adjustsFontSizeToFitWidth = true
        stylusHoverPreviewLabel.minimumScaleFactor = 0.8
        stylusHoverPreviewCard.addSubview(stylusHoverPreviewLabel)

        stylusHoverPreviewSwitch.onTintColor = .systemGreen
        stylusHoverPreviewSwitch.accessibilityLabel = "Strichvorschau beim Hovern"
        stylusHoverPreviewSwitch.addTarget(self, action: #selector(stylusHoverPreviewChanged(_:)), for: .valueChanged)
        stylusHoverPreviewCard.addSubview(stylusHoverPreviewSwitch)

        // V199 (#7f): the delay slider + "Transparent" toggle moved into the structured
        // sub-menu (categories SICHTBARKEIT / VERZÖGERUNG / DARSTELLUNG).
        stylusHoverDivider1.backgroundColor = AppTheme.border
        stylusHoverDivider1.isUserInteractionEnabled = false
        stylusHoverDivider1.isHidden = true

        stylusHoverDelayGroup.isUserInteractionEnabled = true
        stylusHoverDelayCard.addSubview(stylusHoverDelayGroup)

        // V200 (#9): the duplicate slider title ("Verzögerung beim Wiedereinblenden") is
        // gone — the slider carries its own caption (the value line).
        stylusHoverDelaySlider.minimumValue = 0
        stylusHoverDelaySlider.maximumValue = 6
        stylusHoverDelaySlider.isContinuous = true
        stylusHoverDelaySlider.tintColor = AppTheme.selected
        stylusHoverDelaySlider.accessibilityLabel = "Verzögerung beim Wiedereinblenden"
        stylusHoverDelaySlider.addTarget(self, action: #selector(stylusHoverDelayChanged(_:)), for: .valueChanged)
        stylusHoverDelaySlider.addTarget(self, action: #selector(stylusHoverDelayReleased(_:)),
                                        for: [.touchUpInside, .touchUpOutside, .touchCancel])
        stylusHoverDelayGroup.addSubview(stylusHoverDelaySlider)

        stylusHoverDelayGroup.addSubview(stylusHoverDelayTicks)

        stylusHoverDelayValueLabel.font = AppTheme.futuraMedium(12.5)
        stylusHoverDelayValueLabel.textColor = AppTheme.muted
        stylusHoverDelayValueLabel.textAlignment = .center
        stylusHoverDelayGroup.addSubview(stylusHoverDelayValueLabel)

        stylusHoverDivider2.backgroundColor = AppTheme.border
        stylusHoverDivider2.isUserInteractionEnabled = false
        stylusHoverDivider2.isHidden = true

        stylusHoverTranslucentGroup.isUserInteractionEnabled = true
        stylusHoverLookCard.addSubview(stylusHoverTranslucentGroup)

        stylusHoverTranslucentLabel.text = "Transparent"
        stylusHoverTranslucentLabel.font = AppTheme.futuraDemi(15)
        stylusHoverTranslucentLabel.textColor = AppTheme.ink
        stylusHoverTranslucentLabel.adjustsFontSizeToFitWidth = true
        stylusHoverTranslucentLabel.minimumScaleFactor = 0.8
        stylusHoverTranslucentGroup.addSubview(stylusHoverTranslucentLabel)

        stylusHoverTranslucentSwitch.onTintColor = .systemGreen
        stylusHoverTranslucentSwitch.accessibilityLabel = "Transparent"
        stylusHoverTranslucentSwitch.addTarget(self, action: #selector(stylusHoverTranslucentChanged(_:)), for: .valueChanged)
        stylusHoverTranslucentGroup.addSubview(stylusHoverTranslucentSwitch)

        // V199 (#7f): nav row into the structured "Strichvorschau beim Hovern" sub-menu.
        configureGroupedButton(stylusHoverPreviewButton,
                               title: "Strichvorschau beim Hovern",
                               showsArrow: true,
                               maskedCorners: nil)
        stylusHoverPreviewButton.addTarget(self, action: #selector(openHoverPreviewSubpage), for: .touchUpInside)
        stylusHoverSectionContainer.addSubview(stylusHoverPreviewButton)

        // V199 (#7f): sub-menu content — THREE categories (not flat):
        // SICHTBARKEIT (master switch) / VERZÖGERUNG (slider) / DARSTELLUNG (Transparent).
        // V200 (#9): NO "SICHTBARKEIT" title over the master switch anymore.
        for lbl in [hoverDelayCategoryLabel, hoverLookCategoryLabel] {
            lbl.font = AppTheme.futuraDemi(11.5)
            lbl.textColor = AppTheme.muted
            hoverPreviewScroll.addSubview(lbl)
        }
        hoverDelayCategoryLabel.text = "VERZÖGERUNG"
        hoverLookCategoryLabel.text = "DARSTELLUNG"

        // V243 (#7): Hinweis immer unter der Strichvorschau, wenn kein Pencil
        // gekoppelt ist (auch im Untermenü erreichbar, Schalter transparent + AUS).
        hoverPencilHintLabel.text = "Nur verfügbar bei einem gekoppelten Apple Pencil USB-C, 2. Generation oder Pro!"
        hoverPencilHintLabel.font = AppTheme.futuraMedium(13)
        hoverPencilHintLabel.textColor = AppTheme.muted
        hoverPencilHintLabel.numberOfLines = 0
        hoverPreviewScroll.addSubview(hoverPencilHintLabel)
        squeezePencilHintLabel.text = "Nur verfügbar bei einem gekoppelten Apple Pencil USB-C, 2. Generation oder Pro!"
        squeezePencilHintLabel.font = AppTheme.futuraMedium(13)
        squeezePencilHintLabel.textColor = AppTheme.muted
        squeezePencilHintLabel.numberOfLines = 0
        squeezeScroll.addSubview(squeezePencilHintLabel)
        squeezeOnceCategoryLabel.text = "Einmaliges Zusammendrücken:"
        squeezeOnceCategoryLabel.font = AppTheme.futuraDemi(15)
        squeezeOnceCategoryLabel.textColor = AppTheme.ink
        squeezeScroll.addSubview(squeezeOnceCategoryLabel)
        squeezeHoldCategoryLabel.text = "Zusammendrücken und halten:"
        squeezeHoldCategoryLabel.font = AppTheme.futuraDemi(15)
        squeezeHoldCategoryLabel.textColor = AppTheme.ink
        squeezeScroll.addSubview(squeezeHoldCategoryLabel)

        stylusHoverPreviewCard.layer.cornerRadius = 22
        stylusHoverPreviewCard.clipsToBounds = true
        hoverPreviewScroll.addSubview(stylusHoverPreviewCard)

        stylusHoverDelayCard.backgroundColor = AppTheme.modeRest
        stylusHoverDelayCard.layer.cornerRadius = 22
        stylusHoverDelayCard.layer.cornerCurve = .continuous
        stylusHoverDelayCard.clipsToBounds = true
        hoverPreviewScroll.addSubview(stylusHoverDelayCard)

        stylusHoverLookCard.backgroundColor = AppTheme.modeRest
        stylusHoverLookCard.layer.cornerRadius = 22
        stylusHoverLookCard.layer.cornerCurve = .continuous
        stylusHoverLookCard.clipsToBounds = true
        hoverPreviewScroll.addSubview(stylusHoverLookCard)

        // Section: Apple Pencil 2 & Pro (Doppeltippen -> subpage)
        stylusScroll.addSubview(stylusDoubleTapSectionContainer)
        stylusDoubleTapSectionLabel.text = "APPLE PENCIL 2 & PRO"
        stylusDoubleTapSectionLabel.font = AppTheme.futuraDemi(11.5)
        stylusDoubleTapSectionLabel.textColor = AppTheme.muted
        stylusDoubleTapSectionContainer.addSubview(stylusDoubleTapSectionLabel)

        configureGroupedButton(stylusDoubleTapButton,
                               title: "Doppeltippen",
                               showsArrow: true,
                               maskedCorners: nil)
        stylusDoubleTapButton.addTarget(self, action: #selector(openDoubleTapSubpage), for: .touchUpInside)
        stylusDoubleTapSectionContainer.addSubview(stylusDoubleTapButton)

        // Section: Apple Pencil Pro (Zusammendrücken des Stifts -> subpage, plus Schatten/Haptics/Barrel-Roll cards)
        // V181 (#4): one connected card — Zusammendrücken, Schatten des Stifts,
        // Haptisches Feedback, Drehung beim Verschieben.
        stylusScroll.addSubview(stylusProSectionContainer)
        stylusProSectionLabel.text = "APPLE PENCIL PRO"
        stylusProSectionLabel.font = AppTheme.futuraDemi(11.5)
        stylusProSectionLabel.textColor = AppTheme.muted
        stylusProSectionContainer.addSubview(stylusProSectionLabel)

        configureGroupedButton(stylusSqueezeButton,
                               title: "Zusammendrücken des Stifts",
                               showsArrow: true,
                               maskedCorners: [.layerMinXMinYCorner, .layerMaxXMinYCorner])
        stylusSqueezeButton.addTarget(self, action: #selector(openSqueezeSubpage), for: .touchUpInside)
        stylusProSectionContainer.addSubview(stylusSqueezeButton)

        stylusProDivider1.backgroundColor = AppTheme.border
        stylusProDivider1.isUserInteractionEnabled = false
        stylusProSectionContainer.addSubview(stylusProDivider1)

        stylusShadowCard.backgroundColor = AppTheme.modeRest
        stylusShadowCard.layer.cornerRadius = 0
        stylusShadowCard.layer.cornerCurve = .continuous
        stylusProSectionContainer.addSubview(stylusShadowCard)

        stylusShadowTitle.text = "Schatten des Stifts"
        stylusShadowTitle.font = AppTheme.futuraDemi(15)
        stylusShadowTitle.textColor = AppTheme.ink
        stylusShadowTitle.adjustsFontSizeToFitWidth = true
        stylusShadowTitle.minimumScaleFactor = 0.8
        stylusShadowCard.addSubview(stylusShadowTitle)

        stylusShadowSwitch.onTintColor = .systemGreen
        stylusShadowSwitch.accessibilityLabel = "Schatten des Stifts"
        stylusShadowSwitch.addTarget(self, action: #selector(stylusShadowSwitchChanged(_:)), for: .valueChanged)
        stylusShadowCard.addSubview(stylusShadowSwitch)

        stylusProDivider2.backgroundColor = AppTheme.border
        stylusProDivider2.isUserInteractionEnabled = false
        stylusProSectionContainer.addSubview(stylusProDivider2)

        stylusHapticsCard.backgroundColor = AppTheme.modeRest
        stylusHapticsCard.layer.cornerRadius = 0
        stylusHapticsCard.layer.cornerCurve = .continuous
        stylusHapticsCard.clipsToBounds = true
        stylusProSectionContainer.addSubview(stylusHapticsCard)

        stylusHapticsTitle.text = "Haptisches Feedback"
        stylusHapticsTitle.font = AppTheme.futuraDemi(15)
        stylusHapticsTitle.textColor = AppTheme.ink
        stylusHapticsTitle.adjustsFontSizeToFitWidth = true
        stylusHapticsTitle.minimumScaleFactor = 0.8
        stylusHapticsCard.addSubview(stylusHapticsTitle)

        stylusHapticsSwitch.onTintColor = .systemGreen
        stylusHapticsSwitch.accessibilityLabel = "Haptisches Feedback"
        stylusHapticsSwitch.addTarget(self, action: #selector(stylusHapticsSwitchChanged(_:)), for: .valueChanged)
        stylusHapticsCard.addSubview(stylusHapticsSwitch)

        stylusProDivider3.backgroundColor = AppTheme.border
        stylusProDivider3.isUserInteractionEnabled = false
        stylusProSectionContainer.addSubview(stylusProDivider3)

        stylusSqueezeRotationCard.backgroundColor = AppTheme.modeRest
        stylusSqueezeRotationCard.layer.cornerRadius = 25
        stylusSqueezeRotationCard.layer.cornerCurve = .continuous
        stylusSqueezeRotationCard.clipsToBounds = true
        stylusSqueezeRotationCard.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        stylusProSectionContainer.addSubview(stylusSqueezeRotationCard)

        stylusSqueezeRotationTitle.text = "Drehung des Apple Pencils gleichzeitig zum Drehen beim Verschieben nutzen"
        stylusSqueezeRotationTitle.font = AppTheme.futuraDemi(15)
        stylusSqueezeRotationTitle.textColor = AppTheme.ink
        stylusSqueezeRotationTitle.numberOfLines = 0
        stylusSqueezeRotationCard.addSubview(stylusSqueezeRotationTitle)

        stylusSqueezeRotationSwitch.onTintColor = .systemGreen
        stylusSqueezeRotationSwitch.accessibilityLabel = "Drehung des Apple Pencils gleichzeitig zum Drehen beim Verschieben nutzen"
        stylusSqueezeRotationSwitch.addTarget(self, action: #selector(stylusSqueezeRotationSwitchChanged(_:)), for: .valueChanged)
        stylusSqueezeRotationCard.addSubview(stylusSqueezeRotationSwitch)

        // Section: Werkzeugpalette (at bottom)
        stylusPaletteSectionLabel.text = "WERKZEUGPALETTE"
        stylusPaletteSectionLabel.font = AppTheme.futuraDemi(11.5)
        stylusPaletteSectionLabel.textColor = AppTheme.muted
        stylusScroll.addSubview(stylusPaletteSectionLabel)

        configureGroupedButton(stylusQuickActionsButton,
                               title: "Schnellaktionen anpassen",
                               showsArrow: true,
                               maskedCorners: [.layerMinXMinYCorner, .layerMaxXMinYCorner])
        stylusQuickActionsButton.addTarget(self, action: #selector(openPaletteQuickActionsSubpage), for: .touchUpInside)
        stylusScroll.addSubview(stylusQuickActionsButton)

        stylusPaletteDivider.backgroundColor = AppTheme.border
        stylusScroll.addSubview(stylusPaletteDivider)

        configureGroupedButton(stylusPaletteToolsButton,
                               title: "Werkzeuge anpassen",
                               showsArrow: true,
                               maskedCorners: [.layerMinXMaxYCorner, .layerMaxXMaxYCorner])
        stylusPaletteToolsButton.addTarget(self, action: #selector(openPaletteToolsSubpage), for: .touchUpInside)
        stylusScroll.addSubview(stylusPaletteToolsButton)

        // 5b. Empfindlichkeit Subpage
        let sensAll = StylusSensitivity.allCases
        for (idx, item) in sensAll.enumerated() {
            let btn = RoundedActionButton(frame: .zero)
            configureGroupedButton(btn,
                                   title: item.title,
                                   showsArrow: false,
                                   maskedCorners: cornerMaskForRow(index: idx, count: sensAll.count))
            btn.tag = idx
            btn.addTarget(self, action: #selector(sensitivityOptionTapped(_:)), for: .touchUpInside)
            sensitivityScroll.addSubview(btn)
            var div: UIView?
            if idx > 0 {
                let d = UIView()
                d.backgroundColor = AppTheme.border
                d.isUserInteractionEnabled = false
                sensitivityScroll.addSubview(d)
                div = d
            }
            sensitivityButtons.append((item, btn, div))
        }

        // 5c. Doppeltippen Subpage (5 options)
        let actionsAll = PencilActionOption.allCases
        for (idx, item) in actionsAll.enumerated() {
            let btn = RoundedActionButton(frame: .zero)
            configureGroupedButton(btn,
                                   title: item.title,
                                   showsArrow: false,
                                   maskedCorners: cornerMaskForRow(index: idx, count: actionsAll.count),
                                   multiLine: true)
            btn.tag = idx
            btn.addTarget(self, action: #selector(doubleTapOptionTapped(_:)), for: .touchUpInside)
            doubleTapScroll.addSubview(btn)
            var div: UIView?
            if idx > 0 {
                let d = UIView()
                d.backgroundColor = AppTheme.border
                d.isUserInteractionEnabled = false
                doubleTapScroll.addSubview(d)
                div = d
            }
            doubleTapButtons.append((item, btn, div))
        }

        // 5d. Zusammendrücken des Stifts: „Einmaliges Zusammendrücken:“ +
        //      „Zusammendrücken und halten:“ (V243 #7).
        for (idx, item) in PencilActionOption.allCases.enumerated() {
            let btn = RoundedActionButton(frame: .zero)
            configureGroupedButton(btn,
                                   title: item.title,
                                   showsArrow: false,
                                   maskedCorners: cornerMaskForRow(index: idx, count: PencilActionOption.allCases.count),
                                   multiLine: true)
            btn.tag = idx
            btn.addTarget(self, action: #selector(squeezeOptionTapped(_:)), for: .touchUpInside)
            squeezeScroll.addSubview(btn)
            var div: UIView?
            if idx > 0 {
                let d = UIView()
                d.backgroundColor = AppTheme.border
                d.isUserInteractionEnabled = false
                squeezeScroll.addSubview(d)
                div = d
            }
            squeezeButtons.append((item, btn, div))
        }
        for (idx, item) in PencilSqueezeHoldAction.allCases.enumerated() {
            let btn = RoundedActionButton(frame: .zero)
            configureGroupedButton(btn,
                                   title: item.title,
                                   showsArrow: false,
                                   maskedCorners: cornerMaskForRow(index: idx, count: PencilSqueezeHoldAction.allCases.count),
                                   multiLine: true)
            btn.tag = idx
            btn.addTarget(self, action: #selector(squeezeHoldOptionTapped(_:)), for: .touchUpInside)
            squeezeScroll.addSubview(btn)
            var div: UIView?
            if idx > 0 {
                let d = UIView()
                d.backgroundColor = AppTheme.border
                d.isUserInteractionEnabled = false
                squeezeScroll.addSubview(d)
                div = d
            }
            squeezeHoldButtons.append((item, btn, div))
        }

        // 6. Werkzeugpalette „Werkzeuge anpassen“ page (mirrors Werkzeugleiste Einstellungen)
        squeezeHeaderLabel.text = "Stelle hier die wichtigsten Werkzeuge für dich ein. Sortiere sie nach den wichtigsten Werkzeugen."
        squeezeHeaderLabel.font = AppTheme.futuraDemi(14.5)
        squeezeHeaderLabel.textColor = AppTheme.ink
        squeezeHeaderLabel.numberOfLines = 0
        paletteToolsScroll.addSubview(squeezeHeaderLabel)

        squeezeListLabel.text = "WERKZEUGE"
        squeezeListLabel.font = AppTheme.futuraDemi(11.5)
        squeezeListLabel.textColor = AppTheme.muted
        paletteToolsScroll.addSubview(squeezeListLabel)

        squeezeRestoreLabel.text = "WIEDER HINZUFÜGEN"
        squeezeRestoreLabel.font = AppTheme.futuraDemi(11.5)
        squeezeRestoreLabel.textColor = AppTheme.muted
        paletteToolsScroll.addSubview(squeezeRestoreLabel)

        squeezeAllAddedLabel.text = "Du hast bereits alles hinzugefügt!"
        squeezeAllAddedLabel.font = AppTheme.futuraMedium(13.5)
        squeezeAllAddedLabel.textColor = AppTheme.muted
        squeezeAllAddedLabel.textAlignment = .center
        squeezeAllAddedLabel.backgroundColor = AppTheme.modeRest
        squeezeAllAddedLabel.layer.cornerRadius = 22
        squeezeAllAddedLabel.layer.cornerCurve = .continuous
        squeezeAllAddedLabel.clipsToBounds = true
        paletteToolsScroll.addSubview(squeezeAllAddedLabel)

        configureGroupedButton(squeezeResetButton,
                               title: "Anordnung zurücksetzen",
                               showsArrow: false,
                               maskedCorners: nil)
        squeezeResetButton.setLabel("Anordnung zurücksetzen", destructive: true)
        squeezeResetButton.addTarget(self, action: #selector(resetSqueezeTapped), for: .touchUpInside)
        paletteToolsScroll.addSubview(squeezeResetButton)

        // 7. Stiftwerkzeuge „Stifte“ Verwalten page (documentEditing > Werkzeugleiste > Stift → Verwalten)
        stylusToolsHeaderLabel.text = "Stiftwerkzeuge personalisieren:"
        stylusToolsHeaderLabel.font = AppTheme.futuraDemi(14.5)
        stylusToolsHeaderLabel.textColor = AppTheme.ink
        stylusToolsHeaderLabel.numberOfLines = 0
        stylusToolsScroll.addSubview(stylusToolsHeaderLabel)

        stylusToolsListLabel.text = "Hinzugefügte Stiftwerkzeuge:"
        stylusToolsListLabel.font = AppTheme.futuraDemi(11.5)
        stylusToolsListLabel.textColor = AppTheme.muted
        stylusToolsScroll.addSubview(stylusToolsListLabel)

        stylusToolsRestoreLabel.text = "WIEDER HINZUFÜGEN"
        stylusToolsRestoreLabel.font = AppTheme.futuraDemi(11.5)
        stylusToolsRestoreLabel.textColor = AppTheme.muted
        stylusToolsScroll.addSubview(stylusToolsRestoreLabel)

        stylusToolsAllAddedLabel.text = "Du hast bereits alles hinzugefügt!"
        stylusToolsAllAddedLabel.font = AppTheme.futuraMedium(13.5)
        stylusToolsAllAddedLabel.textColor = AppTheme.muted
        stylusToolsAllAddedLabel.textAlignment = .center
        stylusToolsAllAddedLabel.backgroundColor = AppTheme.modeRest
        stylusToolsAllAddedLabel.layer.cornerRadius = 22
        stylusToolsAllAddedLabel.layer.cornerCurve = .continuous
        stylusToolsAllAddedLabel.clipsToBounds = true
        stylusToolsScroll.addSubview(stylusToolsAllAddedLabel)

        configureGroupedButton(stylusToolsResetButton,
                               title: "Anordnung zurücksetzen",
                               showsArrow: false,
                               maskedCorners: nil)
        stylusToolsResetButton.setLabel("Anordnung zurücksetzen", destructive: true)
        stylusToolsResetButton.addTarget(self, action: #selector(resetStylusToolsTapped), for: .touchUpInside)
        stylusToolsScroll.addSubview(stylusToolsResetButton)

        stylusToolsScroll.backgroundColor = .clear
        // V184 (#3): Do NOT attach stylusToolsScroll to pageViewport at init —
        // navigate(to:forward:) adds/removes subpages on demand so it never overlaps rootScroll.
        pageViewport.addSubview(rootScroll)
        currentPageView = rootScroll
    }

    private func cornerMaskForRow(index: Int, count: Int) -> CACornerMask {
        var mask: CACornerMask = []
        if index == 0 { mask.formUnion([.layerMinXMinYCorner, .layerMaxXMinYCorner]) }
        if index == count - 1 { mask.formUnion([.layerMinXMaxYCorner, .layerMaxXMaxYCorner]) }
        return mask
    }

    private func rebuildToolbarCustomizationRows(animated: Bool = false) {
        let oldRowViews = toolbarToolRows.map(\.view) + toolbarAccessoryRows.map(\.view) + toolbarRestoreRows.map(\.view)
        let auxViews: [UIView] = [
            toolbarToolsLabel, toolbarAccessoriesLabel, toolbarEmptyAccessoriesLabel,
            toolbarRestoreLabel, toolbarAllAddedLabel, toolbarResetButton
        ]
        var oldAuxFrames: [ObjectIdentifier: CGRect] = [:]
        for aux in auxViews where !aux.isHidden {
            oldAuxFrames[ObjectIdentifier(aux)] = Self.restingRect(of: aux)
        }
        var oldFramesByKey: [String: CGRect] = [:]
        var oldViews: [String: ToolbarCustomizeRowView] = [:]
        for v in oldRowViews {
            if !v.rowKey.isEmpty {
                oldFramesByKey[v.rowKey] = Self.restingRect(of: v)
                oldViews[v.rowKey] = v
            }
            v.removeFromSuperview()
        }
        toolbarMandatoryRow?.removeFromSuperview()
        toolbarMandatoryRow = nil
        for item in toolbarToolRows { item.divider?.removeFromSuperview() }
        toolbarToolRows.removeAll()
        for item in toolbarAccessoryRows { item.divider?.removeFromSuperview() }
        toolbarAccessoryRows.removeAll()
        for item in toolbarRestoreRows { item.divider?.removeFromSuperview() }
        toolbarRestoreRows.removeAll()

        let store = AppSettingsStore.shared

        // Pflicht: Lasso (non-interactive decorative)
        let mandatory = ToolbarCustomizeRowView(
            title: "Lasso",
            assetName: "BWLassoBlack",
            action: .none,
            showsDragHandle: false,
            interactiveRow: false,
            cornerMask: [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        )
        toolbarScroll.addSubview(mandatory)
        toolbarMandatoryRow = mandatory

        // Werkzeuge (min 1 must stay)
        let normalTools = store.visibleNormalTools
        let canRemoveNormal = normalTools.count > 1
        for (idx, tool) in normalTools.enumerated() {
            let row = makeOrReuseCustomizeRow(key: "normal:visible:\(tool.rawValue)",
                                              oldViews: &oldViews,
                                              title: tool.title,
                                              assetName: tool.assetName,
                                              action: .remove(enabled: canRemoveNormal),
                                              showsDragHandle: normalTools.count > 1,
                                              interactiveRow: true,
                                              cornerMask: cornerMaskForRow(index: idx, count: normalTools.count),
                                              trailingText: tool == .pen ? "Verwalten" : nil)
            row.onAction = { [weak self] wasPencil in
                guard let self else { return }
                self.onInteraction?(row, wasPencil)
                self.pendingRebuildAnimation = true
                AppSettingsStore.shared.removeNormalTool(tool)
            }
            if tool == .pen {
                row.onTrailingAction = { [weak self] wasPencil in
                    guard let self else { return }
                    self.onInteraction?(row, wasPencil)
                    self.navigate(to: .stylusTools, forward: true)
                }
            }
            row.onDragBegan = { [weak self] g in self?.beginToolbarDrag(category: .normalTools, index: idx, gesture: g) }
            row.onDragChanged = { [weak self] g in self?.updateToolbarDrag(gesture: g) }
            row.onDragEnded = { [weak self] _ in self?.endToolbarDrag() }
            toolbarScroll.addSubview(row)

            var divider: UIView?
            if idx > 0 {
                let d = UIView()
                d.backgroundColor = AppTheme.border
                d.isUserInteractionEnabled = false
                toolbarScroll.addSubview(d)
                divider = d
            }
            toolbarToolRows.append((tool, row, divider))
        }

        // Zubehör (all 4 may be removed)
        let accessories = store.visibleAccessoryTools
        toolbarEmptyAccessoriesLabel.isHidden = !accessories.isEmpty
        for (idx, acc) in accessories.enumerated() {
            let row = makeOrReuseCustomizeRow(key: "accessory:visible:\(acc.rawValue)",
                                              oldViews: &oldViews,
                                              title: acc.title,
                                              assetName: acc.assetName,
                                              action: .remove(enabled: true),
                                              showsDragHandle: accessories.count > 1,
                                              interactiveRow: true,
                                              cornerMask: cornerMaskForRow(index: idx, count: accessories.count))
            row.onAction = { [weak self] wasPencil in
                guard let self else { return }
                self.onInteraction?(row, wasPencil)
                self.pendingRebuildAnimation = true
                AppSettingsStore.shared.removeAccessoryTool(acc)
            }
            row.onDragBegan = { [weak self] g in self?.beginToolbarDrag(category: .accessories, index: idx, gesture: g) }
            row.onDragChanged = { [weak self] g in self?.updateToolbarDrag(gesture: g) }
            row.onDragEnded = { [weak self] _ in self?.endToolbarDrag() }
            toolbarScroll.addSubview(row)

            var divider: UIView?
            if idx > 0 {
                let d = UIView()
                d.backgroundColor = AppTheme.border
                d.isUserInteractionEnabled = false
                toolbarScroll.addSubview(d)
                divider = d
            }
            toolbarAccessoryRows.append((acc, row, divider))
        }

        // Wieder hinzufügen
        enum RestoreItem {
            case normal(Bar2NormalTool)
            case accessory(Bar2AccessoryTool)
        }
        let restoreItems: [RestoreItem] =
            store.removedNormalTools.map { .normal($0) } +
            store.removedAccessoryTools.map { .accessory($0) }
        toolbarAllAddedLabel.isHidden = !restoreItems.isEmpty
        for (idx, item) in restoreItems.enumerated() {
            let title: String
            let asset: String
            switch item {
            case .normal(let t): title = t.title; asset = t.assetName
            case .accessory(let a): title = a.title; asset = a.assetName
            }
            let isPenItem: Bool = {
                if case .normal(let t) = item { return t == .pen }
                return false
            }()
            let restoreKey: String = {
                if case .normal(let t) = item { return "normal:restore:\(t.rawValue)" }
                if case .accessory(let a) = item { return "accessory:restore:\(a.rawValue)" }
                return "restore:\(idx)"
            }()
            let row = makeOrReuseCustomizeRow(key: restoreKey,
                                              oldViews: &oldViews,
                                              title: title,
                                              assetName: asset,
                                              action: .add,
                                              showsDragHandle: false,
                                              interactiveRow: true,
                                              cornerMask: cornerMaskForRow(index: idx, count: restoreItems.count),
                                              trailingText: isPenItem ? "Verwalten" : nil)
            if isPenItem {
                row.onTrailingAction = { [weak self] wasPencil in
                    guard let self else { return }
                    self.onInteraction?(row, wasPencil)
                    self.navigate(to: .stylusTools, forward: true)
                }
            }
            row.onAction = { [weak self] wasPencil in
                guard let self else { return }
                self.onInteraction?(row, wasPencil)
                self.pendingRebuildAnimation = true
                switch item {
                case .normal(let t): AppSettingsStore.shared.addNormalTool(t)
                case .accessory(let a): AppSettingsStore.shared.addAccessoryTool(a)
                }
            }
            toolbarScroll.addSubview(row)

            var divider: UIView?
            if idx > 0 {
                let d = UIView()
                d.backgroundColor = AppTheme.border
                d.isUserInteractionEnabled = false
                toolbarScroll.addSubview(d)
                divider = d
            }
            toolbarRestoreRows.append((row, divider))
        }

        let current = toolbarToolRows.map(\.view) + toolbarAccessoryRows.map(\.view) + toolbarRestoreRows.map(\.view)
        animateRowTransition(scroll: toolbarScroll,
                             oldFramesByKey: oldFramesByKey,
                             leftover: Array(oldViews.values),
                             currentViews: current,
                             auxiliaryViews: auxViews,
                             oldAuxiliaryFrames: oldAuxFrames,
                             animated: animated)
        let isDefault = store.isToolbarDefault
        toolbarResetButton.isEnabled = !isDefault
        toolbarResetButton.alpha = isDefault ? 0.42 : 1.0
        setNeedsLayout()
    }

    private func rebuildSqueezeCustomizationRows(animated: Bool = false) {
        let oldRowViews = squeezeToolRows.map(\.view) + squeezeRestoreRows.map(\.view)
        let auxViews: [UIView] = [
            squeezeListLabel, squeezeRestoreLabel, squeezeAllAddedLabel, squeezeResetButton
        ]
        var oldAuxFrames: [ObjectIdentifier: CGRect] = [:]
        for aux in auxViews where !aux.isHidden {
            oldAuxFrames[ObjectIdentifier(aux)] = Self.restingRect(of: aux)
        }
        var oldFramesByKey: [String: CGRect] = [:]
        var oldViews: [String: ToolbarCustomizeRowView] = [:]
        for v in oldRowViews {
            if !v.rowKey.isEmpty {
                oldFramesByKey[v.rowKey] = Self.restingRect(of: v)
                oldViews[v.rowKey] = v
            }
            v.removeFromSuperview()
        }
        for item in squeezeToolRows { item.divider?.removeFromSuperview() }
        squeezeToolRows.removeAll()
        for item in squeezeRestoreRows { item.divider?.removeFromSuperview() }
        squeezeRestoreRows.removeAll()

        let store = AppSettingsStore.shared

        // Werkzeuge (V181: mindestens 4 müssen in der Werkzeugpalette bleiben)
        let visible = store.visibleSqueezeTools
        let canRemove = visible.count > 4
        for (idx, tool) in visible.enumerated() {
            let row = makeOrReuseCustomizeRow(key: "squeeze:visible:\(tool.rawValue)",
                                              oldViews: &oldViews,
                                              title: tool.accessibilityTitle,
                                              assetName: tool.assetName,
                                              action: .remove(enabled: canRemove),
                                              // V182 (#5): Anordnen muss auch bei genau 4 sichtbaren
                                              // Werkzeugen funktionieren — die Mindestgrenze 4 gilt
                                              // nur fürs Entfernen, nicht fürs Drag-Handle.
                                              showsDragHandle: visible.count > 1,
                                              interactiveRow: true,
                                              cornerMask: cornerMaskForRow(index: idx, count: visible.count))
            row.onAction = { [weak self] wasPencil in
                guard let self else { return }
                self.onInteraction?(row, wasPencil)
                self.pendingRebuildAnimation = true
                AppSettingsStore.shared.removeSqueezeTool(tool)
            }
            row.onDragBegan = { [weak self] g in self?.beginToolbarDrag(category: .squeezeTools, index: idx, gesture: g) }
            row.onDragChanged = { [weak self] g in self?.updateToolbarDrag(gesture: g) }
            row.onDragEnded = { [weak self] _ in self?.endToolbarDrag() }
            paletteToolsScroll.addSubview(row)

            var divider: UIView?
            if idx > 0 {
                let d = UIView()
                d.backgroundColor = AppTheme.border
                d.isUserInteractionEnabled = false
                paletteToolsScroll.addSubview(d)
                divider = d
            }
            squeezeToolRows.append((tool, row, divider))
        }

        // Wieder hinzufügen
        let restoreItems = store.removedSqueezeTools
        squeezeAllAddedLabel.isHidden = !restoreItems.isEmpty
        for (idx, item) in restoreItems.enumerated() {
            let row = makeOrReuseCustomizeRow(key: "squeeze:restore:\(item.rawValue)",
                                              oldViews: &oldViews,
                                              title: item.accessibilityTitle,
                                              assetName: item.assetName,
                                              action: .add,
                                              showsDragHandle: false,
                                              interactiveRow: true,
                                              cornerMask: cornerMaskForRow(index: idx, count: restoreItems.count))
            row.onAction = { [weak self] wasPencil in
                guard let self else { return }
                self.onInteraction?(row, wasPencil)
                self.pendingRebuildAnimation = true
                AppSettingsStore.shared.addSqueezeTool(item)
            }
            paletteToolsScroll.addSubview(row)

            var divider: UIView?
            if idx > 0 {
                let d = UIView()
                d.backgroundColor = AppTheme.border
                d.isUserInteractionEnabled = false
                paletteToolsScroll.addSubview(d)
                divider = d
            }
            squeezeRestoreRows.append((row, divider))
        }

        let current = squeezeToolRows.map(\.view) + squeezeRestoreRows.map(\.view)
        animateRowTransition(scroll: paletteToolsScroll,
                             oldFramesByKey: oldFramesByKey,
                             leftover: Array(oldViews.values),
                             currentViews: current,
                             auxiliaryViews: auxViews,
                             oldAuxiliaryFrames: oldAuxFrames,
                             animated: animated)
        let isDefault = store.isSqueezeDefault
        squeezeResetButton.isEnabled = !isDefault
        squeezeResetButton.alpha = isDefault ? 0.42 : 1.0
        setNeedsLayout()
    }

    /// V182 (#9): Stiftwerkzeuge — „Hinzugefügte Stiftwerkzeuge“ entfern-/anordbar.
    private func penAsset(for tool: PenFamily) -> String {
        switch tool {
        case .main:
            // Reads the persisted pen profile directly — the settings modal
            // does not hold NotebookView's PenSettingsStore instance.
            switch PenSettingsStore().options(.main).activeKind {
            case "fountain": return "BWFountain"
            case "brush": return "BWBrush"
            default: return "BWBallpoint"
            }
        case .marker: return "BWHighlighter"
        case .pencil: return "BWPencil"
        case .tape: return "BWTape"
        case .shape: return "BWDrawShape"
        }
    }

    private func rebuildStylusToolsRows(animated: Bool = false) {
        let oldRowViews = stylusToolRows.map(\.view) + stylusToolRestoreRows.map(\.view)
        let auxViews: [UIView] = [
            stylusToolsListLabel, stylusToolsRestoreLabel, stylusToolsAllAddedLabel, stylusToolsResetButton
        ]
        var oldAuxFrames: [ObjectIdentifier: CGRect] = [:]
        for aux in auxViews where !aux.isHidden {
            oldAuxFrames[ObjectIdentifier(aux)] = Self.restingRect(of: aux)
        }
        var oldFramesByKey: [String: CGRect] = [:]
        var oldViews: [String: ToolbarCustomizeRowView] = [:]
        for v in oldRowViews {
            if !v.rowKey.isEmpty {
                oldFramesByKey[v.rowKey] = Self.restingRect(of: v)
                oldViews[v.rowKey] = v
            }
            v.removeFromSuperview()
        }
        for item in stylusToolRows { item.divider?.removeFromSuperview() }
        stylusToolRows.removeAll()
        for item in stylusToolRestoreRows { item.divider?.removeFromSuperview() }
        stylusToolRestoreRows.removeAll()

        let store = AppSettingsStore.shared
        let visible = store.visiblePenTools
        let canRemove = visible.count > 1
        for (idx, tool) in visible.enumerated() {
            let row = makeOrReuseCustomizeRow(key: "pen:visible:\(tool.rawValue)",
                                              oldViews: &oldViews,
                                              title: tool.listTitle,
                                              assetName: penAsset(for: tool),
                                              action: .remove(enabled: canRemove),
                                              showsDragHandle: visible.count > 1,
                                              interactiveRow: true,
                                              cornerMask: cornerMaskForRow(index: idx, count: visible.count))
            row.onAction = { [weak self] wasPencil in
                guard let self else { return }
                self.onInteraction?(row, wasPencil)
                self.pendingRebuildAnimation = true
                // V182 (#9): „Eins muss aber in der Liste bleiben“ — Entfernung des letzten
                // Werkzeugs ist gesperrt; das ausgewählte Werkzeug bleibt aktiv.
                AppSettingsStore.shared.removePenTool(tool)
            }
            row.onDragBegan = { [weak self] g in self?.beginToolbarDrag(category: .penTools, index: idx, gesture: g) }
            row.onDragChanged = { [weak self] g in self?.updateToolbarDrag(gesture: g) }
            row.onDragEnded = { [weak self] _ in self?.endToolbarDrag() }
            stylusToolsScroll.addSubview(row)

            var divider: UIView?
            if idx > 0 {
                let d = UIView()
                d.backgroundColor = AppTheme.border
                d.isUserInteractionEnabled = false
                stylusToolsScroll.addSubview(d)
                divider = d
            }
            stylusToolRows.append((tool, row, divider))
        }

        let restoreItems = store.removedPenTools
        stylusToolsAllAddedLabel.isHidden = !restoreItems.isEmpty
        for (idx, tool) in restoreItems.enumerated() {
            let row = makeOrReuseCustomizeRow(key: "pen:restore:\(tool.rawValue)",
                                              oldViews: &oldViews,
                                              title: tool.listTitle,
                                              assetName: penAsset(for: tool),
                                              action: .add,
                                              showsDragHandle: false,
                                              interactiveRow: true,
                                              cornerMask: cornerMaskForRow(index: idx, count: restoreItems.count))
            row.onAction = { [weak self] wasPencil in
                guard let self else { return }
                self.onInteraction?(row, wasPencil)
                self.pendingRebuildAnimation = true
                AppSettingsStore.shared.addPenTool(tool)
            }
            stylusToolsScroll.addSubview(row)

            var divider: UIView?
            if idx > 0 {
                let d = UIView()
                d.backgroundColor = AppTheme.border
                d.isUserInteractionEnabled = false
                stylusToolsScroll.addSubview(d)
                divider = d
            }
            stylusToolRestoreRows.append((tool, row, divider))
        }

        let current = stylusToolRows.map(\.view) + stylusToolRestoreRows.map(\.view)
        animateRowTransition(scroll: stylusToolsScroll,
                             oldFramesByKey: oldFramesByKey,
                             leftover: Array(oldViews.values),
                             currentViews: current,
                             auxiliaryViews: auxViews,
                             oldAuxiliaryFrames: oldAuxFrames,
                             animated: animated)
        let isDefault = store.isPenToolsDefault
        stylusToolsResetButton.isEnabled = !isDefault
        stylusToolsResetButton.alpha = isDefault ? 0.42 : 1.0
        setNeedsLayout()
    }

    private func rows(for category: DragCategory) -> [ToolbarCustomizeRowView] {
        switch category {
        case .normalTools: return toolbarToolRows.map(\.view)
        case .accessories: return toolbarAccessoryRows.map(\.view)
        case .squeezeTools: return squeezeToolRows.map(\.view)
        case .penTools: return stylusToolRows.map(\.view)
        case .handwriting: return []   // eigene Drag-Funktionen (s. u.)
        }
    }

    private func scroll(for category: DragCategory) -> BubbleScrollView {
        switch category {
        case .handwriting: return handwritingScroll
        case .normalTools, .accessories: return toolbarScroll
        case .squeezeTools: return paletteToolsScroll
        case .penTools: return stylusToolsScroll
        }
    }

    private func beginToolbarDrag(category: DragCategory, index: Int, gesture: UIPanGestureRecognizer) {
        dragCategory = category
        dragStartIndex = index
        dragCurrentIndex = index
        let scroll = self.scroll(for: category)
        scroll.isScrollEnabled = false
        let rows = self.rows(for: category)
        guard rows.indices.contains(index) else { return }
        dragRowFrames = rows.map(\.frame)
        let activeRow = rows[index]
        dragInitialCenterY = activeRow.center.y
        scroll.bringSubviewToFront(activeRow)
        activeRow.setDragging(true)
        gesture.setTranslation(.zero, in: scroll)
    }

    private func updateToolbarDrag(gesture: UIPanGestureRecognizer) {
        guard let category = dragCategory else { return }
        let scroll = self.scroll(for: category)
        let rows = self.rows(for: category)
        guard rows.indices.contains(dragStartIndex), !dragRowFrames.isEmpty else { return }
        let activeRow = rows[dragStartIndex]
        let minY = dragRowFrames.first!.midY
        let maxY = dragRowFrames.last!.midY
        let dy = gesture.translation(in: scroll).y
        let clampedCenterY = min(maxY, max(minY, dragInitialCenterY + dy))
        activeRow.center.y = clampedCenterY

        var targetIndex = dragCurrentIndex
        for (i, frame) in dragRowFrames.enumerated() {
            if abs(clampedCenterY - frame.midY) < frame.height * 0.48 {
                targetIndex = i
                break
            }
        }
        if targetIndex != dragCurrentIndex {
            dragCurrentIndex = targetIndex
            UIView.animate(withDuration: 0.16, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                var slotIdx = 0
                for i in rows.indices where i != self.dragStartIndex {
                    if slotIdx == targetIndex { slotIdx += 1 }
                    rows[i].frame = self.dragRowFrames[slotIdx]
                    slotIdx += 1
                }
            }
        }
    }

    private func endToolbarDrag() {
        guard let category = dragCategory else { return }
        let scroll = self.scroll(for: category)
        let rows = self.rows(for: category)
        if rows.indices.contains(dragStartIndex) {
            rows[dragStartIndex].setDragging(false)
        }
        let from = dragStartIndex
        let to = dragCurrentIndex
        dragCategory = nil
        dragRowFrames.removeAll()
        scroll.isScrollEnabled = true
        if from != to {
            pendingRebuildAnimation = true
            switch category {
            case .normalTools:
                AppSettingsStore.shared.moveNormalTool(from: from, to: to)
            case .accessories:
                AppSettingsStore.shared.moveAccessoryTool(from: from, to: to)
            case .squeezeTools:
                AppSettingsStore.shared.moveSqueezeTool(from: from, to: to)
            case .penTools:
                AppSettingsStore.shared.movePenTool(from: from, to: to)
            case .handwriting:
                break   // wird über `endHandwritingDrag` abgeschlossen
            }
        } else {
            UIView.animate(withDuration: 0.16) {
                self.setNeedsLayout()
                self.layoutIfNeeded()
            }
        }
    }

    /// V235 (#3g): Baut die Handschriften-Liste aus dem Font-Store neu auf
    /// (Zähler, Leer-Zustand, Zeilen mit Bearbeiten/Umbenennen/Löschen +
    /// Drag-Sortierung). Läuft u. a. über den Store-Observer.
    private func rebuildHandwritingRows() {
        for row in handwritingRows { row.removeFromSuperview() }
        handwritingRows.removeAll()
        for div in handwritingDividers { div.removeFromSuperview() }
        handwritingDividers.removeAll()

        let fonts = HandwritingFontStore.shared.handwritings
        let totalChars = PageTemplateRenderer.handwritingPracticeCharacters.count
        handwritingCountLabel.text = fonts.isEmpty
            ? "Noch keine Handschriften erstellt"
            : (fonts.count == 1 ? "1 erstellte Handschrift" : "\(fonts.count) erstellte Handschriften")
        handwritingEmptyLabel.isHidden = !fonts.isEmpty

        for (idx, font) in fonts.enumerated() {
            var mask: CACornerMask = []
            if idx == 0 { mask.formUnion([.layerMinXMinYCorner, .layerMaxXMinYCorner]) }
            if idx == fonts.count - 1 { mask.formUnion([.layerMinXMaxYCorner, .layerMaxXMaxYCorner]) }
            let detail = "\(font.filledGlyphCount) von \(totalChars) Buchstaben"
            let row = HandwritingListRowView(title: font.name, detail: detail, cornerMask: mask)
            let fontID = font.id
            let documentID = font.documentID
            row.onEdit = { [weak self] in
                guard let self else { return }
                if let documentID {
                    self.onOpenHandwritingDocument?(documentID)
                } else {
                    self.presentHandwritingAlert(
                        title: "Kein Dokument vorhanden",
                        message: "Für diese Handschrift wurde noch kein Übungsdokument gespeichert.")
                }
            }
            row.onRename = { [weak self] in self?.presentHandwritingRenameAlert(fontID: fontID) }
            row.onDelete = { [weak self] in self?.presentHandwritingDeleteConfirmation(fontID: fontID) }
            row.onDragBegan = { [weak self] g in self?.beginHandwritingDrag(index: idx, gesture: g) }
            row.onDragChanged = { [weak self] g in self?.updateHandwritingDrag(gesture: g) }
            row.onDragEnded = { [weak self] _ in self?.endHandwritingDrag() }
            handwritingScroll.addSubview(row)
            handwritingRows.append(row)
            if idx < fonts.count - 1 {
                let div = UIView()
                div.backgroundColor = AppTheme.border
                div.isUserInteractionEnabled = false
                handwritingScroll.addSubview(div)
                handwritingDividers.append(div)
            }
        }
        setNeedsLayout()
    }

    private func presentHandwritingAlert(title: String, message: String) {
        guard let host = hostViewController() else { return }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Okay", style: .default))
        host.present(alert, animated: true)
    }

    /// V235 (#3g): Umbenennen in der Settings-Liste (Font-Store + ggf. Dokument).
    private func presentHandwritingRenameAlert(fontID: UUID) {
        guard let host = hostViewController(),
              let font = HandwritingFontStore.shared.handwritings.first(where: { $0.id == fontID }) else { return }
        let alert = UIAlertController(title: "Name der Handschrift", message: nil, preferredStyle: .alert)
        alert.addTextField { field in
            field.text = font.name
            field.autocapitalizationType = .sentences
            field.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Speichern", style: .default) { [weak alert] _ in
            let clean = DocumentLibraryStore.shared.sanitizeName(alert?.textFields?.first?.text ?? "")
            HandwritingFontStore.shared.rename(id: fontID, to: clean)
            if let documentID = HandwritingFontStore.shared.handwritings.first(where: { $0.id == fontID })?.documentID {
                DocumentLibraryStore.shared.renameDocument(id: documentID, to: clean, sourceWindowID: nil)
            }
        })
        host.present(alert, animated: true)
    }

    /// V235 (#3g): Handschrift löschen — Glyphen-Eintrag UND Übungsdokument.
    private func presentHandwritingDeleteConfirmation(fontID: UUID) {
        guard let host = hostViewController(),
              let font = HandwritingFontStore.shared.handwritings.first(where: { $0.id == fontID }) else { return }
        let alert = UIAlertController(
            title: "Handschrift löschen?",
            message: "„\(font.name)“ und ihr Übungsdokument werden gelöscht. Das kann nicht rückgängig gemacht werden.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Löschen", style: .destructive) { _ in
            let documentID = font.documentID
            HandwritingFontStore.shared.delete(id: fontID)
            if let documentID {
                DocumentLibraryStore.shared.moveDocumentToTrash(id: documentID, sourceWindowID: nil)
            }
        })
        host.present(alert, animated: true)
    }

    // V235 (#3g): Drag-&-Drop-Sortierung der Handschriften-Liste (gleiche
    // Mechanik wie die Werkzeugleisten-Listen, eigenes Scroll-Ziel).
    private func beginHandwritingDrag(index: Int, gesture: UIPanGestureRecognizer) {
        dragCategory = .handwriting
        dragStartIndex = index
        dragCurrentIndex = index
        handwritingScroll.isScrollEnabled = false
        guard handwritingRows.indices.contains(index) else { return }
        dragRowFrames = handwritingRows.map(\.frame)
        let activeRow = handwritingRows[index]
        dragInitialCenterY = activeRow.center.y
        handwritingScroll.bringSubviewToFront(activeRow)
        activeRow.setDragging(true)
        gesture.setTranslation(.zero, in: handwritingScroll)
    }

    private func updateHandwritingDrag(gesture: UIPanGestureRecognizer) {
        guard dragCategory == .handwriting, handwritingRows.indices.contains(dragStartIndex),
              !dragRowFrames.isEmpty else { return }
        let activeRow = handwritingRows[dragStartIndex]
        let minY = dragRowFrames.first!.midY
        let maxY = dragRowFrames.last!.midY
        let dy = gesture.translation(in: handwritingScroll).y
        let clampedCenterY = min(maxY, max(minY, dragInitialCenterY + dy))
        activeRow.center.y = clampedCenterY
        var targetIndex = dragCurrentIndex
        for (i, frame) in dragRowFrames.enumerated() {
            if abs(clampedCenterY - frame.midY) < frame.height * 0.48 {
                targetIndex = i
                break
            }
        }
        if targetIndex != dragCurrentIndex {
            dragCurrentIndex = targetIndex
            UIView.animate(withDuration: 0.16, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                var slotIdx = 0
                for i in self.handwritingRows.indices where i != self.dragStartIndex {
                    if slotIdx == targetIndex { slotIdx += 1 }
                    self.handwritingRows[i].frame = self.dragRowFrames[slotIdx]
                    slotIdx += 1
                }
            }
        }
    }

    private func endHandwritingDrag() {
        guard dragCategory == .handwriting else { return }
        if handwritingRows.indices.contains(dragStartIndex) {
            handwritingRows[dragStartIndex].setDragging(false)
        }
        let from = dragStartIndex
        let to = dragCurrentIndex
        dragCategory = nil
        dragRowFrames.removeAll()
        handwritingScroll.isScrollEnabled = true
        if from != to {
            HandwritingFontStore.shared.move(from: from, to: to)
        } else {
            UIView.animate(withDuration: 0.16) {
                self.setNeedsLayout()
                self.layoutIfNeeded()
            }
        }
    }

    /// V238 (#5): Leere Seiten je Dokumentbearbeitungs-Werkzeug (lazy erzeugt,
    /// eine pro Titel — bewusst leer, Inhalte folgen später).
    private var docEditToolPages: [String: BubbleScrollView] = [:]

    private func docEditToolPage(for title: String) -> BubbleScrollView {
        if let existing = docEditToolPages[title] { return existing }
        let page = BubbleScrollView()
        page.showsVerticalScrollIndicator = true
        page.showsHorizontalScrollIndicator = false
        page.alwaysBounceVertical = true
        page.backgroundColor = .clear
        docEditToolPages[title] = page
        return page
    }

    private func view(for route: Route) -> UIView {
        switch route {
        case .root: return rootScroll
        case .documentEditing: return docEditScroll
        case .toolbar: return toolbarScroll
        case .lasso: return lassoScroll
        case .stylus: return stylusScroll
        case .stylusSensitivity: return sensitivityScroll
        case .hoverPreview: return hoverPreviewScroll
        case .doubleTapAction: return doubleTapScroll
        case .squeezeAction: return squeezeScroll
        case .paletteQuickActions: return paletteQuickActionsScroll
        case .paletteTools: return paletteToolsScroll
        case .stylusTools: return stylusToolsScroll
        case .language: return languageScroll
        case .help: return helpScroll
        case .trash: return trashContentView
        case .templatesManage: return templatesManageScroll
        case .ownHandwriting: return handwritingScroll
        case .aiProvider: return aiProviderScroll
        case .aiProviderChoice: return aiProviderChoiceScroll
        case .aiKeys: return aiKeysScroll
        case .aiPersonality: return aiPersonalityScroll
        case .docEditTool(let title): return docEditToolPage(for: title)
        }
    }

    private func syncFromStore() {
        let store = AppSettingsStore.shared
        lassoRotationSwitch.isOn = store.lassoPencilProRotationEnabled
        lassoAnimatedSwitch.isOn = store.lassoAnimatedOutlineEnabled
        let connected = store.isApplePencilConnected
        let statusText = connected ? "Verbunden" : "Noch nicht erkannt"
        let statusColor: UIColor = connected ? AppTheme.penSelection : AppTheme.muted
        stylusStatusButton.setDetailValue(statusText, color: statusColor)
        stylusFooterLabel.isHidden = connected
        stylusDisconnectButton.isHidden = !connected
        stylusStatusDivider.isHidden = !connected
        stylusStatusButton.layer.maskedCorners = connected
            ? [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            : [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]

        stylusSensitivityButton.setDetailValue(store.stylusSensitivity.title)
        for item in sensitivityButtons {
            item.button.showsCheckmark = (item.value == store.stylusSensitivity)
        }

        // V243 (#7): Ohne Pencil ist das Hover-Menü TROTZDEM erreichbar,
        // der Hauptschalter aber transparent UND AUS (auch wenn intern AN).
        stylusHoverPreviewSwitch.isOn = connected && store.pencilHoverToolPreviewEnabled
        stylusHoverPreviewSwitch.isEnabled = connected
        stylusHoverPreviewSwitch.alpha = connected ? 1.0 : 0.42
        stylusHoverPreviewButton.alpha = connected ? 1.0 : 0.42
        stylusHoverPreviewButton.isUserInteractionEnabled = true
        stylusHoverSectionContainer.alpha = 1.0
        stylusHoverSectionContainer.isUserInteractionEnabled = true
        for card in [stylusHoverPreviewCard, stylusHoverDelayCard, stylusHoverLookCard] {
            card.alpha = connected ? 1.0 : 0.42
            card.isUserInteractionEnabled = connected
        }
        for lbl in [stylusHoverDelayValueLabel, hoverDelayCategoryLabel,
                    hoverLookCategoryLabel, hoverPencilHintLabel] {
            lbl.alpha = connected ? 1.0 : (lbl === hoverPencilHintLabel ? 1.0 : 0.42)
        }
        hoverPencilHintLabel.isHidden = connected
        // V198 (#7): sync delay slider + translucent toggle; dim when master switch is off.
        // V201 (#7): NEVER re-write the slider value while the user is dragging it — the
        // notification round-trip used to yank the knob back to the rounded step at every
        // snap ("der Slider springt bei jedem Einrasten kurz weg").
        let delayIdx = min(6, max(0, store.pencilHoverRevealDelayIndex))
        if !stylusHoverDelaySlider.isTracking {
            stylusHoverDelaySlider.value = Float(delayIdx)
        }
        stylusHoverDelayValueLabel.text = Self.hoverDelayCaptions[delayIdx]
        stylusHoverTranslucentSwitch.isOn = store.pencilHoverPreviewTranslucent
        updateHoverPreviewCardEnabledState()

        // V243 (#7): Alle Doppeltippen-Optionen ohne Pencil transparent;
        // visuell ist „Keine Aktion“ angekreuzt (intern bleibt der Wert erhalten).
        stylusDoubleTapButton.setDetailValue(
            (connected ? store.pencilDoubleTapAction : .none).shortTitle)
        stylusDoubleTapSectionContainer.alpha = 1.0
        stylusDoubleTapSectionContainer.isUserInteractionEnabled = true
        for item in doubleTapButtons {
            item.button.alpha = connected ? 1.0 : 0.42
            item.button.isUserInteractionEnabled = connected
            item.divider?.alpha = connected ? 1.0 : 0.42
            item.button.showsCheckmark = connected
                ? (item.value == store.pencilDoubleTapAction)
                : (item.value == .none)
        }

        stylusSqueezeButton.setDetailValue(
            (connected ? store.pencilProSqueezeAction : .none).shortTitle)
        stylusHapticsSwitch.isOn = store.pencilProHapticsEnabled
        stylusShadowSwitch.isOn = store.pencilProShadowEnabled
        stylusSqueezeRotationSwitch.isOn = store.lassoPencilProRotationEnabled
        stylusProSectionContainer.alpha = 1.0
        stylusProSectionContainer.isUserInteractionEnabled = true
        for item in squeezeButtons {
            item.button.alpha = connected ? 1.0 : 0.42
            item.button.isUserInteractionEnabled = connected
            item.divider?.alpha = connected ? 1.0 : 0.42
            item.button.showsCheckmark = connected
                ? (item.value == store.pencilProSqueezeAction)
                : (item.value == .none)
        }
        squeezeOnceCategoryLabel.alpha = connected ? 1.0 : 0.42
        squeezeHoldCategoryLabel.alpha = connected ? 1.0 : 0.42
        squeezePencilHintLabel.isHidden = connected
        for item in squeezeHoldButtons {
            item.button.alpha = connected ? 1.0 : 0.42
            item.button.isUserInteractionEnabled = connected
            item.divider?.alpha = connected ? 1.0 : 0.42
            // Bei transparenten Optionen KEINERLEI Haken visuell.
            item.button.showsCheckmark = connected &&
                (item.value == store.pencilProHoldAction)
        }
        pullToAddSwitch.isOn = store.pullToAddPageEnabled

        // V243 (#7): „Schnellaktionen anpassen“ und „Werkzeuge anpassen“
        // bleiben AUCH ohne gekoppelten Pencil voll sichtbar/bedienbar.
        stylusPaletteSectionLabel.alpha = 1.0
        stylusQuickActionsButton.alpha = 1.0
        stylusPaletteToolsButton.alpha = 1.0
        stylusPaletteDivider.alpha = 1.0
        stylusQuickActionsButton.isUserInteractionEnabled = true
        stylusPaletteToolsButton.isUserInteractionEnabled = true

        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdropView.frame = bounds

        let side = min(min(bounds.width - 56, bounds.height - 72), 620)
        let clampedSide = max(280, round(side))
        panel.frame = CGRect(
            x: round((bounds.width - clampedSide) * 0.5),
            y: round((bounds.height - clampedSide) * 0.5),
            width: clampedSide,
            height: clampedSide)
        panelClip.frame = panel.bounds
        panel.layer.shadowPath = UIBezierPath(roundedRect: panel.bounds, cornerRadius: 24).cgPath

        let headerH: CGFloat = 58
        headerBar.frame = CGRect(x: 0, y: 0, width: clampedSide, height: headerH)
        let btnSide: CGFloat = 38
        let atRoot = routeStack.count <= 1
        backButton.isHidden = atRoot
        backButton.alpha = atRoot ? 0 : 1
        backButton.frame = CGRect(x: 14, y: (headerH - btnSide) * 0.5, width: btnSide, height: btnSide)
        closeButton.frame = CGRect(x: clampedSide - 14 - btnSide, y: (headerH - btnSide) * 0.5, width: btnSide, height: btnSide)
        titleLabel.frame = CGRect(x: 64, y: 0, width: max(100, clampedSide - 128), height: headerH)
        headerDivider.frame = CGRect(x: 0, y: headerH - 0.6, width: clampedSide, height: 0.6)

        pageViewport.frame = CGRect(x: 0, y: headerH, width: clampedSide, height: max(1, clampedSide - headerH))
        // V227 (#1): Vor dem verzögerten Aufbau nur die Hülle layouten.
        guard isContentBuilt else { return }
        layoutAllPages(in: pageViewport.bounds)
    }

    private func layoutAllPages(in bounds: CGRect) {
        let w = bounds.width
        let h = bounds.height
        guard w > 1, h > 1 else { return }
        let pad: CGFloat = 20
        let listW = max(120, w - pad * 2)
        let rowH: CGFloat = 50
        // V184 (#4): Keep 50 pt row height, restore standard app-wide 58×34 pt PencilSwitch size.
        let switchRowH: CGFloat = 50
        let switchW: CGFloat = 58
        let switchH: CGFloat = 34

        for scroll in [rootScroll, languageScroll, helpScroll,
                       docEditScroll, toolbarScroll, lassoScroll,
                       stylusScroll, sensitivityScroll, hoverPreviewScroll, doubleTapScroll, squeezeScroll,
                       paletteQuickActionsScroll, paletteToolsScroll, stylusToolsScroll,
                       templatesManageScroll, handwritingScroll,
                       aiProviderScroll, aiProviderChoiceScroll, aiKeysScroll, aiPersonalityScroll]
                       + Array(docEditToolPages.values) {
            if scroll.transform == .identity {
                scroll.frame = bounds
            }
        }

        // V211 (#6): Papierkorb-Seite liegt flach im Viewport (eigener Raster-Scroll).
        if trashContentView.transform == .identity {
            trashContentView.frame = bounds
        }

        // Root
        rootDocEditButton.setRestingFrame(CGRect(x: pad, y: 20, width: listW, height: rowH))
        rootDivider1.frame = CGRect(x: pad, y: 20 + rowH - 0.5, width: listW, height: 0.6)
        rootStylusButton.setRestingFrame(CGRect(x: pad, y: 20 + rowH, width: listW, height: rowH))
        rootDividerTemplates.frame = CGRect(x: pad, y: 20 + rowH * 2 - 0.5, width: listW, height: 0.6)
        rootManageTemplatesButton.setRestingFrame(CGRect(x: pad, y: 20 + rowH * 2, width: listW, height: rowH))
        rootDividerCoverTemplates.isHidden = true
        rootManageCoverTemplatesButton.isHidden = true
        rootDivider2.frame = CGRect(x: pad, y: 20 + rowH * 3 - 0.5, width: listW, height: 0.6)
        rootLanguageButton.setRestingFrame(CGRect(x: pad, y: 20 + rowH * 3, width: listW, height: rowH))
        // V210 (#6): "Besondere Funktionen" ÜBER "Anderes"; "Papierkorb" in "Anderes"
        // ÜBER "Hilfe".
        specialSectionLabel.frame = CGRect(x: pad + 12, y: 20 + rowH * 4 + 22,
                                           width: max(40, listW - 24), height: 18)
        let ownHandY = specialSectionLabel.frame.maxY + 8
        ownHandwritingButton.setRestingFrame(CGRect(x: pad, y: ownHandY, width: listW, height: rowH))
        // V224 (#6b): Trennlinie zwischen „Eigene Handschrift" und „KI-Anbieter".
        aiHandwritingDivider.frame = CGRect(x: pad, y: ownHandY + rowH - 0.5, width: listW, height: 0.6)
        // V223 (#8f): „KI-Anbieter" DIREKT unter „Eigene Handschrift" (Gruppen-Unterkante).
        aiProviderButton.setRestingFrame(CGRect(x: pad, y: ownHandY + rowH, width: listW, height: rowH))
        rootOtherSectionLabel.frame = CGRect(x: pad + 12, y: ownHandY + rowH * 2 + 22,
                                             width: max(40, listW - 24), height: 18)
        let trashY = rootOtherSectionLabel.frame.maxY + 8
        trashButton.setRestingFrame(CGRect(x: pad, y: trashY, width: listW, height: rowH))
        // V211 (#6): „zwischen Papierkorb und Hilfe ist keine Trennlinie" — jetzt da.
        rootDividerTrash.frame = CGRect(x: pad, y: trashY + rowH - 0.5, width: listW, height: 0.6)
        let helpY = trashY + rowH
        rootHelpButton.setRestingFrame(CGRect(x: pad, y: helpY, width: listW, height: rowH))
        rootScroll.contentSize = CGSize(width: w, height: max(h + 1, helpY + rowH + 24))

        // V235 (#3g): Beschreibung + Hinzufügen + Zähler + Handschriften-Liste
        // (statt des früheren leeren Untermenüs).
        let hwDescH = ceil(handwritingDescriptionLabel.sizeThatFits(
            CGSize(width: listW - 32, height: 300)).height)
        handwritingDescriptionLabel.frame = CGRect(x: pad + 16, y: 24,
                                                   width: listW - 32, height: hwDescH)
        addHandwritingButton.frame = CGRect(x: pad + 16, y: handwritingDescriptionLabel.frame.maxY + 16,
                                            width: listW - 32, height: 50)
        handwritingCountLabel.frame = CGRect(x: pad + 16, y: addHandwritingButton.frame.maxY + 18,
                                             width: listW - 32, height: 18)
        var hwY = handwritingCountLabel.frame.maxY + 10
        if !handwritingEmptyLabel.isHidden {
            handwritingEmptyLabel.setRestingFrame(CGRect(x: pad, y: hwY, width: listW, height: rowH))
            hwY += rowH
        }
        for (idx, row) in handwritingRows.enumerated() {
            if dragCategory != .handwriting {
                row.setRestingFrame(CGRect(x: pad, y: hwY, width: listW, height: rowH))
            }
            if handwritingDividers.indices.contains(idx) {
                handwritingDividers[idx].frame = CGRect(x: pad, y: hwY + rowH - 0.5, width: listW, height: 0.6)
            }
            hwY += rowH
        }
        handwritingScroll.contentSize = CGSize(width: w, height: max(h + 1, hwY + 24))

        // V223 (#8f) / V227 (#7): KI-Anbieter-Seiten. „Anbieter" ist eine eigene
        // Option (Abstand 10 pt); darunter die verbundene Gruppe
        // [API-Keys | Personalität] mit Trennlinie (nur bei Groq).
        aiProviderRowButton.setRestingFrame(CGRect(x: pad, y: 20, width: listW, height: rowH))
        let aiGroupY: CGFloat = 20 + rowH + 10
        aiProviderKeysRowButton.setRestingFrame(CGRect(x: pad, y: aiGroupY, width: listW, height: rowH))
        aiProviderKeysDivider.frame = CGRect(x: pad, y: aiGroupY + rowH - 0.5, width: listW, height: 0.6)
        aiProviderPersonalityRowButton.setRestingFrame(
            CGRect(x: pad, y: aiGroupY + rowH, width: listW, height: rowH))
        aiProviderPersonalityDivider.frame = aiProviderKeysDivider.frame
        let aiIsGroq = !aiProviderKeysRowButton.isHidden
        // V225 (#5c): „Beschreibung zu tief" — bei „Keiner" rückt die Beschreibung
        // direkt unter die Anbieter-Option nach oben.
        aiProviderEmptyLabel.frame = CGRect(x: pad + 16, y: 20 + rowH + 12,
                                            width: listW - 32, height: 72)
        aiProviderScroll.contentSize = CGSize(
            width: w,
            height: max(h + 1, aiIsGroq
                ? aiGroupY + rowH * 2 + 24
                : 20 + rowH + 12 + 72 + 24))
        aiProviderNoneButton.setRestingFrame(CGRect(x: pad, y: 20, width: listW, height: rowH))
        aiProviderGroqButton.setRestingFrame(CGRect(x: pad, y: 20 + rowH, width: listW, height: rowH))
        // V225 (#5a): Haarlinie zwischen „Keiner" und "Groq".
        aiProviderChoiceDivider.frame = CGRect(x: pad, y: 20 + rowH - 0.5, width: listW, height: 0.6)
        aiProviderChoiceScroll.contentSize = CGSize(width: w,
                                                    height: max(h + 1, 20 + rowH * 2 + 24))
        let tutH = ceil(aiKeysTutorialLabel.sizeThatFits(
            CGSize(width: listW - 32, height: 400)).height)
        aiKeysTutorialLabel.frame = CGRect(x: pad + 16, y: 22, width: listW - 32, height: tutH)
        // V225 (#5c): „Beschreibung zu tief" — die Beschreibung (Count-Label) wandert
        // DIREKT unter die FAQ nach oben (lag vorher unter dem Add-Key-Button).
        let cntH = ceil(aiKeysCountLabel.sizeThatFits(
            CGSize(width: listW - 32, height: 120)).height)
        aiKeysCountLabel.frame = CGRect(x: pad + 16, y: aiKeysTutorialLabel.frame.maxY + 16,
                                        width: listW - 32, height: max(18, cntH))
        // V224 (#6d) / V226 (#6f): Key-Namen-Liste (Klick = Lösch-Bestätigung) —
        // „viel zu klein … breiter und größer, so groß wie die API-Key-Option und
        // wie die Alle-Keys-löschen-Option" (x=pad, Breite listW, Höhe rowH) mit
        // Titel „Hinzugefügte Keys" darüber + Empty-State „Noch keine Keys
        // hinzugefügt" + Limits-Hinweis.
        aiKeyListTitleLabel.frame = CGRect(x: pad + 16, y: aiKeysCountLabel.frame.maxY + 14,
                                           width: listW - 32, height: 20)
        var keyListY = aiKeyListTitleLabel.frame.maxY + 8
        // V227 (#7): Key-Zeilen als verbundene Gruppe (kein Abstand, Haarlinien
        // dazwischen); Empty-State als nicht anklickbare Optionszeile.
        // Während der Add/Delete-Animation bleiben die Frames handgesteuert.
        if aiKeyListRows.isEmpty {
            if !isAIKeyListAnimating {
                for divider in aiKeyListDividers { divider.isHidden = true }
                aiKeyListEmptyLabel.isHidden = false
                aiKeyListEmptyLabel.setRestingFrame(
                    CGRect(x: pad, y: keyListY, width: listW, height: rowH))
            }
            keyListY += rowH
        } else {
            if !isAIKeyListAnimating {
                aiKeyListEmptyLabel.isHidden = true
                for (idx, row) in aiKeyListRows.enumerated() {
                    row.setRestingFrame(CGRect(x: pad, y: keyListY, width: listW, height: rowH))
                    // V238 (#13): Löschen-Knopf über dem roten Minus (Zeilen-Koordinaten).
                    if let minus = row.viewWithTag(991) as? UIButton {
                        minus.frame = CGRect(x: 6, y: (rowH - 36) / 2, width: 38, height: 36)
                    }
                    if idx < aiKeyListDividers.count {
                        let divider = aiKeyListDividers[idx]
                        divider.isHidden = idx >= aiKeyListRows.count - 1
                        divider.frame = CGRect(x: pad, y: keyListY + rowH - 0.3,
                                               width: listW, height: 0.6)
                    }
                    keyListY += rowH
                }
            } else {
                keyListY += rowH * CGFloat(aiKeyListRows.count)
            }
        }
        // V225 (#5f): verbundene Gruppe [API-Key hinzufügen | Alle Keys löschen] UNTEN.
        let grpY = keyListY + 12
        if !isAIKeyListAnimating {
            aiAddKeyButton.setRestingFrame(CGRect(x: pad, y: grpY, width: listW, height: rowH))
            aiAddDeleteDivider.frame = CGRect(x: pad, y: grpY + rowH - 0.5, width: listW, height: 0.6)
            let delY = grpY + rowH
            aiDeleteAllKeysButton.setRestingFrame(CGRect(x: pad, y: delY, width: listW, height: rowH))
        }
        let delY = grpY + rowH
        // V224 (#6e): die „Zurücksetzen"-Zeile entfällt.
        aiKeysScroll.contentSize = CGSize(width: w,
                                          height: max(h + 1, delY + rowH + 24))
        // V227 (#7): Persönlichkeits-Seite — große Textbox + Reset-Knopf.
        // V229 (#4): System-Prompt-Label über der Textbox; „Zurücksetzen" und
        // „Alle Chatverläufe löschen" als VOLLBREITE rote Optionen darunter.
        let personalityTextH: CGFloat = 250
        aiSystemPromptLabel.frame = CGRect(x: pad + 2, y: 20, width: listW - 4, height: 18)
        aiPersonalityTextView.frame = CGRect(x: pad, y: 44, width: listW, height: personalityTextH)
        aiPersonalityResetButton.setRestingFrame(
            CGRect(x: pad, y: 44 + personalityTextH + 12, width: listW, height: 42))
        aiDeleteAllChatsButton.setRestingFrame(
            CGRect(x: pad, y: 44 + personalityTextH + 12 + 42 + 10, width: listW, height: 42))
        aiPersonalityScroll.contentSize = CGSize(
            width: w, height: max(h + 1, 44 + personalityTextH + 12 + 42 + 10 + 42 + 24))

        // Sprache
        languageGermanButton.setRestingFrame(CGRect(x: pad, y: 20, width: listW, height: rowH))
        languageScroll.contentSize = CGSize(width: w, height: max(h + 1, 20 + rowH + 24))

        // V200 (#9): "Vorlagen verwalten" sub-menu (Papier / Umschlag).
        templatesPaperButton.setRestingFrame(CGRect(x: pad, y: 20, width: listW, height: rowH))
        templatesCoverDivider.frame = CGRect(x: pad, y: 20 + rowH - 0.5, width: listW, height: 0.6)
        templatesCoverButton.setRestingFrame(CGRect(x: pad, y: 20 + rowH, width: listW, height: rowH))
        templatesManageScroll.contentSize = CGSize(width: w, height: max(h + 1, 20 + rowH * 2 + 24))

        // Hilfe
        helpResetButton.setRestingFrame(CGRect(x: pad, y: 20, width: listW, height: rowH))
        helpScroll.contentSize = CGSize(width: w, height: max(h + 1, 20 + rowH + 24))

        // Dokumentbearbeitung
        toolbarRowButton.setRestingFrame(CGRect(x: pad, y: 20, width: listW, height: rowH))
        docEditToolbarDivider.frame = CGRect(x: pad, y: 20 + rowH - 0.5, width: listW, height: 0.6)
        pullToAddCard.frame = CGRect(x: pad, y: 20 + rowH, width: listW, height: switchRowH)
        let pullTextW = max(80, listW - 18 - switchW - 14 - 16)
        pullToAddTitle.frame = CGRect(x: 17, y: 0, width: pullTextW, height: switchRowH)
        pullToAddSwitch.frame = CGRect(x: listW - 16 - switchW,
                                       y: round((switchRowH - switchH) * 0.5),
                                       width: switchW, height: switchH)
        toolsSectionLabel.frame = CGRect(x: pad + 12, y: pullToAddCard.frame.maxY + 22, width: max(40, listW - 24), height: 18)
        let lassoY = toolsSectionLabel.frame.maxY + 8
        lassoRowButton.setRestingFrame(CGRect(x: pad, y: lassoY, width: listW, height: rowH))
        docEditLassoDivider.frame = CGRect(x: pad, y: lassoY + rowH - 0.5, width: listW, height: 0.6) // V240 (#2)
        // V235 (#3i): Alle übrigen Werkzeuge/Zubehör als Einträge unter „Lasso“.
        var toolY = lassoY + rowH
        for (idx, btn) in docEditToolRows.enumerated() {
            btn.setRestingFrame(CGRect(x: pad, y: toolY, width: listW, height: rowH))
            if docEditToolDividers.indices.contains(idx) {
                docEditToolDividers[idx].frame = CGRect(x: pad, y: toolY + rowH - 0.5, width: listW, height: 0.6)
            }
            toolY += rowH
        }
        docEditScroll.contentSize = CGSize(width: w, height: max(h + 1, toolY + 24))

        // Werkzeugleiste
        var ty: CGFloat = 18
        let hdrH = ceil(toolbarHeaderLabel.sizeThatFits(CGSize(width: listW - 8, height: 100)).height)
        toolbarHeaderLabel.frame = CGRect(x: pad + 4, y: ty, width: listW - 8, height: hdrH)
        ty = toolbarHeaderLabel.frame.maxY + 18

        toolbarMandatoryLabel.frame = CGRect(x: pad + 12, y: ty, width: listW - 24, height: 16)
        ty += 22
        if let mandatory = toolbarMandatoryRow {
            mandatory.frame = CGRect(x: pad, y: ty, width: listW, height: rowH)
            ty += rowH
        }
        ty += 20

        toolbarToolsLabel.frame = CGRect(x: pad + 12, y: ty, width: listW - 24, height: 16)
        ty += 22
        for item in toolbarToolRows {
            if dragCategory != .normalTools {
                item.view.setRestingFrame(CGRect(x: pad, y: ty, width: listW, height: rowH))
            }
            item.divider?.frame = CGRect(x: pad, y: ty - 0.5, width: listW, height: 0.6)
            ty += rowH
        }
        ty += 20

        toolbarAccessoriesLabel.frame = CGRect(x: pad + 12, y: ty, width: listW - 24, height: 16)
        ty += 22
        if toolbarAccessoryRows.isEmpty {
            toolbarEmptyAccessoriesLabel.frame = CGRect(x: pad, y: ty, width: listW, height: rowH)
            ty += rowH
        } else {
            for item in toolbarAccessoryRows {
                if dragCategory != .accessories {
                    item.view.setRestingFrame(CGRect(x: pad, y: ty, width: listW, height: rowH))
                }
                item.divider?.frame = CGRect(x: pad, y: ty - 0.5, width: listW, height: 0.6)
                ty += rowH
            }
        }
        ty += 20

        toolbarRestoreLabel.frame = CGRect(x: pad + 12, y: ty, width: listW - 24, height: 16)
        ty += 22
        if toolbarRestoreRows.isEmpty {
            toolbarAllAddedLabel.frame = CGRect(x: pad, y: ty, width: listW, height: rowH)
            ty += rowH
        } else {
            for item in toolbarRestoreRows {
                item.view.setRestingFrame(CGRect(x: pad, y: ty, width: listW, height: rowH))
                item.divider?.frame = CGRect(x: pad, y: ty - 0.5, width: listW, height: 0.6)
                ty += rowH
            }
        }
        ty += 22

        toolbarResetButton.setRestingFrame(CGRect(x: pad, y: ty, width: listW, height: rowH))
        ty = toolbarResetButton.frame.maxY + 24
        toolbarScroll.contentSize = CGSize(width: w, height: max(h + 1, ty))

        // Lasso
        let textMaxW = max(80, listW - 18 - switchW - 14 - 16)
        let textH = ceil(lassoRotationTitle.sizeThatFits(CGSize(width: textMaxW, height: 220)).height)
        let cardH = max(switchRowH, textH + 18)
        lassoCardContainer.frame = CGRect(x: pad, y: 20, width: listW, height: cardH)
        lassoRotationTitle.frame = CGRect(x: 18, y: round((cardH - textH) * 0.5), width: textMaxW, height: textH)
        lassoRotationSwitch.frame = CGRect(x: listW - 16 - switchW,
                                           y: round((cardH - switchH) * 0.5),
                                           width: switchW, height: switchH)
        // V235 (#3h): „Animierte Umrandung“-Karte unter der Drehungs-Karte.
        let animTextH = ceil(lassoAnimatedTitle.sizeThatFits(CGSize(width: textMaxW, height: 100)).height)
        let animCardH = max(switchRowH, animTextH + 18)
        // V238 (#5): Drehungs-Fußzeile zwischen den Karten — „Animierte
        // Umrandung" (mit eigener Pencil-Pro-Fußzeile darunter) rückt nach unten.
        let rotFooterH = ceil(lassoRotationFooterLabel.sizeThatFits(
            CGSize(width: max(80, listW - 24), height: 200)).height)
        lassoRotationFooterLabel.frame = CGRect(x: pad + 12, y: lassoCardContainer.frame.maxY + 10,
                                                width: max(80, listW - 24), height: rotFooterH)
        let animY = lassoRotationFooterLabel.frame.maxY + 14
        lassoAnimatedCard.frame = CGRect(x: pad, y: animY, width: listW, height: animCardH)
        lassoAnimatedTitle.frame = CGRect(x: 18, y: round((animCardH - animTextH) * 0.5),
                                          width: textMaxW, height: animTextH)
        lassoAnimatedSwitch.frame = CGRect(x: listW - 16 - switchW,
                                           y: round((animCardH - switchH) * 0.5),
                                           width: switchW, height: switchH)
        let footerH = ceil(lassoFooterLabel.sizeThatFits(CGSize(width: max(80, listW - 24), height: 200)).height)
        lassoFooterLabel.frame = CGRect(x: pad + 12, y: animY + animCardH + 10,
                                        width: max(80, listW - 24), height: footerH)
        lassoScroll.contentSize = CGSize(width: w, height: max(h + 1, lassoFooterLabel.frame.maxY + 24))

        // Eingabestift
        var sy: CGFloat = 20
        let headerMaxW = max(80, listW - 24)
        func headerHeight(_ lbl: UILabel) -> CGFloat {
            max(16, ceil(lbl.sizeThatFits(CGSize(width: headerMaxW, height: 120)).height))
        }

        // Top: Apple Pencil status + description / disconnect button (combined card)
        stylusStatusButton.setRestingFrame(CGRect(x: pad, y: sy, width: listW, height: rowH))
        if !stylusDisconnectButton.isHidden {
            stylusStatusDivider.frame = CGRect(x: pad, y: stylusStatusButton.frame.maxY - 0.5,
                                               width: listW, height: 0.6)
            stylusDisconnectButton.setRestingFrame(CGRect(x: pad, y: stylusStatusButton.frame.maxY, width: listW, height: rowH))
            sy = stylusDisconnectButton.frame.maxY + 22
        } else {
            stylusStatusDivider.frame = .zero
            let stylusFooterH = ceil(stylusFooterLabel.sizeThatFits(CGSize(width: headerMaxW, height: 200)).height)
            stylusFooterLabel.frame = CGRect(x: pad + 12, y: stylusStatusButton.frame.maxY + 10, width: headerMaxW, height: stylusFooterH)
            sy = stylusFooterLabel.frame.maxY + 22
        }

        // Section 1: Für alle Eingabestifte -> Empfindlichkeit
        let gHdrH = headerHeight(stylusGeneralSectionLabel)
        stylusGeneralSectionLabel.frame = CGRect(x: pad + 12, y: sy, width: headerMaxW, height: gHdrH)
        sy += gHdrH + 8
        stylusSensitivityButton.setRestingFrame(CGRect(x: pad, y: sy, width: listW, height: rowH))
        sy += rowH + 22

        // Section 2: Apple Pencil USB-C, 2 & Pro -> "Strichvorschau beim Hovern" opens the
        // V199 (#7f) structured sub-menu (SICHTBARKEIT / VERZÖGERUNG / DARSTELLUNG).
        let hHdrH = headerHeight(stylusHoverSectionLabel)
        let hSecH = hHdrH + 8 + rowH
        stylusHoverSectionContainer.frame = CGRect(x: pad, y: sy, width: listW, height: hSecH)
        stylusHoverSectionLabel.frame = CGRect(x: 12, y: 0, width: headerMaxW, height: hHdrH)
        stylusHoverPreviewButton.setRestingFrame(CGRect(x: 0, y: hHdrH + 8, width: listW, height: rowH))
        sy += hSecH + 22

        // Section 3: Apple Pencil 2 & Pro -> Doppeltippen
        let dtHdrH = headerHeight(stylusDoubleTapSectionLabel)
        let dtSecH = dtHdrH + 8 + rowH
        stylusDoubleTapSectionContainer.frame = CGRect(x: pad, y: sy, width: listW, height: dtSecH)
        stylusDoubleTapSectionLabel.frame = CGRect(x: 12, y: 0, width: headerMaxW, height: dtHdrH)
        stylusDoubleTapButton.setRestingFrame(CGRect(x: 0, y: dtHdrH + 8, width: listW, height: rowH))
        sy += dtSecH + 22

        // Section 4: Apple Pencil Pro -> Zusammendrücken des Stifts + Schatten + Karten (eine Karte)
        let pHdrH = headerHeight(stylusProSectionLabel)
        let shadowCardH: CGFloat = switchRowH
        let hapticsCardH: CGFloat = switchRowH
        let rotTextMaxW = max(80, listW - 18 - switchW - 28)
        let rotTextH = ceil(stylusSqueezeRotationTitle.sizeThatFits(CGSize(width: rotTextMaxW, height: 220)).height)
        let rotCardH = max(switchRowH, rotTextH + 18)
        let pSecH = pHdrH + 8 + rowH + shadowCardH + hapticsCardH + rotCardH
        stylusProSectionContainer.frame = CGRect(x: pad, y: sy, width: listW, height: pSecH)
        stylusProSectionLabel.frame = CGRect(x: 12, y: 0, width: headerMaxW, height: pHdrH)
        var pRowY = pHdrH + 8
        stylusSqueezeButton.setRestingFrame(CGRect(x: 0, y: pRowY, width: listW, height: rowH))
        pRowY += rowH
        stylusProDivider1.frame = CGRect(x: 0, y: pRowY - 0.5, width: listW, height: 0.6)
        stylusShadowCard.frame = CGRect(x: 0, y: pRowY, width: listW, height: shadowCardH)
        let shadowTextMaxW = max(80, listW - 17 - switchW - 28)
        stylusShadowTitle.frame = CGRect(x: 17, y: 0, width: shadowTextMaxW, height: shadowCardH)
        stylusShadowSwitch.frame = CGRect(x: listW - 14 - switchW, y: round((shadowCardH - switchH) * 0.5), width: switchW, height: switchH)
        pRowY += shadowCardH
        stylusProDivider2.frame = CGRect(x: 0, y: pRowY - 0.5, width: listW, height: 0.6)
        stylusHapticsCard.frame = CGRect(x: 0, y: pRowY, width: listW, height: hapticsCardH)
        let hapticsTextMaxW = max(80, listW - 17 - switchW - 28)
        let hapticsTextH = ceil(stylusHapticsTitle.sizeThatFits(CGSize(width: hapticsTextMaxW, height: 40)).height)
        stylusHapticsTitle.frame = CGRect(x: 17, y: round((hapticsCardH - hapticsTextH) * 0.5), width: hapticsTextMaxW, height: hapticsTextH)
        stylusHapticsSwitch.frame = CGRect(x: listW - 14 - switchW, y: round((hapticsCardH - switchH) * 0.5), width: switchW, height: switchH)
        pRowY += hapticsCardH
        stylusProDivider3.frame = CGRect(x: 0, y: pRowY - 0.5, width: listW, height: 0.6)
        stylusSqueezeRotationCard.frame = CGRect(x: 0, y: pRowY, width: listW, height: rotCardH)
        stylusSqueezeRotationTitle.frame = CGRect(x: 18, y: round((rotCardH - rotTextH) * 0.5), width: rotTextMaxW, height: rotTextH)
        stylusSqueezeRotationSwitch.frame = CGRect(x: listW - 16 - switchW, y: round((rotCardH - switchH) * 0.5), width: switchW, height: switchH)
        sy += pSecH + 22

        // Section 5: Werkzeugpalette (2 subpage rows)
        let palHdrH = headerHeight(stylusPaletteSectionLabel)
        stylusPaletteSectionLabel.frame = CGRect(x: pad + 12, y: sy, width: headerMaxW, height: palHdrH)
        sy += palHdrH + 8
        stylusQuickActionsButton.setRestingFrame(CGRect(x: pad, y: sy, width: listW, height: rowH))
        stylusPaletteDivider.frame = CGRect(x: pad, y: sy + rowH - 0.5, width: listW, height: 0.6)
        stylusPaletteToolsButton.setRestingFrame(CGRect(x: pad, y: sy + rowH, width: listW, height: rowH))
        sy += rowH * 2 + 24
        stylusScroll.contentSize = CGSize(width: w, height: max(h + 1, sy))

        // Empfindlichkeit Subpage
        var sensY: CGFloat = 20
        for item in sensitivityButtons {
            item.button.setRestingFrame(CGRect(x: pad, y: sensY, width: listW, height: rowH))
            item.divider?.frame = CGRect(x: pad, y: sensY - 0.5, width: listW, height: 0.6)
            sensY += rowH
        }
        sensitivityScroll.contentSize = CGSize(width: w, height: max(h + 1, sensY + 24))

        // V199 (#7f): "Strichvorschau beim Hovern" sub-menu — THREE categories.
        var hvY: CGFloat = 20
        func hvHeader(_ label: UILabel) {
            let hh = headerHeight(label)
            label.frame = CGRect(x: pad + 12, y: hvY, width: headerMaxW, height: hh)
            hvY += hh + 8
        }
        // V200 (#9): the master switch card leads directly (no "SICHTBARKEIT" header).
        stylusHoverPreviewCard.frame = CGRect(x: pad, y: hvY, width: listW, height: switchRowH)
        let hoverTextW = max(80, listW - 17 - switchW - 28)
        stylusHoverPreviewLabel.frame = CGRect(x: 17, y: 0, width: hoverTextW, height: switchRowH)
        stylusHoverPreviewSwitch.frame = CGRect(x: listW - 14 - switchW,
                                                y: round((switchRowH - switchH) * 0.5),
                                                width: switchW, height: switchH)
        hvY += switchRowH + 22

        hvHeader(hoverDelayCategoryLabel)
        // V200 (#9): value TOP LEFT (V199 had it centered below), no duplicate title row.
        let hoverDelayBlockH: CGFloat = 92
        stylusHoverDelayCard.frame = CGRect(x: pad, y: hvY, width: listW, height: hoverDelayBlockH)
        stylusHoverDelayGroup.frame = CGRect(x: 0, y: 0, width: listW, height: hoverDelayBlockH)
        stylusHoverDelayValueLabel.frame = CGRect(x: 17, y: 8, width: listW - 34, height: 18)
        stylusHoverDelayValueLabel.textAlignment = .left
        stylusHoverDelaySlider.frame = CGRect(x: 17, y: 30, width: listW - 34, height: 32)
        stylusHoverDelayTicks.frame = CGRect(x: 17, y: 60, width: listW - 34, height: 9)
        hvY += hoverDelayBlockH + 22

        hvHeader(hoverLookCategoryLabel)
        stylusHoverLookCard.frame = CGRect(x: pad, y: hvY, width: listW, height: switchRowH)
        stylusHoverTranslucentGroup.frame = CGRect(x: 0, y: 0, width: listW, height: switchRowH)
        stylusHoverTranslucentLabel.frame = CGRect(x: 17, y: 0, width: hoverTextW, height: switchRowH)
        stylusHoverTranslucentSwitch.frame = CGRect(x: listW - 14 - switchW,
                                                    y: round((switchRowH - switchH) * 0.5),
                                                    width: switchW, height: switchH)
        hvY += switchRowH + 18
        let hintH = ceil(hoverPencilHintLabel.sizeThatFits(CGSize(width: listW - 16, height: 120)).height)
        hoverPencilHintLabel.frame = CGRect(x: pad + 8, y: hvY, width: listW - 16, height: hintH)
        hvY += hintH
        hoverPreviewScroll.contentSize = CGSize(width: w, height: hvY + 24)

        // Doppeltippen & Zusammendrücken Subpages
        let actionRowH: CGFloat = w < 440 ? 60 : rowH
        var dtY: CGFloat = 20
        for item in doubleTapButtons {
            item.button.setRestingFrame(CGRect(x: pad, y: dtY, width: listW, height: actionRowH))
            item.divider?.frame = CGRect(x: pad, y: dtY - 0.5, width: listW, height: 0.6)
            dtY += actionRowH
        }
        doubleTapScroll.contentSize = CGSize(width: w, height: max(h + 1, dtY + 24))

        var sqY: CGFloat = 20
        let sqCatH: CGFloat = 24
        squeezeOnceCategoryLabel.frame = CGRect(x: pad + 12, y: sqY, width: listW - 24, height: sqCatH)
        sqY += sqCatH + 8
        for item in squeezeButtons {
            item.button.setRestingFrame(CGRect(x: pad, y: sqY, width: listW, height: actionRowH))
            item.divider?.frame = CGRect(x: pad, y: sqY - 0.5, width: listW, height: 0.6)
            sqY += actionRowH
        }
        sqY += 20
        squeezeHoldCategoryLabel.frame = CGRect(x: pad + 12, y: sqY, width: listW - 24, height: sqCatH)
        sqY += sqCatH + 8
        for item in squeezeHoldButtons {
            item.button.setRestingFrame(CGRect(x: pad, y: sqY, width: listW, height: actionRowH))
            item.divider?.frame = CGRect(x: pad, y: sqY - 0.5, width: listW, height: 0.6)
            sqY += actionRowH
        }
        sqY += 18
        let sqHintH = ceil(squeezePencilHintLabel.sizeThatFits(CGSize(width: listW - 16, height: 120)).height)
        squeezePencilHintLabel.frame = CGRect(x: pad + 8, y: sqY, width: listW - 16, height: sqHintH)
        sqY += sqHintH
        squeezeScroll.contentSize = CGSize(width: w, height: max(h + 1, sqY + 24))

        // Werkzeugpalette „Werkzeuge anpassen“ page
        var qy: CGFloat = 18
        let sqHdrH = ceil(squeezeHeaderLabel.sizeThatFits(CGSize(width: listW - 8, height: 120)).height)
        squeezeHeaderLabel.frame = CGRect(x: pad + 4, y: qy, width: listW - 8, height: sqHdrH)
        qy = squeezeHeaderLabel.frame.maxY + 18

        squeezeListLabel.frame = CGRect(x: pad + 12, y: qy, width: listW - 24, height: 16)
        qy += 22
        for item in squeezeToolRows {
            if dragCategory != .squeezeTools {
                item.view.setRestingFrame(CGRect(x: pad, y: qy, width: listW, height: rowH))
            }
            item.divider?.frame = CGRect(x: pad, y: qy - 0.5, width: listW, height: 0.6)
            qy += rowH
        }
        qy += 20

        squeezeRestoreLabel.frame = CGRect(x: pad + 12, y: qy, width: listW - 24, height: 16)
        qy += 22
        if squeezeRestoreRows.isEmpty {
            squeezeAllAddedLabel.frame = CGRect(x: pad, y: qy, width: listW, height: rowH)
            qy += rowH
        } else {
            for item in squeezeRestoreRows {
                item.view.setRestingFrame(CGRect(x: pad, y: qy, width: listW, height: rowH))
                item.divider?.frame = CGRect(x: pad, y: qy - 0.5, width: listW, height: 0.6)
                qy += rowH
            }
        }
        qy += 22

        squeezeResetButton.setRestingFrame(CGRect(x: pad, y: qy, width: listW, height: rowH))
        qy = squeezeResetButton.frame.maxY + 24
        paletteToolsScroll.contentSize = CGSize(width: w, height: max(h + 1, qy))

        paletteQuickActionsScroll.contentSize = CGSize(width: w, height: h + 1)

        // Stiftwerkzeuge „Stifte“ Verwalten page (V182 #9)
        qy = 18
        let penHdrH = ceil(stylusToolsHeaderLabel.sizeThatFits(CGSize(width: listW - 8, height: 100)).height)
        stylusToolsHeaderLabel.frame = CGRect(x: pad + 4, y: qy, width: listW - 8, height: penHdrH)
        qy = stylusToolsHeaderLabel.frame.maxY + 18

        stylusToolsListLabel.frame = CGRect(x: pad + 12, y: qy, width: listW - 24, height: 16)
        qy += 22
        for item in stylusToolRows {
            if dragCategory != .penTools {
                item.view.setRestingFrame(CGRect(x: pad, y: qy, width: listW, height: rowH))
            }
            item.divider?.frame = CGRect(x: pad, y: qy - 0.5, width: listW, height: 0.6)
            qy += rowH
        }
        qy += 20

        stylusToolsRestoreLabel.frame = CGRect(x: pad + 12, y: qy, width: listW - 24, height: 16)
        qy += 22
        if stylusToolRestoreRows.isEmpty {
            stylusToolsAllAddedLabel.frame = CGRect(x: pad, y: qy, width: listW, height: rowH)
            qy += rowH
        } else {
            for item in stylusToolRestoreRows {
                item.view.setRestingFrame(CGRect(x: pad, y: qy, width: listW, height: rowH))
                item.divider?.frame = CGRect(x: pad, y: qy - 0.5, width: listW, height: 0.6)
                qy += rowH
            }
        }
        qy += 22

        stylusToolsResetButton.setRestingFrame(CGRect(x: pad, y: qy, width: listW, height: rowH))
        qy = stylusToolsResetButton.frame.maxY + 24
        stylusToolsScroll.contentSize = CGSize(width: w, height: max(h + 1, qy))
    }

    private func navigate(to route: Route, forward: Bool) {
        guard let outgoing = currentPageView else { return }
        let incoming = view(for: route)
        guard outgoing !== incoming else { return }

        transitionEpoch &+= 1
        let epoch = transitionEpoch

        if forward {
            routeStack.append(route)
        }
        let atRoot = routeStack.count <= 1
        let w = max(1, pageViewport.bounds.width)
        let dir: CGFloat = forward ? 1 : -1

        incoming.transform = .identity
        incoming.frame = pageViewport.bounds
        incoming.alpha = 1
        if incoming.superview !== pageViewport {
            pageViewport.addSubview(incoming)
        }
        layoutAllPages(in: pageViewport.bounds)
        incoming.transform = CGAffineTransform(translationX: dir * w, y: 0)

        if !atRoot {
            backButton.isHidden = false
        }

        UIView.transition(with: titleLabel, duration: 0.24, options: [.transitionCrossDissolve, .allowUserInteraction]) {
            self.titleLabel.text = route.title
        }

        UIView.animate(withDuration: 0.34, delay: 0,
                       usingSpringWithDamping: 0.92, initialSpringVelocity: 0.12,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            outgoing.transform = CGAffineTransform(translationX: -dir * w, y: 0)
            outgoing.alpha = 1
            incoming.transform = .identity
            self.backButton.alpha = atRoot ? 0 : 1
        } completion: { _ in
            guard self.transitionEpoch == epoch else { return }
            outgoing.transform = .identity
            outgoing.alpha = 1
            outgoing.removeFromSuperview()
            self.backButton.isHidden = atRoot
        }
        currentPageView = incoming
    }

    /// V224 (#7): öffnet die Einstellungen direkt auf „KI-Anbieter" — genutzt vom
    /// KI-Chat, wenn ohne Anbieter/Key gesendet wird.
    func openAIProviderRoute() {
        // V227 (#1): Falls die Route vor dem verzögerten Aufbau aufgerufen wird,
        // Inhalt sofort (synchron) aufbauen — Navigation braucht die Seiten.
        buildContentIfNeeded()
        refreshAIProviderChrome()
        navigate(to: .aiProvider, forward: true)
    }

    func presentAnimated() {
        backdropView.alpha = 0
        panel.alpha = 0
        panel.transform = .identity
        // Shell einmal layouten, damit der erste Frame steht, DANACH den schweren
        // Aufbau im Hintergrund dieser Animation nachholen (V227 #1).
        layoutIfNeeded()
        scheduleDeferredContentBuild()
        UIView.animate(withDuration: 0.22, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
            self.backdropView.alpha = 1
            self.panel.alpha = 1
        }
    }

    func dismissAnimated(completion: @escaping () -> Void) {
        // V227 (#1): Ausstehender Aufbau wird verworfen (Overlay wird entfernt).
        contentBuildWork?.cancel()
        contentBuildWork = nil
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseIn]) {
            self.backdropView.alpha = 0
            self.panel.alpha = 0
        } completion: { _ in
            self.removeFromSuperview()
            completion()
        }
    }

    private func hostViewController() -> UIViewController? {
        var responder: UIResponder? = self
        while let r = responder {
            if let vc = r as? UIViewController { return vc }
            responder = r.next
        }
        return window?.rootViewController
    }

    @objc private func openDocumentEditing() {
        onInteraction?(rootDocEditButton, rootDocEditButton.wasPressedByPencil)
        navigate(to: .documentEditing, forward: true)
    }

    @objc private func openStylusPage() {
        onInteraction?(rootStylusButton, rootStylusButton.wasPressedByPencil)
        navigate(to: .stylus, forward: true)
    }

    @objc private func manageTemplatesTapped(_ sender: RoundedActionButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
        onManageTemplates?()
    }

    @objc private func manageCoverTemplatesTapped(_ sender: RoundedActionButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
        onManageCoverTemplates?()
    }

    @objc private func openLanguagePage() {
        onInteraction?(rootLanguageButton, rootLanguageButton.wasPressedByPencil)
        navigate(to: .language, forward: true)
    }

    @objc private func openHelpPage() {
        onInteraction?(rootHelpButton, rootHelpButton.wasPressedByPencil)
        navigate(to: .help, forward: true)
    }

    /// V210 (#6): leeres Untermenü "Eigene Handschrift".
    @objc private func openOwnHandwritingPage() {
        onInteraction?(ownHandwritingButton, ownHandwritingButton.wasPressedByPencil)
        rebuildHandwritingRows()
        navigate(to: .ownHandwriting, forward: true)
    }

    /// V211 (#6): „Papierkorb ins Einstellungen-Fenster integriert, KEIN eigenes Fenster
    /// — mit Rechts-nach-links-Rutschanimation" — normale Settings-Route.
    @objc private func openTrashWindow(_ sender: RoundedActionButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
        // V214 (#4c): „Papierkorb Zustände werden beim wieder rein gehen nicht
        // zurückgesetzt" — beim Wiedereintreten Auswahl/Inhalt zurücksetzen.
        trashContentView.resetState()
        navigate(to: .trash, forward: true)
    }

    /// V214 (#7): „Handschrift hinzufügen" → Apple-Eingabe „Benenne deine Handschrift:".
    /// Nach Bestätigen oder Abbrechen passiert vorerst nichts weiter (nur Schließen).
    @objc private func addHandwritingTapped(_ sender: UIControl) {
        HomePencilHaptics.tap(in: sender)
        let alert = UIAlertController(
            title: "Benenne deine Handschrift:",
            message: nil,
            preferredStyle: .alert)
        alert.addTextField { field in
            field.placeholder = "Name"
            field.autocapitalizationType = .sentences
        }
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        // V233 (#6): Bestätigen übergibt jetzt den eingegebenen Namen an den Host.
        alert.addAction(UIAlertAction(title: "Bestätigen", style: .default) { [weak self, weak alert] _ in
            self?.onAddHandwriting?(alert?.textFields?.first?.text ?? "")
        })
        var r: UIResponder? = self
        while let cur = r {
            if let vc = cur as? UIViewController {
                vc.present(alert, animated: true)
                return
            }
            r = cur.next
        }
    }

    @objc private func languageGermanTapped(_ sender: RoundedActionButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
    }

    // MARK: - V223 (#8f) KI-Anbieter (Groq/Keiner + verschlüsselte API-Keys)

    private func presentHostedAlert(_ alert: UIAlertController) {
        var r: UIResponder? = self
        while let cur = r {
            if let vc = cur as? UIViewController {
                vc.present(alert, animated: true)
                return
            }
            r = cur.next
        }
    }

    private func refreshAIProviderChrome() {
        let isGroq = AIProviderKeyStore.providerRaw == "groq"
        aiProviderRowButton.setDetailValue(isGroq ? "Groq" : "Keiner")
        // V227 (#7): „Anbieter" ist IMMER eine eigene Option (alle Ecken gerundet,
        // ohne Trennlinie nach unten). Die verbundene Gruppe
        // [API-Keys | Personalität] steht darunter und gibt es nur bei Groq;
        // bei „Keiner" ist das System deaktiviert.
        aiProviderKeysRowButton.isHidden = !isGroq
        aiProviderKeysDivider.isHidden = !isGroq
        aiProviderPersonalityRowButton.isHidden = !isGroq
        aiProviderPersonalityDivider.isHidden = !isGroq
        aiProviderRowButton.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner,
                                                   .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        aiProviderEmptyLabel.isHidden = isGroq
        aiProviderEmptyLabel.text = "Der KI-Assistent ist deaktiviert. Wähle unter „Anbieter“ „Groq“, um API-Keys zu hinterlegen."
        aiProviderNoneButton.showsCheckmark = !isGroq
        aiProviderGroqButton.showsCheckmark = isGroq
        let names = AIProviderKeyStore.keyNames()
        let count = names.count
        // V225 (#5e): „mehr KIs = mehr Nutzungs-Limit, verschlüsselt, nie wieder angezeigt".
        aiKeysCountLabel.text = count == 0
            ? "Noch keine Keys gespeichert. Mehr API-Keys bringen mehr Nutzungslimit. Die Keys werden verschlüsselt gespeichert und nie wieder angezeigt."
            : "\(count) von 10 Keys gespeichert. Mehr API-Keys bringen mehr Nutzungslimit. Die Keys werden verschlüsselt gespeichert und nie wieder angezeigt. Tippe auf das rote Minus, um einen Key zu löschen. Tippe auf einen Namen, um ihn umzubenennen."
        // V224 (#6d) / V225 (#6a): Key-Namen-Liste neu aufbauen (Klick = Lösch-Bestätigung)
        // — echte Optionen MIT Hintergrund wie alle anderen Options-Zeilen, rechts das
        // Erstelldatum des Keys.
        let creationDates = AIProviderKeyStore.keyCreationDates()
        let dateFmt = DateFormatter()
        dateFmt.locale = Locale(identifier: "de_DE")
        dateFmt.dateStyle = .medium
        dateFmt.timeStyle = .none
        // V227 (#7): Diff-basierter Umbau statt Komplett-Neuaufbau — hinzugefügte
        // Cases blenden ein, gelöschte blenden aus (kein Wegspringen mehr).
        // 2+ Zeilen bilden eine verbundene Gruppe mit Trennlinien.
        let hadRows = !aiKeyListRows.isEmpty
        let oldRows = aiKeyListRows
        var oldFramesByID: [ObjectIdentifier: CGRect] = [:]
        for row in oldRows {
            oldFramesByID[ObjectIdentifier(row)] = Self.restingRect(of: row)
        }
        let oldEmptyFrame = Self.restingRect(of: aiKeyListEmptyLabel)
        let oldGroupFrames: [ObjectIdentifier: CGRect] = [
            ObjectIdentifier(aiAddKeyButton): Self.restingRect(of: aiAddKeyButton),
            ObjectIdentifier(aiAddDeleteDivider): Self.restingRect(of: aiAddDeleteDivider),
            ObjectIdentifier(aiDeleteAllKeysButton): Self.restingRect(of: aiDeleteAllKeysButton)
        ]
        var poolsByName: [String: [RoundedActionButton]] = [:]
        for row in oldRows {
            poolsByName[row.accessibilityLabel ?? "", default: []].append(row)
        }
        var newRows: [RoundedActionButton] = []
        var addedRows: [RoundedActionButton] = []
        var reusedIDs: Set<ObjectIdentifier> = []
        for (idx, name) in names.enumerated() {
            let row: RoundedActionButton
            if var pool = poolsByName[name], !pool.isEmpty {
                row = pool.removeFirst()
                poolsByName[name] = pool
                reusedIDs.insert(ObjectIdentifier(row))
            } else {
                row = RoundedActionButton()
                row.addTarget(self, action: #selector(aiKeyRowTapped(_:)), for: .touchUpInside)
                // V238 (#13): Eigenständiger Löschen-Knopf über dem roten Minus
                // (Leading-Icon unten) — Klick auf den Rest der Zeile benennt um.
                let minus = UIButton(type: .system)
                minus.tag = 991
                minus.backgroundColor = .clear
                minus.accessibilityLabel = "Key löschen"
                minus.addTarget(self, action: #selector(aiKeyMinusTapped(_:)), for: .touchUpInside)
                row.addSubview(minus)
                aiKeysScroll.addSubview(row)
                addedRows.append(row)
            }
            row.restingColor = AppTheme.modeRest
            row.hoverSurfaceColor = AppTheme.pressed.withAlphaComponent(0.68)
            row.pressedSurfaceColor = AppTheme.pressed
            row.layer.borderWidth = 0
            row.setLabel(name, color: AppTheme.ink)
            // V238 (#13): Rotes Minus links neben dem Namen (der Löschen-Knopf
            // liegt exakt darüber; s. Layout in `layoutAllPages`).
            row.setLeadingIcon(UIImage(systemName: "minus.circle.fill"), tintColor: .systemRed)
            // V226 (#6f): „rechts soll nicht nur das Datum stehen, sondern auch
            // hinzugefügt am."
            if let created = creationDates[name] {
                row.setDetailValue("hinzugefügt am " + dateFmt.string(from: created))
            } else {
                row.setDetailValue(nil)
            }
            row.showsArrow = false
            row.usesFullPillCorners = true
            row.customCornerRadius = 22
            row.accessibilityLabel = name
            let mask: CACornerMask = names.count == 1
                ? [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
                : idx == 0
                    ? [.layerMinXMinYCorner, .layerMaxXMinYCorner]
                    : idx == names.count - 1
                        ? [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
                        : []
            row.layer.maskedCorners = mask
            newRows.append(row)
        }
        let removedRows = oldRows.filter { !reusedIDs.contains(ObjectIdentifier($0)) }
        while aiKeyListDividers.count < max(0, names.count - 1) {
            let divider = UIView()
            divider.backgroundColor = AppTheme.border
            divider.isUserInteractionEnabled = false
            aiKeysScroll.addSubview(divider)
            aiKeyListDividers.append(divider)
        }
        aiKeyListRows = newRows
        setNeedsLayout()
        layoutIfNeeded()

        let emptyTransition = hadRows != !newRows.isEmpty
        let canAnimate = window != nil && aiKeysScroll.bounds.width > 1
            && (!addedRows.isEmpty || !removedRows.isEmpty || emptyTransition)
        guard canAnimate else {
            isAIKeyListAnimating = false
            for row in newRows {
                row.transform = .identity
                row.alpha = 1
            }
            aiKeyListEmptyLabel.transform = .identity
            aiKeyListEmptyLabel.alpha = 1
            aiKeyListEmptyLabel.isHidden = !newRows.isEmpty
            for divider in aiKeyListDividers { divider.alpha = 1 }
            setNeedsLayout()
            return
        }

        aiKeyListTransitionEpoch &+= 1
        let epoch = aiKeyListTransitionEpoch
        isAIKeyListAnimating = true
        let finalFramesByID: [ObjectIdentifier: CGRect] = Dictionary(
            uniqueKeysWithValues: newRows.map { (ObjectIdentifier($0), Self.restingRect(of: $0)) })
        let finalGroupFrames: [ObjectIdentifier: CGRect] = [
            ObjectIdentifier(aiAddKeyButton): Self.restingRect(of: aiAddKeyButton),
            ObjectIdentifier(aiAddDeleteDivider): Self.restingRect(of: aiAddDeleteDivider),
            ObjectIdentifier(aiDeleteAllKeysButton): Self.restingRect(of: aiDeleteAllKeysButton)
        ]
        let finalEmptyFrame = Self.restingRect(of: aiKeyListEmptyLabel)

        UIView.performWithoutAnimation {
            for row in newRows {
                let id = ObjectIdentifier(row)
                if reusedIDs.contains(id), let old = oldFramesByID[id] {
                    Self.applyRestingRect(old, to: row)
                    row.alpha = 1
                    row.transform = .identity
                } else if let fin = finalFramesByID[id] {
                    Self.applyRestingRect(fin, to: row)
                    row.alpha = 0
                    row.transform = CGAffineTransform(scaleX: 0.82, y: 0.82)
                }
            }
            for row in removedRows {
                if row.superview !== aiKeysScroll {
                    aiKeysScroll.addSubview(row)
                }
                if let old = oldFramesByID[ObjectIdentifier(row)] {
                    Self.applyRestingRect(old, to: row)
                }
                row.alpha = 1
                row.transform = .identity
            }
            if let old = oldGroupFrames[ObjectIdentifier(aiAddKeyButton)] {
                Self.applyRestingRect(old, to: aiAddKeyButton)
            }
            if let old = oldGroupFrames[ObjectIdentifier(aiAddDeleteDivider)] {
                aiAddDeleteDivider.frame = old
            }
            if let old = oldGroupFrames[ObjectIdentifier(aiDeleteAllKeysButton)] {
                Self.applyRestingRect(old, to: aiDeleteAllKeysButton)
            }
            if !hadRows && !newRows.isEmpty {
                aiKeyListEmptyLabel.isHidden = false
                Self.applyRestingRect(oldEmptyFrame, to: aiKeyListEmptyLabel)
                aiKeyListEmptyLabel.alpha = 1
                aiKeyListEmptyLabel.transform = .identity
            } else if hadRows && newRows.isEmpty {
                aiKeyListEmptyLabel.isHidden = false
                Self.applyRestingRect(finalEmptyFrame, to: aiKeyListEmptyLabel)
                aiKeyListEmptyLabel.alpha = 0
                aiKeyListEmptyLabel.transform = CGAffineTransform(scaleX: 0.9, y: 0.9)
            } else {
                aiKeyListEmptyLabel.isHidden = true
            }
            for divider in aiKeyListDividers { divider.alpha = 0 }
        }

        UIView.animate(withDuration: 0.28, delay: 0,
                       usingSpringWithDamping: 0.88, initialSpringVelocity: 0.25,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            for row in newRows {
                if let fin = finalFramesByID[ObjectIdentifier(row)] {
                    Self.applyRestingRect(fin, to: row)
                }
                row.alpha = 1
                row.transform = .identity
            }
            for row in removedRows {
                row.alpha = 0
                row.transform = CGAffineTransform(scaleX: 0.78, y: 0.78)
            }
            if let fin = finalGroupFrames[ObjectIdentifier(self.aiAddKeyButton)] {
                Self.applyRestingRect(fin, to: self.aiAddKeyButton)
            }
            if let fin = finalGroupFrames[ObjectIdentifier(self.aiAddDeleteDivider)] {
                self.aiAddDeleteDivider.frame = fin
            }
            if let fin = finalGroupFrames[ObjectIdentifier(self.aiDeleteAllKeysButton)] {
                Self.applyRestingRect(fin, to: self.aiDeleteAllKeysButton)
            }
            if newRows.isEmpty {
                self.aiKeyListEmptyLabel.alpha = 1
                self.aiKeyListEmptyLabel.transform = .identity
            } else if !hadRows {
                self.aiKeyListEmptyLabel.alpha = 0
                self.aiKeyListEmptyLabel.transform = CGAffineTransform(scaleX: 0.9, y: 0.9)
            }
            for (idx, divider) in self.aiKeyListDividers.enumerated()
                where idx < max(0, newRows.count - 1) {
                divider.alpha = 1
            }
        } completion: { [weak self] _ in
            guard let self, self.aiKeyListTransitionEpoch == epoch else { return }
            self.isAIKeyListAnimating = false
            for row in removedRows { row.removeFromSuperview() }
            self.aiKeyListEmptyLabel.alpha = 1
            self.aiKeyListEmptyLabel.transform = .identity
            self.aiKeyListEmptyLabel.isHidden = !newRows.isEmpty
            for row in newRows {
                row.alpha = 1
                row.transform = .identity
            }
            self.setNeedsLayout()
        }
    }

    @objc private func openAIProviderPage() {
        onInteraction?(aiProviderButton, aiProviderButton.wasPressedByPencil)
        refreshAIProviderChrome()
        navigate(to: .aiProvider, forward: true)
    }

    @objc private func openAIProviderChoicePage() {
        onInteraction?(aiProviderRowButton, aiProviderRowButton.wasPressedByPencil)
        refreshAIProviderChrome()
        navigate(to: .aiProviderChoice, forward: true)
    }

    @objc private func openAIKeysPage() {
        onInteraction?(aiProviderKeysRowButton, aiProviderKeysRowButton.wasPressedByPencil)
        refreshAIProviderChrome()
        navigate(to: .aiKeys, forward: true)
    }

    /// V227 (#7): Persönlichkeits-Seite — Textbox mit der bereits existierenden
    /// Persönlichkeit (persistiert), darunter kleiner „Zurücksetzen"-Knopf.
    @objc private func openAIPersonalityPage() {
        onInteraction?(aiProviderPersonalityRowButton, aiProviderPersonalityRowButton.wasPressedByPencil)
        aiPersonalityTextView.text = AIProviderKeyStore.personality
        navigate(to: .aiPersonality, forward: true)
    }

    @objc private func aiPersonalityResetTapped(_ sender: RoundedActionButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
        // V229 (#4): Zurücksetzen nur nach Bestätigung (rote Vollbreiten-Option).
        let alert = UIAlertController(title: "Personalität zurücksetzen?",
                                      message: "Die Persönlichkeit wird auf den Standardtext zurückgesetzt.",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Zurücksetzen", style: .destructive) { [weak self] _ in
            guard let self else { return }
            AIProviderKeyStore.resetPersonality()
            self.aiPersonalityTextView.text = AIProviderKeyStore.personality
        })
        // V230-Fix: Diese Klasse ist eine UIView (kein VC) — über den Host-VC
        // präsentieren (Muster wie `aiDeleteAllKeysTapped`).
        presentHostedAlert(alert)
    }

    /// V229 (#4): Alle gespeicherten Chatverläufe löschen (mit Bestätigung).
    @objc private func aiDeleteAllChatsTapped(_ sender: RoundedActionButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
        let alert = UIAlertController(title: "Alle Chatverläufe löschen?",
                                      message: "Alle gespeicherten KI-Chats werden endgültig gelöscht.",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Alle löschen", style: .destructive) { _ in
            AIChatStore.shared.deleteAll()
        })
        presentHostedAlert(alert)
    }

    func textViewDidChange(_ textView: UITextView) {
        guard textView === aiPersonalityTextView else { return }
        AIProviderKeyStore.personality = textView.text ?? ""
    }

    func textViewDidEndEditing(_ textView: UITextView) {
        guard textView === aiPersonalityTextView else { return }
        AIProviderKeyStore.personality = textView.text ?? ""
    }

    @objc private func aiProviderNoneTapped(_ sender: RoundedActionButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
        AIProviderKeyStore.providerRaw = "none"
        refreshAIProviderChrome()
    }

    @objc private func aiProviderGroqTapped(_ sender: RoundedActionButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
        AIProviderKeyStore.providerRaw = "groq"
        refreshAIProviderChrome()
    }

    @objc private func aiAddKeyTapped(_ sender: UIControl) {
        HomePencilHaptics.tap(in: sender)
        // V224 (#6): „das Key Formular soll auch den Namen enthalten" — Name + Key,
        // der Name ist erforderlich („Der Name ist erforderlich, egal").
        let alert = UIAlertController(
            title: "API-Key hinzufügen",
            message: "Name und Key eintragen.",
            preferredStyle: .alert)
        alert.addTextField { field in
            field.placeholder = "Name (z. B. iPad Schule)"
            field.autocapitalizationType = .sentences
            field.autocorrectionType = .no
        }
        alert.addTextField { field in
            field.placeholder = "gsk_…"
            // V226 (#6): „sobald ich den API-Key gespeichert habe, fragt mich
            // Apple irgendwas von Passwort sichern. Aber das ist eigentlich ja
            // kein Passwort. Mach das weg." — kein Secure-AutoFill-Feld mehr
            // (.oneTimeCode unterdrückt zusätzlich die „Passwort sichern"-Meldung).
            field.isSecureTextEntry = false
            field.textContentType = .oneTimeCode
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
        }
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Speichern", style: .default) { [weak self] _ in
            let name = alert.textFields?.first?.text ?? ""
            let key = alert.textFields?.last?.text ?? ""
            let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            // V226 (#6): „wenn man aus Versehen ein Leerzeichen am Anfang oder
            // Ende dazu einfügt, soll es entfernt werden" — Name UND Key trimmen.
            let cleanKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanName.isEmpty else {
                // Name ist Pflicht — ohne Namen wird nichts gespeichert.
                self?.aiAddKeyTapped(sender)
                return
            }
            AIProviderKeyStore.addKey(cleanKey, name: cleanName)
            self?.refreshAIProviderChrome()
        })
        presentHostedAlert(alert)
    }

    /// V224 (#6): Klick auf einen Key-Namen = sofortige Lösch-Bestätigung.
    /// V238 (#13): Klick in die Key-Zeile (außer aufs rote Minus) = umbenennen.
    @objc private func aiKeyRowTapped(_ sender: RoundedActionButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
        guard let name = sender.accessibilityLabel, !name.isEmpty else { return }
        let alert = UIAlertController(
            title: "Key umbenennen",
            message: "Neuer Name für den Key „\(name)“:",
            preferredStyle: .alert)
        alert.addTextField { tf in
            tf.text = name
            tf.placeholder = "Name"
            tf.autocapitalizationType = .none
            tf.autocorrectionType = .no
            tf.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Speichern", style: .default) { [weak self, weak alert] _ in
            let raw = (alert?.textFields?.first?.text ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty, raw != name else { return }
            if AIProviderKeyStore.keyNames().contains(raw) {
                let dup = UIAlertController(
                    title: "Name bereits vergeben",
                    message: "Es existiert bereits ein Key mit dem Namen „\(raw)“. Bitte einen anderen Namen wählen.",
                    preferredStyle: .alert)
                dup.addAction(UIAlertAction(title: "OK", style: .default))
                self?.presentHostedAlert(dup)
                return
            }
            AIProviderKeyStore.renameKey(named: name, to: raw)
            self?.refreshAIProviderChrome()
        })
        presentHostedAlert(alert)
    }

    /// V238 (#13): Rotes Minus links = die bisherige Lösch-Bestätigung für genau diesen Key.
    @objc private func aiKeyMinusTapped(_ sender: UIButton) {
        guard let row = sender.superview as? RoundedActionButton,
              let name = row.accessibilityLabel, !name.isEmpty else { return }
        onInteraction?(row, row.wasPressedByPencil)
        let alert = UIAlertController(
            title: "Key löschen?",
            message: "Der Key „\(name)“ wird dauerhaft entfernt. Das kann nicht rückgängig gemacht werden.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Löschen", style: .destructive) { [weak self] _ in
            AIProviderKeyStore.deleteKey(named: name)
            self?.refreshAIProviderChrome()
        })
        presentHostedAlert(alert)
    }

    @objc private func aiDeleteAllKeysTapped(_ sender: RoundedActionButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
        let alert = UIAlertController(
            title: "Alle API-Keys löschen?",
            message: "Alle gespeicherten Keys werden dauerhaft entfernt. Das kann nicht rückgängig gemacht werden.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Alle löschen", style: .destructive) { [weak self] _ in
            AIProviderKeyStore.deleteAllKeys()
            self?.refreshAIProviderChrome()
        })
        presentHostedAlert(alert)
    }

    @objc private func resetAllSettingsTapped(_ sender: RoundedActionButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
        guard let vc = hostViewController() else { return }
        let alert = UIAlertController(
            title: "Alle Einstellungen zurücksetzen?",
            message: "Alle gespeicherten Einstellungen und Anpassungen werden auf die Standardwerte zurückgesetzt. Das kann nicht rückgängig gemacht werden!",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Zurücksetzen", style: .destructive) { _ in
            AppSettingsStore.shared.resetAllSettings()
        })
        vc.present(alert, animated: true)
    }

    @objc private func openToolbarSettings() {
        onInteraction?(toolbarRowButton, toolbarRowButton.wasPressedByPencil)
        navigate(to: .toolbar, forward: true)
    }

    /// V235 (#3i): Eintrag unter „Lasso“ — führt in die Werkzeugleiste-Einstellungen.
    @objc private func docEditToolEntryTapped(_ sender: RoundedActionButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
        // V238 (#5): Eigene (leere) Seite dieses Werkzeugs statt Werkzeugleiste für alle.
        navigate(to: .docEditTool(sender.accessibilityLabel ?? ""), forward: true)
    }

    @objc private func openLassoSettings() {
        onInteraction?(lassoRowButton, lassoRowButton.wasPressedByPencil)
        navigate(to: .lasso, forward: true)
    }

    @objc private func openTemplatesManageSubpage() {
        onInteraction?(rootManageTemplatesButton, rootManageTemplatesButton.wasPressedByPencil)
        navigate(to: .templatesManage, forward: true)
    }

    @objc private func openHoverPreviewSubpage() {
        onInteraction?(stylusHoverPreviewButton, stylusHoverPreviewButton.wasPressedByPencil)
        navigate(to: .hoverPreview, forward: true)
    }

    @objc private func openSensitivitySubpage() {
        onInteraction?(stylusSensitivityButton, stylusSensitivityButton.wasPressedByPencil)
        navigate(to: .stylusSensitivity, forward: true)
    }

    @objc private func openDoubleTapSubpage() {
        onInteraction?(stylusDoubleTapButton, stylusDoubleTapButton.wasPressedByPencil)
        navigate(to: .doubleTapAction, forward: true)
    }

    @objc private func openSqueezeSubpage() {
        onInteraction?(stylusSqueezeButton, stylusSqueezeButton.wasPressedByPencil)
        navigate(to: .squeezeAction, forward: true)
    }

    @objc private func openPaletteQuickActionsSubpage() {
        onInteraction?(stylusQuickActionsButton, stylusQuickActionsButton.wasPressedByPencil)
        navigate(to: .paletteQuickActions, forward: true)
    }

    @objc private func openPaletteToolsSubpage() {
        onInteraction?(stylusPaletteToolsButton, stylusPaletteToolsButton.wasPressedByPencil)
        navigate(to: .paletteTools, forward: true)
    }

    @objc private func resetToolbarTapped() {
        onInteraction?(toolbarResetButton, toolbarResetButton.wasPressedByPencil)
        guard !AppSettingsStore.shared.isToolbarDefault, let vc = hostViewController() else { return }
        let alert = UIAlertController(
            title: "Anordnung zurücksetzen?",
            message: "Möchtest du alle Werkzeuge und ihre Reihenfolge auf den Standard zurücksetzen?",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Zurücksetzen", style: .destructive) { [weak self] _ in
            self?.pendingRebuildAnimation = true
            AppSettingsStore.shared.resetToolbarToDefault()
        })
        vc.present(alert, animated: true)
    }

    @objc private func lassoAnimatedSwitchChanged(_ sender: PencilSwitch) {
        onInteraction?(sender, sender.wasPressedByPencil)
        AppSettingsStore.shared.lassoAnimatedOutlineEnabled = sender.isOn
    }

    @objc private func lassoRotationSwitchChanged(_ sender: PencilSwitch) {
        onInteraction?(sender, sender.wasPressedByPencil)
        AppSettingsStore.shared.lassoPencilProRotationEnabled = sender.isOn
    }

    @objc private func stylusHapticsSwitchChanged(_ sender: PencilSwitch) {
        onInteraction?(sender, sender.wasPressedByPencil)
        AppSettingsStore.shared.pencilProHapticsEnabled = sender.isOn
    }

    @objc private func stylusShadowSwitchChanged(_ sender: PencilSwitch) {
        onInteraction?(sender, sender.wasPressedByPencil)
        AppSettingsStore.shared.pencilProShadowEnabled = sender.isOn
    }

    @objc private func stylusSqueezeRotationSwitchChanged(_ sender: PencilSwitch) {
        onInteraction?(sender, sender.wasPressedByPencil)
        AppSettingsStore.shared.lassoPencilProRotationEnabled = sender.isOn
    }

    @objc private func resetStylusToolsTapped() {
        onInteraction?(stylusToolsResetButton, stylusToolsResetButton.wasPressedByPencil)
        guard !AppSettingsStore.shared.isPenToolsDefault, let vc = hostViewController() else { return }
        let alert = UIAlertController(
            title: "Anordnung zurücksetzen?",
            message: "Möchtest du alle Stift-Werkzeuge und ihre Reihenfolge auf den Standard zurücksetzen?",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Zurücksetzen", style: .destructive) { [weak self] _ in
            self?.pendingRebuildAnimation = true
            AppSettingsStore.shared.resetPenToolsToDefault()
        })
        vc.present(alert, animated: true)
    }

    @objc private func pullToAddSwitchChanged(_ sender: PencilSwitch) {
        onInteraction?(sender, sender.wasPressedByPencil)
        AppSettingsStore.shared.setPullToAddPageEnabled(sender.isOn)
    }

    @objc private func resetSqueezeTapped() {
        onInteraction?(squeezeResetButton, squeezeResetButton.wasPressedByPencil)
        guard !AppSettingsStore.shared.isSqueezeDefault, let vc = hostViewController() else { return }
        let alert = UIAlertController(
            title: "Anordnung zurücksetzen?",
            message: "Möchtest du alle Werkzeuge der Apple Pencil Werkzeugpalette und ihre Reihenfolge auf den Standard zurücksetzen?",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Zurücksetzen", style: .destructive) { [weak self] _ in
            self?.pendingRebuildAnimation = true
            AppSettingsStore.shared.resetSqueezeToolsToDefault()
        })
        vc.present(alert, animated: true)
    }

    @objc private func stylusHoverPreviewChanged(_ sender: PencilSwitch) {
        onInteraction?(sender, sender.wasPressedByPencil)
        AppSettingsStore.shared.pencilHoverToolPreviewEnabled = sender.isOn
        // V198 (#7): the new sub-settings only apply while the master switch is ON.
        updateHoverPreviewCardEnabledState()
    }

    // MARK: - V198 (#7): Hover preview delay + translucent previews

    private static let hoverDelayCaptions = [
        "Sofort", "0,1 Sekunden", "0,25 Sekunden", "0,5 Sekunden",
        "0,75 Sekunden", "1 Sekunde", "Erst beim erneuten Hovern",
    ]

    @objc private func stylusHoverDelayChanged(_ sender: UISlider) {
        // V200 (#9): the knob GLIDES with the finger — no snapping mid-drag ("der Slider
        // soll gleiten und nicht springen"). Only the stored mode rounds to the step.
        let idx = min(Self.hoverDelayCaptions.count - 1, max(0, Int(sender.value.rounded())))
        let caption = Self.hoverDelayCaptions[idx]
        // V201 (#7): haptic tick on every step, value text WITHOUT any animation —
        // the elastic scale swap made the number wobble ("Wert-Text soll nicht wackeln").
        if stylusHoverDelayValueLabel.text != caption {
            UISelectionFeedbackGenerator().selectionChanged()
            stylusHoverDelayValueLabel.layer.removeAllAnimations()
            stylusHoverDelayValueLabel.transform = .identity
            stylusHoverDelayValueLabel.text = caption
        }
        AppSettingsStore.shared.pencilHoverRevealDelayIndex = idx
        onInteraction?(sender, false)
    }

    /// V200 (#9): on release the knob settles smoothly onto the nearest step.
    @objc private func stylusHoverDelayReleased(_ sender: UISlider) {
        let idx = Float(min(Self.hoverDelayCaptions.count - 1, max(0, Int(sender.value.rounded()))))
        sender.setValue(idx, animated: true)
    }

    @objc private func stylusHoverTranslucentChanged(_ sender: PencilSwitch) {
        onInteraction?(sender, sender.wasPressedByPencil)
        AppSettingsStore.shared.pencilHoverPreviewTranslucent = sender.isOn
    }

    /// V198 (#7): is-AUS = the whole delay/translucent block is dimmed and not changeable.
    private func updateHoverPreviewCardEnabledState() {
        let enabled = stylusHoverPreviewSwitch.isOn
        let alpha: CGFloat = enabled ? 1.0 : 0.38
        stylusHoverDelayGroup.alpha = alpha
        stylusHoverDelayGroup.isUserInteractionEnabled = enabled
        stylusHoverTranslucentGroup.alpha = alpha
        stylusHoverTranslucentGroup.isUserInteractionEnabled = enabled
        stylusHoverDivider1.alpha = alpha
        stylusHoverDivider2.alpha = alpha
    }

    @objc private func sensitivityOptionTapped(_ sender: RoundedActionButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
        let all = StylusSensitivity.allCases
        guard all.indices.contains(sender.tag) else { return }
        AppSettingsStore.shared.stylusSensitivity = all[sender.tag]
    }

    @objc private func doubleTapOptionTapped(_ sender: RoundedActionButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
        let all = PencilActionOption.allCases
        guard all.indices.contains(sender.tag) else { return }
        AppSettingsStore.shared.pencilDoubleTapAction = all[sender.tag]
    }

    @objc private func squeezeOptionTapped(_ sender: RoundedActionButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
        let all = PencilActionOption.allCases
        guard all.indices.contains(sender.tag) else { return }
        AppSettingsStore.shared.pencilProSqueezeAction = all[sender.tag]
    }

    @objc private func squeezeHoldOptionTapped(_ sender: RoundedActionButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
        let all = PencilSqueezeHoldAction.allCases
        guard all.indices.contains(sender.tag) else { return }
        AppSettingsStore.shared.pencilProHoldAction = all[sender.tag]
    }

    @objc private func disconnectApplePencilTapped(_ sender: RoundedActionButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
        if sender.wasPressedByPencil {
            if let vc = hostViewController() {
                let alert = UIAlertController(
                    title: "Apple Pencil kann nicht getrennt werden!",
                    message: "Klicke die Option mit deinem Finger an, nicht mit dem Apple Pencil!",
                    preferredStyle: .alert
                )
                alert.addAction(UIAlertAction(title: "Okay!", style: .default))
                vc.present(alert, animated: true)
            }
            return
        }
        AppSettingsStore.shared.disconnectApplePencil()
    }

    @objc private func backButtonTapped() {
        onInteraction?(backButton, backButton.wasPressedByPencil)
        guard routeStack.count > 1 else { return }
        routeStack.removeLast()
        if let target = routeStack.last {
            navigate(to: target, forward: false)
        }
    }

    @objc private func closeButtonTapped() {
        onInteraction?(closeButton, closeButton.wasPressedByPencil)
        onDismiss?()
    }
}
