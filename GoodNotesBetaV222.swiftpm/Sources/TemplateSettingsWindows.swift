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

    /// V222 (#6d): „bei diesem Farbpaletten-Fenster links keine Abrundung wie es
    /// jetzt ist" — die Karte bekommt eine FLACHE linke Kante (Buchrücken-Kante wie
    /// bei den Notizbuch-Vorschauen), alle anderen Ecken bleiben rund.
    func setCardFlatLeftEdge() {
        card.layer.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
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

    private static let minCM: Double = 7.0
    private static let maxCM: Double = 50.0
    private var isWarningActive = false

    private var selected: PagePaperSize
    private var orientation: PageOrientation
    private var customWidthMM: Double
    private var customHeightMM: Double

    private var cells: [TemplateAspectCell] = []
    private let customLabel = UILabel()
    private let customTimesLabel = UILabel()
    private let widthField = UITextField()
    private let heightField = UITextField()
    private let warningRow = UIView()
    private let warningIcon = UIImageView()
    private let warningLabel = UILabel()

    init(selected: PagePaperSize,
         orientation: PageOrientation,
         customWidthMM: Double,
         customHeightMM: Double,
         hosted: Bool = false) {
        self.selected = selected
        self.orientation = orientation
        self.customWidthMM = customWidthMM
        self.customHeightMM = customHeightMM
        // V164: Always keep the "Eigene Größe" inputs visible below the grid (+ warning space).
        super.init(title: "Größe", width: 316, height: 404, isHosted: hosted)

        for preset in PagePaperSize.standardPresets + [.custom] {
            let cell = TemplateAspectCell(preset: preset)
            cell.addTarget(self, action: #selector(cellTapped(_:)), for: .touchUpInside)
            contentView.addSubview(cell)
            cells.append(cell)
        }

        customLabel.text = "Eigene Größe (cm)"
        customLabel.font = AppTheme.futuraMedium(12)
        customLabel.textColor = AppTheme.muted
        customLabel.textAlignment = .center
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
            field.layer.borderWidth = 1.0
            field.layer.borderColor = UIColor.clear.cgColor
            field.font = AppTheme.futuraDemi(14)
            field.textColor = AppTheme.ink
            field.textAlignment = .center
            field.keyboardType = .decimalPad
            field.delegate = self
            field.addTarget(self, action: #selector(customFieldChanged), for: .editingChanged)
            contentView.addSubview(field)
        }
        widthField.text = String(format: "%.1f", customWidthMM / 10.0)
        heightField.text = String(format: "%.1f", customHeightMM / 10.0)

        warningRow.isHidden = true
        warningRow.alpha = 0
        contentView.addSubview(warningRow)

        let iconCfg = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        warningIcon.image = UIImage(systemName: "exclamationmark.circle.fill", withConfiguration: iconCfg)
        warningIcon.tintColor = .systemRed
        warningIcon.contentMode = .scaleAspectFit
        warningRow.addSubview(warningIcon)

        warningLabel.font = AppTheme.futuraMedium(11)
        warningLabel.textColor = .systemRed
        warningLabel.numberOfLines = 1
        warningLabel.adjustsFontSizeToFitWidth = true
        warningLabel.minimumScaleFactor = 0.8
        warningRow.addSubview(warningLabel)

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
        let afterGrid = 6 + CGFloat(rows) * cellH + CGFloat(max(0, rows - 1)) * gap + 8
        let h = contentView.bounds.height
        customLabel.isHidden = false
        customTimesLabel.isHidden = false
        widthField.isHidden = false
        heightField.isHidden = false
        let fieldW: CGFloat = 88
        let timesW: CGFloat = 24
        let rowTotalW = fieldW * 2 + timesW
        let rowStartX = floor((w - rowTotalW) * 0.5)
        let warningReserve: CGFloat = isWarningActive ? 22 : 0
        let bottomPad: CGFloat = 12
        let fieldsY = max(afterGrid + 21, h - bottomPad - 34 - warningReserve)
        let labelY = fieldsY - 21
        customLabel.frame = CGRect(x: sideInset, y: labelY, width: w - sideInset * 2, height: 18)
        widthField.frame = CGRect(x: rowStartX, y: fieldsY, width: fieldW, height: 34)
        customTimesLabel.frame = CGRect(x: rowStartX + fieldW, y: fieldsY, width: timesW, height: 34)
        heightField.frame = CGRect(x: rowStartX + fieldW + timesW, y: fieldsY,
                                   width: fieldW, height: 34)
        let warnIconW: CGFloat = 16
        let warnGap: CGFloat = 5
        let maxWarnTextW = max(40, (w - sideInset * 2) - warnIconW - warnGap)
        let measuredWarnW = ceil(warningLabel.sizeThatFits(CGSize(width: maxWarnTextW, height: 18)).width)
        let warnContentW = min(w - sideInset * 2, warnIconW + warnGap + measuredWarnW)
        warningRow.frame = CGRect(x: floor((w - warnContentW) * 0.5), y: fieldsY + 38,
                                  width: warnContentW, height: 18)
        warningIcon.frame = CGRect(x: 0, y: 1, width: warnIconW, height: 16)
        warningLabel.frame = CGRect(x: warnIconW + warnGap, y: 0,
                                    width: max(40, warnContentW - warnIconW - warnGap), height: 18)
        refreshCells()
    }

    private func refreshCells() {
        for cell in cells {
            cell.isSelectedPreset = (cell.preset == selected)
            cell.orientation = orientation
        }
    }

    @objc private func cellTapped(_ cell: TemplateAspectCell) {
        selected = cell.preset
        if cell.preset == .custom {
            // Custom keeps the user's own measurements.
        } else {
            let dims = cell.preset.dimensions(for: orientation)
            customWidthMM = dims.width
            customHeightMM = dims.height
            widthField.text = String(format: "%.1f", customWidthMM / 10.0)
            heightField.text = String(format: "%.1f", customHeightMM / 10.0)
            setWarning(nil, invalidWidth: false, invalidHeight: false)
        }
        refreshCells()
        cell.animateSelectionPulse()
        onSelect?(selected, customWidthMM, customHeightMM, orientation)
    }

    private func parseCM(_ text: String?) -> Double? {
        let cleaned = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard !cleaned.isEmpty, let v = Double(cleaned), v.isFinite else { return nil }
        return v
    }

    private func setWarning(_ message: String?, invalidWidth: Bool, invalidHeight: Bool) {
        widthField.layer.borderColor = invalidWidth ? UIColor.systemRed.withAlphaComponent(0.75).cgColor : UIColor.clear.cgColor
        heightField.layer.borderColor = invalidHeight ? UIColor.systemRed.withAlphaComponent(0.75).cgColor : UIColor.clear.cgColor
        let wantsWarning = (message != nil)
        let shiftChanged = (wantsWarning != isWarningActive)
        isWarningActive = wantsWarning
        if let message {
            warningLabel.text = message
            if shiftChanged {
                contentView.setNeedsLayout()
            }
            if warningRow.isHidden {
                warningRow.isHidden = false
                warningRow.alpha = 0
                warningRow.transform = CGAffineTransform(translationX: 0, y: 3)
            }
            UIView.animate(withDuration: 0.22, delay: 0,
                           usingSpringWithDamping: 0.86, initialSpringVelocity: 0.1,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.layoutContent()
                self.warningRow.alpha = 1
                self.warningRow.transform = .identity
            }
        } else if !warningRow.isHidden || shiftChanged {
            UIView.animate(withDuration: 0.20, delay: 0,
                           usingSpringWithDamping: 0.88, initialSpringVelocity: 0.1,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.layoutContent()
                self.warningRow.alpha = 0
            } completion: { _ in
                if !self.isWarningActive { self.warningRow.isHidden = true }
            }
        }
    }

    @objc private func customFieldChanged() {
        let wCM = parseCM(widthField.text)
        let hCM = parseCM(heightField.text)
        let wTooSmall = (wCM ?? 0) < Self.minCM
        let wTooLarge = (wCM ?? 0) > Self.maxCM
        let hTooSmall = (hCM ?? 0) < Self.minCM
        let hTooLarge = (hCM ?? 0) > Self.maxCM
        let invalidW = (wCM == nil) || wTooSmall || wTooLarge
        let invalidH = (hCM == nil) || hTooSmall || hTooLarge

        if invalidW || invalidH {
            let msg: String
            if wTooSmall || hTooSmall {
                msg = "Minimum ist 7,0 cm (Bereich: 7,0–50,0 cm)."
            } else if wTooLarge || hTooLarge {
                msg = "Maximum ist 50,0 cm (Bereich: 7,0–50,0 cm)."
            } else {
                msg = "Gültige Größe: 7,0 bis 50,0 cm."
            }
            setWarning(msg, invalidWidth: invalidW, invalidHeight: invalidH)
            return
        }

        setWarning(nil, invalidWidth: false, invalidHeight: false)
        guard let validW = wCM, let validH = hCM else { return }
        let widthMM = validW * 10.0
        let heightMM = validH * 10.0
        customWidthMM = widthMM
        customHeightMM = heightMM
        let switchedToCustom = (selected != .custom)
        selected = .custom
        refreshCells()
        if switchedToCustom, let customCell = cells.first(where: { $0.preset == .custom }) {
            customCell.animateSelectionPulse()
        }
        onCustomEdited?(widthMM, heightMM)
        onSelect?(.custom, widthMM, heightMM, orientation)
    }
}

extension TemplateSizeWindow: UITextFieldDelegate {
    func textFieldDidEndEditing(_ textField: UITextField) {
        customFieldChanged()
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }
}

/// V164: Uniform-stroke aspect tile with green transparency selection backdrop and
/// responsive spring hover / press / selection scale animations.
final class TemplateAspectCell: UIButton {
    let preset: PagePaperSize
    var orientation: PageOrientation = .portrait {
        didSet { setNeedsDisplay() }
    }
    var isSelectedPreset = false {
        didSet {
            guard isSelectedPreset != oldValue else { return }
            updateBackdropAppearance(animated: true)
        }
    }

    private var isHovering = false
    private let backdropView = UIView()
    private let caption = UILabel()

    init(preset: PagePaperSize) {
        self.preset = preset
        super.init(frame: .zero)
        backgroundColor = .clear

        backdropView.backgroundColor = AppTheme.penSelection
        backdropView.layer.cornerRadius = 11
        backdropView.layer.cornerCurve = .continuous
        backdropView.alpha = 0
        backdropView.isUserInteractionEnabled = false
        addSubview(backdropView)

        caption.text = preset.title
        caption.font = AppTheme.futuraMedium(9.5)
        caption.textColor = AppTheme.muted
        caption.textAlignment = .center
        caption.isUserInteractionEnabled = false
        addSubview(caption)

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        addGestureRecognizer(hover)
    }

    required init?(coder: NSCoder) { fatalError("Use init(preset:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdropView.frame = bounds
        caption.frame = CGRect(x: 2, y: bounds.height - 15, width: max(1, bounds.width - 4), height: 13)
    }

    private func updateBackdropAppearance(animated: Bool) {
        let targetAlpha: CGFloat
        if isHighlighted {
            targetAlpha = isSelectedPreset ? 0.30 : 0.18
        } else if isSelectedPreset {
            targetAlpha = isHovering ? 0.26 : 0.22
        } else if isHovering {
            targetAlpha = 0.12
        } else {
            targetAlpha = 0
        }
        let targetTextColor: UIColor = isSelectedPreset ? AppTheme.ink : AppTheme.muted
        let apply = {
            self.backdropView.alpha = targetAlpha
            self.caption.textColor = targetTextColor
        }
        if animated {
            UIView.animate(withDuration: 0.20, delay: 0, options: [.beginFromCurrentState, .curveEaseOut], animations: apply)
        } else {
            apply()
        }
    }

    private func updateScale(animated: Bool = true) {
        let scale: CGFloat
        if isHighlighted {
            scale = 0.92
        } else if isHovering {
            scale = 1.05
        } else {
            scale = 1.0
        }
        let apply = { self.transform = CGAffineTransform(scaleX: scale, y: scale) }
        if animated {
            UIView.animate(withDuration: isHighlighted ? 0.12 : 0.26, delay: 0,
                           usingSpringWithDamping: 0.65, initialSpringVelocity: 0.2,
                           options: [.beginFromCurrentState, .allowUserInteraction], animations: apply)
        } else {
            apply()
        }
    }

    func animateSelectionPulse() {
        transform = CGAffineTransform(scaleX: 0.93, y: 0.93)
        UIView.animate(withDuration: 0.34, delay: 0,
                       usingSpringWithDamping: 0.56, initialSpringVelocity: 0.4,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            let resting: CGFloat = self.isHovering ? 1.05 : 1.0
            self.transform = CGAffineTransform(scaleX: resting, y: resting)
        }
    }

    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        let nowHovered = (gesture.state == .began || gesture.state == .changed)
        guard nowHovered != isHovering else { return }
        isHovering = nowHovered
        updateBackdropAppearance(animated: true)
        updateScale()
    }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            updateBackdropAppearance(animated: true)
            updateScale()
        }
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        // V164: Uniform-thickness black border everywhere and generous breathing space
        // above the label underneath.
        let area = CGRect(x: 6, y: 5, width: max(8, bounds.width - 12), height: max(8, bounds.height - 26))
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
        ctx.setStrokeColor(UIColor.black.withAlphaComponent(0.88).cgColor)
        ctx.setLineWidth(1.6)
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
        super.init(title: "Ausrichtung", width: 280, height: 196, isHosted: hosted)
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
        let inset: CGFloat = 18
        let cellW = floor((w - inset * 2 - gap) / 2)
        let cellH = max(84, contentView.bounds.height - 18)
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
        cell.animateSelectionPulse()
        onSelect?(selected)
    }
}

