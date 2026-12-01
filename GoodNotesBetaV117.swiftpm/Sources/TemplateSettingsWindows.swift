import UIKit

// MARK: - V116 (#8): Small nested settings windows for the "Mehr Vorlagen" sheet
//
// Größe, Ausrichtung and Dicke der Linien each open their own tiny window inside the
// overlay instead of a long system menu + inline slider. All three are deliberately
// compact, share the app's rounded card chrome and update the caller live.

/// Shared chrome: dimmed backdrop + small rounded card with a title row and a
/// liquid-glass close button. Subclasses fill `contentView`.
class TemplateSettingsWindow: UIView {
    var onClose: (() -> Void)?

    /// V117 (#10): Anchored "speech bubble" presentation. When a source view is supplied the
    /// card is placed directly above (or below, when there is no room) that option row and gets
    /// a little pointer triangle — it no longer floats in the middle of the screen.
    private weak var anchorSource: UIView?
    private let bubbleTail = CAShapeLayer()

    private let backdrop = UIView()
    private let card = UIView()
    private let titleLabel = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)
    let contentView = UIView()

    private let cardWidth: CGFloat
    private let cardHeight: CGFloat

    init(title: String, width: CGFloat, height: CGFloat) {
        cardWidth = width
        cardHeight = height
        super.init(frame: .zero)

        // V117 (#10): anchored bubbles do not dim the window (they are not modal).
        backdrop.backgroundColor = UIColor.black.withAlphaComponent(0.10)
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

        titleLabel.text = title
        titleLabel.font = AppTheme.futuraDemi(16)
        titleLabel.textColor = AppTheme.ink
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.8
        card.addSubview(titleLabel)

        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        card.addSubview(closeButton)

        contentView.backgroundColor = .clear
        card.addSubview(contentView)

        let tap = UITapGestureRecognizer(target: self, action: #selector(backdropTapped(_:)))
        backdrop.addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) { fatalError("Use init(title:width:height:)") }

    @objc private func closeTapped() {
        dismiss(animated: true)
    }

    @objc private func backdropTapped(_ gesture: UITapGestureRecognizer) {
        let point = gesture.location(in: self)
        if !card.frame.contains(point) { dismiss(animated: true) }
    }

    /// Presents the window as a speech bubble attached to `source`.
    func present(in host: UIView, anchoredTo source: UIView?) {
        anchorSource = source
        present(in: host)
    }

    func present(in host: UIView) {
        frame = host.bounds
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.addSubview(self)
        positionCard(animated: false)
        layoutCardContents()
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

    /// Places the card as close to the anchor as possible and draws the bubble tail.
    private func positionCard(animated: Bool) {
        guard let source = anchorSource, let host = superview else {
            card.frame = CGRect(x: (bounds.width - cardWidth) / 2,
                                y: (bounds.height - cardHeight) / 2,
                                width: cardWidth, height: cardHeight)
            bubbleTail.path = nil
            layoutContent()
            return
        }
        let anchor = host.convert(source.bounds, from: source)
        let gap: CGFloat = 12
        let sidePad: CGFloat = 16
        var x = anchor.midX - cardWidth / 2
        x = min(max(sidePad, x), bounds.width - cardWidth - sidePad)
        // Prefer above the row, fall back to below it, then to the vertical centre.
        var y = anchor.minY - gap - cardHeight
        var tailOnTop = false
        if y < 12 {
            let below = anchor.maxY + gap
            if below + cardHeight <= bounds.height - 12 {
                y = below
                tailOnTop = true
            } else {
                y = max(12, min(bounds.height - cardHeight - 12,
                                (bounds.height - cardHeight) / 2))
            }
        }
        card.frame = CGRect(x: x, y: y, width: cardWidth, height: cardHeight)
        layoutCardContents()

        // Tail points from the card towards the anchor row.
        let tailX = min(card.frame.maxX - 30, max(card.frame.minX + 30, anchor.midX))
        let path = UIBezierPath()
        let tipY = tailOnTop ? card.frame.minY - 9 : card.frame.maxY + 9
        let baseY = tailOnTop ? card.frame.minY + 1 : card.frame.maxY - 1
        path.move(to: CGPoint(x: tailX - 9, y: baseY))
        path.addLine(to: CGPoint(x: tailX, y: tipY))
        path.addLine(to: CGPoint(x: tailX + 9, y: baseY))
        path.close()
        bubbleTail.removeFromSuperlayer()
        bubbleTail.path = path.cgPath
        bubbleTail.fillColor = AppTheme.surface.cgColor
        bubbleTail.strokeColor = UIColor.clear.cgColor
        layer.addSublayer(bubbleTail)
        if animated {
            card.alpha = 0
            UIView.animate(withDuration: 0.18, delay: 0, options: [.beginFromCurrentState]) {
                self.card.alpha = 1
            }
        }
    }

    private func layoutCardContents() {
        titleLabel.frame = CGRect(x: 16, y: 8, width: max(60, cardWidth - 78), height: 34)
        closeButton.frame = CGRect(x: cardWidth - 56, y: 4, width: 44, height: 44)
        contentView.frame = CGRect(x: 0, y: 48, width: cardWidth,
                                   height: cardHeight - 48)
        layoutContent()
    }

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
    private let widthField = UITextField()
    private let heightField = UITextField()

    init(selected: PagePaperSize,
         orientation: PageOrientation,
         customWidthMM: Double,
         customHeightMM: Double) {
        self.selected = selected
        self.orientation = orientation
        self.customWidthMM = customWidthMM
        self.customHeightMM = customHeightMM
        super.init(title: "Größe", width: 372, height: 320)

        for preset in PagePaperSize.standardPresets + [.custom] {
            let cell = TemplateAspectCell(preset: preset)
            cell.addTarget(self, action: #selector(cellTapped(_:)), for: .touchUpInside)
            contentView.addSubview(cell)
            cells.append(cell)
        }

        customLabel.text = "Eigene Größe (cm)"
        customLabel.font = AppTheme.futuraMedium(12.5)
        customLabel.textColor = AppTheme.muted
        contentView.addSubview(customLabel)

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
        let cols = 4
        let gap: CGFloat = 10
        let sideInset: CGFloat = 16
        let cellW = floor((w - sideInset * 2 - gap * CGFloat(cols - 1)) / CGFloat(cols))
        let cellH: CGFloat = 56
        let rows = Int(ceil(Double(cells.count) / Double(cols)))
        for (i, cell) in cells.enumerated() {
            let r = i / cols, c = i % cols
            cell.frame = CGRect(x: sideInset + CGFloat(c) * (cellW + gap),
                                y: 8 + CGFloat(r) * (cellH + gap),
                                width: cellW, height: cellH)
        }
        let afterGrid = 8 + CGFloat(rows) * (cellH + gap) + 4
        customLabel.frame = CGRect(x: sideInset, y: afterGrid, width: w - sideInset * 2, height: 18)
        let fieldW: CGFloat = 96
        widthField.frame = CGRect(x: sideInset, y: afterGrid + 22, width: fieldW, height: 34)
        heightField.frame = CGRect(x: sideInset + fieldW + 26, y: afterGrid + 22,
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
        onSelect?(selected, customWidthMM, customHeightMM, orientation)
    }
}

extension TemplateSizeWindow: UITextFieldDelegate {
    func textFieldDidEndEditing(_ textField: UITextField) {
        let rawWidth = (Double((widthField.text ?? "").replacingOccurrences(of: ",", with: ".")) ?? 0) * 10.0
        let rawHeight = (Double((heightField.text ?? "").replacingOccurrences(of: ",", with: ".")) ?? 0) * 10.0
        guard rawWidth >= 1, rawHeight >= 1 else { return }
        // V117 (#7): custom paper is limited to 7x7 … 50x50 cm; anything outside is scaled
        // proportionally (instead of crashing the app) and the fields show the real value.
        let limited = PagePaperSize.limitedMillimeters(width: rawWidth, height: rawHeight)
        let width = limited.width
        let height = limited.height
        widthField.text = String(format: "%.1f", width / 10.0)
        heightField.text = String(format: "%.1f", height / 10.0)
        customWidthMM = width
        customHeightMM = height
        selected = .custom
        refreshCells()
        onCustomEdited?(width, height)
        onSelect?(.custom, width, height, orientation)
    }
}

/// A small aspect-ratio rectangle tile used by the size & orientation windows.
final class TemplateAspectCell: UIControl {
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

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let area = CGRect(x: 0, y: 0, width: bounds.width, height: max(8, bounds.height - 16))
        let dims = preset.dimensions(for: orientation)
        let aspect = CGFloat(dims.height / max(1, dims.width))
        var rw = area.width * 0.56
        var rh = rw * aspect
        if rh > area.height - 4 {
            rh = area.height - 4
            rw = rh / max(0.01, aspect)
        }
        let box = CGRect(x: area.midX - rw / 2, y: area.midY - rh / 2, width: rw, height: rh)
        // V117 (#10): Format previews are UNFILLED black rectangles that only communicate the
        // aspect ratio — no fake paper, no hint lines, no white "sheet".
        let path = UIBezierPath(rect: box)
        if isSelectedPreset {
            AppTheme.penSelection.withAlphaComponent(0.10).setFill()
            path.fill()
            UIColor.black.setStroke()
            ctx.setLineWidth(1.8)
        } else {
            UIColor.black.setStroke()
            ctx.setLineWidth(1.0)
        }
        ctx.addPath(path.cgPath)
        ctx.strokePath()
    }
}

// MARK: - Ausrichtung: two side-by-side aspect rectangles

final class TemplateOrientationWindow: TemplateSettingsWindow {
    var onSelect: ((PageOrientation) -> Void)?

    private var selected: PageOrientation
    private let portraitButton = TemplateOrientationCell(orientation: .portrait)
    private let landscapeButton = TemplateOrientationCell(orientation: .landscape)

    init(selected: PageOrientation) {
        self.selected = selected
        super.init(title: "Ausrichtung", width: 300, height: 190)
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

final class TemplateOrientationCell: UIControl {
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
        // V117 (#10): unfilled black aspect rectangle (selection = thicker black line).
        let path = UIBezierPath(rect: box)
        if isSelectedCell {
            AppTheme.penSelection.withAlphaComponent(0.10).setFill()
            path.fill()
        }
        UIColor.black.setStroke()
        ctx.setLineWidth(isSelectedCell ? 2.2 : 1.0)
        ctx.addPath(path.cgPath)
        ctx.strokePath()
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

    init(value: Double, template: PageTemplateDescriptor) {
        self.value = max(0.1, min(2.0, value))
        self.template = template
        super.init(title: "Dicke der Linien", width: 320, height: 288)

        preview.backgroundColor = .clear
        preview.template = template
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
        let inset: CGFloat = 16
        let w = contentView.bounds.width - inset * 2
        preview.frame = CGRect(x: inset, y: 6, width: w, height: max(80, contentView.bounds.height - 74))
        slider.frame = CGRect(x: inset, y: contentView.bounds.height - 62, width: max(60, w - 62), height: 34)
        valueLabel.frame = CGRect(x: contentView.bounds.width - inset - 58, y: contentView.bounds.height - 62,
                                  width: 58, height: 34)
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
