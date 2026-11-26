import UIKit

// MARK: - 1. Font Family Popover (V88 #15)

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
    private let backButton = AccessoryButton()
    private let settingsButton = AccessoryButton()
    private let scrollView = UIScrollView()
    private let settingsContainer = UIView()
    private let resetButton = RoundedActionButton()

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
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        titleLabel.font = AppTheme.futuraDemi(19)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        view.addSubview(titleLabel)

        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        view.addSubview(closeButton)

        backButton.setImage(UIImage(systemName: "chevron.left",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)), for: .normal)
        backButton.tintColor = AppTheme.ink
        backButton.layer.cornerRadius = 15
        backButton.addTarget(self, action: #selector(backTapped), for: .touchUpInside)
        view.addSubview(backButton)

        settingsButton.setImage(UIImage(systemName: "slider.horizontal.3",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)), for: .normal)
        settingsButton.tintColor = AppTheme.ink
        settingsButton.layer.cornerRadius = 15
        settingsButton.addTarget(self, action: #selector(settingsTapped), for: .touchUpInside)
        view.addSubview(settingsButton)

        scrollView.showsVerticalScrollIndicator = true
        scrollView.contentInsetAdjustmentBehavior = .never
        view.addSubview(scrollView)

        settingsContainer.isHidden = true
        view.addSubview(settingsContainer)

        resetButton.layer.cornerRadius = 12
        resetButton.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner,
                                           .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        resetButton.setLabel("Schriftart zurücksetzen", destructive: true)
        resetButton.addTarget(self, action: #selector(resetTapped), for: .touchUpInside)
        settingsContainer.addSubview(resetButton)

        refresh()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        titleLabel.frame = CGRect(x: 56, y: 15, width: w - 112, height: 30)
        closeButton.frame = CGRect(x: w - 58, y: 8, width: 46, height: 46)
        backButton.frame = CGRect(x: 10, y: 8, width: 46, height: 46)
        settingsButton.frame = backButton.frame
        scrollView.frame = CGRect(x: 10, y: 58, width: w - 20, height: max(0, view.bounds.height - 68))
        settingsContainer.frame = scrollView.frame
        resetButton.frame = CGRect(x: 2, y: 8, width: max(0, settingsContainer.bounds.width - 4), height: 48)
        layoutFontRows()
    }

    private func refresh() {
        titleLabel.text = showingSettings ? "Einstellungen" : "Schriftart"
        settingsButton.isHidden = showingSettings
        backButton.isHidden = !showingSettings
        scrollView.isHidden = showingSettings
        settingsContainer.isHidden = !showingSettings
        let canReset = selectedFamily != defaultFamily
        resetButton.isEnabled = canReset
        resetButton.alpha = canReset ? 1 : 0.42
        preferredContentSize = CGSize(width: 280, height: showingSettings ? 132 : 396)
        onBubbleSizeChange?()
        layoutFontRows()
    }

    private func layoutFontRows() {
        scrollView.subviews.forEach { $0.removeFromSuperview() }
        let rowH: CGFloat = 42
        let w = max(1, scrollView.bounds.width)
        for (i, family) in Self.availableFonts.enumerated() {
            let row = AccessoryButton(frame: CGRect(x: 0, y: CGFloat(i) * rowH, width: w, height: rowH - 2))
            row.layer.cornerRadius = 10
            let isSelected = (family == selectedFamily)
            row.restingColor = isSelected ? AppTheme.selected.withAlphaComponent(0.14) : .clear

            let lbl = UILabel(frame: CGRect(x: 12, y: 0, width: w - 46, height: rowH - 2))
            lbl.text = family == "System" ? "System (SF Pro)" : family
            lbl.font = TextToolPreferences.resolveFont(
                family: family, size: 16, bold: false, italic: false)
            lbl.textColor = isSelected ? AppTheme.selected : AppTheme.ink
            lbl.isUserInteractionEnabled = false
            row.addSubview(lbl)

            if isSelected {
                let check = UIImageView(image: UIImage(systemName: "checkmark",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .bold)))
                check.tintColor = AppTheme.selected
                check.frame = CGRect(x: w - 30, y: (rowH - 18) * 0.5, width: 18, height: 16)
                check.isUserInteractionEnabled = false
                row.addSubview(check)
            }

            row.addAction(UIAction { [weak self, weak row] _ in
                guard let self, let row else { return }
                self.onInteraction?(row, row.wasPressedByPencil)
                self.selectedFamily = family
                self.onSelectFont?(family)
                self.layoutFontRows()
            }, for: .touchUpInside)
            scrollView.addSubview(row)
        }
        scrollView.contentSize = CGSize(width: w, height: CGFloat(Self.availableFonts.count) * rowH + 8)
    }

    @objc private func settingsTapped() {
        onInteraction?(settingsButton, settingsButton.wasPressedByPencil)
        showingSettings = true
        refresh()
    }

    @objc private func backTapped() {
        onInteraction?(backButton, backButton.wasPressedByPencil)
        showingSettings = false
        refresh()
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
            self.refresh()
        })
        present(alert, animated: true)
    }

    @objc private func closeTapped() {
        onInteraction?(closeButton, closeButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
    }
}

