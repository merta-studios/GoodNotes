import UIKit

// MARK: - V116 (#8): Small nested settings windows for the "Mehr Vorlagen" sheet
//
// Größe, Ausrichtung and Dicke der Linien each open their own tiny window inside the
// overlay instead of a long system menu + inline slider. All three are deliberately
// compact, share the app's rounded card chrome and update the caller live.

/// Shared chrome: dimmed backdrop + small rounded card with a title row and a
/// liquid-glass close button. Subclasses fill `contentView`.
///
/// V158 (P6): In hosted mode (`isHosted`) there is NO backdrop or card — the
/// window rides the app's REAL window host: `NotebookView.showPenPanel` adds
/// it (wrapped in `TemplateSettingsPanelController`) into the shared
/// `penBubble`, so Größe / Ausrichtung / Dicke get the exact classic window
/// behavior of Haupt Stift / Lasso / "mal ansehen und kopieren": liquid-glass
/// buttons, pointer-anchored placement, bottom-sheet slide-in at small app
/// sizes and the one true intro/close animation. The title row + close button
/// stay so the panel is self-explanatory.
class TemplateSettingsWindow: UIView {
    var onClose: (() -> Void)?
    var onContentSizeChange: (() -> Void)?

    private let backdrop = UIView()
    private let card = UIView()
    private let titleLabel = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)
    let contentView = UIView()

    private let cardWidth: CGFloat
    private var cardHeight: CGFloat
    let isHosted: Bool

    var preferredWindowSize: CGSize {
        CGSize(width: cardWidth, height: cardHeight)
    }

    init(title: String, width: CGFloat, height: CGFloat, isHosted: Bool = false) {
        cardWidth = width
        cardHeight = height
        self.isHosted = isHosted
        super.init(frame: .zero)

        titleLabel.text = title
        titleLabel.font = AppTheme.futuraDemi(19)
        titleLabel.textColor = AppTheme.ink
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.8

        if isHosted {
            // V163: Identical chrome to Lasso/Pen hosted windows — transparent root,
            // crisp heading left, Liquid Glass close button top-right, content below.
            backgroundColor = .clear
            addSubview(titleLabel)
            closeButton.setSymbol(name: "xmark", pointSize: 14, weight: .semibold)
            closeButton.accessibilityLabel = "Schließen"
            closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
            addSubview(closeButton)
            contentView.backgroundColor = .clear
            addSubview(contentView)
            frame = CGRect(x: 0, y: 0, width: width, height: height)
            autoresizingMask = []
            layoutHostedChrome()
            layoutContent()
            return
        }

        backdrop.backgroundColor = UIColor.black.withAlphaComponent(0.28)
        backdrop.alpha = 0
        addSubview(backdrop)

        card.backgroundColor = AppTheme.surface
        card.layer.cornerRadius = 20
        card.layer.cornerCurve = .continuous
        card.layer.shadowColor = UIColor.black.cgColor
        card.layer.shadowOpacity = 0.22
        card.layer.shadowRadius = 18
        card.layer.shadowOffset = CGSize(width: 0, height: 8)
        card.clipsToBounds = false
        addSubview(card)

        card.addSubview(titleLabel)

        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        card.addSubview(closeButton)

        contentView.backgroundColor = .clear
        card.addSubview(contentView)

        let tap = UITapGestureRecognizer(target: self, action: #selector(backdropTapped(_:)))
        backdrop.addGestureRecognizer(tap)

        // V159 (P6): "das Fenster geht von unten hoch, aber man kann es nicht
        // wegwischen" — the classic window now ALSO dismisses on a downward
        // swipe, on the backdrop AND on the card itself.
        let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swipeDismissed(_:)))
        swipe.direction = .down
        backdrop.addGestureRecognizer(swipe)
        card.addGestureRecognizer(swipe)
    }

    @objc private func swipeDismissed(_ gesture: UISwipeGestureRecognizer) {
        guard gesture.state == .ended else { return }
        dismiss(animated: true)
    }

    required init?(coder: NSCoder) { fatalError("Use init(title:width:height:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        // V154 (P6): the host may resize the panel (e.g. keyboard,
        // compact widths, bottom sheet) — re-run the classic chrome AND the
        // subclass layout against the new bounds so the window stays
        // responsive to every app-size change.
        if isHosted {
            layoutHostedChrome()
            layoutContent()
        }
    }

    func updatePreferredWindowHeight(_ height: CGFloat) {
        guard abs(cardHeight - height) > 0.5 else { return }
        cardHeight = height
        if isHosted {
            onContentSizeChange?()
        }
    }

    /// V163: Identical chrome proportions to `SelectionStrokeSettingsViewController` —
    /// left-aligned heading vertically centered with the Liquid Glass close button.
    private func layoutHostedChrome() {
        let w = bounds.width
        let h = bounds.height
        closeButton.frame = CGRect(x: max(8, w - 54), y: 8, width: 42, height: 42)
        titleLabel.frame = CGRect(x: 18, y: 12,
                                  width: max(60, closeButton.frame.minX - 24), height: 34)
        contentView.frame = CGRect(x: 0, y: 54, width: w, height: max(0, h - 54))
    }

    @objc private func closeTapped() {
        if isHosted {
            // V158 (P6): teardown + the exact classic close animation belong
            // to the host (`closePenPanel`); `onClose` bridges the overlay's
            // state (activeSettingsWindow) first.
            onClose?()
            return
        }
        dismiss(animated: true)
    }

    @objc private func backdropTapped(_ gesture: UITapGestureRecognizer) {
        let point = gesture.location(in: self)
        if !card.frame.contains(point) { dismiss(animated: true) }
    }

    func present(in host: UIView) {
        frame = host.bounds
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.addSubview(self)
        card.frame = CGRect(x: (bounds.width - cardWidth) / 2,
                            y: (bounds.height - cardHeight) / 2,
                            width: cardWidth, height: cardHeight)
        titleLabel.frame = CGRect(x: 16, y: 8, width: max(60, cardWidth - 78), height: 34)
        closeButton.frame = CGRect(x: cardWidth - 56, y: 4, width: 44, height: 44)
        contentView.frame = CGRect(x: 0, y: 48, width: cardWidth,
                                   height: cardHeight - 48)
        layoutContent()
        backdrop.alpha = 0
        card.alpha = 0
        card.transform = CGAffineTransform(scaleX: 0.92, y: 0.92)
        UIView.animate(withDuration: 0.20, delay: 0,
                       usingSpringWithDamping: 0.9, initialSpringVelocity: 0.2,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.backdrop.alpha = 1
            self.card.alpha = 1
            self.card.transform = .identity
        }
    }

    /// Override to lay out the subclass content inside `contentView.bounds`.
    func layoutContent() {}

    func dismiss(animated: Bool) {
        let finish = { [weak self] in
            guard let self else { return }
            self.removeFromSuperview()
            self.onClose?()
        }
        guard animated else { finish(); return }
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseIn]) {
            self.backdrop.alpha = 0
            self.card.alpha = 0
            self.card.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
        } completion: { _ in finish() }
    }
}