/// V164: Uniform-stroke orientation tile matching `TemplateAspectCell`'s green
/// transparency selection highlight and spring hover/press/selection animations.
final class TemplateOrientationCell: UIButton {
    let orientation: PageOrientation
    var isSelectedCell = false {
        didSet {
            guard isSelectedCell != oldValue else { return }
            updateBackdropAppearance(animated: true)
        }
    }

    private var isHovering = false
    private let backdropView = UIView()
    private let caption = UILabel()

    init(orientation: PageOrientation) {
        self.orientation = orientation
        super.init(frame: .zero)
        backgroundColor = .clear

        backdropView.backgroundColor = AppTheme.penSelection
        backdropView.layer.cornerRadius = 12
        backdropView.layer.cornerCurve = .continuous
        backdropView.alpha = 0
        backdropView.isUserInteractionEnabled = false
        addSubview(backdropView)

        caption.text = orientation.title
        caption.font = AppTheme.futuraDemi(11.5)
        caption.textColor = AppTheme.ink
        caption.textAlignment = .center
        caption.isUserInteractionEnabled = false
        addSubview(caption)

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        addGestureRecognizer(hover)
    }

    required init?(coder: NSCoder) { fatalError("Use init(orientation:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdropView.frame = bounds
        caption.frame = CGRect(x: 4, y: bounds.height - 20, width: max(1, bounds.width - 8), height: 15)
    }

    private func updateBackdropAppearance(animated: Bool) {
        let targetAlpha: CGFloat
        if isHighlighted {
            targetAlpha = isSelectedCell ? 0.30 : 0.18
        } else if isSelectedCell {
            targetAlpha = isHovering ? 0.26 : 0.22
        } else if isHovering {
            targetAlpha = 0.12
        } else {
            targetAlpha = 0
        }
        let apply = { self.backdropView.alpha = targetAlpha }
        if animated {
            UIView.animate(withDuration: 0.20, delay: 0, options: [.beginFromCurrentState, .curveEaseOut], animations: apply)
        } else {
            apply()
        }
    }

    private func updateScale(animated: Bool = true) {
        let scale: CGFloat
        if isHighlighted {
            scale = 0.92
        } else if isHovering {
            scale = 1.05
        } else {
            scale = 1.0
        }
        let apply = { self.transform = CGAffineTransform(scaleX: scale, y: scale) }
        if animated {
            UIView.animate(withDuration: isHighlighted ? 0.12 : 0.26, delay: 0,
                           usingSpringWithDamping: 0.65, initialSpringVelocity: 0.2,
                           options: [.beginFromCurrentState, .allowUserInteraction], animations: apply)
        } else {
            apply()
        }
    }

    func animateSelectionPulse() {
        transform = CGAffineTransform(scaleX: 0.93, y: 0.93)
        UIView.animate(withDuration: 0.34, delay: 0,
                       usingSpringWithDamping: 0.56, initialSpringVelocity: 0.4,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            let resting: CGFloat = self.isHovering ? 1.05 : 1.0
            self.transform = CGAffineTransform(scaleX: resting, y: resting)
        }
    }

    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        let nowHovered = (gesture.state == .began || gesture.state == .changed)
        guard nowHovered != isHovering else { return }
        isHovering = nowHovered
        updateBackdropAppearance(animated: true)
        updateScale()
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let area = CGRect(x: 8, y: 6, width: max(8, bounds.width - 16), height: max(8, bounds.height - 30))
        let aspect: CGFloat = orientation == .portrait ? 1.414 : 0.707
        var rh = area.height - 6
        var rw = rh / aspect
        if rw > area.width - 10 {
            rw = area.width - 10
            rh = rw * aspect
        }
        let box = CGRect(x: area.midX - rw / 2, y: area.midY - rh / 2, width: rw, height: rh)
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fill(box)
        ctx.setStrokeColor(UIColor.black.withAlphaComponent(0.88).cgColor)
        ctx.setLineWidth(1.6)
        ctx.stroke(box)
    }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            updateBackdropAppearance(animated: true)
            updateScale()
        }
    }
}