// MARK: - 2. Font Size Popover (V88 #15)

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
    private let backButton = AccessoryButton()
    private let settingsButton = AccessoryButton()
    private let mainContainer = UIView()
    private let settingsContainer = UIView()

    private let minusButton = AccessoryButton()
    private let valueLabel = UILabel()
    private let plusButton = AccessoryButton()
    private let slider = UISlider()
    private var presetButtons: [AccessoryButton] = []
    private let resetButton = RoundedActionButton()

    private let presets: [Int] = [12, 16, 18, 25, 32, 48, 64]

    init(fontSize: Int, defaultSize: Int = TextToolPreferences.defaultFontSize) {
        self.fontSize = fontSize
        self.defaultSize = defaultSize
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 292, height: 224)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        titleLabel.font = AppTheme.futuraDemi(19)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        view.addSubview(titleLabel)

        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        view.addSubview(closeButton)

        backButton.setImage(UIImage(systemName: "chevron.left",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)), for: .normal)
        backButton.tintColor = AppTheme.ink
        backButton.layer.cornerRadius = 15
        backButton.addTarget(self, action: #selector(backTapped), for: .touchUpInside)
        view.addSubview(backButton)

        settingsButton.setImage(UIImage(systemName: "slider.horizontal.3",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)), for: .normal)
        settingsButton.tintColor = AppTheme.ink
        settingsButton.layer.cornerRadius = 15
        settingsButton.addTarget(self, action: #selector(settingsTapped), for: .touchUpInside)
        view.addSubview(settingsButton)

        view.addSubview(mainContainer)
        view.addSubview(settingsContainer)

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
            let btn = AccessoryButton()
            btn.tag = pt
            btn.layer.cornerRadius = 9
            btn.setTitle("\(pt)", for: .normal)
            btn.titleLabel?.font = UIFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
            btn.addAction(UIAction { [weak self, weak btn] _ in
                guard let self, let btn else { return }
                self.onInteraction?(btn, btn.wasPressedByPencil)
                self.applySize(pt)
            }, for: .touchUpInside)
            mainContainer.addSubview(btn)
            presetButtons.append(btn)
        }

        resetButton.layer.cornerRadius = 12
        resetButton.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner,
                                           .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        resetButton.setLabel("Schriftgröße zurücksetzen", destructive: true)
        resetButton.addTarget(self, action: #selector(resetTapped), for: .touchUpInside)
        settingsContainer.addSubview(resetButton)

        refresh()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        titleLabel.frame = CGRect(x: 56, y: 15, width: w - 112, height: 30)
        closeButton.frame = CGRect(x: w - 58, y: 8, width: 46, height: 46)
        backButton.frame = CGRect(x: 10, y: 8, width: 46, height: 46)
        settingsButton.frame = backButton.frame
        mainContainer.frame = CGRect(x: 14, y: 58, width: w - 28, height: max(0, view.bounds.height - 68))
        settingsContainer.frame = mainContainer.frame

        let mw = mainContainer.bounds.width
        minusButton.frame = CGRect(x: 0, y: 4, width: 42, height: 38)
        plusButton.frame = CGRect(x: mw - 42, y: 4, width: 42, height: 38)
        valueLabel.frame = CGRect(x: 48, y: 4, width: mw - 96, height: 38)
        slider.frame = CGRect(x: 0, y: 54, width: mw, height: 32)

        let gap: CGFloat = 5
        let chipW = (mw - gap * CGFloat(presetButtons.count - 1)) / CGFloat(presetButtons.count)
        for (i, btn) in presetButtons.enumerated() {
            btn.frame = CGRect(x: CGFloat(i) * (chipW + gap), y: 104, width: chipW, height: 36)
        }

        resetButton.frame = CGRect(x: 0, y: 8, width: mw, height: 48)
    }

    private func applySize(_ value: Int) {
        let clamped = max(TextToolPreferences.minFontSize, min(TextToolPreferences.maxFontSize, value))
        fontSize = clamped
        onChangeSize?(clamped)
        refresh()
    }

    private func refresh() {
        titleLabel.text = showingSettings ? "Einstellungen" : "Schriftgröße"
        settingsButton.isHidden = showingSettings
        backButton.isHidden = !showingSettings
        mainContainer.isHidden = showingSettings
        settingsContainer.isHidden = !showingSettings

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
        onBubbleSizeChange?()
    }

    @objc private func decrementTapped() {
        onInteraction?(minusButton, minusButton.wasPressedByPencil)
        applySize(fontSize - 2)
    }
    @objc private func incrementTapped() {
        onInteraction?(plusButton, plusButton.wasPressedByPencil)
        applySize(fontSize + 2)
    }
    @objc private func sliderChanged() {
        applySize(Int(slider.value.rounded()))
    }
    @objc private func settingsTapped() {
        onInteraction?(settingsButton, settingsButton.wasPressedByPencil)
        showingSettings = true
        refresh()
    }
    @objc private func backTapped() {
        onInteraction?(backButton, backButton.wasPressedByPencil)
        showingSettings = false
        refresh()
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
            self.refresh()
        })
        present(alert, animated: true)
    }
    @objc private func closeTapped() {
        onInteraction?(closeButton, closeButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
    }
}