// MARK: - V158 (P6): Classic hosted window wrapper

/// The app's proven window host (`NotebookView.showPenPanel` + `penBubble`)
/// only takes a `UIViewController & BubbleHostedPanel` — exactly like the
/// Haupt Stift (`PenPaletteViewController`), Lasso and Sticky-Note windows.
/// This tiny controller wraps the Größe / Ausrichtung / Dicke content view so
/// all three settings windows ride the SAME host: identical liquid-glass
/// chrome, pointer-anchored placement above/below the source row, bottom-sheet
/// slide-in at small app sizes, responsiveness to app-size changes, and the
/// one true intro/close animation. The V157 overlay-local arrow bubble is
/// gone — it was a second-rate re-implementation of this very host.
final class TemplateSettingsPanelController: UIViewController, BubbleHostedPanel {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?

    private let settingsWindow: TemplateSettingsWindow

    init(window: TemplateSettingsWindow) {
        settingsWindow = window
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: max(1, window.bounds.width),
                                      height: max(1, window.bounds.height))
    }

    required init?(coder: NSCoder) { fatalError("Use init(window:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        settingsWindow.frame = view.bounds
        settingsWindow.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(settingsWindow)
    }

    /// Classic close path (same contract as `StickyNoteColorPanel.close()`).
    @objc func close() {
        onBubbleDismiss?()
    }
}