// MARK: - Papierfarbe: dedicated window with presets + custom color picker

final class TemplatePaperColorWindow: TemplateSettingsWindow {
    var onSelectPreset: ((PagePaperColor) -> Void)?
    var onPickCustomColor: (() -> Void)?

    private var selectedColor: PagePaperColor
    private var customColor: UIColor
    private var cells: [TemplatePaperColorCell] = []

    init(selected: PagePaperColor, customColor: UIColor, hosted: Bool = false) {
        self.selectedColor = selected
        self.customColor = customColor
        super.init(title: "Papierfarbe", width: 296, height: 224, isHosted: hosted)

        for color in PagePaperColor.presetSwatches + [.custom] {
            let cell = TemplatePaperColorCell(paperColor: color, customColor: customColor)
            cell.addTarget(self, action: #selector(cellTapped(_:)), for: .touchUpInside)
            contentView.addSubview(cell)
            cells.append(cell)
        }
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("Use init(selected:customColor:)") }

    func updateSelection(selected: PagePaperColor, customColor: UIColor) {
        self.selectedColor = selected
        self.customColor = customColor
        refresh()
    }

    override func layoutContent() {
        let w = contentView.bounds.width
        guard w > 20 else { return }
        let inset: CGFloat = 18
        let gap: CGFloat = 12
        let cellW = floor((w - inset * 2 - gap) / 2)
        let cellH: CGFloat = 70
        for (i, cell) in cells.enumerated() {
            let r = i / 2, c = i % 2
            cell.frame = CGRect(x: inset + CGFloat(c) * (cellW + gap),
                                y: 6 + CGFloat(r) * (cellH + gap),
                                width: cellW, height: cellH)
        }
        refresh()
    }

    private func refresh() {
        for cell in cells {
            cell.isSelectedColor = (cell.paperColor == selectedColor)
            cell.customColor = customColor
        }
    }

    @objc private func cellTapped(_ cell: TemplatePaperColorCell) {
        cell.animateSelectionPulse()
        if cell.paperColor == .custom {
            onPickCustomColor?()
            return
        }
        selectedColor = cell.paperColor
        refresh()
        onSelectPreset?(cell.paperColor)
    }
}

final class TemplatePaperColorCell: UIButton {
    let paperColor: PagePaperColor
    var customColor: UIColor {
        didSet { updateSwatch() }
    }
    var isSelectedColor = false {
        didSet {
            guard isSelectedColor != oldValue else { return }
            updateBackdropAppearance(animated: true)
        }
    }