// MARK: - 3. Text Alignment Popover (V88 #15)

final class TextAlignmentPopoverViewController: UIViewController, BubbleHostedPanel {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?
    var onSelectAlignment: ((TextAlignmentMode) -> Void)?

    private var alignment: TextAlignmentMode
    private let titleLabel = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)
    private var buttons: [(TextAlignmentMode, AccessoryButton)] = []

    init(alignment: TextAlignmentMode) {
        self.alignment = alignment
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 248, height: 126)
    }
    required init?(coder: NSCoder) { fatalError() }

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

        let cfg = UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)
        let items: [(TextAlignmentMode, String, String)] = [
            (.left, "text.alignleft", "Linksbündig"),
            (.center, "text.aligncenter", "Zentriert"),
            (.right, "text.alignright", "Rechtsbündig")
        ]
        for (mode, sym, label) in items {
            let btn = AccessoryButton()
            btn.layer.cornerRadius = 11
            btn.accessibilityLabel = label
            btn.setImage(UIImage(systemName: sym, withConfiguration: cfg), for: .normal)
            btn.addAction(UIAction { [weak self, weak btn] _ in
                guard let self, let btn else { return }
                self.onInteraction?(btn, btn.wasPressedByPencil)
                self.alignment = mode
                self.onSelectAlignment?(mode)
                self.refresh()
            }, for: .touchUpInside)
            view.addSubview(btn)
            buttons.append((mode, btn))
        }
        refresh()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        titleLabel.frame = CGRect(x: 48, y: 15, width: w - 96, height: 30)
        closeButton.frame = CGRect(x: w - 58, y: 8, width: 46, height: 46)
        let pad: CGFloat = 14
        let gap: CGFloat = 8
        let btnW = (w - pad * 2 - gap * 2) / 3
        for (i, (_, btn)) in buttons.enumerated() {
            btn.frame = CGRect(x: pad + CGFloat(i) * (btnW + gap), y: 62, width: btnW, height: 46)
        }
    }

    private func refresh() {
        for (mode, btn) in buttons {
            let active = (mode == alignment)
            btn.restingColor = active ? AppTheme.selected : AppTheme.modeRest
            btn.tintColor = active ? .white : AppTheme.ink
        }
    }

    @objc private func closeTapped() {
        onInteraction?(closeButton, closeButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
    }
}