// MARK: - Größe: grid of aspect-ratio rectangles + custom values

final class TemplateSizeWindow: TemplateSettingsWindow {
    var onSelect: ((PagePaperSize, Double, Double, PageOrientation) -> Void)?
    /// Called when the user edits the custom width/height (in mm).
    var onCustomEdited: ((Double, Double) -> Void)?

    private var selected: PagePaperSize
    private var orientation: PageOrientation
    private var customWidthMM: Double
    private var customHeightMM: Double

    private var cells: [TemplateAspectCell] = []
    private let customLabel = UILabel()
    private let customTimesLabel = UILabel()
    private let widthField = UITextField()
    private let heightField = UITextField()

    private static func preferredHeight(for selected: PagePaperSize) -> CGFloat {
        // Header (54) + top pad (6) + 3*74 + 2*10 (242) + bottom pad (14) = 316; + 68 for custom fields.
        selected == .custom ? 384 : 316
    }

    init(selected: PagePaperSize,
         orientation: PageOrientation,
         customWidthMM: Double,
         customHeightMM: Double,
         hosted: Bool = false) {
        self.selected = selected
        self.orientation = orientation
        self.customWidthMM = customWidthMM
        self.customHeightMM = customHeightMM
        super.init(title: "Größe", width: 316,
                   height: Self.preferredHeight(for: selected),
                   isHosted: hosted)

        for preset in PagePaperSize.standardPresets + [.custom] {
            let cell = TemplateAspectCell(preset: preset)
            cell.addTarget(self, action: #selector(cellTapped(_:)), for: .touchUpInside)
            contentView.addSubview(cell)
            cells.append(cell)
        }

        customLabel.text = "Eigene Größe (cm)"
        customLabel.font = AppTheme.futuraMedium(12)
        customLabel.textColor = AppTheme.muted
        contentView.addSubview(customLabel)

        customTimesLabel.text = "×"
        customTimesLabel.font = AppTheme.futuraDemi(14)
        customTimesLabel.textColor = AppTheme.muted
        customTimesLabel.textAlignment = .center
        contentView.addSubview(customTimesLabel)

        for field in [widthField, heightField] {
            field.borderStyle = .none
            field.backgroundColor = AppTheme.modeRest
            field.layer.cornerRadius = 9
            field.font = AppTheme.futuraDemi(14)
            field.textColor = AppTheme.ink
            field.textAlignment = .center
            field.keyboardType = .decimalPad
            field.delegate = self
            contentView.addSubview(field)
        }
        widthField.text = String(format: "%.1f", customWidthMM / 10.0)
        heightField.text = String(format: "%.1f", customHeightMM / 10.0)
        refreshCells()
    }

    required init?(coder: NSCoder) { fatalError("Use init(selected:orientation:customWidthMM:customHeightMM:)") }

    override func layoutContent() {
        let w = contentView.bounds.width
        guard w > 20 else { return }
        let cols = 3
        let gap: CGFloat = 10
        let sideInset: CGFloat = 18
        let cellW = floor((w - sideInset * 2 - gap * CGFloat(cols - 1)) / CGFloat(cols))
        let cellH: CGFloat = min(76, max(58, floor(cellW * 0.86)))
        let rows = Int(ceil(Double(cells.count) / Double(cols)))
        for (i, cell) in cells.enumerated() {
            let r = i / cols, c = i % cols
            cell.frame = CGRect(x: sideInset + CGFloat(c) * (cellW + gap),
                                y: 6 + CGFloat(r) * (cellH + gap),
                                width: cellW, height: cellH)
        }
        let afterGrid = 6 + CGFloat(rows) * cellH + CGFloat(max(0, rows - 1)) * gap + 12
        let showCustom = selected == .custom
        customLabel.isHidden = !showCustom
        customTimesLabel.isHidden = !showCustom
        widthField.isHidden = !showCustom
        heightField.isHidden = !showCustom
        customLabel.frame = CGRect(x: sideInset, y: afterGrid, width: w - sideInset * 2, height: 18)
        let fieldW: CGFloat = 88
        widthField.frame = CGRect(x: sideInset, y: afterGrid + 22, width: fieldW, height: 34)
        customTimesLabel.frame = CGRect(x: sideInset + fieldW, y: afterGrid + 22, width: 24, height: 34)
        heightField.frame = CGRect(x: sideInset + fieldW + 24, y: afterGrid + 22,
                                   width: fieldW, height: 34)
        refreshCells()
    }

    private func refreshCells() {
        for cell in cells {
            cell.isSelectedPreset = (cell.preset == selected)
            cell.orientation = orientation
        }
    }

    @objc private func cellTapped(_ cell: TemplateAspectCell) {
        let oldCustom = (selected == .custom)
        selected = cell.preset
        if cell.preset == .custom {
            // Custom keeps the user's own measurements.
        } else {
            let dims = cell.preset.dimensions(for: orientation)
            customWidthMM = dims.width
            customHeightMM = dims.height
            widthField.text = String(format: "%.1f", customWidthMM / 10.0)
            heightField.text = String(format: "%.1f", customHeightMM / 10.0)
        }
        refreshCells()
        if (selected == .custom) != oldCustom {
            updatePreferredWindowHeight(Self.preferredHeight(for: selected))
        }
        onSelect?(selected, customWidthMM, customHeightMM, orientation)
    }
}

extension TemplateSizeWindow: UITextFieldDelegate {
    func textFieldDidEndEditing(_ textField: UITextField) {
        let width = (Double((widthField.text ?? "").replacingOccurrences(of: ",", with: ".")) ?? 0) * 10.0
        let height = (Double((heightField.text ?? "").replacingOccurrences(of: ",", with: ".")) ?? 0) * 10.0
        guard width >= 20, height >= 20 else { return }
        customWidthMM = width
        customHeightMM = height
        selected = .custom
        refreshCells()
        onCustomEdited?(width, height)
        onSelect?(.custom, width, height, orientation)
    }
}

/// A small aspect-ratio rectangle tile used by the size & orientation windows.
// V155 fix: UIButton (not UIControl) — `isHighlighted`/`isHighlightedDidChange()`
// are UIButton-only APIs, and only UIButton tracks touches natively so the
// `.touchUpInside` target/action wired by the window actually fires.
final class TemplateAspectCell: UIButton {
    let preset: PagePaperSize
    var orientation: PageOrientation = .portrait {
        didSet { setNeedsDisplay() }
    }
    var isSelectedPreset = false {
        didSet { setNeedsDisplay() }
    }

