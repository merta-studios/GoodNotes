import UIKit

// MARK: - Shared Real-View Slide Transition Helper (V89)
// Matches PenSettingsViewController / PenPaletteViewController (0.34s easeInOut,
// real sliding container views, zero snapshot glitches).
private func animateTextPanelSlide(in container: UIView,
                                   from outgoing: UIView,
                                   to incoming: UIView,
                                   forward: Bool,
                                   completion: (() -> Void)? = nil) {
    let shift = max(220, container.bounds.width) * (forward ? 1 : -1)
    outgoing.layer.removeAllAnimations()
    incoming.layer.removeAllAnimations()
    outgoing.isHidden = false
    outgoing.transform = .identity
    outgoing.alpha = 1
    incoming.isHidden = false
    incoming.transform = CGAffineTransform(translationX: shift, y: 0)
    incoming.alpha = 1
    UIView.animate(withDuration: 0.34, delay: 0,
                   options: [.curveEaseInOut, .beginFromCurrentState, .allowUserInteraction]) {
        outgoing.transform = CGAffineTransform(translationX: -shift, y: 0)
        incoming.transform = .identity
    } completion: { _ in
        outgoing.isHidden = true
        outgoing.transform = .identity
        incoming.transform = .identity
        completion?()
    }
}

// MARK: - 1. Font Family Popover (V89)

final class TextFontFamilyPopoverViewController: UIViewController, BubbleHostedPanel {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?
    var onSelectFont: ((String) -> Void)?
    var onResetFont: (() -> Void)?

    private var selectedFamily: String
    private let defaultFamily: String
    private var showingSettings = false

    private let titleLabel = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let backButton = GlassBackButton(frame: .zero)
    private let settingsButton = AccessoryButton(frame: .zero)
    private let pageWindow = UIView()
    private let scrollView = UIScrollView()
    private let settingsContainer = UIView()
    private let resetButton = RoundedActionButton(frame: .zero)
    private var rowItems: [(family: String, button: AccessoryButton, label: UILabel, check: UIImageView)] = []

    static let availableFonts: [String] = [
        "Helvetica",
        "Helvetica Neue",
        "Avenir Next",
        "Futura",
        "Georgia",
        "Baskerville",
        "Palatino",
        "Menlo",
        "Marker Felt",
        "Noteworthy",
        "Chalkboard SE",
        "Snell Roundhand",
        "System"
    ]