// MARK: - 4. Text Style (B / I / U / S) Popover (V88 #15)

final class TextFormattingPopoverViewController: UIViewController, BubbleHostedPanel {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?
    var onChangeFormatting: ((TextFormatting) -> Void)?

    private var formatting: TextFormatting
    private let titleLabel = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let boldButton = AccessoryButton()
    private let italicButton = AccessoryButton()
    private let underlineButton = AccessoryButton()
    private let strikeButton = AccessoryButton()

    init(formatting: TextFormatting) {
        self.formatting = formatting
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 274, height: 126)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        titleLabel.text = "Stil"
        titleLabel.font = AppTheme.futuraDemi(19)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        view.addSubview(titleLabel)

        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        view.addSubview(closeButton)

        let cfg = UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        let setup: [(AccessoryButton, String, String, () -> Void)] = [
            (boldButton, "bold", "Fett", { [weak self] in self?.formatting.isBold.toggle() }),
            (italicButton, "italic", "Kursiv", { [weak self] in self?.formatting.isItalic.toggle() }),
            (underlineButton, "underline", "Unterstrichen", { [weak self] in self?.formatting.isUnderline.toggle() }),
            (strikeButton, "strikethrough", "Durchgestrichen", { [weak self] in self?.formatting.isStrikethrough.toggle() })
        ]
        for (btn, sym, label, toggle) in setup {
            btn.layer.cornerRadius = 11
            btn.accessibilityLabel = label
            btn.setImage(UIImage(systemName: sym, withConfiguration: cfg), for: .normal)
            btn.addAction(UIAction { [weak self, weak btn] _ in
                guard let self, let btn else { return }
                self.onInteraction?(btn, btn.wasPressedByPencil)
                toggle()
                self.onChangeFormatting?(self.formatting)
                self.refresh()
            }, for: .touchUpInside)
            view.addSubview(btn)
        }
        refresh()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        titleLabel.frame = CGRect(x: 48, y: 15, width: w - 96, height: 30)
        closeButton.frame = CGRect(x: w - 58, y: 8, width: 46, height: 46)
        let pad: CGFloat = 14
        let gap: CGFloat = 8
        let all = [boldButton, italicButton, underlineButton, strikeButton]
        let btnW = (w - pad * 2 - gap * CGFloat(all.count - 1)) / CGFloat(all.count)
        for (i, btn) in all.enumerated() {
            btn.frame = CGRect(x: pad + CGFloat(i) * (btnW + gap), y: 62, width: btnW, height: 46)
        }
    }

    private func refresh() {
        let pairs: [(AccessoryButton, Bool)] = [
            (boldButton, formatting.isBold),
            (italicButton, formatting.isItalic),
            (underlineButton, formatting.isUnderline),
            (strikeButton, formatting.isStrikethrough)
        ]
        for (btn, active) in pairs {
            btn.restingColor = active ? AppTheme.selected : AppTheme.modeRest
            btn.tintColor = active ? .white : AppTheme.ink
        }
    }

    @objc private func closeTapped() {
        onInteraction?(closeButton, closeButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
    }
}