    private let caption = UILabel()

    init(preset: PagePaperSize) {
        self.preset = preset
        super.init(frame: .zero)
        backgroundColor = .clear
        caption.text = preset.title
        caption.font = AppTheme.futuraMedium(9.5)
        caption.textColor = AppTheme.muted
        caption.textAlignment = .center
        caption.isUserInteractionEnabled = false
        addSubview(caption)
    }

    required init?(coder: NSCoder) { fatalError("Use init(preset:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        caption.frame = CGRect(x: 0, y: bounds.height - 15, width: bounds.width, height: 13)
    }

    // V155 (P6): press feedback on the ratio tiles (spring scale), matching
    // the app's other option cells. V155 compile fix: `isHighlightedDidChange()`
    // is not a reliable UIKit override point — the proven pattern in this
    // codebase (EraserSizeButton) observes UIButton's native `isHighlighted`
    // state with a property observer instead.
    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            let target = isHighlighted ? CGAffineTransform(scaleX: 0.94, y: 0.94) : .identity
            UIView.animate(withDuration: isHighlighted ? 0.12 : 0.24, delay: 0,
                           usingSpringWithDamping: 0.7, initialSpringVelocity: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseInOut]) {
                self.transform = target
            }
        }
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        // V155 (P6): the ratio examples are PLAIN boxes — no fill, no rounded
        // corners, just a black border, and no lined "paper" hint lines. The
        // tile itself is square (cell frame == cellH); the ratio reads from
        // the box inside: long edge = area width, short edge follows aspect.
        let area = CGRect(x: 0, y: 0, width: bounds.width, height: max(8, bounds.height - 18))
        let dims = preset.dimensions(for: orientation)
        let aspect = CGFloat(dims.height / max(1, dims.width))
        var rw = area.width
        var rh = rw * aspect
        if rh > area.height {
            rh = area.height
            rw = rh / max(0.01, aspect)
        }
        let box = CGRect(x: area.midX - rw / 2, y: area.midY - rh / 2, width: rw, height: rh)
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fill(box)
        ctx.setStrokeColor(UIColor.black.cgColor)
        ctx.setLineWidth(isSelectedPreset ? 2.6 : 1.4)
        ctx.stroke(box)
    }
}