    init(selectedFamily: String, defaultFamily: String = TextToolPreferences.defaultFonts[0]) {
        self.selectedFamily = selectedFamily
        self.defaultFamily = defaultFamily
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 280, height: 396)
    }
    required init?(coder: NSCoder) { fatalError("Use init(selectedFamily:)") }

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

        settingsButton.setImage(UIImage(systemName: "slider.horizontal.3",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)), for: .normal)
        settingsButton.tintColor = AppTheme.ink
        settingsButton.layer.cornerRadius = 15
        settingsButton.addTarget(self, action: #selector(settingsTapped), for: .touchUpInside)
        view.addSubview(settingsButton)

        pageWindow.clipsToBounds = true
        view.addSubview(pageWindow)

        scrollView.showsVerticalScrollIndicator = true
        scrollView.contentInsetAdjustmentBehavior = .never
        pageWindow.addSubview(scrollView)

        settingsContainer.isHidden = true
        pageWindow.addSubview(settingsContainer)

        resetButton.layer.cornerRadius = 12
        resetButton.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner,
                                           .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        resetButton.setLabel("Schriftart zurücksetzen", destructive: true)
        resetButton.addTarget(self, action: #selector(resetTapped), for: .touchUpInside)
        settingsContainer.addSubview(resetButton)

        buildFontRowsOnce()
        syncState(notifySize: false)
    }

    private func buildFontRowsOnce() {
        let checkCfg = UIImage.SymbolConfiguration(pointSize: 14, weight: .bold)
        for (i, family) in Self.availableFonts.enumerated() {
            let row = AccessoryButton(frame: .zero)
            row.tag = i
            row.layer.cornerRadius = 10
            row.addTarget(self, action: #selector(fontRowTapped(_:)), for: .touchUpInside)

            let lbl = UILabel()
            lbl.text = family == "System" ? "System (SF Pro)" : family
            lbl.font = TextToolPreferences.resolveFont(family: family, size: 16, bold: false, italic: false)
            lbl.isUserInteractionEnabled = false
            row.addSubview(lbl)

            let check = UIImageView(image: UIImage(systemName: "checkmark", withConfiguration: checkCfg))
            check.tintColor = AppTheme.selected
            check.contentMode = .scaleAspectFit
            check.isUserInteractionEnabled = false
            row.addSubview(check)

            scrollView.addSubview(row)
            rowItems.append((family, row, lbl, check))
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        let h = view.bounds.height
        guard w > 1, h > 1 else { return }

        titleLabel.frame = CGRect(x: 56, y: 15, width: max(1, w - 112), height: 30)
        closeButton.frame = CGRect(x: w - 58, y: 8, width: 46, height: 46)
        backButton.frame = CGRect(x: 12, y: 8, width: 44, height: 44)
        settingsButton.frame = CGRect(x: 10, y: 8, width: 46, height: 46)
        pageWindow.frame = CGRect(x: 10, y: 58, width: max(1, w - 20), height: max(1, h - 68))

        let pw = pageWindow.bounds.width
        let ph = pageWindow.bounds.height
        scrollView.frame = CGRect(x: 0, y: 0, width: pw, height: ph)
        settingsContainer.frame = CGRect(x: 0, y: 0, width: pw, height: ph)
        resetButton.frame = CGRect(x: 2, y: 8, width: max(1, pw - 4), height: 48)

        let rowH: CGFloat = 42
        for (i, item) in rowItems.enumerated() {
            item.button.frame = CGRect(x: 0, y: CGFloat(i) * rowH, width: pw, height: rowH - 2)
            item.label.frame = CGRect(x: 12, y: 0, width: max(1, pw - 46), height: rowH - 2)
            item.check.frame = CGRect(x: max(1, pw - 30), y: (rowH - 18) * 0.5, width: 18, height: 16)
        }
        scrollView.contentSize = CGSize(width: pw, height: CGFloat(rowItems.count) * rowH + 8)
    }

    private func syncState(notifySize: Bool) {
        titleLabel.text = showingSettings ? "Einstellungen" : "Schriftart"
        settingsButton.isHidden = showingSettings
        backButton.isHidden = !showingSettings
        if !notifySize {
            scrollView.isHidden = showingSettings
            settingsContainer.isHidden = !showingSettings
        }
        for item in rowItems {
            let isSelected = (item.family == selectedFamily)
            item.button.restingColor = isSelected ? AppTheme.selected.withAlphaComponent(0.14) : .clear
            item.label.textColor = isSelected ? AppTheme.selected : AppTheme.ink
            item.check.isHidden = !isSelected
        }
        let canReset = selectedFamily != defaultFamily
        resetButton.isEnabled = canReset
        resetButton.alpha = canReset ? 1 : 0.42
        preferredContentSize = CGSize(width: 280, height: showingSettings ? 132 : 396)
        if notifySize && isViewLoaded && view.window != nil {
            onBubbleSizeChange?()
        }
    }

    @objc private func fontRowTapped(_ sender: AccessoryButton) {
        guard Self.availableFonts.indices.contains(sender.tag) else { return }
        onInteraction?(sender, sender.wasPressedByPencil)
        selectedFamily = Self.availableFonts[sender.tag]
        onSelectFont?(selectedFamily)
        syncState(notifySize: false)
    }

    @objc private func settingsTapped() {
        onInteraction?(settingsButton, settingsButton.wasPressedByPencil)
        showingSettings = true
        syncState(notifySize: true)
        animateTextPanelSlide(in: pageWindow, from: scrollView, to: settingsContainer, forward: true)
    }

    @objc private func backTapped() {
        onInteraction?(backButton, backButton.wasPressedByPencil)
        showingSettings = false
        syncState(notifySize: true)
        animateTextPanelSlide(in: pageWindow, from: settingsContainer, to: scrollView, forward: false)
    }

    @objc private func resetTapped() {
        onInteraction?(resetButton, resetButton.wasPressedByPencil)
        let alert = UIAlertController(title: "Schriftart zurücksetzen?",
                                      message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Zurücksetzen", style: .destructive) { [weak self] _ in
            guard let self else { return }
            self.selectedFamily = self.defaultFamily
            self.onResetFont?()
            self.showingSettings = false
            self.syncState(notifySize: true)
            animateTextPanelSlide(in: self.pageWindow, from: self.settingsContainer,
                                  to: self.scrollView, forward: false)
        })
        present(alert, animated: true)
    }

    @objc private func closeTapped() {
        onInteraction?(closeButton, closeButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
    }
}

// MARK: - 2. Font Size Popover (V89)

final class TextFontSizePopoverViewController: UIViewController, BubbleHostedPanel {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?
    var onChangeSize: ((Int) -> Void)?
    var onResetSize: (() -> Void)?

    private var fontSize: Int
    private let defaultSize: Int
    private var showingSettings = false

    private let titleLabel = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let backButton = GlassBackButton(frame: .zero)
    private let settingsButton = AccessoryButton(frame: .zero)
    private let pageWindow = UIView()
    private let mainContainer = UIView()
    private let settingsContainer = UIView()

    private let minusButton = AccessoryButton(frame: .zero)
    private let valueLabel = UILabel()
    private let plusButton = AccessoryButton(frame: .zero)
    private let slider = UISlider()
    private var presetButtons: [AccessoryButton] = []
    private let resetButton = RoundedActionButton(frame: .zero)

    private let presets: [Int] = [12, 16, 18, 25, 32, 48, 64]

    init(fontSize: Int, defaultSize: Int = TextToolPreferences.defaultFontSize) {
        self.fontSize = max(TextToolPreferences.minFontSize, min(TextToolPreferences.maxFontSize, fontSize))
        self.defaultSize = defaultSize
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 292, height: 224)
    }
    required init?(coder: NSCoder) { fatalError("Use init(fontSize:)") }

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

        settingsButton.setImage(UIImage(systemName: "slider.horizontal.3",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)), for: .normal)
        settingsButton.tintColor = AppTheme.ink
        settingsButton.layer.cornerRadius = 15
        settingsButton.addTarget(self, action: #selector(settingsTapped), for: .touchUpInside)
        view.addSubview(settingsButton)

        pageWindow.clipsToBounds = true
        view.addSubview(pageWindow)
        pageWindow.addSubview(mainContainer)
        settingsContainer.isHidden = true
        pageWindow.addSubview(settingsContainer)

        minusButton.restingColor = AppTheme.modeRest
        minusButton.layer.cornerRadius = 10
        minusButton.setImage(UIImage(systemName: "minus",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)), for: .normal)
        minusButton.tintColor = AppTheme.ink
        minusButton.addTarget(self, action: #selector(decrementTapped), for: .touchUpInside)
        mainContainer.addSubview(minusButton)

        plusButton.restingColor = AppTheme.modeRest
        plusButton.layer.cornerRadius = 10
        plusButton.setImage(UIImage(systemName: "plus",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)), for: .normal)
        plusButton.tintColor = AppTheme.ink
        plusButton.addTarget(self, action: #selector(incrementTapped), for: .touchUpInside)
        mainContainer.addSubview(plusButton)

        valueLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 20, weight: .semibold)
        valueLabel.textColor = AppTheme.ink
        valueLabel.textAlignment = .center
        mainContainer.addSubview(valueLabel)

        slider.minimumValue = Float(TextToolPreferences.minFontSize)
        slider.maximumValue = Float(TextToolPreferences.maxFontSize)
        slider.tintColor = AppTheme.selected
        slider.addTarget(self, action: #selector(sliderChanged), for: .valueChanged)
        mainContainer.addSubview(slider)

        for pt in presets {
            let btn = AccessoryButton(frame: .zero)
            btn.tag = pt
            btn.layer.cornerRadius = 9
            btn.setTitle("\(pt)", for: .normal)
            btn.titleLabel?.font = UIFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
            btn.addTarget(self, action: #selector(presetTapped(_:)), for: .touchUpInside)
            mainContainer.addSubview(btn)
            presetButtons.append(btn)
        }

        resetButton.layer.cornerRadius = 12
        resetButton.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner,
                                           .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        resetButton.setLabel("Schriftgröße zurücksetzen", destructive: true)
        resetButton.addTarget(self, action: #selector(resetTapped), for: .touchUpInside)
        settingsContainer.addSubview(resetButton)

        syncState(notifySize: false)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        let h = view.bounds.height
        guard w > 1, h > 1 else { return }
        titleLabel.frame = CGRect(x: 56, y: 15, width: max(1, w - 112), height: 30)
        closeButton.frame = CGRect(x: w - 58, y: 8, width: 46, height: 46)
        backButton.frame = CGRect(x: 12, y: 8, width: 44, height: 44)
        settingsButton.frame = CGRect(x: 10, y: 8, width: 46, height: 46)
        pageWindow.frame = CGRect(x: 14, y: 58, width: max(1, w - 28), height: max(1, h - 68))

        let mw = pageWindow.bounds.width
        let mh = pageWindow.bounds.height
        mainContainer.frame = CGRect(x: 0, y: 0, width: mw, height: mh)
        settingsContainer.frame = CGRect(x: 0, y: 0, width: mw, height: mh)

        minusButton.frame = CGRect(x: 0, y: 4, width: 42, height: 38)
        plusButton.frame = CGRect(x: max(0, mw - 42), y: 4, width: 42, height: 38)
        valueLabel.frame = CGRect(x: 48, y: 4, width: max(1, mw - 96), height: 38)
        slider.frame = CGRect(x: 0, y: 54, width: mw, height: 32)

        if !presetButtons.isEmpty {
            let gap: CGFloat = 5
            let chipW = max(1, (mw - gap * CGFloat(presetButtons.count - 1)) / CGFloat(presetButtons.count))
            for (i, btn) in presetButtons.enumerated() {
                btn.frame = CGRect(x: CGFloat(i) * (chipW + gap), y: 104, width: chipW, height: 36)
            }
        }
        resetButton.frame = CGRect(x: 0, y: 8, width: mw, height: 48)
    }

    private func applySize(_ value: Int) {
        let clamped = max(TextToolPreferences.minFontSize, min(TextToolPreferences.maxFontSize, value))
        fontSize = clamped
        onChangeSize?(clamped)
        syncState(notifySize: false)
    }

    private func syncState(notifySize: Bool) {
        titleLabel.text = showingSettings ? "Einstellungen" : "Schriftgröße"
        settingsButton.isHidden = showingSettings
        backButton.isHidden = !showingSettings
        if !notifySize {
            mainContainer.isHidden = showingSettings
            settingsContainer.isHidden = !showingSettings
        }
        valueLabel.text = "\(fontSize) pt"
        slider.value = Float(fontSize)
        for btn in presetButtons {
            let active = (btn.tag == fontSize)
            btn.restingColor = active ? AppTheme.selected : AppTheme.modeRest
            btn.setTitleColor(active ? .white : AppTheme.ink, for: .normal)
        }
        let canReset = (fontSize != defaultSize)
        resetButton.isEnabled = canReset
        resetButton.alpha = canReset ? 1 : 0.42

        preferredContentSize = CGSize(width: 292, height: showingSettings ? 132 : 224)
        if notifySize && isViewLoaded && view.window != nil {
            onBubbleSizeChange?()
        }
    }

    @objc private func presetTapped(_ sender: AccessoryButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
        applySize(sender.tag)
    }
    @objc private func decrementTapped() {
        onInteraction?(minusButton, minusButton.wasPressedByPencil)
        applySize(fontSize - 1)
    }
    @objc private func incrementTapped() {
        onInteraction?(plusButton, plusButton.wasPressedByPencil)
        applySize(fontSize + 1)
    }
    @objc private func sliderChanged() {
        applySize(Int(slider.value.rounded()))
    }
    @objc private func settingsTapped() {
        onInteraction?(settingsButton, settingsButton.wasPressedByPencil)
        showingSettings = true
        syncState(notifySize: true)
        animateTextPanelSlide(in: pageWindow, from: mainContainer, to: settingsContainer, forward: true)
    }
    @objc private func backTapped() {
        onInteraction?(backButton, backButton.wasPressedByPencil)
        showingSettings = false
        syncState(notifySize: true)
        animateTextPanelSlide(in: pageWindow, from: settingsContainer, to: mainContainer, forward: false)
    }
    @objc private func resetTapped() {
        onInteraction?(resetButton, resetButton.wasPressedByPencil)
        let alert = UIAlertController(title: "Schriftgröße zurücksetzen?",
                                      message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Zurücksetzen", style: .destructive) { [weak self] _ in
            guard let self else { return }
            self.fontSize = self.defaultSize
            self.onResetSize?()
            self.showingSettings = false
            self.syncState(notifySize: true)
            animateTextPanelSlide(in: self.pageWindow, from: self.settingsContainer,
                                  to: self.mainContainer, forward: false)
        })
        present(alert, animated: true)
    }
    @objc private func closeTapped() {
        onInteraction?(closeButton, closeButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
    }
}

// MARK: - 3. Text Alignment Popover (V89 — Blattwerk Green/Black/White Icons)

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
        preferredContentSize = CGSize(width: 248, height: 126)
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
            btn.layer.cornerRadius = 11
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
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.hasDifferentColorAppearance(comparedTo: traitCollection) == true {
            refresh()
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
        let iconS: CGFloat = 24
        for (i, item) in items.enumerated() {
            item.button.frame = CGRect(x: pad + CGFloat(i) * (btnW + gap), y: 62, width: btnW, height: 46)
            item.icon.frame = CGRect(x: (btnW - iconS) * 0.5, y: (46 - iconS) * 0.5, width: iconS, height: iconS)
        }
    }

    private func refresh() {
        for item in items {
            let active = (item.mode == alignment)
            item.button.restingColor = active
                ? AppTheme.selected.withAlphaComponent(0.16)
                : AppTheme.modeRest
            item.icon.image = item.mode.iconImage(selected: active, traits: traitCollection)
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

// MARK: - 4. Line Spacing Popover (V89 NEW Dedicated Popover)

final class TextLineSpacingPopoverViewController: UIViewController, BubbleHostedPanel {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?
    var onChangeLineSpacing: ((Int) -> Void)?
    var onResetLineSpacing: (() -> Void)?

    private var lineSpacing: Int
    private let defaultLineSpacing: Int
    private var showingSettings = false

    private let titleLabel = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let backButton = GlassBackButton(frame: .zero)
    private let settingsButton = AccessoryButton(frame: .zero)
    private let pageWindow = UIView()
    private let mainContainer = UIView()
    private let settingsContainer = UIView()

    private let minusButton = AccessoryButton(frame: .zero)
    private let valueLabel = UILabel()
    private let plusButton = AccessoryButton(frame: .zero)
    private let slider = UISlider()
    private var presetButtons: [AccessoryButton] = []
    private let resetButton = RoundedActionButton(frame: .zero)

    private let presets: [(label: String, value: Int)] = [
        ("Eng", 0), ("1,2×", 20), ("1,5×", 38), ("1,9×", 60), ("2,3×", 82)
    ]

    init(lineSpacing: Int, defaultLineSpacing: Int = TextToolPreferences.defaultLineSpacing) {
        self.lineSpacing = max(TextToolPreferences.minLineSpacing, min(TextToolPreferences.maxLineSpacing, lineSpacing))
        self.defaultLineSpacing = defaultLineSpacing
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 292, height: 224)
    }
    required init?(coder: NSCoder) { fatalError("Use init(lineSpacing:)") }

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

        settingsButton.setImage(UIImage(systemName: "slider.horizontal.3",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)), for: .normal)
        settingsButton.tintColor = AppTheme.ink
        settingsButton.layer.cornerRadius = 15
        settingsButton.addTarget(self, action: #selector(settingsTapped), for: .touchUpInside)
        view.addSubview(settingsButton)

        pageWindow.clipsToBounds = true
        view.addSubview(pageWindow)
        pageWindow.addSubview(mainContainer)
        settingsContainer.isHidden = true
        pageWindow.addSubview(settingsContainer)

        minusButton.restingColor = AppTheme.modeRest
        minusButton.layer.cornerRadius = 10
        minusButton.setImage(UIImage(systemName: "minus",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)), for: .normal)
        minusButton.tintColor = AppTheme.ink
        minusButton.addTarget(self, action: #selector(decrementTapped), for: .touchUpInside)
        mainContainer.addSubview(minusButton)

        plusButton.restingColor = AppTheme.modeRest
        plusButton.layer.cornerRadius = 10
        plusButton.setImage(UIImage(systemName: "plus",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)), for: .normal)
        plusButton.tintColor = AppTheme.ink
        plusButton.addTarget(self, action: #selector(incrementTapped), for: .touchUpInside)
        mainContainer.addSubview(plusButton)

        valueLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 20, weight: .semibold)
        valueLabel.textColor = AppTheme.ink
        valueLabel.textAlignment = .center
        mainContainer.addSubview(valueLabel)

        slider.minimumValue = Float(TextToolPreferences.minLineSpacing)
        slider.maximumValue = Float(TextToolPreferences.maxLineSpacing)
        slider.tintColor = AppTheme.selected
        slider.addTarget(self, action: #selector(sliderChanged), for: .valueChanged)
        mainContainer.addSubview(slider)

        for preset in presets {
            let btn = AccessoryButton(frame: .zero)
            btn.tag = preset.value
            btn.layer.cornerRadius = 9
            btn.setTitle(preset.label, for: .normal)
            btn.titleLabel?.font = UIFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold)
            btn.addTarget(self, action: #selector(presetTapped(_:)), for: .touchUpInside)
            mainContainer.addSubview(btn)
            presetButtons.append(btn)
        }

        resetButton.layer.cornerRadius = 12
        resetButton.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner,
                                           .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        resetButton.setLabel("Zeilenabstand zurücksetzen", destructive: true)
        resetButton.addTarget(self, action: #selector(resetTapped), for: .touchUpInside)
        settingsContainer.addSubview(resetButton)

        syncState(notifySize: false)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        let h = view.bounds.height
        guard w > 1, h > 1 else { return }
        titleLabel.frame = CGRect(x: 56, y: 15, width: max(1, w - 112), height: 30)
        closeButton.frame = CGRect(x: w - 58, y: 8, width: 46, height: 46)
        backButton.frame = CGRect(x: 12, y: 8, width: 44, height: 44)
        settingsButton.frame = CGRect(x: 10, y: 8, width: 46, height: 46)
        pageWindow.frame = CGRect(x: 14, y: 58, width: max(1, w - 28), height: max(1, h - 68))

        let mw = pageWindow.bounds.width
        let mh = pageWindow.bounds.height
        mainContainer.frame = CGRect(x: 0, y: 0, width: mw, height: mh)
        settingsContainer.frame = CGRect(x: 0, y: 0, width: mw, height: mh)

        minusButton.frame = CGRect(x: 0, y: 4, width: 42, height: 38)
        plusButton.frame = CGRect(x: max(0, mw - 42), y: 4, width: 42, height: 38)
        valueLabel.frame = CGRect(x: 48, y: 4, width: max(1, mw - 96), height: 38)
        slider.frame = CGRect(x: 0, y: 54, width: mw, height: 32)

        if !presetButtons.isEmpty {
            let gap: CGFloat = 6
            let chipW = max(1, (mw - gap * CGFloat(presetButtons.count - 1)) / CGFloat(presetButtons.count))
            for (i, btn) in presetButtons.enumerated() {
                btn.frame = CGRect(x: CGFloat(i) * (chipW + gap), y: 104, width: chipW, height: 36)
            }
        }
        resetButton.frame = CGRect(x: 0, y: 8, width: mw, height: 48)
    }

    private func applySpacing(_ value: Int) {
        let clamped = max(TextToolPreferences.minLineSpacing, min(TextToolPreferences.maxLineSpacing, value))
        lineSpacing = clamped
        onChangeLineSpacing?(clamped)
        syncState(notifySize: false)
    }

    private func syncState(notifySize: Bool) {
        titleLabel.text = showingSettings ? "Einstellungen" : "Zeilenabstand"
        settingsButton.isHidden = showingSettings
        backButton.isHidden = !showingSettings
        if !notifySize {
            mainContainer.isHidden = showingSettings
            settingsContainer.isHidden = !showingSettings
        }
        let mult = TextToolPreferences.lineHeightMultiple(for: lineSpacing)
        valueLabel.text = String(format: "%.2f×", mult).replacingOccurrences(of: ".", with: ",")
        slider.value = Float(lineSpacing)
        for btn in presetButtons {
            let active = abs(btn.tag - lineSpacing) <= 2
            btn.restingColor = active ? AppTheme.selected : AppTheme.modeRest
            btn.setTitleColor(active ? .white : AppTheme.ink, for: .normal)
        }
        let canReset = (lineSpacing != defaultLineSpacing)
        resetButton.isEnabled = canReset
        resetButton.alpha = canReset ? 1 : 0.42
        preferredContentSize = CGSize(width: 292, height: showingSettings ? 132 : 224)
        if notifySize && isViewLoaded && view.window != nil {
            onBubbleSizeChange?()
        }
    }

    @objc private func presetTapped(_ sender: AccessoryButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
        applySpacing(sender.tag)
    }
    @objc private func decrementTapped() {
        onInteraction?(minusButton, minusButton.wasPressedByPencil)
        applySpacing(lineSpacing - 5)
    }
    @objc private func incrementTapped() {
        onInteraction?(plusButton, plusButton.wasPressedByPencil)
        applySpacing(lineSpacing + 5)
    }
    @objc private func sliderChanged() {
        applySpacing(Int(slider.value.rounded()))
    }
    @objc private func settingsTapped() {
        onInteraction?(settingsButton, settingsButton.wasPressedByPencil)
        showingSettings = true
        syncState(notifySize: true)
        animateTextPanelSlide(in: pageWindow, from: mainContainer, to: settingsContainer, forward: true)
    }
    @objc private func backTapped() {
        onInteraction?(backButton, backButton.wasPressedByPencil)
        showingSettings = false
        syncState(notifySize: true)
        animateTextPanelSlide(in: pageWindow, from: settingsContainer, to: mainContainer, forward: false)
    }
    @objc private func resetTapped() {
        onInteraction?(resetButton, resetButton.wasPressedByPencil)
        let alert = UIAlertController(title: "Zeilenabstand zurücksetzen?",
                                      message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Zurücksetzen", style: .destructive) { [weak self] _ in
            guard let self else { return }
            self.lineSpacing = self.defaultLineSpacing
            self.onResetLineSpacing?()
            self.showingSettings = false
            self.syncState(notifySize: true)
            animateTextPanelSlide(in: self.pageWindow, from: self.settingsContainer,
                                  to: self.mainContainer, forward: false)
        })
        present(alert, animated: true)
    }
    @objc private func closeTapped() {
        onInteraction?(closeButton, closeButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
    }
}

// MARK: - 5. Text Format (B / I / U / S) Popover with Mixed-Range Support (V89)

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
    /// Fires with the exact toggled flag and its new Bool value (mixed `nil` -> `true`).
    var onToggleFlag: ((FormatFlag, Bool) -> Void)?

    /// `nil` means the marked text selection has mixed values -> displayed unselected.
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
        preferredContentSize = CGSize(width: 274, height: 126)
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

        let cfg = UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        let setup: [(FormatFlag, AccessoryButton, String, String)] = [
            (.bold,          boldButton,      "bold",          "Fett"),
            (.italic,        italicButton,    "italic",        "Kursiv"),
            (.underline,     underlineButton, "underline",     "Unterstrichen"),
            (.strikethrough, strikeButton,    "strikethrough", "Durchgestrichen")
        ]
        for (flag, btn, sym, label) in setup {
            btn.tag = flag.rawValue
            btn.layer.cornerRadius = 11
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
            btn.frame = CGRect(x: pad + CGFloat(i) * (btnW + gap), y: 62, width: btnW, height: 46)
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
            let selected = (state == true) // `nil` (mixed) renders unselected!
            btn.restingColor = selected ? AppTheme.selected : AppTheme.modeRest
            btn.tintColor = selected ? .white : AppTheme.ink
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

// MARK: - 6. Textfeld-Stil Popover with Real-View Slide Transitions (V89)

final class TextBoxStylePopoverViewController: UIViewController, BubbleHostedPanel {
    private enum Page {
        case main
        case settings
        case advanced
        case bgColorPicker
        case borderColorPicker
    }

    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?
    var onChangeBoxStyle: ((TextBoxStyle) -> Void)?
    var onResetBoxStyle: (() -> Void)?

    private var formatting: TextFormatting
    private let penStore: PenSettingsStore
    private var page: Page = .main

    private let titleLabel = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let backButton = GlassBackButton(frame: .zero)
    private let settingsButton = AccessoryButton(frame: .zero)
    private let pageWindow = UIView()

    // Main page views
    private let mainView = UIView()
    private let previewCard = UIView()
    private let previewLabel = UILabel()
    private var presetChips: [(String, TextBoxStyle, AccessoryButton)] = []
    private let advancedRowButton = AccessoryButton(frame: .zero)

    // Settings page
    private let settingsView = UIView()
    private let resetButton = RoundedActionButton(frame: .zero)

    // Advanced ("Erweitert") page
    private let advancedView = UIView()
    private let bgColorRow = AccessoryButton(frame: .zero)
    private let bgSwatch = UIView()
    private let borderColorRow = AccessoryButton(frame: .zero)
    private let borderSwatch = UIView()
    private let borderWidthLabel = UILabel()
    private let borderWidthSlider = UISlider()
    private let radiusLabel = UILabel()
    private let radiusSlider = UISlider()
    private let paddingLabel = UILabel()
    private let paddingSlider = UISlider()
    private let shadowLabel = UILabel()
    private let shadowSwitch = UISwitch()

    // Embedded color picker child
    private var embeddedPalette: PenPaletteViewController?

    init(formatting: TextFormatting, penStore: PenSettingsStore) {
        self.formatting = formatting
        self.penStore = penStore
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 316, height: 274)
    }
    required init?(coder: NSCoder) { fatalError("Use init(formatting:penStore:)") }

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

        settingsButton.setImage(UIImage(systemName: "slider.horizontal.3",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)), for: .normal)
        settingsButton.tintColor = AppTheme.ink
        settingsButton.layer.cornerRadius = 15
        settingsButton.addTarget(self, action: #selector(settingsTapped), for: .touchUpInside)
        view.addSubview(settingsButton)

        pageWindow.clipsToBounds = true
        view.addSubview(pageWindow)

        buildMainPage()
        buildSettingsPage()
        buildAdvancedPage()

        pageWindow.addSubview(mainView)
        settingsView.isHidden = true
        pageWindow.addSubview(settingsView)
        advancedView.isHidden = true
        pageWindow.addSubview(advancedView)

        syncState(notifySize: false)
    }

    private func buildMainPage() {
        previewCard.layer.cornerCurve = .continuous
        previewLabel.text = "Beispieltext"
        previewLabel.textAlignment = .center
        previewCard.addSubview(previewLabel)
        mainView.addSubview(previewCard)

        let stylePresets: [(String, TextBoxStyle)] = [
            ("Ohne", .none),
            ("Karte", TextBoxStyle(isNone: false, backgroundColorHex: "FFFFFF", borderColorHex: "CBD5E1",
                                   cornerRadiusPt: 10, hasShadow: true, borderWidthPt: 1.5, paddingPt: 10)),
            ("Gelb", TextBoxStyle(isNone: false, backgroundColorHex: "FFF4B2", borderColorHex: "E5C158",
                                  cornerRadiusPt: 8, hasShadow: true, borderWidthPt: 1.0, paddingPt: 10)),
            ("Blau", TextBoxStyle(isNone: false, backgroundColorHex: "E8F1FF", borderColorHex: "2F66F5",
                                  cornerRadiusPt: 10, hasShadow: false, borderWidthPt: 1.5, paddingPt: 10)),
            ("Rahmen", TextBoxStyle(isNone: false, backgroundColorHex: nil, borderColorHex: "1E293B",
                                    cornerRadiusPt: 6, hasShadow: false, borderWidthPt: 2.0, paddingPt: 10))
        ]
        for (idx, pair) in stylePresets.enumerated() {
            let btn = AccessoryButton(frame: .zero)
            btn.tag = idx
            btn.layer.cornerRadius = 9
            btn.setTitle(pair.0, for: .normal)
            btn.titleLabel?.font = AppTheme.futuraDemi(12)
            btn.addTarget(self, action: #selector(presetChipTapped(_:)), for: .touchUpInside)
            mainView.addSubview(btn)
            presetChips.append((pair.0, pair.1, btn))
        }

        advancedRowButton.restingColor = AppTheme.modeRest
        advancedRowButton.layer.cornerRadius = 11
        let advLabel = UILabel()
        advLabel.tag = 101
        advLabel.text = "Erweitert"
        advLabel.font = AppTheme.futuraDemi(15)
        advLabel.textColor = AppTheme.ink
        advLabel.isUserInteractionEnabled = false
        advancedRowButton.addSubview(advLabel)
        let chev = UIImageView(image: UIImage(systemName: "chevron.right",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)))
        chev.tag = 102
        chev.tintColor = .secondaryLabel
        chev.isUserInteractionEnabled = false
        advancedRowButton.addSubview(chev)
        advancedRowButton.addTarget(self, action: #selector(openAdvanced), for: .touchUpInside)
        mainView.addSubview(advancedRowButton)
    }

    private func buildSettingsPage() {
        resetButton.layer.cornerRadius = 12
        resetButton.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner,
                                           .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        resetButton.setLabel("Textfeld-Stil zurücksetzen", destructive: true)
        resetButton.addTarget(self, action: #selector(resetTapped), for: .touchUpInside)
        settingsView.addSubview(resetButton)
    }

    private func buildAdvancedPage() {
        configureColorRow(bgColorRow, title: "Hintergrundfarbe", swatch: bgSwatch,
                          action: #selector(openBgColorPicker))
        advancedView.addSubview(bgColorRow)

        configureColorRow(borderColorRow, title: "Rahmenfarbe", swatch: borderSwatch,
                          action: #selector(openBorderColorPicker))
        advancedView.addSubview(borderColorRow)

        for lbl in [borderWidthLabel, radiusLabel, paddingLabel, shadowLabel] {
            lbl.font = AppTheme.futuraDemi(13)
            lbl.textColor = AppTheme.ink
            advancedView.addSubview(lbl)
        }
        shadowLabel.text = "Schatten"

        borderWidthSlider.minimumValue = 0; borderWidthSlider.maximumValue = 20
        borderWidthSlider.tintColor = AppTheme.selected
        borderWidthSlider.addTarget(self, action: #selector(advancedChanged), for: .valueChanged)
        advancedView.addSubview(borderWidthSlider)

        radiusSlider.minimumValue = 0; radiusSlider.maximumValue = 20
        radiusSlider.tintColor = AppTheme.selected
        radiusSlider.addTarget(self, action: #selector(advancedChanged), for: .valueChanged)
        advancedView.addSubview(radiusSlider)

        paddingSlider.minimumValue = 4; paddingSlider.maximumValue = 20
        paddingSlider.tintColor = AppTheme.selected
        paddingSlider.addTarget(self, action: #selector(advancedChanged), for: .valueChanged)
        advancedView.addSubview(paddingSlider)

        shadowSwitch.onTintColor = AppTheme.selected
        shadowSwitch.addTarget(self, action: #selector(advancedChanged), for: .valueChanged)
        advancedView.addSubview(shadowSwitch)
    }

    private func configureColorRow(_ button: AccessoryButton, title: String,
                                   swatch: UIView, action: Selector) {
        button.restingColor = AppTheme.modeRest
        button.layer.cornerRadius = 11
        let lbl = UILabel()
        lbl.tag = 201
        lbl.text = title
        lbl.font = AppTheme.futuraDemi(14)
        lbl.textColor = AppTheme.ink
        lbl.isUserInteractionEnabled = false
        button.addSubview(lbl)

        swatch.layer.cornerRadius = 11
        swatch.layer.borderWidth = 1.1
        swatch.layer.borderColor = UIColor.black.withAlphaComponent(0.18).cgColor
        swatch.isUserInteractionEnabled = false
        button.addSubview(swatch)

        let chev = UIImageView(image: UIImage(systemName: "chevron.right",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)))
        chev.tag = 202
        chev.tintColor = .secondaryLabel
        chev.isUserInteractionEnabled = false
        button.addSubview(chev)

        button.addTarget(self, action: action, for: .touchUpInside)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        let h = view.bounds.height
        guard w > 1, h > 1 else { return }
        let isEmbedded = (page == .bgColorPicker || page == .borderColorPicker)
        titleLabel.frame = CGRect(x: 56, y: 15, width: max(1, w - 112), height: 30)
        closeButton.frame = CGRect(x: w - 58, y: 8, width: 46, height: 46)
        backButton.frame = CGRect(x: 12, y: 8, width: 44, height: 44)
        settingsButton.frame = CGRect(x: 10, y: 8, width: 46, height: 46)

        pageWindow.frame = isEmbedded
            ? view.bounds
            : CGRect(x: 12, y: 56, width: max(1, w - 24), height: max(1, h - 64))
        let pw = pageWindow.bounds.width
        let ph = pageWindow.bounds.height
        mainView.frame = CGRect(x: 0, y: 0, width: pw, height: ph)
        settingsView.frame = CGRect(x: 0, y: 0, width: pw, height: ph)
        advancedView.frame = CGRect(x: 0, y: 0, width: pw, height: ph)
        embeddedPalette?.view.frame = CGRect(x: 0, y: 0, width: pw, height: ph)

        previewCard.frame = CGRect(x: 24, y: 10, width: max(1, pw - 48), height: 74)
        let pad = min(18, formatting.boxStyle.isNone ? 8.0 : formatting.boxStyle.paddingPt)
        previewLabel.frame = previewCard.bounds.insetBy(dx: min(pad, previewCard.bounds.width * 0.35), dy: 4)

        if !presetChips.isEmpty {
            let gap: CGFloat = 6
            let chipW = max(1, (pw - gap * CGFloat(presetChips.count - 1)) / CGFloat(presetChips.count))
            for (i, (_, _, btn)) in presetChips.enumerated() {
                btn.frame = CGRect(x: CGFloat(i) * (chipW + gap), y: 102, width: chipW, height: 36)
            }
        }

        advancedRowButton.frame = CGRect(x: 0, y: 154, width: pw, height: 46)
        advancedRowButton.viewWithTag(101)?.frame = CGRect(x: 14, y: 0, width: max(1, pw - 46), height: 46)
        advancedRowButton.viewWithTag(102)?.frame = CGRect(x: max(1, pw - 26), y: 16, width: 12, height: 14)

        resetButton.frame = CGRect(x: 0, y: 8, width: pw, height: 48)

        layoutColorRow(bgColorRow, swatch: bgSwatch, y: 4, width: pw)
        layoutColorRow(borderColorRow, swatch: borderSwatch, y: 56, width: pw)

        borderWidthLabel.frame = CGRect(x: 2, y: 112, width: max(1, pw - 4), height: 20)
        borderWidthSlider.frame = CGRect(x: 0, y: 132, width: pw, height: 28)

        radiusLabel.frame = CGRect(x: 2, y: 168, width: max(1, pw - 4), height: 20)
        radiusSlider.frame = CGRect(x: 0, y: 188, width: pw, height: 28)

        paddingLabel.frame = CGRect(x: 2, y: 224, width: max(1, pw - 4), height: 20)
        paddingSlider.frame = CGRect(x: 0, y: 244, width: pw, height: 28)

        shadowLabel.frame = CGRect(x: 2, y: 284, width: max(1, pw - 70), height: 32)
        let swSize = shadowSwitch.sizeThatFits(.zero)
        shadowSwitch.frame = CGRect(x: max(0, pw - swSize.width), y: 284 + (32 - swSize.height) * 0.5,
                                    width: swSize.width, height: swSize.height)
    }

    private func layoutColorRow(_ row: AccessoryButton, swatch: UIView, y: CGFloat, width: CGFloat) {
        row.frame = CGRect(x: 0, y: y, width: width, height: 44)
        row.viewWithTag(201)?.frame = CGRect(x: 14, y: 0, width: max(1, width - 86), height: 44)
        swatch.frame = CGRect(x: max(1, width - 56), y: 11, width: 22, height: 22)
        row.viewWithTag(202)?.frame = CGRect(x: max(1, width - 24), y: 15, width: 11, height: 14)
    }

    private func pageView(for p: Page) -> UIView {
        switch p {
        case .main: return mainView
        case .settings: return settingsView
        case .advanced: return advancedView
        case .bgColorPicker, .borderColorPicker: return embeddedPalette?.view ?? advancedView
        }
    }

    private func syncState(notifySize: Bool) {
        let isEmbedded = (page == .bgColorPicker || page == .borderColorPicker)
        titleLabel.isHidden = isEmbedded
        closeButton.isHidden = isEmbedded
        backButton.isHidden = isEmbedded || page == .main
        settingsButton.isHidden = isEmbedded || page != .main

        switch page {
        case .main:     titleLabel.text = "Textfeld-Stil"
        case .settings: titleLabel.text = "Einstellungen"
        case .advanced: titleLabel.text = "Erweitert"
        case .bgColorPicker, .borderColorPicker: break
        }

        if !notifySize {
            mainView.isHidden = (page != .main)
            settingsView.isHidden = (page != .settings)
            advancedView.isHidden = (page != .advanced)
        }

        let st = formatting.boxStyle
        previewCard.backgroundColor = (!st.isNone ? st.backgroundColorHex : nil).map { PenPalette.color($0) }
            ?? UIColor.black.withAlphaComponent(0.03)
        previewCard.layer.cornerRadius = st.isNone ? 8 : st.cornerRadiusPt
        previewCard.layer.borderWidth = (!st.isNone && st.borderWidthPt > 0) ? min(6, st.borderWidthPt) : 0.8
        previewCard.layer.borderColor = (!st.isNone && st.borderWidthPt > 0 && st.borderColorHex != nil)
            ? PenPalette.color(st.borderColorHex!).cgColor
            : UIColor.black.withAlphaComponent(0.10).cgColor
        previewCard.layer.shadowColor = UIColor.black.cgColor
        previewCard.layer.shadowOpacity = (!st.isNone && st.hasShadow) ? 0.16 : 0
        previewCard.layer.shadowRadius = (!st.isNone && st.hasShadow) ? 6 : 0
        previewCard.layer.shadowOffset = CGSize(width: 0, height: 2)
        previewLabel.font = TextToolPreferences.resolveFont(formatting, size: 17)
        previewLabel.textColor = PenPalette.color(formatting.colorHex)

        for (_, preset, btn) in presetChips {
            let active = preset.matchesVisually(st)
            btn.restingColor = active ? AppTheme.selected : AppTheme.modeRest
            btn.setTitleColor(active ? .white : AppTheme.ink, for: .normal)
        }

        let canReset = !st.isNone
        resetButton.isEnabled = canReset
        resetButton.alpha = canReset ? 1 : 0.42

        bgSwatch.backgroundColor = (!st.isNone ? st.backgroundColorHex : nil).map { PenPalette.color($0) } ?? .clear
        borderSwatch.backgroundColor = (!st.isNone ? st.borderColorHex : nil).map { PenPalette.color($0) } ?? .clear
        borderWidthLabel.text = "Rahmenbreite: \(String(format: "%.1f", st.borderWidthPt)) pt"
        borderWidthSlider.value = Float(st.borderWidthPt)
        radiusLabel.text = "Eckenradius: \(Int(st.cornerRadiusPt.rounded())) pt"
        radiusSlider.value = Float(st.cornerRadiusPt)
        paddingLabel.text = "Innenabstand: \(Int(st.paddingPt.rounded())) pt"
        paddingSlider.value = Float(max(4, st.paddingPt))
        shadowSwitch.isOn = !st.isNone && st.hasShadow

        switch page {
        case .main:     preferredContentSize = CGSize(width: 316, height: 274)
        case .settings: preferredContentSize = CGSize(width: 316, height: 132)
        case .advanced: preferredContentSize = CGSize(width: 316, height: 392)
        case .bgColorPicker, .borderColorPicker:
            preferredContentSize = embeddedPalette?.preferredContentSize ?? CGSize(width: 345, height: 350)
        }
        if notifySize && isViewLoaded && view.window != nil {
            onBubbleSizeChange?()
        }
        view.setNeedsLayout()
    }

    private func transitionTo(_ next: Page, forward: Bool, onComplete: (() -> Void)? = nil) {
        let outgoing = pageView(for: page)
        page = next
        syncState(notifySize: true)
        view.layoutIfNeeded()
        let incoming = pageView(for: next)
        animateTextPanelSlide(in: pageWindow, from: outgoing, to: incoming,
                              forward: forward, completion: onComplete)
    }

    private func openEmbeddedColorPicker(forBackground: Bool) {
        detachEmbeddedPalette()
        let initialHex = forBackground ? formatting.boxStyle.backgroundColorHex : formatting.boxStyle.borderColorHex
        let palette = PenPaletteViewController(family: .main, store: penStore,
                                               addingFromDock: false,
                                               initialColorHex: initialHex ?? "FFFFFF")
        palette.customTitle = forBackground ? "Hintergrundfarbe" : "Rahmenfarbe"
        palette.allowsClearColor = true
        palette.onBubbleDismiss = { [weak self] in self?.onBubbleDismiss?() }
        palette.onInteraction = { [weak self] v, p in self?.onInteraction?(v, p) }
        palette.onBubbleSizeChange = { [weak self] in
            guard let self, let pal = self.embeddedPalette else { return }
            self.preferredContentSize = pal.preferredContentSize
            self.onBubbleSizeChange?()
        }
        palette.onSelectionColor = { [weak self] hex in
            guard let self else { return }
            self.formatting.boxStyle.isNone = false
            if forBackground {
                self.formatting.boxStyle.backgroundColorHex = hex
            } else {
                self.formatting.boxStyle.borderColorHex = hex
                if self.formatting.boxStyle.borderWidthPt < 0.5 {
                    self.formatting.boxStyle.borderWidthPt = 1.5
                }
            }
            self.onChangeBoxStyle?(self.formatting.boxStyle)
        }
        palette.onClearColor = { [weak self] in
            guard let self else { return }
            if forBackground {
                self.formatting.boxStyle.backgroundColorHex = nil
            } else {
                self.formatting.boxStyle.borderColorHex = nil
                self.formatting.boxStyle.borderWidthPt = 0
            }
            if self.formatting.boxStyle.backgroundColorHex == nil &&
               self.formatting.boxStyle.borderColorHex == nil &&
               !self.formatting.boxStyle.hasShadow {
                self.formatting.boxStyle.isNone = true
            }
            self.onChangeBoxStyle?(self.formatting.boxStyle)
            self.returnFromEmbeddedColorPicker()
        }
        palette.embeddedBackHandler = { [weak self] in
            self?.returnFromEmbeddedColorPicker()
        }
        addChild(palette)
        pageWindow.addSubview(palette.view)
        palette.didMove(toParent: self)
        embeddedPalette = palette

        transitionTo(forBackground ? .bgColorPicker : .borderColorPicker, forward: true)
    }

    private func returnFromEmbeddedColorPicker() {
        let outgoing = embeddedPalette?.view
        page = .advanced
        syncState(notifySize: true)
        view.layoutIfNeeded()
        if let outgoing {
            animateTextPanelSlide(in: pageWindow, from: outgoing, to: advancedView, forward: false) { [weak self] in
                self?.detachEmbeddedPalette()
            }
        } else {
            detachEmbeddedPalette()
            advancedView.isHidden = false
        }
    }

    private func detachEmbeddedPalette() {
        guard let pal = embeddedPalette else { return }
        pal.willMove(toParent: nil)
        pal.view.removeFromSuperview()
        pal.removeFromParent()
        embeddedPalette = nil
    }

    @objc private func presetChipTapped(_ sender: AccessoryButton) {
        guard presetChips.indices.contains(sender.tag) else { return }
        onInteraction?(sender, sender.wasPressedByPencil)
        let style = presetChips[sender.tag].1
        formatting.boxStyle = style
        onChangeBoxStyle?(style)
        syncState(notifySize: false)
    }

    @objc private func openBgColorPicker() {
        onInteraction?(bgColorRow, bgColorRow.wasPressedByPencil)
        openEmbeddedColorPicker(forBackground: true)
    }

    @objc private func openBorderColorPicker() {
        onInteraction?(borderColorRow, borderColorRow.wasPressedByPencil)
        openEmbeddedColorPicker(forBackground: false)
    }

    @objc private func openAdvanced() {
        onInteraction?(advancedRowButton, advancedRowButton.wasPressedByPencil)
        transitionTo(.advanced, forward: true)
    }

    @objc private func settingsTapped() {
        onInteraction?(settingsButton, settingsButton.wasPressedByPencil)
        transitionTo(.settings, forward: true)
    }

    @objc private func backTapped() {
        onInteraction?(backButton, backButton.wasPressedByPencil)
        if page == .bgColorPicker || page == .borderColorPicker {
            returnFromEmbeddedColorPicker()
        } else {
            transitionTo(.main, forward: false)
        }
    }

    @objc private func advancedChanged() {
        formatting.boxStyle.isNone = false
        formatting.boxStyle.borderWidthPt = CGFloat((borderWidthSlider.value * 2).rounded() / 2)
        if formatting.boxStyle.borderWidthPt > 0 && formatting.boxStyle.borderColorHex == nil {
            formatting.boxStyle.borderColorHex = "1E293B"
        }
        formatting.boxStyle.cornerRadiusPt = CGFloat(radiusSlider.value.rounded())
        formatting.boxStyle.paddingPt = CGFloat(max(4, paddingSlider.value.rounded()))
        formatting.boxStyle.hasShadow = shadowSwitch.isOn
        onChangeBoxStyle?(formatting.boxStyle)
        syncState(notifySize: false)
    }

    @objc private func resetTapped() {
        onInteraction?(resetButton, resetButton.wasPressedByPencil)
        let alert = UIAlertController(title: "Textfeld-Stil zurücksetzen?",
                                      message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Zurücksetzen", style: .destructive) { [weak self] _ in
            guard let self else { return }
            self.formatting.boxStyle = .none
            self.onResetBoxStyle?()
            self.transitionTo(.main, forward: false)
        })
        present(alert, animated: true)
    }

    @objc private func closeTapped() {
        onInteraction?(closeButton, closeButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
    }
}

// MARK: - 7. Pin Tool Popover (V89 — Blattwerk Stecknadel Artwork)

final class TextPinPopoverViewController: UIViewController, BubbleHostedPanel {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?
    var onTogglePin: ((Bool) -> Void)?

    private var isPinned: Bool
    private let titleLabel = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let pinIcon = UIImageView()
    private let rowTitle = UILabel()
    private let toggleSwitch = UISwitch()
    private let hintLabel = UILabel()

    init(isPinned: Bool) {
        self.isPinned = isPinned
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 296, height: 164)
    }
    required init?(coder: NSCoder) { fatalError("Use init(isPinned:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        titleLabel.text = "Fixieren"
        titleLabel.font = AppTheme.futuraDemi(19)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        view.addSubview(titleLabel)

        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        view.addSubview(closeButton)

        pinIcon.contentMode = .scaleAspectFit
        view.addSubview(pinIcon)

        rowTitle.text = "Textwerkzeug fixieren"
        rowTitle.font = AppTheme.futuraDemi(15)
        rowTitle.textColor = AppTheme.ink
        view.addSubview(rowTitle)

        toggleSwitch.isOn = isPinned
        toggleSwitch.onTintColor = AppTheme.selected
        toggleSwitch.addTarget(self, action: #selector(switchChanged), for: .valueChanged)
        view.addSubview(toggleSwitch)

        hintLabel.text = "Bleibt nach dem Bearbeiten im Textwerkzeug, statt zum vorherigen Werkzeug zurückzukehren."
        hintLabel.font = UIFont.systemFont(ofSize: 12.5, weight: .regular)
        hintLabel.textColor = .secondaryLabel
        hintLabel.numberOfLines = 0
        view.addSubview(hintLabel)

        refreshPinIcon()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.hasDifferentColorAppearance(comparedTo: traitCollection) == true {
            refreshPinIcon()
        }
    }

    private func refreshPinIcon() {
        let isDark = traitCollection.userInterfaceStyle == .dark
        let name = isPinned ? "B03PinColor" : (isDark ? "B03PinWhite" : "B03PinBlack")
        pinIcon.image = UIImage(named: name, in: .module, compatibleWith: traitCollection)?
            .withRenderingMode(.alwaysOriginal)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        guard w > 1 else { return }
        titleLabel.frame = CGRect(x: 48, y: 15, width: max(1, w - 96), height: 30)
        closeButton.frame = CGRect(x: w - 58, y: 8, width: 46, height: 46)
        let swSize = toggleSwitch.sizeThatFits(.zero)
        pinIcon.frame = CGRect(x: 16, y: 65, width: 22, height: 22)
        rowTitle.frame = CGRect(x: 44, y: 60, width: max(1, w - 64 - swSize.width), height: 32)
        toggleSwitch.frame = CGRect(x: max(0, w - 16 - swSize.width), y: 60 + (32 - swSize.height) * 0.5,
                                    width: swSize.width, height: swSize.height)
        hintLabel.frame = CGRect(x: 16, y: 98, width: max(1, w - 32), height: 54)
    }

    @objc private func switchChanged() {
        isPinned = toggleSwitch.isOn
        refreshPinIcon()
        onTogglePin?(isPinned)
    }

    @objc private func closeTapped() {
        onInteraction?(closeButton, closeButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
    }
}

// MARK: - 8. Favorites / Saved Styles Popover (V89 — Zero Layout-Pass Mutation)

final class TextFavoritesPopoverViewController: UIViewController, BubbleHostedPanel {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?
    var onSaveCurrentFavorite: (() -> Void)?
    var onSaveAsDefault: (() -> Void)?
    var onApplyFavorite: ((TextFormatting) -> Void)?
    var onDeleteFavorite: ((Int) -> Void)?

    private var currentFormatting: TextFormatting
    private var favorites: [TextFormatting]

    private let titleLabel = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let saveFavoriteButton = RoundedActionButton(frame: .zero)
    private let saveDefaultButton = RoundedActionButton(frame: .zero)
    private let scrollView = UIScrollView()
    private let emptyLabel = UILabel()
    private var rowPairs: [(row: AccessoryButton, badge: UILabel, info: UILabel, del: AccessoryButton)] = []

    init(currentFormatting: TextFormatting, favorites: [TextFormatting]) {
        self.currentFormatting = currentFormatting
        self.favorites = favorites
        super.init(nibName: nil, bundle: nil)
        let listHeight: CGFloat = favorites.isEmpty ? 54 : min(210, CGFloat(favorites.count) * 52 + 8)
        preferredContentSize = CGSize(width: 296, height: 168 + listHeight)
    }
    required init?(coder: NSCoder) { fatalError("Use init(currentFormatting:favorites:)") }

    func reload(currentFormatting: TextFormatting, favorites: [TextFormatting]) {
        self.currentFormatting = currentFormatting
        self.favorites = favorites
        if isViewLoaded {
            rebuildRows()
            syncState(notifySize: true)
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        titleLabel.text = "Favoriten"
        titleLabel.font = AppTheme.futuraDemi(19)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        view.addSubview(titleLabel)

        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        view.addSubview(closeButton)

        saveFavoriteButton.layer.cornerRadius = 11
        saveFavoriteButton.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner,
                                                  .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        saveFavoriteButton.setLabel("Aktuellen Stil speichern", destructive: false)
        saveFavoriteButton.addTarget(self, action: #selector(saveFavoriteTapped), for: .touchUpInside)
        view.addSubview(saveFavoriteButton)

        saveDefaultButton.layer.cornerRadius = 11
        saveDefaultButton.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner,
                                                 .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        saveDefaultButton.setLabel("Als Standard festlegen", destructive: false)
        saveDefaultButton.addTarget(self, action: #selector(saveDefaultTapped), for: .touchUpInside)
        view.addSubview(saveDefaultButton)

        scrollView.showsVerticalScrollIndicator = true
        scrollView.contentInsetAdjustmentBehavior = .never
        view.addSubview(scrollView)

        emptyLabel.text = "Noch keine Favoriten gespeichert."
        emptyLabel.font = UIFont.systemFont(ofSize: 13)
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.textAlignment = .center
        view.addSubview(emptyLabel)

        rebuildRows()
        syncState(notifySize: false)
    }

    private func rebuildRows() {
        for pair in rowPairs {
            pair.row.removeFromSuperview()
            pair.del.removeFromSuperview()
        }
        rowPairs.removeAll()
        let trashCfg = UIImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        for (i, fav) in favorites.enumerated() {
            let row = AccessoryButton(frame: .zero)
            row.tag = i
            row.layer.cornerRadius = 10
            let active = (fav == currentFormatting)
            row.restingColor = active ? AppTheme.selected.withAlphaComponent(0.14) : AppTheme.modeRest
            row.addTarget(self, action: #selector(applyFavoriteTapped(_:)), for: .touchUpInside)

            let badge = UILabel()
            badge.text = "Aa"
            badge.textAlignment = .center
            badge.font = TextToolPreferences.resolveFont(fav, size: 15)
            badge.textColor = PenPalette.color(fav.colorHex)
            badge.backgroundColor = (!fav.boxStyle.isNone ? fav.boxStyle.backgroundColorHex : nil).map { PenPalette.color($0) }
                ?? UIColor.white.withAlphaComponent(0.7)
            badge.layer.cornerRadius = min(7, max(4, (fav.boxStyle.isNone ? 6 : fav.boxStyle.cornerRadiusPt) * 0.5))
            badge.layer.masksToBounds = true
            badge.layer.borderWidth = (!fav.boxStyle.isNone && fav.boxStyle.borderWidthPt > 0) ? min(2, fav.boxStyle.borderWidthPt) : 0.6
            badge.layer.borderColor = (!fav.boxStyle.isNone && fav.boxStyle.borderWidthPt > 0 && fav.boxStyle.borderColorHex != nil)
                ? PenPalette.color(fav.boxStyle.borderColorHex!).cgColor
                : UIColor.black.withAlphaComponent(0.12).cgColor
            badge.isUserInteractionEnabled = false
            row.addSubview(badge)

            let info = UILabel()
            info.text = "\(fav.fontFamily) · \(fav.fontSize) pt"
            info.font = UIFont.systemFont(ofSize: 13.5, weight: active ? .semibold : .medium)
            info.textColor = active ? AppTheme.selected : AppTheme.ink
            info.lineBreakMode = .byTruncatingTail
            info.isUserInteractionEnabled = false
            row.addSubview(info)

            let del = AccessoryButton(frame: .zero)
            del.tag = i
            del.layer.cornerRadius = 9
            del.setImage(UIImage(systemName: "trash", withConfiguration: trashCfg), for: .normal)
            del.tintColor = .systemRed
            del.addTarget(self, action: #selector(deleteFavoriteTapped(_:)), for: .touchUpInside)

            scrollView.addSubview(row)
            scrollView.addSubview(del)
            rowPairs.append((row, badge, info, del))
        }
        view.setNeedsLayout()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        let h = view.bounds.height
        guard w > 1, h > 1 else { return }
        titleLabel.frame = CGRect(x: 48, y: 15, width: max(1, w - 96), height: 30)
        closeButton.frame = CGRect(x: w - 58, y: 8, width: 46, height: 46)
        saveFavoriteButton.frame = CGRect(x: 14, y: 58, width: max(1, w - 28), height: 42)
        saveDefaultButton.frame = CGRect(x: 14, y: 106, width: max(1, w - 28), height: 42)
        scrollView.frame = CGRect(x: 14, y: 158, width: max(1, w - 28), height: max(1, h - 168))
        emptyLabel.frame = CGRect(x: 16, y: 168, width: max(1, w - 32), height: 32)

        let sw = scrollView.bounds.width
        let rowH: CGFloat = 48
        for (i, pair) in rowPairs.enumerated() {
            let y = CGFloat(i) * (rowH + 4)
            pair.row.frame = CGRect(x: 0, y: y, width: max(1, sw - 38), height: rowH)
            pair.badge.frame = CGRect(x: 8, y: 8, width: 34, height: 32)
            pair.info.frame = CGRect(x: 50, y: 6, width: max(1, sw - 96), height: 36)
            pair.del.frame = CGRect(x: max(0, sw - 34), y: y + 6, width: 34, height: 36)
        }
        scrollView.contentSize = CGSize(width: sw, height: CGFloat(rowPairs.count) * (rowH + 4) + 6)
    }

    private func syncState(notifySize: Bool) {
        let alreadySaved = favorites.contains(currentFormatting)
        saveFavoriteButton.isEnabled = !alreadySaved && favorites.count < 16
        saveFavoriteButton.alpha = saveFavoriteButton.isEnabled ? 1 : 0.45
        emptyLabel.isHidden = !favorites.isEmpty
        let listHeight: CGFloat = favorites.isEmpty ? 54 : min(210, CGFloat(favorites.count) * 52 + 8)
        preferredContentSize = CGSize(width: 296, height: 168 + listHeight)
        if notifySize && isViewLoaded && view.window != nil {
            onBubbleSizeChange?()
        }
    }

    @objc private func applyFavoriteTapped(_ sender: AccessoryButton) {
        guard favorites.indices.contains(sender.tag) else { return }
        onInteraction?(sender, sender.wasPressedByPencil)
        let fav = favorites[sender.tag]
        currentFormatting = fav
        onApplyFavorite?(fav)
        rebuildRows()
        syncState(notifySize: false)
    }

    @objc private func deleteFavoriteTapped(_ sender: AccessoryButton) {
        guard favorites.indices.contains(sender.tag) else { return }
        onInteraction?(sender, sender.wasPressedByPencil)
        onDeleteFavorite?(sender.tag)
    }

    @objc private func saveFavoriteTapped() {
        onInteraction?(saveFavoriteButton, saveFavoriteButton.wasPressedByPencil)
        onSaveCurrentFavorite?()
    }

    @objc private func saveDefaultTapped() {
        onInteraction?(saveDefaultButton, saveDefaultButton.wasPressedByPencil)
        onSaveAsDefault?()
    }

    @objc private func closeTapped() {
        onInteraction?(closeButton, closeButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
    }
}