// MARK: - 5. Textfeld-Stil Popover with Slide-in "Erweitert" & Embedded Color Pickers (V88 #15)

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
    private let backButton = AccessoryButton()
    private let settingsButton = AccessoryButton()
    private let pageWindow = UIView()
    private let contentHolder = UIView()

    // Main page views
    private let mainView = UIView()
    private let previewCard = UIView()
    private let previewLabel = UILabel()
    private var presetChips: [(String, TextBoxStyle, AccessoryButton)] = []
    private let advancedRowButton = AccessoryButton()

    // Settings page
    private let settingsView = UIView()
    private let resetButton = RoundedActionButton()

    // Advanced ("Erweitert") page
    private let advancedView = UIView()
    private let bgColorRow = AccessoryButton()
    private let bgSwatch = UIView()
    private let borderColorRow = AccessoryButton()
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
        preferredContentSize = CGSize(width: 316, height: 294)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        titleLabel.font = AppTheme.futuraDemi(19)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        view.addSubview(titleLabel)

        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        view.addSubview(closeButton)

        backButton.setImage(UIImage(systemName: "chevron.left",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)), for: .normal)
        backButton.tintColor = AppTheme.ink
        backButton.layer.cornerRadius = 15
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
        pageWindow.addSubview(contentHolder)

        buildMainPage()
        buildSettingsPage()
        buildAdvancedPage()

        contentHolder.addSubview(mainView)
        contentHolder.addSubview(settingsView)
        contentHolder.addSubview(advancedView)

        refresh()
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
        for (label, style) in stylePresets {
            let btn = AccessoryButton()
            btn.layer.cornerRadius = 9
            btn.setTitle(label, for: .normal)
            btn.titleLabel?.font = AppTheme.futuraDemi(12)
            btn.addAction(UIAction { [weak self, weak btn] _ in
                guard let self, let btn else { return }
                self.onInteraction?(btn, btn.wasPressedByPencil)
                self.formatting.boxStyle = style
                self.onChangeBoxStyle?(style)
                self.refresh()
            }, for: .touchUpInside)
            mainView.addSubview(btn)
            presetChips.append((label, style, btn))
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
        configureColorRow(bgColorRow, title: "Hintergrundfarbe", swatch: bgSwatch) { [weak self] in
            self?.openEmbeddedColorPicker(forBackground: true)
        }
        advancedView.addSubview(bgColorRow)

        configureColorRow(borderColorRow, title: "Rahmenfarbe", swatch: borderSwatch) { [weak self] in
            self?.openEmbeddedColorPicker(forBackground: false)
        }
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

        paddingSlider.minimumValue = 0; paddingSlider.maximumValue = 20
        paddingSlider.tintColor = AppTheme.selected
        paddingSlider.addTarget(self, action: #selector(advancedChanged), for: .valueChanged)
        advancedView.addSubview(paddingSlider)

        shadowSwitch.onTintColor = AppTheme.selected
        shadowSwitch.addTarget(self, action: #selector(advancedChanged), for: .valueChanged)
        advancedView.addSubview(shadowSwitch)
    }

    private func configureColorRow(_ button: AccessoryButton, title: String,
                                   swatch: UIView, action: @escaping () -> Void) {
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

        button.addAction(UIAction { [weak self, weak button] _ in
            guard let self, let button else { return }
            self.onInteraction?(button, button.wasPressedByPencil)
            action()
        }, for: .touchUpInside)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        let isEmbedded = (page == .bgColorPicker || page == .borderColorPicker)
        titleLabel.frame = CGRect(x: 56, y: 15, width: w - 112, height: 30)
        closeButton.frame = CGRect(x: w - 58, y: 8, width: 46, height: 46)
        backButton.frame = CGRect(x: 10, y: 8, width: 46, height: 46)
        settingsButton.frame = backButton.frame

        pageWindow.frame = isEmbedded
            ? view.bounds
            : CGRect(x: 12, y: 56, width: w - 24, height: max(0, view.bounds.height - 64))
        contentHolder.frame = pageWindow.bounds
        mainView.frame = contentHolder.bounds
        settingsView.frame = contentHolder.bounds
        advancedView.frame = contentHolder.bounds
        embeddedPalette?.view.frame = contentHolder.bounds

        // Main layout
        let mw = mainView.bounds.width
        previewCard.frame = CGRect(x: 24, y: 10, width: mw - 48, height: 74)
        let pad = min(18, formatting.boxStyle.isNone ? 6.0 : formatting.boxStyle.paddingPt)
        previewLabel.frame = previewCard.bounds.insetBy(dx: pad, dy: 4)

        let gap: CGFloat = 6
        let chipW = (mw - gap * CGFloat(presetChips.count - 1)) / CGFloat(presetChips.count)
        for (i, (_, _, btn)) in presetChips.enumerated() {
            btn.frame = CGRect(x: CGFloat(i) * (chipW + gap), y: 102, width: chipW, height: 36)
        }

        advancedRowButton.frame = CGRect(x: 0, y: 154, width: mw, height: 46)
        advancedRowButton.viewWithTag(101)?.frame = CGRect(x: 14, y: 0, width: mw - 46, height: 46)
        advancedRowButton.viewWithTag(102)?.frame = CGRect(x: mw - 26, y: 16, width: 12, height: 14)

        // Settings layout
        resetButton.frame = CGRect(x: 0, y: 8, width: mw, height: 48)

        // Advanced layout
        layoutColorRow(bgColorRow, swatch: bgSwatch, y: 4, width: mw)
        layoutColorRow(borderColorRow, swatch: borderSwatch, y: 56, width: mw)

        borderWidthLabel.frame = CGRect(x: 2, y: 112, width: mw - 4, height: 20)
        borderWidthSlider.frame = CGRect(x: 0, y: 132, width: mw, height: 28)

        radiusLabel.frame = CGRect(x: 2, y: 168, width: mw - 4, height: 20)
        radiusSlider.frame = CGRect(x: 0, y: 188, width: mw, height: 28)

        paddingLabel.frame = CGRect(x: 2, y: 224, width: mw - 4, height: 20)
        paddingSlider.frame = CGRect(x: 0, y: 244, width: mw, height: 28)

        shadowLabel.frame = CGRect(x: 2, y: 284, width: mw - 70, height: 32)
        let swSize = shadowSwitch.sizeThatFits(.zero)
        shadowSwitch.frame = CGRect(x: mw - swSize.width, y: 284 + (32 - swSize.height) * 0.5,
                                    width: swSize.width, height: swSize.height)
    }

    private func layoutColorRow(_ row: AccessoryButton, swatch: UIView, y: CGFloat, width: CGFloat) {
        row.frame = CGRect(x: 0, y: y, width: width, height: 44)
        row.viewWithTag(201)?.frame = CGRect(x: 14, y: 0, width: width - 86, height: 44)
        swatch.frame = CGRect(x: width - 56, y: 11, width: 22, height: 22)
        row.viewWithTag(202)?.frame = CGRect(x: width - 24, y: 15, width: 11, height: 14)
    }

    private func refresh() {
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

        mainView.isHidden = (page != .main)
        settingsView.isHidden = (page != .settings)
        advancedView.isHidden = (page != .advanced)

        // Update preview card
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

        // Update advanced controls
        bgSwatch.backgroundColor = (!st.isNone ? st.backgroundColorHex : nil).map { PenPalette.color($0) } ?? .clear
        borderSwatch.backgroundColor = (!st.isNone ? st.borderColorHex : nil).map { PenPalette.color($0) } ?? .clear
        borderWidthLabel.text = "Rahmenbreite: \(String(format: "%.1f", st.borderWidthPt)) pt"
        borderWidthSlider.value = Float(st.borderWidthPt)
        radiusLabel.text = "Eckenradius: \(Int(st.cornerRadiusPt.rounded())) pt"
        radiusSlider.value = Float(st.cornerRadiusPt)
        paddingLabel.text = "Innenabstand: \(Int(st.paddingPt.rounded())) pt"
        paddingSlider.value = Float(st.paddingPt)
        shadowSwitch.isOn = !st.isNone && st.hasShadow

        switch page {
        case .main:     preferredContentSize = CGSize(width: 316, height: 274)
        case .settings: preferredContentSize = CGSize(width: 316, height: 132)
        case .advanced: preferredContentSize = CGSize(width: 316, height: 392)
        case .bgColorPicker, .borderColorPicker:
            preferredContentSize = embeddedPalette?.preferredContentSize ?? CGSize(width: 345, height: 350)
        }
        onBubbleSizeChange?()
        view.setNeedsLayout()
    }

    private func slideTransition(forward: Bool, change: () -> Void) {
        view.layoutIfNeeded()
        let snapshot = contentHolder.snapshotView(afterScreenUpdates: false)
        snapshot?.frame = pageWindow.bounds
        if let snapshot { pageWindow.addSubview(snapshot) }
        change()
        refresh()
        view.layoutIfNeeded()
        let shift = max(240, pageWindow.bounds.width) * (forward ? 1 : -1)
        contentHolder.transform = CGAffineTransform(translationX: shift, y: 0)
        UIView.animate(withDuration: 0.24, delay: 0, options: [.curveEaseOut]) {
            self.contentHolder.transform = .identity
            snapshot?.transform = CGAffineTransform(translationX: -shift, y: 0)
            snapshot?.alpha = 0
        } completion: { _ in
            snapshot?.removeFromSuperview()
        }
    }

    private func openEmbeddedColorPicker(forBackground: Bool) {
        detachEmbeddedPalette()
        let initialHex = forBackground ? formatting.boxStyle.backgroundColorHex : formatting.boxStyle.borderColorHex
        let palette = PenPaletteViewController(family: .main, store: penStore,
                                               addingFromDock: false,
                                               initialColorHex: initialHex ?? "FFFFFF")
        palette.customTitle = forBackground ? "Hintergrundfarbe" : "Rahmenfarbe"
        palette.allowsClearColor = true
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
        contentHolder.addSubview(palette.view)
        palette.didMove(toParent: self)
        embeddedPalette = palette

        slideTransition(forward: true) {
            self.page = forBackground ? .bgColorPicker : .borderColorPicker
        }
    }

    private func returnFromEmbeddedColorPicker() {
        slideTransition(forward: false) {
            self.detachEmbeddedPalette()
            self.page = .advanced
        }
    }

    private func detachEmbeddedPalette() {
        guard let pal = embeddedPalette else { return }
        pal.willMove(toParent: nil)
        pal.view.removeFromSuperview()
        pal.removeFromParent()
        embeddedPalette = nil
    }

    @objc private func openAdvanced() {
        onInteraction?(advancedRowButton, advancedRowButton.wasPressedByPencil)
        slideTransition(forward: true) { self.page = .advanced }
    }

    @objc private func settingsTapped() {
        onInteraction?(settingsButton, settingsButton.wasPressedByPencil)
        slideTransition(forward: true) { self.page = .settings }
    }

    @objc private func backTapped() {
        onInteraction?(backButton, backButton.wasPressedByPencil)
        slideTransition(forward: false) {
            self.detachEmbeddedPalette()
            self.page = .main
        }
    }

    @objc private func advancedChanged() {
        formatting.boxStyle.isNone = false
        formatting.boxStyle.borderWidthPt = CGFloat((borderWidthSlider.value * 2).rounded() / 2)
        if formatting.boxStyle.borderWidthPt > 0 && formatting.boxStyle.borderColorHex == nil {
            formatting.boxStyle.borderColorHex = "1E293B"
        }
        formatting.boxStyle.cornerRadiusPt = CGFloat(radiusSlider.value.rounded())
        formatting.boxStyle.paddingPt = CGFloat(paddingSlider.value.rounded())
        formatting.boxStyle.hasShadow = shadowSwitch.isOn
        onChangeBoxStyle?(formatting.boxStyle)
        refresh()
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
            self.slideTransition(forward: false) { self.page = .main }
        })
        present(alert, animated: true)
    }

    @objc private func closeTapped() {
        onInteraction?(closeButton, closeButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
    }
}