// MARK: - Ausrichtung: two side-by-side aspect rectangles

final class TemplateOrientationWindow: TemplateSettingsWindow {
    var onSelect: ((PageOrientation) -> Void)?

    private var selected: PageOrientation
    private let portraitButton = TemplateOrientationCell(orientation: .portrait)
    private let landscapeButton = TemplateOrientationCell(orientation: .landscape)

    init(selected: PageOrientation, hosted: Bool = false) {
        self.selected = selected
        super.init(title: "Ausrichtung", width: 300, height: 190, isHosted: hosted)
        portraitButton.addTarget(self, action: #selector(tapped(_:)), for: .touchUpInside)
        landscapeButton.addTarget(self, action: #selector(tapped(_:)), for: .touchUpInside)
        contentView.addSubview(portraitButton)
        contentView.addSubview(landscapeButton)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("Use init(selected:)") }

    override func layoutContent() {
        let w = contentView.bounds.width
        let gap: CGFloat = 14
        let inset: CGFloat = 16
        let cellW = floor((w - inset * 2 - gap) / 2)
        let cellH = max(80, contentView.bounds.height - 22)
        portraitButton.frame = CGRect(x: inset, y: 4, width: cellW, height: cellH)
        landscapeButton.frame = CGRect(x: inset + cellW + gap, y: 4, width: cellW, height: cellH)
        refresh()
    }

    private func refresh() {
        portraitButton.isSelectedCell = (selected == .portrait)
        landscapeButton.isSelectedCell = (selected == .landscape)
    }

    @objc private func tapped(_ cell: TemplateOrientationCell) {
        selected = cell.orientation
        refresh()
        onSelect?(selected)
    }
}

// V155 fix: UIButton (not UIControl) — same reason as TemplateAspectCell:
// `isHighlightedDidChange()` is UIButton-only and the `.touchUpInside`
// action only fires with UIButton's native touch tracking.
final class TemplateOrientationCell: UIButton {
    let orientation: PageOrientation
    var isSelectedCell = false { didSet { setNeedsDisplay() } }
    private let caption = UILabel()

    init(orientation: PageOrientation) {
        self.orientation = orientation
        super.init(frame: .zero)
        backgroundColor = .clear
        caption.text = orientation.title
        caption.font = AppTheme.futuraDemi(11.5)
        caption.textColor = AppTheme.ink
        caption.textAlignment = .center
        caption.isUserInteractionEnabled = false
        addSubview(caption)
    }

    required init?(coder: NSCoder) { fatalError("Use init(orientation:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        caption.frame = CGRect(x: 0, y: bounds.height - 18, width: bounds.width, height: 15)
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let area = CGRect(x: 0, y: 0, width: bounds.width, height: max(8, bounds.height - 22))
        let aspect: CGFloat = orientation == .portrait ? 1.414 : 0.707
        var rh = area.height - 8
        var rw = rh / aspect
        if rw > area.width - 12 {
            rw = area.width - 12
            rh = rw * aspect
        }
        let box = CGRect(x: area.midX - rw / 2, y: area.midY - rh / 2, width: rw, height: rh)
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fill(box)
        let strokeColor: UIColor = isSelectedCell ? AppTheme.penSelection : UIColor.label.withAlphaComponent(0.65)
        ctx.setStrokeColor(strokeColor.resolvedColor(with: traitCollection).cgColor)
        ctx.setLineWidth(isSelectedCell ? 2.4 : 1.3)
        ctx.stroke(box)
    }

    // V155 (P6): press feedback on the orientation tiles. V155 compile fix:
    // observe UIButton's native `isHighlighted` (proven EraserSizeButton
    // pattern) instead of the unreliable `isHighlightedDidChange()` override.
    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            let target = isHighlighted ? CGAffineTransform(scaleX: 0.94, y: 0.94) : .identity
            UIView.animate(withDuration: isHighlighted ? 0.12 : 0.24, delay: 0,
                           usingSpringWithDamping: 0.7, initialSpringVelocity: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseInOut]) {
                self.transform = target
            }
        }
    }
}