    private var isHovering = false
    private let backdropView = UIView()
    private let swatchView = UIView()
    private let customIcon = UIImageView()
    private let caption = UILabel()

    init(paperColor: PagePaperColor, customColor: UIColor) {
        self.paperColor = paperColor
        self.customColor = customColor
        super.init(frame: .zero)
        backgroundColor = .clear

        backdropView.backgroundColor = AppTheme.penSelection
        backdropView.layer.cornerRadius = 12
        backdropView.layer.cornerCurve = .continuous
        backdropView.alpha = 0
        backdropView.isUserInteractionEnabled = false
        addSubview(backdropView)

        swatchView.layer.cornerRadius = 15
        swatchView.layer.borderWidth = 1.6
        swatchView.layer.borderColor = UIColor.black.withAlphaComponent(0.85).cgColor
        swatchView.isUserInteractionEnabled = false
        addSubview(swatchView)

        let iconCfg = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        customIcon.image = UIImage(systemName: "paintpalette", withConfiguration: iconCfg)
        customIcon.tintColor = AppTheme.ink
        customIcon.contentMode = .scaleAspectFit
        customIcon.isHidden = paperColor != .custom
        customIcon.isUserInteractionEnabled = false
        swatchView.addSubview(customIcon)

        caption.text = paperColor.title
        caption.font = AppTheme.futuraDemi(11)
        caption.textColor = AppTheme.ink
        caption.textAlignment = .center
        caption.isUserInteractionEnabled = false
        addSubview(caption)

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        addGestureRecognizer(hover)
        updateSwatch()
    }