// MARK: - 6. Pin Tool Popover (V88 #15)

final class TextPinPopoverViewController: UIViewController, BubbleHostedPanel {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?
    var onTogglePin: ((Bool) -> Void)?

    private var isPinned: Bool
    private let titleLabel = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let rowTitle = UILabel()
    private let toggleSwitch = UISwitch()
    private let hintLabel = UILabel()

    init(isPinned: Bool) {
        self.isPinned = isPinned
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 288, height: 162)
    }
    required init?(coder: NSCoder) { fatalError() }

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
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        titleLabel.frame = CGRect(x: 48, y: 15, width: w - 96, height: 30)
        closeButton.frame = CGRect(x: w - 58, y: 8, width: 46, height: 46)
        let swSize = toggleSwitch.sizeThatFits(.zero)
        rowTitle.frame = CGRect(x: 16, y: 60, width: w - 36 - swSize.width, height: 32)
        toggleSwitch.frame = CGRect(x: w - 16 - swSize.width, y: 60 + (32 - swSize.height) * 0.5,
                                    width: swSize.width, height: swSize.height)
        hintLabel.frame = CGRect(x: 16, y: 98, width: w - 32, height: 52)
    }

    @objc private func switchChanged() {
        isPinned = toggleSwitch.isOn
        onTogglePin?(isPinned)
    }

    @objc private func closeTapped() {
        onInteraction?(closeButton, closeButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
    }
}