// MARK: - Dicke der Linien: slider + zoomed template preview

final class TemplateThicknessWindow: TemplateSettingsWindow {
    var onValueChanged: ((Double) -> Void)?

    private var value: Double
    private var template: PageTemplateDescriptor
    private let slider = UISlider(frame: .zero)
    private let preview = TemplateCloseUpPreview(frame: .zero)
    private let valueLabel = UILabel()

    init(value: Double, template: PageTemplateDescriptor, hosted: Bool = false) {
        self.value = max(0.1, min(2.0, value))
        self.template = template
        super.init(title: "Dicke der Linien", width: 312, height: 284, isHosted: hosted)

        preview.backgroundColor = .clear
        preview.template = template
        preview.layer.cornerRadius = 10
        preview.layer.cornerCurve = .continuous
        preview.clipsToBounds = true
        preview.isUserInteractionEnabled = false
        contentView.addSubview(preview)

        slider.minimumValue = 0.1
        slider.maximumValue = 2.0
        slider.value = Float(self.value)
        slider.minimumTrackTintColor = AppTheme.penSelection
        slider.addTarget(self, action: #selector(sliderChanged), for: .valueChanged)
        contentView.addSubview(slider)

        valueLabel.font = AppTheme.futuraDemi(13)
        valueLabel.textColor = AppTheme.muted
        valueLabel.textAlignment = .right
        contentView.addSubview(valueLabel)
        updateLabel()
    }

    required init?(coder: NSCoder) { fatalError("Use init(value:template:)") }

    override func layoutContent() {
        let inset: CGFloat = 18
        let w = contentView.bounds.width - inset * 2
        guard w > 20 else { return }
        let previewH = max(72, contentView.bounds.height - 68)
        let aspect = template.heightMillimeters / max(1.0, template.widthMillimeters)
        var previewW = w
        var previewH2 = previewW * aspect
        if previewH2 > previewH {
            previewH2 = previewH
            previewW = previewH2 / max(0.01, aspect)
        }
        preview.frame = CGRect(x: inset + (w - previewW) / 2, y: 4 + (previewH - previewH2) / 2,
                               width: previewW, height: previewH2)
        let sliderY = contentView.bounds.height - 50
        slider.frame = CGRect(x: inset, y: sliderY, width: max(60, w - 58), height: 34)
        valueLabel.frame = CGRect(x: contentView.bounds.width - inset - 54, y: sliderY,
                                  width: 54, height: 34)
    }

    private func updatePreview() {
        var updated = template
        updated.lineWidthMultiplier = max(0.1, min(2.0, value))
        preview.template = updated
        preview.setNeedsDisplay()
    }

    private func updateLabel() {
        valueLabel.text = String(format: "%.1f", value).replacingOccurrences(of: ".", with: ",")
    }

    @objc private func sliderChanged() {
        value = Double((Double(slider.value) * 10).rounded() / 10)
        updateLabel()
        updatePreview()
        onValueChanged?(value)
    }
}

/// Renders a close-up slice of the selected template so single dots/squares grow
/// visibly while the slider moves.
final class TemplateCloseUpPreview: UIView {
    var template: PageTemplateDescriptor? {
        didSet { setNeedsDisplay() }
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), let template else { return }
        let box = bounds.insetBy(dx: 1, dy: 1)
        ctx.saveGState()
        let path = UIBezierPath(roundedRect: box, cornerRadius: 12)
        ctx.addPath(path.cgPath)
        ctx.clip()
        // Magnify: draw the template on a much larger virtual frame, centred on the
        // preview box, so the user sees a tight close-up of the pattern.
        let zoom: CGFloat = 3.0
        let big = CGRect(x: box.midX - box.width * zoom * 0.5,
                         y: box.midY - box.height * zoom * 0.5,
                         width: box.width * zoom,
                         height: box.height * zoom)
        PageTemplateRenderer.draw(template: template, in: ctx, frame: big)
        ctx.restoreGState()
        ctx.setStrokeColor(AppTheme.border.cgColor)
        ctx.setLineWidth(1)
        ctx.addPath(path.cgPath)
        ctx.strokePath()
    }
}
