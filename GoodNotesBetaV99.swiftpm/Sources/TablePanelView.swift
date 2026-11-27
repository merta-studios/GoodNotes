import UIKit

/// V99 (#10): Main square 10×10 interactive grid picker hosted inside `preparedPanel`
/// when the Table tool ("Tabelle") is active.
/// Every cell is an identical rounded gray square with a darker border. Hovering (or pressing)
/// a cell highlights and enlarges all cells up, left, and top-left from (0, 0) in Blattwerk green;
/// tapping inserts a zoom-scaled table (min 2×2, max 10×10 from the grid; expandable up to 25×25).
final class TableGridPickerView: UIView {
    var onSelectSize: ((Int, Int, Bool) -> Void)?
    var onInteractionFeedback: ((UIView, Bool) -> Void)?

    private static let gridDimension = 10
    private let headerDivider = UIView()
    private let gridContainer = UIView()
    private var cells: [[UIView]] = []
    private var hoveredCell: (row: Int, col: Int)? = nil
    private var touchedCell: (row: Int, col: Int)? = nil
    private var touchWasPencil = false
    private let selectionHaptic = UISelectionFeedbackGenerator()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        headerDivider.backgroundColor = AppTheme.border
        addSubview(headerDivider)

        gridContainer.backgroundColor = .clear
        gridContainer.isUserInteractionEnabled = false
        addSubview(gridContainer)