    required init?(coder: NSCoder) { fatalError("Use init(paperColor:customColor:)") }

    private func updateSwatch() {
        if paperColor == .custom {
            swatchView.backgroundColor = customColor
            customIcon.isHidden = false
            customIcon.tintColor = customColor.resolvedPaperIconColor
        } else {
            swatchView.backgroundColor = paperColor.backgroundColor
            customIcon.isHidden = true
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdropView.frame = bounds
        let sw: CGFloat = 30
        swatchView.frame = CGRect(x: floor((bounds.width - sw) * 0.5), y: 9, width: sw, height: sw)
        customIcon.frame = CGRect(x: 5, y: 5, width: sw - 10, height: sw - 10)
        caption.frame = CGRect(x: 4, y: bounds.height - 21, width: max(1, bounds.width - 8), height: 15)
    }

    private func updateBackdropAppearance(animated: Bool) {
        let targetAlpha: CGFloat
        if isHighlighted {
            targetAlpha = isSelectedColor ? 0.30 : 0.18
        } else if isSelectedColor {
            targetAlpha = isHovering ? 0.26 : 0.22
        } else if isHovering {
            targetAlpha = 0.12
        } else {
            targetAlpha = 0
        }
        let apply = { self.backdropView.alpha = targetAlpha }
        if animated {
            UIView.animate(withDuration: 0.20, delay: 0, options: [.beginFromCurrentState, .curveEaseOut], animations: apply)
        } else {
            apply()
        }
    }

    private func updateScale(animated: Bool = true) {
        let scale: CGFloat
        if isHighlighted {
            scale = 0.92
        } else if isHovering {
            scale = 1.05
        } else {
            scale = 1.0
        }
        let apply = { self.transform = CGAffineTransform(scaleX: scale, y: scale) }
        if animated {
            UIView.animate(withDuration: isHighlighted ? 0.12 : 0.26, delay: 0,
                           usingSpringWithDamping: 0.65, initialSpringVelocity: 0.2,
                           options: [.beginFromCurrentState, .allowUserInteraction], animations: apply)
        } else {
            apply()
        }
    }

    func animateSelectionPulse() {
        transform = CGAffineTransform(scaleX: 0.93, y: 0.93)
        UIView.animate(withDuration: 0.34, delay: 0,
                       usingSpringWithDamping: 0.56, initialSpringVelocity: 0.4,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            let resting: CGFloat = self.isHovering ? 1.05 : 1.0
            self.transform = CGAffineTransform(scaleX: resting, y: resting)
        }
    }

    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        let nowHovered = (gesture.state == .began || gesture.state == .changed)
        guard nowHovered != isHovering else { return }
        isHovering = nowHovered
        updateBackdropAppearance(animated: true)
        updateScale()
    }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            updateBackdropAppearance(animated: true)
            updateScale()
        }
    }
}