// MARK: - 7. Favorites / Saved Styles Popover (V88 #15)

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
    private let saveFavoriteButton = RoundedActionButton()
    private let saveDefaultButton = RoundedActionButton()
    private let scrollView = UIScrollView()
    private let emptyLabel = UILabel()

    init(currentFormatting: TextFormatting, favorites: [TextFormatting]) {
        self.currentFormatting = currentFormatting
        self.favorites = favorites
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 296, height: 320)
    }
    required init?(coder: NSCoder) { fatalError() }

    func reload(currentFormatting: TextFormatting, favorites: [TextFormatting]) {
        self.currentFormatting = currentFormatting
        self.favorites = favorites
        refresh()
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

        refresh()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        titleLabel.frame = CGRect(x: 48, y: 15, width: w - 96, height: 30)
        closeButton.frame = CGRect(x: w - 58, y: 8, width: 46, height: 46)
        saveFavoriteButton.frame = CGRect(x: 14, y: 58, width: w - 28, height: 42)
        saveDefaultButton.frame = CGRect(x: 14, y: 106, width: w - 28, height: 42)
        scrollView.frame = CGRect(x: 14, y: 158, width: w - 28, height: max(0, view.bounds.height - 168))
        emptyLabel.frame = CGRect(x: 16, y: 168, width: w - 32, height: 32)
        layoutRows()
    }

    private func refresh() {
        let alreadySaved = favorites.contains(currentFormatting)
        saveFavoriteButton.isEnabled = !alreadySaved && favorites.count < 16
        saveFavoriteButton.alpha = saveFavoriteButton.isEnabled ? 1 : 0.45
        emptyLabel.isHidden = !favorites.isEmpty
        let listHeight: CGFloat = favorites.isEmpty ? 54 : min(210, CGFloat(favorites.count) * 52 + 8)
        preferredContentSize = CGSize(width: 296, height: 168 + listHeight)
        onBubbleSizeChange?()
        layoutRows()
    }

    private func layoutRows() {
        scrollView.subviews.forEach { $0.removeFromSuperview() }
        let w = max(1, scrollView.bounds.width)
        let rowH: CGFloat = 48
        for (i, fav) in favorites.enumerated() {
            let y = CGFloat(i) * (rowH + 4)
            let row = AccessoryButton(frame: CGRect(x: 0, y: y, width: w - 38, height: rowH))
            row.layer.cornerRadius = 10
            let active = (fav == currentFormatting)
            row.restingColor = active ? AppTheme.selected.withAlphaComponent(0.14) : AppTheme.modeRest

            // Mini styled preview swatch
            let badge = UILabel(frame: CGRect(x: 8, y: 8, width: 34, height: 32))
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

            let info = UILabel(frame: CGRect(x: 50, y: 6, width: max(1, w - 96), height: 36))
            info.text = "\(fav.fontFamily) · \(fav.fontSize) pt"
            info.font = UIFont.systemFont(ofSize: 13.5, weight: active ? .semibold : .medium)
            info.textColor = active ? AppTheme.selected : AppTheme.ink
            info.lineBreakMode = .byTruncatingTail
            info.isUserInteractionEnabled = false
            row.addSubview(info)

            row.addAction(UIAction { [weak self, weak row] _ in
                guard let self, let row else { return }
                self.onInteraction?(row, row.wasPressedByPencil)
                self.currentFormatting = fav
                self.onApplyFavorite?(fav)
                self.refresh()
            }, for: .touchUpInside)
            scrollView.addSubview(row)

            let del = AccessoryButton(frame: CGRect(x: w - 34, y: y + 6, width: 34, height: 36))
            del.layer.cornerRadius = 9
            del.setImage(UIImage(systemName: "trash",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .medium)), for: .normal)
            del.tintColor = .systemRed
            del.addAction(UIAction { [weak self, weak del] _ in
                guard let self, let del else { return }
                self.onInteraction?(del, del.wasPressedByPencil)
                self.onDeleteFavorite?(i)
            }, for: .touchUpInside)
            scrollView.addSubview(del)
        }
        scrollView.contentSize = CGSize(width: w, height: CGFloat(favorites.count) * (rowH + 4) + 6)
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
