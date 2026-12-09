import UIKit

// A child panel in the shared AccessoryBubble, with the Lasso HSV picker.
// The preset grid supports long-drag sorting and confirmed hold removal.
final class PenPaletteViewController: UIViewController, BubbleHostedPanel {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    private let family: PenFamily
    private let store: PenSettingsStore
    private let addingFromDock: Bool
    var onChange: (() -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?
    var onSelectionColor: ((String) -> Void)?
    /// V201 (#33): in Lasso mode the presets are a *read-only* source of colours — they must
    /// never be re-sorted, renamed or deleted, because that mutates the pen tool's palette.
    var isSelectionPaletteLocked = false
    /// V88 (#15): Optional custom header title (e.g. "Farbe", "Hintergrundfarbe", "Rahmenfarbe").
    var customTitle: String?
    /// V88 (#15): Single red reset button mode for Text Tool's color settings.
    var singleResetTitle: String?
    var isSingleResetEnabled: (() -> Bool)?
    var onSingleReset: (() -> Void)?
    /// V88 (#15): Embedded slide-in mode inside Textfeld-Stil ("Erweitert").
    var embeddedBackHandler: (() -> Void)?
    /// V91 (#16): Hide top-left Settings button for the Text Tool color palette exception.
    var hideSettingsButton: Bool = false
    var allowsClearColor: Bool = false
    var onClearColor: (() -> Void)?
    var selectionFill: Int? { didSet {
        if let selectionFill, isViewLoaded {
            fillLabel.text = "Ausfüllen: \(selectionFill * 10)%"
            if !fillSlider.isTracking {
                fillSlider.setValue(Float(selectionFill), animated: false)
            }
        }
    } }
    var onSelectionFill: ((Int) -> Void)?
    /// V187 (#8): When ONLY closed Highlighter shapes are selected in Lasso, show a simple
    /// On/Off `Ausfüllen` switch instead of an opacity slider.
    var selectionFillSwitchOnly: Bool? { didSet {
        if let on = selectionFillSwitchOnly, isViewLoaded {
            formsFillSwitch.isOn = on
        }
    } }
    var onSelectionFillToggle: ((Bool) -> Void)?
    /// V96 (#12): Optional Forms-tool Fill toggle + opacity slider at the bottom of the color popover.
    var formsFillEnabled: Bool? { didSet { if isViewLoaded { syncFormsFillControls() } } }
    var formsFillOpacityStep: Int = 0 { didSet { if isViewLoaded { syncFormsFillControls() } } }
    var onFormsFillChange: ((Bool, Int) -> Void)?
    var onRemoveSelectedColor: ((Int, @escaping () -> Void) -> Void)?
    private let fillDivider = UIView()
    private let formsFillTitleLabel = UILabel()
    private let formsFillSwitch = PencilSwitch(frame: CGRect(x: 0, y: 0, width: 58, height: 34))
    private let fillLabel = UILabel()
    private let fillSlider = UISlider()
    private var fillTicks: [UIView] = []
    private let fillFeedback = UISelectionFeedbackGenerator()
    private var reorderCanvasStorage: UIFeedbackGenerator?
    @available(iOS 17.5, *)
    private var reorderCanvas: UICanvasFeedbackGenerator {
        if let cached = reorderCanvasStorage as? UICanvasFeedbackGenerator { return cached }
        let generator = UICanvasFeedbackGenerator(view: grid)
        reorderCanvasStorage = generator
        return generator
    }
    private lazy var reorderFeedback: UISelectionFeedbackGenerator = {
        if #available(iOS 17.5, *) { return UISelectionFeedbackGenerator(view: grid) }
        return UISelectionFeedbackGenerator()
    }()
    private lazy var optionFeedback: UISelectionFeedbackGenerator = {
        if #available(iOS 17.5, *) { return UISelectionFeedbackGenerator(view: view) }
        return UISelectionFeedbackGenerator()
    }()
    private func selectedOption() {
        optionFeedback.selectionChanged()
        optionFeedback.prepare()
    }
    private let titleLabel = UILabel()
    private let close = GlassCloseButton(frame: .zero)
    private let back = GlassBackButton(frame: .zero)
    private let optionsButton = GlassBackButton(frame: .zero)
    private let tabs = UISegmentedControl(items: ["Farbpalette", "Angepasst"])
    private let pageWindow = UIView()
    private let contentHolder = UIView()
    private let grid = UIScrollView()
    private let custom = UIView()
    private let addPreset = AccessoryButton(frame: .zero)
    private let eyedropper = AccessoryButton(frame: .zero)
    private var screenEyedropper: ScreenEyedropper?
    private weak var detachedHint: UIView?
    private var picker: LassoColorPickerViewController?
    private var settingPage = false
    private var addingPreset = false
    private var customColor = UIColor.black
    private var dragIndex: Int?
    private var dragged = false
    private var dragGhost: UIView?
    private var dragGhostTrashIcon: UIImageView?
    private var dragGhostOriginalColor: UIColor = .clear
    private var dragOutsidePopover = false
    private var gridLayoutWidth: CGFloat = -1

    init(family: PenFamily, store: PenSettingsStore, addingFromDock: Bool = false,
         initialColorHex: String? = nil) {
        self.family = family
        self.store = store
        self.addingFromDock = addingFromDock
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 345, height: 350)
        if let initialColorHex {
            customColor = PenPalette.color(initialColorHex)
        } else {
            let state = store.options(family)
            customColor = PenPalette.color(state.colors[state.activeColor])
        }
    }
    required init?(coder: NSCoder) { fatalError("Use init(family:store:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear // Shared AccessoryBubble draws the sole surface.
        view.layer.cornerRadius = 22
        view.clipsToBounds = false // Let native Glass edges and the popover shadow breathe.
        pageWindow.clipsToBounds = true
        view.addSubview(pageWindow)
        fillDivider.backgroundColor = AppTheme.border
        fillDivider.isHidden = true
        view.addSubview(fillDivider)
        formsFillTitleLabel.font = AppTheme.futuraDemi(15)
        formsFillTitleLabel.textColor = AppTheme.ink
        formsFillTitleLabel.text = "Füllung"
        formsFillTitleLabel.isHidden = true
        view.addSubview(formsFillTitleLabel)
        formsFillSwitch.accessibilityLabel = "Füllung"
        formsFillSwitch.isHidden = true
        formsFillSwitch.addTarget(self, action: #selector(toggleFormsFill(_:)), for: .valueChanged)
        view.addSubview(formsFillSwitch)
        fillLabel.font = AppTheme.futuraDemi(14)
        fillLabel.textColor = AppTheme.ink
        view.addSubview(fillLabel)
        fillSlider.minimumValue = 0
        fillSlider.maximumValue = 10
        fillSlider.isContinuous = true
        fillSlider.accessibilityLabel = "Ausfüllen in zehn Stufen"
        fillSlider.addTarget(self, action: #selector(updateFill(_:)), for: .valueChanged)
        fillSlider.addTarget(self, action: #selector(settleFillSlider(_:)),
                             for: [.touchUpInside, .touchUpOutside, .touchCancel])
        view.addSubview(fillSlider)
        pageWindow.addSubview(contentHolder)
        titleLabel.font = AppTheme.futuraDemi(20)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        view.addSubview(titleLabel)
        close.addTarget(self, action: #selector(closePanel), for: .touchUpInside)
        view.addSubview(close)
        back.addTarget(self, action: #selector(backPage), for: .touchUpInside)
        view.addSubview(back)
        optionsButton.setImage(UIImage(systemName: "slider.horizontal.3"), for: .normal)
        optionsButton.addTarget(self, action: #selector(optionsPage), for: .touchUpInside)
        view.addSubview(optionsButton)
        tabs.selectedSegmentIndex = 0
        tabs.addTarget(self, action: #selector(changeTab), for: .valueChanged)
        view.addSubview(tabs)
        grid.showsVerticalScrollIndicator = false
        grid.contentInsetAdjustmentBehavior = .never
        grid.delaysContentTouches = false
        contentHolder.addSubview(grid)
        contentHolder.addSubview(custom)
        addPreset.restingColor = AppTheme.modeRest
        addPreset.setTitle("Zu Farbpalette hinzufügen", for: .normal)
        addPreset.setTitleColor(AppTheme.ink, for: .normal)
        addPreset.titleLabel?.font = AppTheme.futuraDemi(13)
        addPreset.addTarget(self, action: #selector(addCustomPreset), for: .touchUpInside)
        custom.addSubview(addPreset)
        eyedropper.restingColor = AppTheme.modeRest
        eyedropper.setTitle("Pipette", for: .normal)
        eyedropper.setTitleColor(AppTheme.ink, for: .normal)
        eyedropper.titleLabel?.font = AppTheme.futuraDemi(14)
        eyedropper.addTarget(self, action: #selector(tappedEyedropper), for: .touchUpInside)
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(eyedropperHeld(_:)))
        hold.minimumPressDuration = 0.5
        eyedropper.addGestureRecognizer(hold)
        let drag = UIPanGestureRecognizer(target: self, action: #selector(eyedropperDragged(_:)))
        eyedropper.addGestureRecognizer(drag)
        custom.addSubview(eyedropper)
        let picker = LassoColorPickerViewController(color: customColor)
        picker.showsDoneButton = false
        picker.heading = "Farbe"
        picker.onChange = { [weak self] color in self?.customColorChanged(color) }
        addChild(picker)
        custom.addSubview(picker.view)
        picker.didMove(toParent: self)
        self.picker = picker
        refresh()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        titleLabel.frame = CGRect(x: 70, y: 15, width: w - 140, height: 33)
        close.frame = CGRect(x: w - 64, y: 9, width: 50, height: 50)
        back.frame = CGRect(x: 14, y: 9, width: 50, height: 50)
        optionsButton.frame = back.frame
        tabs.frame = CGRect(x: 8, y: 63, width: w - 16, height: 34)
        let hasFormsFill = formsFillEnabled != nil && !settingPage
        let hasSwitchOnlyFill = selectionFillSwitchOnly != nil && !settingPage && !hasFormsFill
        let hasSelectionFill = selectionFill != nil && !settingPage && !hasFormsFill && !hasSwitchOnlyFill
        let fillHeight: CGFloat = hasFormsFill ? 116 : (hasSwitchOnlyFill ? 54 : (hasSelectionFill ? 66 : 0))
        pageWindow.frame = CGRect(x: 8, y: addingFromDock ? 60 : 102,
                                  width: w - 16,
                                  height: max(0, view.bounds.height - (addingFromDock ? 68 : 110) - fillHeight))
        if hasFormsFill {
            let blockTop = view.bounds.height - 116
            fillDivider.frame = CGRect(x: 12, y: blockTop + 2, width: w - 24, height: 1)
            formsFillTitleLabel.frame = CGRect(x: 12, y: blockTop + 10, width: w - 90, height: 34)
            formsFillSwitch.frame = CGRect(x: w - 70, y: blockTop + 10, width: 58, height: 34)
            fillLabel.frame = CGRect(x: 12, y: blockTop + 47, width: w - 24, height: 24)
            fillSlider.frame = CGRect(x: 12, y: blockTop + 71, width: w - 24, height: 30)
        } else if hasSwitchOnlyFill {
            let blockTop = view.bounds.height - 54
            fillDivider.frame = CGRect(x: 12, y: blockTop + 2, width: w - 24, height: 1)
            formsFillTitleLabel.frame = CGRect(x: 12, y: blockTop + 10, width: w - 90, height: 34)
            formsFillSwitch.frame = CGRect(x: w - 70, y: blockTop + 10, width: 58, height: 34)
        } else {
            fillLabel.frame = CGRect(x: 12, y: view.bounds.height - 74,
                                     width: w - 24, height: 26)
            fillSlider.frame = CGRect(x: 12, y: view.bounds.height - 47,
                                      width: w - 24, height: 30)
        }
        fillTicks.forEach { $0.removeFromSuperview() }
        fillTicks.removeAll()
        if hasSelectionFill || hasFormsFill {
            // V97 (#5): Taller, crisp 10%–90% ticks aligned directly to UISlider thumb centers.
            let trackInset: CGFloat = 15
            let trackStartX = fillSlider.frame.minX + trackInset
            let trackSpan = max(1, fillSlider.frame.width - trackInset * 2)
            let tickY = fillSlider.frame.maxY - 1
            let tickAlpha: CGFloat = (hasFormsFill && formsFillEnabled == false) ? 0.38 : 1.0
            for step in 1...9 {
                let tickX = trackStartX + CGFloat(step) * trackSpan / 10 - 0.75
                let tick = UIView(frame: CGRect(x: tickX, y: tickY, width: 1.5, height: 9))
                tick.backgroundColor = .systemGray2
                tick.layer.cornerRadius = 0.75
                tick.alpha = tickAlpha
                view.addSubview(tick)
                fillTicks.append(tick)
            }
        }
        contentHolder.frame = pageWindow.bounds
        grid.frame = contentHolder.bounds
        custom.frame = contentHolder.bounds
        picker?.view.frame = CGRect(x: 0, y: 0, width: custom.bounds.width, height: 360)
        eyedropper.frame = CGRect(x: 7, y: 360, width: 105, height: 35)
        addPreset.frame = CGRect(x: 120, y: 360, width: custom.bounds.width - 127, height: 35)
        if abs(gridLayoutWidth - grid.bounds.width) > 1 {
            gridLayoutWidth = grid.bounds.width
            layoutGrid()
        }
        let gridNeedsScroll = grid.contentSize.height > grid.bounds.height + 1
        grid.isScrollEnabled = gridNeedsScroll
        grid.alwaysBounceVertical = gridNeedsScroll
        if !gridNeedsScroll && grid.contentOffset.y != 0 {
            grid.contentOffset = .zero
        }
    }
    private func refresh() {
        guard isViewLoaded else { return }
        let isEmbedded = embeddedBackHandler != nil
        titleLabel.text = settingPage ? "Einstellungen" :
            (customTitle ?? (addingFromDock ? "Farbe hinzufügen" :
            onSelectionColor != nil ? "Farbe ändern" : "Farbe"))
        optionsButton.isHidden = settingPage || addingFromDock || isEmbedded || hideSettingsButton
        back.isHidden = !settingPage && !isEmbedded
        tabs.isHidden = settingPage || addingFromDock
        grid.isHidden = settingPage || (!addingFromDock && tabs.selectedSegmentIndex != 0)
        custom.isHidden = settingPage || addingFromDock || tabs.selectedSegmentIndex == 0
        addPreset.isHidden = settingPage || addingFromDock || tabs.selectedSegmentIndex == 0
        addPreset.isEnabled = store.options(family).presets.count < 24
        addPreset.alpha = addPreset.isEnabled ? 1 : 0.45
        let hasFormsFill = formsFillEnabled != nil && !settingPage
        let hasSwitchOnlyFill = selectionFillSwitchOnly != nil && !settingPage && !hasFormsFill
        let hasSelectionFill = selectionFill != nil && !settingPage && !hasFormsFill && !hasSwitchOnlyFill
        fillDivider.isHidden = !(hasFormsFill || hasSwitchOnlyFill)
        formsFillTitleLabel.isHidden = !(hasFormsFill || hasSwitchOnlyFill)
        formsFillSwitch.isHidden = !(hasFormsFill || hasSwitchOnlyFill)
        fillLabel.isHidden = !(hasSelectionFill || hasFormsFill)
        fillSlider.isHidden = fillLabel.isHidden
        if hasFormsFill {
            syncFormsFillControls()
        } else if let switchOn = selectionFillSwitchOnly, hasSwitchOnlyFill {
            formsFillSwitch.isOn = switchOn
        } else {
            fillLabel.alpha = 1
            fillSlider.isEnabled = true
            fillSlider.alpha = 1
            if let selectionFill { fillLabel.text = "Ausfüllen: \(selectionFill * 10)%" }
            if !fillSlider.isTracking {
                fillSlider.setValue(Float(selectionFill ?? 0), animated: false)
            }
        }
        let extraClearRow: CGFloat = (!settingPage && allowsClearColor && !grid.isHidden) ? 46 : 0
        let rows = (store.options(family).presets.count + (addingFromDock ? 0 : 1) + 7) / 8
        // Header and actual 48pt grid rows with no phantom bottom rows.
        // The custom picker ends at 395pt inside its page window.
        let presetHeight = (addingFromDock ? 76 : 116) + CGFloat(min(3, rows)) * 48 + extraClearRow
        let settingsHeight: CGFloat = singleResetTitle != nil ? 196 : 374
        let extraFillHeight: CGFloat = hasFormsFill ? 116 : (hasSwitchOnlyFill ? 54 : (hasSelectionFill ? 66 : 0))
        preferredContentSize = CGSize(width: 345, height: settingPage ? settingsHeight :
            (custom.isHidden ? presetHeight : 515) + extraFillHeight)
        onBubbleSizeChange?()
        layoutGrid()
    }
    private func syncFormsFillControls() {
        guard let enabled = formsFillEnabled else { return }
        let clampedStep = enabled ? max(0, min(10, formsFillOpacityStep)) : 0
        formsFillSwitch.isOn = enabled
        fillLabel.text = "Deckkraft: \(clampedStep * 10)%"
        fillLabel.alpha = enabled ? 1.0 : 0.42
        fillSlider.isEnabled = enabled || fillSlider.isTracking
        fillSlider.alpha = enabled ? 1.0 : 0.42
        if !fillSlider.isTracking {
            fillSlider.setValue(Float(clampedStep), animated: false)
        }
        let tickAlpha: CGFloat = enabled ? 1.0 : 0.38
        fillTicks.forEach { $0.alpha = tickAlpha }
    }
    @objc private func toggleFormsFill(_ sender: PencilSwitch) {
        let on = sender.isOn
        if selectionFillSwitchOnly != nil && formsFillEnabled == nil {
            selectionFillSwitchOnly = on
            onInteraction?(sender, sender.wasPressedByPencil)
            onSelectionFillToggle?(on)
            return
        }
        formsFillEnabled = on
        if on {
            if formsFillOpacityStep == 0 { formsFillOpacityStep = 1 }
        } else {
            formsFillOpacityStep = 0
        }
        syncFormsFillControls()
        onInteraction?(sender, sender.wasPressedByPencil)
        onFormsFillChange?(on, formsFillOpacityStep)
    }
    @objc private func updateFill(_ slider: UISlider) {
        let step = max(0, min(10, Int(slider.value.rounded())))
        if formsFillEnabled != nil {
            let nextEnabled = step > 0
            if step != formsFillOpacityStep || nextEnabled != (formsFillEnabled ?? false) {
                fillFeedback.selectionChanged()
                formsFillOpacityStep = step
                formsFillEnabled = nextEnabled
                syncFormsFillControls()
                onFormsFillChange?(nextEnabled, step)
            }
            return
        }
        if step != selectionFill {
            fillFeedback.selectionChanged()
            selectionFill = step
            onSelectionFill?(step)
        }
    }
    @objc private func settleFillSlider(_ slider: UISlider) {
        let step = max(0, min(10, Int(slider.value.rounded())))
        if formsFillEnabled != nil {
            let nextEnabled = step > 0
            if step != formsFillOpacityStep || nextEnabled != (formsFillEnabled ?? false) {
                formsFillOpacityStep = step
                formsFillEnabled = nextEnabled
                onFormsFillChange?(nextEnabled, step)
            }
            fillSlider.isEnabled = nextEnabled
            syncFormsFillControls()
            UIView.animate(withDuration: 0.14, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
                slider.setValue(Float(step), animated: false)
            }
            return
        }
        if step != selectionFill {
            selectionFill = step
            onSelectionFill?(step)
        }
        UIView.animate(withDuration: 0.14, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            slider.setValue(Float(step), animated: false)
        }
    }
    private func layoutGrid() {
        guard isViewLoaded else { return }
        grid.subviews.forEach { $0.removeFromSuperview() }
        let state = store.options(family)
        if settingPage {
            // V105 (#25): Red "Farben entfernen" hint option at the very top of color palette
            // settings whenever colors can be dragged out of the palette window!
            if let singleTitle = singleResetTitle {
                makeAction("Farben entfernen", row: 0, totalRows: 2, enabled: true) { [weak self] btn in
                    self?.showRemoveColorsHint(from: btn)
                }
                let enabled = isSingleResetEnabled?() ?? true
                makeAction(singleTitle, row: 1, totalRows: 2, enabled: enabled) { [weak self] _ in
                    guard let self else { return }
                    self.confirm(singleTitle) {
                        self.onSingleReset?()
                        self.refresh()
                    }
                }
                grid.contentSize = CGSize(width: grid.bounds.width, height: 108)
                return
            }
            let defaults = PenFamilyOptions.defaults(family)
            let selectedIndex = state.activeColor
            let selectedIsOriginal = state.colors.indices.contains(selectedIndex) &&
                defaults.colors.indices.contains(selectedIndex) &&
                state.colors[selectedIndex] == defaults.colors[selectedIndex]
            makeAction("Farben entfernen", row: 0, totalRows: 5, enabled: true) { [weak self] btn in
                self?.showRemoveColorsHint(from: btn)
            }
            makeAction("Alle Farbfelder zurücksetzen", row: 1, totalRows: 5,
                       enabled: state.colors != defaults.colors) { [weak self] _ in
                guard let self else { return }
                self.confirm("Alle Farbfelder zurücksetzen") {
                    self.store.edit(self.family) { options in
                        options.colors = defaults.colors
                        options.activeColor = min(options.activeColor, defaults.colors.count - 1)
                    }
                    // A removed source must be detached before Bar 3 rebuilds;
                    // otherwise its window loses its anchor and jumps to (0,0).
                    if defaults.colors.indices.contains(selectedIndex) {
                        self.refresh()
                    } else { PopoverChrome.dismiss(self) }
                    self.onChange?()
                }
            }
            makeAction("Ausgewähltes Farbfeld zurücksetzen", row: 2, totalRows: 5,
                       enabled: !selectedIsOriginal) { [weak self] _ in
                guard let self else { return }
                self.confirm("Ausgewähltes Farbfeld zurücksetzen") {
                    self.store.edit(self.family) { options in
                        let index = options.activeColor
                        if defaults.colors.indices.contains(index) {
                            options.colors[index] = defaults.colors[index]
                        } else if options.colors.count > defaults.colors.count {
                            options.colors.remove(at: index)
                            options.activeColor = min(index, options.colors.count - 1)
                        }
                    }
                    if !defaults.colors.indices.contains(selectedIndex) {
                        PopoverChrome.dismiss(self)
                    } else { self.refresh() }
                    self.onChange?()
                }
            }
            makeAction("Ausgewähltes Farbfeld entfernen", row: 3, totalRows: 5,
                       enabled: state.colors.count > 3) { [weak self] _ in
                self?.confirm("Ausgewähltes Farbfeld entfernen") {
                    guard let self else { return }
                    let index = self.store.options(self.family).activeColor
                    let remove = { [weak self] in
                        guard let self else { return }
                        self.store.edit(self.family) { o in
                            o.colors.remove(at: index)
                            o.activeColor = min(index, o.colors.count - 1)
                        }
                        self.onChange?()
                        PopoverChrome.dismiss(self)
                    }
                    if let animate = self.onRemoveSelectedColor {
                        animate(index, remove)
                    } else { remove() }
                }
            }
            makeAction("Farbpalette zurücksetzen", row: 4, totalRows: 5,
                       enabled: state.presets != defaults.presets) { [weak self] _ in
                self?.confirm("Farbpalette zurücksetzen") {
                    guard let self else { return }
                    self.store.edit(self.family) { o in
                        o.presets = self.family.usesPastels ? PenPalette.pastel : PenPalette.standard
                        o.paletteIsOriginal = true
                    }
                    self.onChange?(); self.settingPage = false; self.refresh()
                }
            }
            grid.contentSize = CGSize(width: grid.bounds.width, height: 258)
            grid.isHidden = false
            return
        }
        let width = grid.bounds.width
        let columns = 8
        let gap = max(1, (width - CGFloat(columns) * 37) / CGFloat(columns - 1))
        for (index, hex) in state.presets.enumerated() {
            let row = index / columns, col = index % columns
            let swatch = PenSwatchButton(frame: CGRect(x: CGFloat(col) * (37 + gap),
                y: CGFloat(row) * 48 + 4, width: 37, height: 37))
            swatch.tag = index
            swatch.layer.cornerRadius = 18.5
            swatch.hoverSurfaceColor = AppTheme.hover.withAlphaComponent(0.16)
            let dot = UIView(frame: CGRect(x: 8, y: 8, width: 23, height: 23))
            dot.isUserInteractionEnabled = false
            dot.backgroundColor = PenPalette.color(hex)
            dot.layer.cornerRadius = family == .tape ? 5 : 11.5
            dot.layer.borderWidth = 0.8
            dot.layer.borderColor = UIColor.black.withAlphaComponent(0.12).cgColor
            swatch.addSubview(dot)
            swatch.dot = dot
            swatch.accessibilityLabel = "Voreinstellung \(index + 1)"
            swatch.addTarget(self, action: #selector(choosePreset(_:)), for: .touchUpInside)
            if !addingFromDock {
                let hold = UILongPressGestureRecognizer(target: self, action: #selector(holdPreset(_:)))
                hold.minimumPressDuration = 0.24
                hold.allowableMovement = 18
                grid.panGestureRecognizer.require(toFail: hold)
                swatch.addGestureRecognizer(hold)
            }
            grid.addSubview(swatch)
        }
        if !addingFromDock && state.presets.count < 24 {
            let index = state.presets.count
            let button = PenSwatchButton(frame: CGRect(x: CGFloat(index % columns) * (37 + gap),
                y: CGFloat(index / columns) * 48 + 4, width: 37, height: 37))
            button.tag = index // The add tile closes the gap when a preset is deleted.
            button.layer.cornerRadius = 18.5
            button.hoverSurfaceColor = AppTheme.hover.withAlphaComponent(0.16)
            let ring = CAShapeLayer()
            ring.path = UIBezierPath(roundedRect: CGRect(x: 8, y: 8, width: 23, height: 23),
                                    cornerRadius: 11.5).cgPath
            ring.strokeColor = UIColor.systemGray3.cgColor
            ring.fillColor = UIColor.clear.cgColor
            ring.lineDashPattern = [3, 2]
            ring.lineWidth = 1.4
            button.layer.addSublayer(ring)
            let plus = UIImageView(image: UIImage(systemName: "plus", withConfiguration:
                UIImage.SymbolConfiguration(pointSize: 11, weight: .medium)))
            plus.frame = CGRect(x: 14, y: 14, width: 11, height: 11)
            plus.tintColor = .systemGray3
            plus.isUserInteractionEnabled = false
            button.addSubview(plus)
            button.hoverSurfaceColor = AppTheme.hover.withAlphaComponent(0.10)
            button.pressedSurfaceColor = AppTheme.pressed.withAlphaComponent(0.12)
            button.accessibilityLabel = "Farbe zu Farbpalette hinzufügen"
            button.addTarget(self, action: #selector(openPresetCreator), for: .touchUpInside)
            grid.addSubview(button)
        }
        var contentHeight = CGFloat((state.presets.count + (addingFromDock ? 0 : 1) + 7) / 8) * 48 + 10
        if allowsClearColor {
            let clearBtn = RoundedActionButton(frame: CGRect(x: 2, y: contentHeight,
                                                             width: width - 4, height: 40))
            clearBtn.layer.cornerRadius = 11
            clearBtn.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner,
                                            .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            clearBtn.setLabel("Keine Farbe", destructive: false)
            clearBtn.addAction(UIAction { [weak self, weak clearBtn] _ in
                guard let self, let clearBtn else { return }
                self.onInteraction?(clearBtn, clearBtn.wasPressedByPencil)
                self.onClearColor?()
            }, for: .touchUpInside)
            grid.addSubview(clearBtn)
            contentHeight += 46
        }
        grid.contentSize = CGSize(width: width, height: contentHeight)
    }
    private func makeAction(_ text: String, row: Int, totalRows: Int, enabled: Bool,
                            action: @escaping (RoundedActionButton) -> Void) {
        let button = RoundedActionButton(frame: CGRect(x: 2, y: CGFloat(row) * 50 + 4,
            width: grid.bounds.width - 4, height: 50))
        if totalRows <= 1 {
            button.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner,
                                          .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        } else if row == 0 {
            button.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        } else if row == totalRows - 1 {
            button.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        } else {
            button.layer.maskedCorners = []
        }
        if row > 0 {
            let separator = UIView(frame: CGRect(x: 2, y: CGFloat(row) * 50 + 4,
                                                 width: grid.bounds.width - 4, height: 1))
            separator.backgroundColor = AppTheme.border
            grid.addSubview(separator)
        }
        button.setLabel(text, destructive: true)
        button.isEnabled = enabled
        button.alpha = enabled ? 1 : 0.42
        button.addAction(UIAction { [weak self, weak button] _ in
            guard let button else { return }
            self?.selectedOption()
            action(button)
        }, for: .touchUpInside)
        grid.addSubview(button)
    }

    /// V105 (#25): Displays a red speech bubble directly above the "Farben entfernen" button.
    private func showRemoveColorsHint(from anchor: UIView) {
        guard let window = view.window else { return }
        detachedHint?.removeFromSuperview()
        let message = "Ziehe Farben von der Farbpalette ganz einfach aus dem Fenster, um sie zu löschen!"
        let bubbleW: CGFloat = min(292, window.bounds.width - 16)
        let bodyH: CGFloat = 58
        let tailH: CGFloat = 9
        let totalH = bodyH + tailH
        let source = anchor.convert(anchor.bounds, to: window)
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
        label.font = AppTheme.futuraDemi(12)
        label.numberOfLines = 0
        bg.addSubview(label)

        window.addSubview(container)
        detachedHint = container
        container.alpha = 0
        container.transform = CGAffineTransform(scaleX: 0.9, y: 0.9)
        UIView.animate(withDuration: 0.18) {
            container.alpha = 1
            container.transform = .identity
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self, weak container] in
            guard let container else { return }
            UIView.animate(withDuration: 0.22, animations: {
                container.alpha = 0
                container.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
            }, completion: { _ in
                container.removeFromSuperview()
                if self?.detachedHint === container { self?.detachedHint = nil }
            })
        }
    }
    private func confirm(_ title: String, action: @escaping () -> Void) {
        let alert = UIAlertController(title: title, message: "Das kann nicht rückgängig gemacht werden!",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: title, style: .destructive) { _ in action() })
        present(alert, animated: true)
    }
    /// True when editing the stored presets would leak into the pen tool (Lasso colour mode).
    private var presetsAreLocked: Bool { isSelectionPaletteLocked && onSelectionColor != nil }

    @objc private func choosePreset(_ sender: AccessoryButton) {
        if let onInteraction { onInteraction(sender, sender.wasPressedByPencil) }
        else { selectedOption() }
        let color = store.options(family).presets[sender.tag]
        if addingFromDock {
            store.edit(family) { o in
                guard o.colors.count < 13 else { return }
                o.colors.append(color); o.activeColor = o.colors.count - 1
            }
        } else if let onSelectionColor {
            onSelectionColor(color)
        } else {
            store.edit(family) { o in o.colors[o.activeColor] = color }
        }
        onChange?()
        if let back = embeddedBackHandler {
            back()
        } else {
            PopoverChrome.dismiss(self)
        }
    }
    private func presetSlotFrame(for index: Int) -> CGRect {
        let columns = 8
        let width = max(1, grid.bounds.width)
        let gap = max(1, (width - CGFloat(columns) * 37) / CGFloat(columns - 1))
        return CGRect(x: CGFloat(index % columns) * (37 + gap),
                      y: CGFloat(index / columns) * 48 + 4,
                      width: 37, height: 37)
    }

    /// V102 (#10): Immediately collapses/reopens the dragged swatch's slot while dragging
    /// outside/back inside the popover so no empty hole lingers in the preset palette.
    private func animateGridSlotCollapse(collapsedIndex: Int, collapsed: Bool) {
        let tiles = grid.subviews.compactMap { $0 as? PenSwatchButton }
        UIView.animate(withDuration: 0.20, delay: 0,
                       usingSpringWithDamping: 0.84, initialSpringVelocity: 0.15,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            for tile in tiles where tile.tag > collapsedIndex {
                tile.frame = self.presetSlotFrame(for: collapsed ? (tile.tag - 1) : tile.tag)
            }
        }
    }

    @objc private func holdPreset(_ recognizer: UILongPressGestureRecognizer) {
        guard let button = recognizer.view as? AccessoryButton else { return }
        switch recognizer.state {
        case .began:
            dragIndex = button.tag
            dragged = false
            dragOutsidePopover = false
            if button.wasPressedByPencil, #available(iOS 17.5, *) {
                reorderCanvas.prepare()
            } else { reorderFeedback.prepare() }
            if let host = view.window,
               store.options(family).presets.indices.contains(button.tag) {
                let swatchColor = PenPalette.color(store.options(family).presets[button.tag])
                dragGhostOriginalColor = swatchColor
                let ghost = UIView(frame: CGRect(x: 0, y: 0, width: 27, height: 27))
                ghost.backgroundColor = swatchColor
                ghost.layer.cornerRadius = family == .tape ? 6 : 13.5
                ghost.layer.shadowColor = UIColor.black.cgColor
                ghost.layer.shadowOpacity = 0.26
                ghost.layer.shadowRadius = 5
                ghost.layer.shadowOffset = CGSize(width: 0, height: 2)
                ghost.center = recognizer.location(in: host)

                let trashIcon = UIImageView(frame: CGRect(x: 5, y: 5, width: 17, height: 17))
                trashIcon.contentMode = .scaleAspectFit
                trashIcon.image = UIImage(named: "B01Delete", in: .module, compatibleWith: nil)?
                    .withRenderingMode(.alwaysOriginal)
                trashIcon.alpha = 0
                trashIcon.isUserInteractionEnabled = false
                ghost.addSubview(trashIcon)
                dragGhostTrashIcon = trashIcon

                host.addSubview(ghost)
                dragGhost = ghost
                button.alpha = 0
            }
        case .changed:
            guard let current = dragIndex else { return }
            let p = recognizer.location(in: grid)
            var isOutside = false
            if let host = view.window {
                let hostPoint = recognizer.location(in: host)
                dragGhost?.center = hostPoint
                // Use the enclosing AccessoryBubble (or panel view) frame in window coordinates
                // so dragging past any outer edge of the popover triggers the delete state.
                let bubbleHost: UIView = view.superview?.superview ?? view
                let popoverRect = bubbleHost.convert(bubbleHost.bounds, to: host)
                isOutside = !popoverRect.contains(hostPoint)
            }
            if isOutside != dragOutsidePopover {
                dragOutsidePopover = isOutside
                // V102 (#10): Immediately collapse the empty slot when leaving the popover,
                // and smoothly reopen it if the user drags the swatch back inside.
                animateGridSlotCollapse(collapsedIndex: current, collapsed: isOutside)
                if let ghost = dragGhost {
                    let targetColor = isOutside ? UIColor.systemGray3 : dragGhostOriginalColor
                    let targetTransform = isOutside ? CGAffineTransform(scaleX: 1.55, y: 1.55) : .identity
                    let targetTrashAlpha: CGFloat = isOutside ? 1 : 0
                    UIView.animate(withDuration: 0.18, delay: 0,
                                   usingSpringWithDamping: 0.78, initialSpringVelocity: 0.2,
                                   options: [.beginFromCurrentState, .allowUserInteraction]) {
                        ghost.backgroundColor = targetColor
                        ghost.transform = targetTransform
                        self.dragGhostTrashIcon?.alpha = targetTrashAlpha
                    }
                }
                if button.wasPressedByPencil, #available(iOS 17.5, *) {
                    reorderCanvas.alignmentOccurred(at: p)
                    reorderCanvas.prepare()
                } else {
                    reorderFeedback.selectionChanged()
                    reorderFeedback.prepare()
                }
            }
            guard !isOutside else { return }
            let cell = (grid.bounds.width - 8 * 37) / 7 + 37
            let col = max(0, min(7, Int((p.x / cell).rounded())))
            let target = max(0, min(store.options(family).presets.count - 1,
                                    Int(p.y / 48) * 8 + col))
            // Every crossed vacant cell gets its own swap and selection
            // feedback, even if the Pencil jumps across multiple cells.
            var index = current
            while index != target {
                let next = index + (target > index ? 1 : -1)
                guard !presetsAreLocked else { break }
                store.edit(family) { o in
                    o.presets.swapAt(index, next)
                    o.paletteIsOriginal = false
                }
                // Keep the original button in the active gesture; replacing
                // the grid during the drag would cancel all later crossings.
                let buttons = grid.subviews.compactMap { $0 as? AccessoryButton }
                if let other = buttons.first(where: { $0.tag == next }) {
                    let former = button.frame
                    let destination = other.frame
                    UIView.animate(withDuration: 0.16) { other.frame = former }
                    button.frame = destination
                    other.tag = index
                    button.tag = next
                }
                index = next
                dragIndex = next
                dragged = true
                if button.wasPressedByPencil, #available(iOS 17.5, *) {
                    let gap = max(1, (grid.bounds.width - 8 * 37) / 7)
                    let center = CGPoint(x: CGFloat(next % 8) * (37 + gap) + 18.5,
                                         y: CGFloat(next / 8) * 48 + 22.5)
                    reorderCanvas.alignmentOccurred(at: center)
                    reorderCanvas.prepare()
                } else {
                    reorderFeedback.selectionChanged()
                    reorderFeedback.prepare()
                }
            }
        case .ended, .cancelled, .failed:
            let shouldDelete = recognizer.state == .ended && dragOutsidePopover
            let wasOutside = dragOutsidePopover
            let finalIndex = dragIndex
            let wasDragged = dragged
            let ghost = dragGhost
            dragGhost = nil
            dragGhostTrashIcon = nil
            dragOutsidePopover = false
            dragIndex = nil
            if shouldDelete, let idx = finalIndex,
               store.options(family).presets.indices.contains(idx) {
                if button.wasPressedByPencil, #available(iOS 17.5, *) {
                    reorderCanvas.pathCompleted(at: recognizer.location(in: grid))
                }
                if let ghost {
                    UIView.animate(withDuration: 0.18, delay: 0,
                                   options: [.curveEaseIn]) {
                        ghost.transform = CGAffineTransform(scaleX: 0.2, y: 0.2)
                        ghost.alpha = 0
                    } completion: { _ in
                        ghost.removeFromSuperview()
                    }
                }
                // V102 (#10): Remaining tiles are already collapsed into their final positions;
                // commit immediately without flashing or sliding the deleted slot back!
                store.edit(family) { o in
                    o.presets.remove(at: idx)
                    o.paletteIsOriginal = false
                }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                button.isHidden = true
                UIView.performWithoutAnimation {
                    self.refresh()
                }
                self.onChange?()
            } else if let host = view.window, let ghost {
                if wasOutside, let idx = finalIndex {
                    animateGridSlotCollapse(collapsedIndex: idx, collapsed: false)
                }
                let destination = button.convert(CGPoint(x: button.bounds.midX,
                                                          y: button.bounds.midY), to: host)
                UIView.animate(withDuration: 0.20, delay: 0,
                               options: [.curveEaseInOut]) {
                    ghost.transform = .identity
                    ghost.backgroundColor = self.dragGhostOriginalColor
                    ghost.center = destination
                } completion: { _ in
                    ghost.removeFromSuperview()
                    button.alpha = 1
                    if wasDragged { self.onChange?(); self.refresh() }
                }
            } else {
                if wasOutside, let idx = finalIndex {
                    animateGridSlotCollapse(collapsedIndex: idx, collapsed: false)
                }
                ghost?.removeFromSuperview()
                button.alpha = 1
                if wasDragged { onChange?(); refresh() }
            }
        default:
            if dragOutsidePopover, let idx = dragIndex {
                animateGridSlotCollapse(collapsedIndex: idx, collapsed: false)
            }
            dragGhost?.removeFromSuperview()
            dragGhost = nil
            dragGhostTrashIcon = nil
            dragOutsidePopover = false
            button.alpha = 1
            dragIndex = nil
        }
    }
    private func removePreset(at index: Int) {
        // V201 (#33): never delete a pen-tool preset from the Lasso colour picker.
        guard !presetsAreLocked else { return }
        guard store.options(family).presets.indices.contains(index) else { return }
        let tiles = grid.subviews.compactMap { $0 as? AccessoryButton }
        let slots = Dictionary(uniqueKeysWithValues: tiles.map { ($0.tag, $0.frame) })
        let target = tiles.first { $0.tag == index }
        store.edit(family) { o in o.presets.remove(at: index); o.paletteIsOriginal = false }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        UIView.animate(withDuration: 0.22, animations: {
            target?.alpha = 0
            target?.transform = CGAffineTransform(scaleX: 0.1, y: 0.1)
            for tile in tiles where tile.tag > index {
                if let destination = slots[tile.tag - 1] { tile.frame = destination }
            }
        }, completion: { _ in self.onChange?(); self.refresh() })
    }
    @objc private func openPresetCreator() {
        addingPreset = true
        tabs.selectedSegmentIndex = 1
        refresh()
    }
    @objc private func addCustomPreset() {
        guard store.options(family).presets.count < 24 else { return }
        let hex = PenPalette.hex(customColor)
        store.edit(family) { $0.presets.append(hex); $0.paletteIsOriginal = false }
        addingPreset = false
        tabs.selectedSegmentIndex = 0
        onChange?(); refresh()
    }
    private func customColorChanged(_ color: UIColor) {
        customColor = color
        picker?.setColor(color)
        guard !addingPreset else { return }
        let hex = PenPalette.hex(color)
        if let onSelectionColor { onSelectionColor(hex) }
        else { store.edit(family) { $0.colors[$0.activeColor] = hex } }
        // Coalesce rapid picker updates before refreshing the dock; the
        // selected swatch itself updates in place instead of being rebuilt.
        onChange?()
    }
    // Window-level speech bubble OUTSIDE the palette panel, not a scrollable
    // child of its color page. Keep the panel height independent of the hint.
    @objc private func tappedEyedropper() {
        guard screenEyedropper == nil, let window = view.window else { return }
        detachedHint?.removeFromSuperview()
        let container = UIView()
        container.isUserInteractionEnabled = false
        let source = eyedropper.convert(eyedropper.bounds, to: window)
        let below = source.maxY + 69 < window.bounds.maxY
        let y = below ? source.maxY + 6 : source.minY - 68
        container.frame = CGRect(x: max(8, min(source.midX - 132, window.bounds.maxX - 272)),
                                 y: max(8, y), width: 264, height: 62)
        let arrowX = max(12, min(252, source.midX - container.frame.minX))
        let tail = CAShapeLayer()
        let triangle = UIBezierPath()
        if below {
            triangle.move(to: CGPoint(x: arrowX - 10, y: 9))
            triangle.addLine(to: CGPoint(x: arrowX, y: 0))
            triangle.addLine(to: CGPoint(x: arrowX + 10, y: 9))
        } else {
            triangle.move(to: CGPoint(x: arrowX - 10, y: 53))
            triangle.addLine(to: CGPoint(x: arrowX, y: 62))
            triangle.addLine(to: CGPoint(x: arrowX + 10, y: 53))
        }
        triangle.close()
        tail.path = triangle.cgPath
        tail.fillColor = UIColor.systemRed.cgColor
        container.layer.addSublayer(tail)
        let label = UILabel(frame: CGRect(x: 0, y: below ? 8 : 0, width: 264, height: 54))
        label.text = "Halte die Taste gedrückt, um eine Farbe vom Bildschirm zu wählen!"
        label.textColor = .white
        label.backgroundColor = .systemRed
        label.layer.cornerRadius = 9
        label.clipsToBounds = true
        label.textAlignment = .center
        label.font = AppTheme.futuraDemi(12)
        label.numberOfLines = 2
        container.addSubview(label)
        window.addSubview(container)
        detachedHint = container
        container.alpha = 0
        container.transform = CGAffineTransform(scaleX: 0.9, y: 0.9)
        UIView.animate(withDuration: 0.18) {
            container.alpha = 1
            container.transform = .identity
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) { [weak self, weak container] in
            guard let container else { return }
            UIView.animate(withDuration: 0.22, animations: {
                container.alpha = 0
                container.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
            }, completion: { _ in
                container.removeFromSuperview()
                if self?.detachedHint === container { self?.detachedHint = nil }
            })
        }
    }
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        detachedHint?.removeFromSuperview()
    }
    private func beginEyedropper(_ recognizer: UIGestureRecognizer) {
        guard screenEyedropper == nil, let window = view.window else { return }
        detachedHint?.removeFromSuperview()
        let overlay = ScreenEyedropper(window: window)
        overlay.onFinish = { [weak self] color in self?.customColorChanged(color) }
        screenEyedropper = overlay
        overlay.move(to: recognizer.location(in: window))
    }
    private func moveEyedropper(_ recognizer: UIGestureRecognizer) {
        guard let overlay = screenEyedropper, let window = view.window else { return }
        overlay.move(to: recognizer.location(in: window))
    }
    private func endEyedropper() {
        screenEyedropper?.finish()
        screenEyedropper = nil
    }
    @objc private func eyedropperHeld(_ hold: UILongPressGestureRecognizer) {
        switch hold.state {
        case .began: beginEyedropper(hold)
        case .changed: moveEyedropper(hold)
        case .ended: endEyedropper()
        case .cancelled, .failed:
            screenEyedropper?.removeFromSuperview(); screenEyedropper = nil
        default: break
        }
    }
    @objc private func eyedropperDragged(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began: beginEyedropper(pan)
        case .changed: moveEyedropper(pan)
        case .ended: endEyedropper()
        case .cancelled, .failed:
            screenEyedropper?.removeFromSuperview(); screenEyedropper = nil
        default: break
        }
    }
    private func transitionContent(forward: Bool, change: () -> Void) {
        view.layoutIfNeeded()
        let previous = contentHolder.snapshotView(afterScreenUpdates: false)
        previous?.frame = pageWindow.bounds
        if let previous { pageWindow.addSubview(previous) }
        change()
        refresh()
        view.layoutIfNeeded()
        let distance = pageWindow.bounds.width
        contentHolder.transform = CGAffineTransform(translationX: forward ? distance : -distance, y: 0)
        view.isUserInteractionEnabled = false
        UIView.animate(withDuration: 0.40, delay: 0,
                       options: [.curveEaseInOut, .beginFromCurrentState]) {
            previous?.transform = CGAffineTransform(translationX: forward ? -distance : distance, y: 0)
            self.contentHolder.transform = .identity
        } completion: { _ in
            previous?.removeFromSuperview()
            self.view.isUserInteractionEnabled = true
        }
    }
    @objc private func changeTab() {
        selectedOption()
        transitionContent(forward: tabs.selectedSegmentIndex == 1) { addingPreset = false }
    }
    @objc private func optionsPage() {
        onInteraction?(optionsButton, optionsButton.wasPressedByPencil)
        // V201 (#33): in Lasso mode these options delete/reset PEN colours — never reachable.
        guard !presetsAreLocked else { return }
        transitionContent(forward: true) { settingPage = true }
    }
    @objc private func backPage() {
        onInteraction?(back, back.wasPressedByPencil)
        if settingPage {
            transitionContent(forward: false) { settingPage = false }
        } else if let handler = embeddedBackHandler {
            handler()
        }
    }
    @objc private func closePanel() {
        onInteraction?(close, close.wasPressedByPencil)
        PopoverChrome.dismiss(self)
    }
}