private extension UIColor {
    var resolvedPaperIconColor: UIColor {
        var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
        if getRed(&r, green: &g, blue: &b, alpha: &a) {
            let luma = 0.299 * r + 0.587 * g + 0.114 * b
            return luma < 0.48 ? .white : .black
        }
        return .black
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

// MARK: - V221 (#8): Umschlag-Farbfenster („Farbe 1/2/3")

/// V221 (#8): „Farb-Reihe → Fenster darunter EXAKT wie Größe/Ausrichtung-Fenster,
/// aussendend wie Pen-Palette, ABER ohne seitliche Auswahl, ohne Einstellungen-Knopf
/// oben links, ohne Plus unten rechts; stattdessen Regenbogenkreis → Apple-Farbwähler;
/// Farben = generelle Standard-Farbpalette (NICHT Pen-Palette); Referenz:
/// Ordner-Erstellen-Fenster." — gehostetes `TemplateSettingsWindow` (Pen-Bubble-Shell)
/// mit `PenPalette.standard` (exakt die Ordner-Erstellen-Regel) + dem Lasso-72-Sektor-
/// Regenbogenkreis (`SharedRainbowCircleRenderer`) → `UIColorPickerViewController`.
final class TemplateCoverColorWindow: TemplateSettingsWindow {
    var onSelectHex: ((String) -> Void)?
    var onPickCustomColor: (() -> Void)?

    private var selectedHex: String
    private var swatchControls: [UIControl] = []
    private var isCustomSelected = false
    /// V222 (#6c): „Kreise wie echte, exakte Spalten-/Zeilenanzahl wie im
    /// Ordner-erstellen-Fenster. Bitte, bitte exakt wie dort." — EXAKT die
    /// `layoutColorPage`-Regeln (HomeFolderSystem): 8 Spalten, `PenSwatchButton`
    /// 37×37 mit 23×23-Dot (r11.5), Zeilen-Schritt 48, Rasterbreite
    /// `min(width - 48, 368)` — 21 `PenPalette.standard`-Kreise + Regenbogenkreis.
    private static let cols = 8
    private static let swatchSize: CGFloat = 37
    private static let rowStep: CGFloat = 48

    init(title: String, selectedHex: String, hosted: Bool) {
        self.selectedHex = selectedHex.uppercased()
        let items = PenPalette.standard.count + 1
        let rows = Int(ceil(Double(items) / Double(TemplateCoverColorWindow.cols)))
        let totalH = CGFloat(rows - 1) * TemplateCoverColorWindow.rowStep + TemplateCoverColorWindow.swatchSize
        super.init(title: title,
                   width: 416,
                   height: 52 + totalH + 22,
                   isHosted: hosted)
        setCardFlatLeftEdge()
        buildSwatches()
    }

    required init?(coder: NSCoder) { fatalError("Use init(title:selectedHex:hosted:)") }

    func updateSelection(hex: String) {
        selectedHex = hex.uppercased()
        refreshSelection()
    }

    private func buildSwatches() {
        for rawHex in PenPalette.standard {
            let hex = rawHex.uppercased()
            // EXAKT der Ordner-erstellen-Swatch (PenSwatchButton 37×37, Dot 23×23).
            let swatch = PenSwatchButton(frame: CGRect(x: 0, y: 0, width: 37, height: 37))
            swatch.layer.cornerRadius = 18.5
            swatch.hoverSurfaceColor = AppTheme.hover.withAlphaComponent(0.16)
            let dot = UIView(frame: CGRect(x: 7, y: 7, width: 23, height: 23))
            dot.isUserInteractionEnabled = false
            dot.backgroundColor = PenPalette.color(hex)
            dot.layer.cornerRadius = 11.5
            dot.layer.borderWidth = 0.7
            dot.layer.borderColor = UIColor.black.withAlphaComponent(0.2).cgColor
            swatch.addSubview(dot)
            swatch.dot = dot
            swatch.accessibilityLabel = hex
            swatch.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                self.selectedHex = hex
                self.isCustomSelected = false
                self.refreshSelection()
                UISelectionFeedbackGenerator().selectionChanged()
                self.onSelectHex?(hex)
            }, for: .touchUpInside)
            contentView.addSubview(swatch)
            swatchControls.append(swatch)
        }
        // Regenbogenkreis (exakt der Lasso-72-Sektor-Kreis) → Apple-Farbwähler.
        let rainbow = UIControl()
        rainbow.accessibilityLabel = "Eigene Farbe wählen"
        rainbow.layer.cornerRadius = 18.5
        rainbow.layer.cornerCurve = .continuous
        let iv = UIImageView(image: SharedRainbowCircleRenderer.makeImage(
            diameter: 28, scale: max(2, traitCollection.displayScale)))
        iv.isUserInteractionEnabled = false
        iv.frame = CGRect(x: 4.5, y: 4.5, width: 28, height: 28)
        rainbow.addSubview(iv)
        rainbow.addAction(UIAction { [weak self] _ in
            UISelectionFeedbackGenerator().selectionChanged()
            self?.onPickCustomColor?()
        }, for: .touchUpInside)
        contentView.addSubview(rainbow)
        swatchControls.append(rainbow)
        refreshSelection()
    }