        for _ in 0..<Self.gridDimension {
            var rowViews: [UIView] = []
            rowViews.reserveCapacity(Self.gridDimension)
            for _ in 0..<Self.gridDimension {
                let tile = UIView()
                tile.layer.cornerRadius = 5.5
                tile.layer.cornerCurve = .continuous
                tile.layer.borderWidth = 1.0
                tile.isUserInteractionEnabled = false
                gridContainer.addSubview(tile)
                rowViews.append(tile)
            }
            cells.append(rowViews)
        }

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        addGestureRecognizer(hover)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.headerDivider.backgroundColor = AppTheme.border
            self.refreshCellVisuals(animated: false)
        }
        refreshCellVisuals(animated: false)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func prepareForPresentation() {
        hoveredCell = nil
        touchedCell = nil
        refreshCellVisuals(animated: false)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let sepH = 1 / max(1, window?.screen.scale ?? 2)
        headerDivider.frame = CGRect(x: 16, y: 0, width: max(0, bounds.width - 32), height: sepH)

        let pad: CGFloat = 14
        let availW = max(10, bounds.width - pad * 2)
        let availH = max(10, bounds.height - pad * 2)
        let side = min(availW, availH)
        let gx = (bounds.width - side) * 0.5
        let gy = (bounds.height - side) * 0.5
        gridContainer.frame = CGRect(x: gx, y: gy, width: side, height: side)

        let gap: CGFloat = 4.5
        let count = CGFloat(Self.gridDimension)
        let cellSide = max(8, (side - gap * (count - 1)) / count)
        for r in 0..<Self.gridDimension {
            for c in 0..<Self.gridDimension {
                let tile = cells[r][c]
                let prevTransform = tile.transform
                tile.transform = .identity
                tile.frame = CGRect(
                    x: CGFloat(c) * (cellSide + gap),
                    y: CGFloat(r) * (cellSide + gap),
                    width: cellSide,
                    height: cellSide
                )
                tile.transform = prevTransform
            }
        }
    }

    private func cellCoordinates(at point: CGPoint) -> (row: Int, col: Int)? {
        let local = convert(point, to: gridContainer)
        guard gridContainer.bounds.insetBy(dx: -4, dy: -4).contains(local),
              gridContainer.bounds.width > 1 else { return nil }
        let step = gridContainer.bounds.width / CGFloat(Self.gridDimension)
        let col = max(0, min(Self.gridDimension - 1, Int(floor(local.x / step))))
        let row = max(0, min(Self.gridDimension - 1, Int(floor(local.y / step))))
        return (row, col)
    }

    private func activeSelectionBounds() -> (maxRow: Int, maxCol: Int)? {
        guard let target = touchedCell ?? hoveredCell else { return nil }
        // Minimum table size is 2×2, so hovering/touching row 0 or col 0 clearly previews 2×2.
        return (max(1, target.row), max(1, target.col))
    }

    private func refreshCellVisuals(animated: Bool) {
        let dark = traitCollection.userInterfaceStyle == .dark
        let restingFill = dark ? UIColor(white: 0.25, alpha: 1) : UIColor(white: 0.87, alpha: 1)
        let restingBorder = dark ? UIColor(white: 0.42, alpha: 1) : UIColor(white: 0.66, alpha: 1)
        let activeFill = AppTheme.penSelection
        let activeBorder = UIColor(red: 0.24, green: 0.46, blue: 0.28, alpha: 1)
        let sel = activeSelectionBounds()

        let apply = {
            for r in 0..<Self.gridDimension {
                for c in 0..<Self.gridDimension {
                    let tile = self.cells[r][c]
                    let isActive: Bool
                    if let sel {
                        isActive = (r <= sel.maxRow && c <= sel.maxCol)
                    } else {
                        isActive = false
                    }
                    tile.backgroundColor = isActive ? activeFill : restingFill
                    tile.layer.borderColor = (isActive ? activeBorder : restingBorder).cgColor
                    tile.layer.borderWidth = isActive ? 1.2 : 1.0
                    tile.transform = isActive ? CGAffineTransform(scaleX: 1.13, y: 1.13) : .identity
                }
            }
        }

        if animated {
            UIView.animate(withDuration: 0.14, delay: 0,
                           usingSpringWithDamping: 0.78, initialSpringVelocity: 0.25,
                           options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: apply)
        } else {
            apply()
        }
    }

    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        switch gesture.state {
        case .began, .changed:
            let next = cellCoordinates(at: gesture.location(in: self))
            if next?.row != hoveredCell?.row || next?.col != hoveredCell?.col {
                hoveredCell = next
                refreshCellVisuals(animated: true)
            }
        default:
            if hoveredCell != nil {
                hoveredCell = nil
                refreshCellVisuals(animated: true)
            }
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        touchWasPencil = (touch.type == .pencil)
        let cell = cellCoordinates(at: touch.location(in: self))
        touchedCell = cell
        if cell != nil {
            selectionHaptic.selectionChanged()
            refreshCellVisuals(animated: true)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        let next = cellCoordinates(at: touch.location(in: self))
        if next?.row != touchedCell?.row || next?.col != touchedCell?.col {
            touchedCell = next
            if next != nil { selectionHaptic.selectionChanged() }
            refreshCellVisuals(animated: true)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        let released = cellCoordinates(at: touch.location(in: self)) ?? touchedCell
        let wasPencil = touchWasPencil
        touchedCell = nil
        hoveredCell = nil
        refreshCellVisuals(animated: true)
        if let cell = released {
            let rows = max(TableGeometry.minGridCount, cell.row + 1)
            let cols = max(TableGeometry.minGridCount, cell.col + 1)
            onInteractionFeedback?(self, wasPencil)
            onSelectSize?(rows, cols, wasPencil)
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        touchedCell = nil
        hoveredCell = nil
        refreshCellVisuals(animated: true)
    }
}

// MARK: - Table Settings Subpage

final class TableSettingsView: UIView, UIColorPickerViewControllerDelegate {
    weak var presenterViewController: UIViewController?
    var onInteractionFeedback: ((UIView, Bool) -> Void)?

    private let headerDivider = UIView()
    private let scrollView = UIScrollView()

    // 1. "Tabellenrand darstellen" (default ON)
    private let outerBorderRow = UIView()
    private let outerBorderLabel = UILabel()
    private let outerBorderSwitch = UISwitch()

    // 2. "Inhalte hinter Tabellen automatisch mit verschieben" (default ON)
    private let autoShiftRow = UIView()
    private let autoShiftLabel = UILabel()
    private let autoShiftSwitch = UISwitch()

    // 3. "Standardfarbe" (opens color picker, default Schwarz)
    private let colorRow = AccessoryButton(frame: .zero)
    private let colorLabel = UILabel()
    private let colorSwatch = UIView()
    private let colorChevron = UIImageView()

    // 4. "Automatische Dicke" (default ON)
    private let autoThicknessRow = UIView()
    private let autoThicknessLabel = UILabel()
    private let autoThicknessSwitch = UISwitch()

    // 5. Thickness slider (0.10 mm - 2.00 mm, identical to PenThicknessSlider, dimmed when autoThickness is ON)
    private let thicknessContainer = UIView()
    private let thicknessValueLabel = UILabel()
    private let thicknessSlider = PenThicknessSlider(frame: .zero)

    // 6. Red reset action button (with confirmation dialog)
    private let resetButton = RoundedActionButton(frame: .zero)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        headerDivider.backgroundColor = AppTheme.border
        addSubview(headerDivider)

        scrollView.backgroundColor = .clear
        scrollView.showsVerticalScrollIndicator = true
        scrollView.alwaysBounceVertical = true
        addSubview(scrollView)

        configureSwitchRow(outerBorderRow, label: outerBorderLabel,
                           text: "Tabellenrand darstellen",
                           toggle: outerBorderSwitch,
                           action: #selector(outerBorderToggled))
        scrollView.addSubview(outerBorderRow)

        configureSwitchRow(autoShiftRow, label: autoShiftLabel,
                           text: "Inhalte hinter Tabellen automatisch mit verschieben",
                           toggle: autoShiftSwitch,
                           action: #selector(autoShiftToggled),
                           multiLine: true)
        scrollView.addSubview(autoShiftRow)

        // Color option row matching native app row style
        colorRow.restingColor = AppTheme.modeRest
        colorRow.hoverSurfaceColor = AppTheme.pressed.withAlphaComponent(0.75)
        colorRow.pressedSurfaceColor = AppTheme.pressed
        colorRow.layer.cornerRadius = 14
        colorRow.layer.cornerCurve = .continuous
        colorRow.addTarget(self, action: #selector(tappedDefaultColor), for: .touchUpInside)
        scrollView.addSubview(colorRow)

        colorLabel.text = "Standardfarbe"
        colorLabel.font = AppTheme.futuraDemi(15)
        colorLabel.textColor = AppTheme.ink
        colorLabel.isUserInteractionEnabled = false
        colorRow.addSubview(colorLabel)

        colorSwatch.layer.cornerRadius = 12
        colorSwatch.layer.borderWidth = 1.5
        colorSwatch.layer.borderColor = AppTheme.border.cgColor
        colorSwatch.isUserInteractionEnabled = false
        colorRow.addSubview(colorSwatch)

        colorChevron.image = UIImage(systemName: "chevron.right",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold))
        colorChevron.tintColor = AppTheme.muted
        colorChevron.contentMode = .scaleAspectFit
        colorChevron.isUserInteractionEnabled = false
        colorRow.addSubview(colorChevron)

        configureSwitchRow(autoThicknessRow, label: autoThicknessLabel,
                           text: "Automatische Dicke",
                           toggle: autoThicknessSwitch,
                           action: #selector(autoThicknessToggled))
        scrollView.addSubview(autoThicknessRow)

        thicknessContainer.backgroundColor = AppTheme.modeRest
        thicknessContainer.layer.cornerRadius = 14
        thicknessContainer.layer.cornerCurve = .continuous
        scrollView.addSubview(thicknessContainer)

        thicknessValueLabel.font = AppTheme.futuraDemi(13.5)
        thicknessValueLabel.textColor = AppTheme.ink
        thicknessContainer.addSubview(thicknessValueLabel)

        thicknessSlider.minimumValue = Float(TablePreferences.minWidthMM)
        thicknessSlider.maximumValue = Float(TablePreferences.maxWidthMM)
        thicknessSlider.accessibilityLabel = "Tabellendicke"
        thicknessSlider.addTarget(self, action: #selector(thicknessSliderChanged), for: .valueChanged)
        thicknessContainer.addSubview(thicknessSlider)

        resetButton.setLabel("Tabelleneinstellungen zurücksetzen", destructive: true)
        resetButton.addTarget(self, action: #selector(tappedReset), for: .touchUpInside)
        scrollView.addSubview(resetButton)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handlePrefsChanged),
            name: TablePreferences.didChangeNotification,
            object: nil)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.headerDivider.backgroundColor = AppTheme.border
            self.colorSwatch.layer.borderColor = AppTheme.border.cgColor
            self.reload()
        }

        reload()
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func configureSwitchRow(_ container: UIView,
                                    label: UILabel,
                                    text: String,
                                    toggle: UISwitch,
                                    action: Selector,
                                    multiLine: Bool = false) {
        container.backgroundColor = AppTheme.modeRest
        container.layer.cornerRadius = 14
        container.layer.cornerCurve = .continuous

        label.text = text
        label.font = AppTheme.futuraDemi(multiLine ? 13.5 : 15)
        label.textColor = AppTheme.ink
        label.numberOfLines = multiLine ? 2 : 1
        label.lineBreakMode = .byWordWrapping
        container.addSubview(label)

        toggle.onTintColor = AppTheme.penSelection
        toggle.addTarget(self, action: action, for: .valueChanged)
        container.addSubview(toggle)
    }

    @objc private func handlePrefsChanged() {
        reload()
    }

    func reload() {
        let prefs = TablePreferences.shared
        outerBorderSwitch.isOn = prefs.showOuterBorder
        autoShiftSwitch.isOn = prefs.autoShiftBehindContent
        colorSwatch.backgroundColor = PenPalette.color(prefs.defaultColorHex)
        autoThicknessSwitch.isOn = prefs.autoThickness
        thicknessSlider.value = Float(prefs.manualWidthMM)
        thicknessValueLabel.text = String(format: "Dicke der Feldränder: %.2f mm", prefs.manualWidthMM)

        let manualActive = !prefs.autoThickness
        thicknessContainer.alpha = manualActive ? 1.0 : 0.40
        thicknessSlider.isEnabled = manualActive
        thicknessSlider.isUserInteractionEnabled = manualActive

        let canReset = !prefs.isDefault
        resetButton.isEnabled = canReset
        resetButton.alpha = canReset ? 1.0 : 0.42
    }

    @objc private func outerBorderToggled() {
        TablePreferences.shared.showOuterBorder = outerBorderSwitch.isOn
    }

    @objc private func autoShiftToggled() {
        TablePreferences.shared.autoShiftBehindContent = autoShiftSwitch.isOn
    }

    @objc private func autoThicknessToggled() {
        TablePreferences.shared.autoThickness = autoThicknessSwitch.isOn
        UIView.animate(withDuration: 0.16) {
            self.reload()
        }
    }

    @objc private func thicknessSliderChanged() {
        let mm = (Double(thicknessSlider.value) * 20).rounded() / 20
        TablePreferences.shared.manualWidthMM = mm
        thicknessValueLabel.text = String(format: "Dicke der Feldränder: %.2f mm",
                                          TablePreferences.shared.manualWidthMM)
    }

    @objc private func tappedDefaultColor() {
        onInteractionFeedback?(colorRow, colorRow.wasPressedByPencil)
        guard let host = presenterViewController else { return }
        let picker = UIColorPickerViewController()
        picker.supportsAlpha = false
        picker.selectedColor = PenPalette.color(TablePreferences.shared.defaultColorHex)
        picker.delegate = self
        picker.modalPresentationStyle = .popover
        picker.popoverPresentationController?.sourceView = colorRow
        picker.popoverPresentationController?.sourceRect = colorRow.bounds
        host.present(picker, animated: true)
    }

    func colorPickerViewController(_ viewController: UIColorPickerViewController,
                                   didSelect color: UIColor,
                                   continuously: Bool) {
        let hex = PenPalette.hex(color)
        TablePreferences.shared.defaultColorHex = hex
        colorSwatch.backgroundColor = PenPalette.color(hex)
    }

    func colorPickerViewControllerDidFinish(_ viewController: UIColorPickerViewController) {
        let hex = PenPalette.hex(viewController.selectedColor)
        TablePreferences.shared.defaultColorHex = hex
        colorSwatch.backgroundColor = PenPalette.color(hex)
    }

    @objc private func tappedReset() {
        onInteractionFeedback?(resetButton, resetButton.wasPressedByPencil)
        guard let host = presenterViewController else { return }
        let alert = UIAlertController(
            title: "Tabelleneinstellungen zurücksetzen?",
            message: "Alle Tabelleneinstellungen werden auf die Standardwerte zurückgesetzt.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Zurücksetzen", style: .destructive) { _ in
            TablePreferences.shared.reset()
        })
        host.present(alert, animated: true)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let sepH = 1 / max(1, window?.screen.scale ?? 2)
        headerDivider.frame = CGRect(x: 16, y: 0, width: max(0, bounds.width - 32), height: sepH)
        scrollView.frame = CGRect(x: 0, y: 1, width: bounds.width, height: max(1, bounds.height - 1))

        let pad: CGFloat = 14
        let w = max(80, bounds.width - pad * 2)
        var y: CGFloat = 12

        // 1. Tabellenrand darstellen
        outerBorderRow.frame = CGRect(x: pad, y: y, width: w, height: 48)
        layoutSwitchInside(outerBorderRow, label: outerBorderLabel, toggle: outerBorderSwitch)
        y += 56

        // 2. Inhalte hinter Tabellen automatisch mit verschieben
        autoShiftRow.frame = CGRect(x: pad, y: y, width: w, height: 56)
        layoutSwitchInside(autoShiftRow, label: autoShiftLabel, toggle: autoShiftSwitch)
        y += 64

        // 3. Standardfarbe
        colorRow.frame = CGRect(x: pad, y: y, width: w, height: 48)
        colorChevron.frame = CGRect(x: w - 26, y: (48 - 16) * 0.5, width: 14, height: 16)
        colorSwatch.frame = CGRect(x: colorChevron.frame.minX - 32, y: (48 - 24) * 0.5, width: 24, height: 24)
        colorLabel.frame = CGRect(x: 14, y: 0, width: max(40, colorSwatch.frame.minX - 22), height: 48)
        y += 56

        // 4. Automatische Dicke
        autoThicknessRow.frame = CGRect(x: pad, y: y, width: w, height: 48)
        layoutSwitchInside(autoThicknessRow, label: autoThicknessLabel, toggle: autoThicknessSwitch)
        y += 56

        // 5. Thickness slider (0.10 - 2.00 mm)
        thicknessContainer.frame = CGRect(x: pad, y: y, width: w, height: 136)
        thicknessValueLabel.frame = CGRect(x: 14, y: 10, width: max(40, w - 28), height: 22)
        thicknessSlider.frame = CGRect(x: 10, y: 34, width: max(40, w - 20), height: 96)
        y += 146

        // 6. Red reset button
        resetButton.frame = CGRect(x: pad, y: y, width: w, height: 48)
        y += 60

        scrollView.contentSize = CGSize(width: bounds.width, height: y)
    }

    private func layoutSwitchInside(_ row: UIView, label: UILabel, toggle: UISwitch) {
        let h = row.bounds.height
        let swSize = toggle.sizeThatFits(.zero)
        toggle.frame = CGRect(x: row.bounds.width - swSize.width - 12,
                              y: (h - swSize.height) * 0.5,
                              width: swSize.width, height: swSize.height)
        label.frame = CGRect(x: 14, y: 4, width: max(40, toggle.frame.minX - 22), height: h - 8)
    }
}

// MARK: - Table Grip Tap Menu Popover (Add / Remove Row or Column)

final class TableGripMenuPopoverView: UIView {
    enum Action {
        case add
        case removeFirst   // "Zeile oben entfernen" / "Spalte links entfernen"
        case removeSecond  // "Zeile unten entfernen" / "Spalte rechts entfernen"
        case cancel
    }

    var onAction: ((Action) -> Void)?

    private var buttons: [(Action, AccessoryButton)] = []
    private var separators: [UIView] = []

    static let menuWidth: CGFloat = 236
    static let rowHeight: CGFloat = 44

    init(grip: TableGrip, table: TableData) {
        super.init(frame: .zero)
        backgroundColor = AppTheme.surface
        layer.cornerRadius = 18
        layer.cornerCurve = .continuous
        layer.borderWidth = 1
        layer.borderColor = AppTheme.border.cgColor
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.18
        layer.shadowRadius = 16
        layer.shadowOffset = CGSize(width: 0, height: 6)

        let isColumn = grip.isVertical
        let canAdd = isColumn ? table.canAddColumn : table.canAddRow
        let canRemove = isColumn ? table.canRemoveColumn : table.canRemoveRow
        let hasFirst = grip.lineIndex > 0
        let hasSecond = grip.lineIndex < (isColumn ? table.columnCount : table.rowCount)

        let items: [(Action, String, Bool, Bool)] = [
            (.add, isColumn ? "Spalte hinzufügen" : "Zeile hinzufügen", canAdd, false),
            (.removeFirst, isColumn ? "Spalte links entfernen" : "Zeile oben entfernen", canRemove && hasFirst, true),
            (.removeSecond, isColumn ? "Spalte rechts entfernen" : "Zeile unten entfernen", canRemove && hasSecond, true),
            (.cancel, "Abbrechen", true, false)
        ]

        for (idx, item) in items.enumerated() {
            let btn = AccessoryButton(frame: .zero)
            btn.restingColor = .clear
            btn.hoverSurfaceColor = AppTheme.hover.withAlphaComponent(0.14)
            btn.pressedSurfaceColor = AppTheme.pressed
            btn.layer.cornerRadius = idx == 0 || idx == items.count - 1 ? 18 : 0
            if idx == 0 {
                btn.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            } else if idx == items.count - 1 {
                btn.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            } else {
                btn.layer.maskedCorners = []
            }
            btn.setTitle(item.1, for: .normal)
            btn.titleLabel?.font = AppTheme.futuraDemi(14.5)
            btn.setTitleColor(item.3 ? .systemRed : (item.0 == .cancel ? AppTheme.muted : AppTheme.ink), for: .normal)
            btn.isEnabled = item.2
            btn.alpha = item.2 ? 1.0 : 0.36
            let chosen = item.0
            btn.addAction(UIAction { [weak self] _ in
                self?.onAction?(chosen)
            }, for: .touchUpInside)
            addSubview(btn)
            buttons.append((chosen, btn))

            if idx > 0 {
                let sep = UIView()
                sep.backgroundColor = AppTheme.border
                sep.isUserInteractionEnabled = false
                addSubview(sep)
                separators.append(sep)
            }
        }

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.backgroundColor = AppTheme.surface
            self.layer.borderColor = AppTheme.border.cgColor
            self.separators.forEach { $0.backgroundColor = AppTheme.border }
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(grip:table:)") }

    var intrinsicMenuSize: CGSize {
        CGSize(width: Self.menuWidth, height: CGFloat(buttons.count) * Self.rowHeight)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let sepH = 1 / max(1, window?.screen.scale ?? 2)
        for (idx, (_, btn)) in buttons.enumerated() {
            btn.frame = CGRect(x: 0, y: CGFloat(idx) * Self.rowHeight,
                               width: bounds.width, height: Self.rowHeight)
        }
        for (idx, sep) in separators.enumerated() {
            sep.frame = CGRect(x: 12, y: CGFloat(idx + 1) * Self.rowHeight,
                               width: max(0, bounds.width - 24), height: sepH)
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {}
}