    private func refreshSelection() {
        let isStandard = PenPalette.standard.contains { $0.uppercased() == selectedHex }
        isCustomSelected = !isStandard
        for (i, ctrl) in swatchControls.enumerated() {
            if let swatch = ctrl as? PenSwatchButton {
                swatch.isActiveSwatch = (i < PenPalette.standard.count)
                    && (PenPalette.standard[i].uppercased() == selectedHex)
            } else {
                ctrl.layer.borderWidth = isCustomSelected ? 2.6 : 1
                ctrl.layer.borderColor = (isCustomSelected ? AppTheme.penSelection : UIColor.systemGray3).cgColor
            }
        }
    }

    override func layoutContent() {
        let w = contentView.bounds.width
        guard w > 20 else { return }
        // EXAKT `layoutColorPage` (Ordner erstellen).
        let columns = TemplateCoverColorWindow.cols
        let swatchSize = TemplateCoverColorWindow.swatchSize
        let rowStep = TemplateCoverColorWindow.rowStep
        let gridW = min(w - 48, 368)
        let gap = max(2, (gridW - CGFloat(columns) * swatchSize) / CGFloat(columns - 1))
        let totalItems = swatchControls.count
        let rows = Int(ceil(Double(totalItems) / Double(columns)))
        let totalH = CGFloat(rows - 1) * rowStep + swatchSize
        let startX = round((w - gridW) * 0.5)
        let startY = max(8, round((contentView.bounds.height - totalH) * 0.42))
        for (index, ctrl) in swatchControls.enumerated() {
            let r = index / columns
            let c = index % columns
            ctrl.frame = CGRect(x: startX + CGFloat(c) * (swatchSize + gap),
                                y: startY + CGFloat(r) * rowStep,
                                width: swatchSize, height: swatchSize)
            if ctrl.subviews.first is UIImageView {
                ctrl.subviews.first?.frame = CGRect(x: 4.5, y: 4.5, width: 28, height: 28)
            }
        }
        refreshSelection()
    }
}
