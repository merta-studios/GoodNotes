import UIKit

/// V98 (#13) & V99 (#7, #8): Centered native-styled modal window for "Objekt erstellen"
/// (launched from the Lasso `…` menu). Matches `AccessoryBubble` / app settings aesthetics:
/// crisp floating shadow container + surface card, inset title hairline, top-right 50×50
/// GlassCloseButton, square checkerboard preview, native `AppTheme.modeRest` switch row,
/// green-highlighted `AccessoryButton` mode cards, hoverable category rows, and full
/// background touch/hover absorption.
public final class CreateObjectOverlayView: UIView, UITextFieldDelegate {
    public enum SaveDestination {
        case existingCategory(UUID)
        case newCategory(name: String)
    }

    public var onClose: (() -> Void)?
    public var onConfirm: ((Bool, SaveDestination) -> Void)?

    private let backdrop = UIControl()
    private let cardShadow = UIView()
    private let card = UIView()
    private let titleLabel = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let headerDivider = UIView()

    private let previewChecker = TransparencyCheckerboardView(frame: .zero)
    private let previewImageView = UIImageView()
    private let previewBorder = UIView()
    private let skippedHintLabel = UILabel()

    private let convertRow = UIView()
    private let convertLabel = UILabel()
    private let convertSwitch = PencilSwitch(frame: .zero)

    private let existingModeCard = AccessoryButton(frame: .zero)
    private let createModeCard = AccessoryButton(frame: .zero)
    private var isCreateNewMode = false

    // Mode 0: Select existing category
    private let categoryListScroll = UIScrollView()
    private var categoryOptionViews: [CreateCategoryRowButton] = []
    private let emptyCategoriesLabel = UILabel()
    private var selectedCategoryID: UUID?

    // Mode 1: Create new category with object
    private let newCategoryContainer = UIView()
    private let nameField = UITextField()
    private let limitHintLabel = UILabel()

    private let confirmButton = AccessoryButton(frame: .zero)
    private var keyboardHeight: CGFloat = 0
    private let skippedIncompatibleCount: Int

    public init(previewImage: UIImage, skippedIncompatibleCount: Int) {
        self.skippedIncompatibleCount = skippedIncompatibleCount
        super.init(frame: .zero)
        backgroundColor = .clear

        backdrop.backgroundColor = UIColor.black.withAlphaComponent(0.42)
        backdrop.addTarget(self, action: #selector(tappedBackdrop), for: .touchUpInside)
        addSubview(backdrop)

        // Outer shadow container so the crisp floating shadow is never clipped by `card`.
        cardShadow.backgroundColor = .clear
        cardShadow.layer.shadowColor = UIColor.black.cgColor
        cardShadow.layer.shadowOpacity = 0.24
        cardShadow.layer.shadowRadius = 26
        cardShadow.layer.shadowOffset = CGSize(width: 0, height: 12)
        addSubview(cardShadow)

        card.backgroundColor = AppTheme.surface
        card.layer.cornerRadius = 22
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 1
        card.layer.borderColor = AppTheme.border.cgColor
        card.clipsToBounds = true
        cardShadow.addSubview(card)

        titleLabel.text = "Objekt erstellen"
        titleLabel.font = AppTheme.futuraDemi(20)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        card.addSubview(titleLabel)

        closeButton.addTarget(self, action: #selector(tappedClose), for: .touchUpInside)
        card.addSubview(closeButton)

        headerDivider.backgroundColor = AppTheme.border
        card.addSubview(headerDivider)

        // Square transparency checkerboard preview (zero inner shadow)
        previewChecker.tileSize = 10
        previewChecker.layer.cornerRadius = 16
        previewChecker.layer.cornerCurve = .continuous
        card.addSubview(previewChecker)

        previewImageView.image = previewImage
        previewImageView.contentMode = .scaleAspectFit
        previewImageView.isUserInteractionEnabled = false
        previewChecker.addSubview(previewImageView)

        previewBorder.backgroundColor = .clear
        previewBorder.layer.cornerRadius = 16
        previewBorder.layer.cornerCurve = .continuous
        previewBorder.layer.borderWidth = 1
        previewBorder.layer.borderColor = AppTheme.border.cgColor
        previewBorder.isUserInteractionEnabled = false
        card.addSubview(previewBorder)

        skippedHintLabel.text = skippedIncompatibleCount == 1
            ? "1 nicht kompatibles Element wurde entfernt."
            : "\(skippedIncompatibleCount) nicht kompatible Elemente wurden entfernt."
        skippedHintLabel.font = AppTheme.futuraDemi(11.5)
        skippedHintLabel.textColor = AppTheme.muted
        skippedHintLabel.textAlignment = .center
        skippedHintLabel.isHidden = skippedIncompatibleCount <= 0
        card.addSubview(skippedHintLabel)

        // "Zu einem Bild umwandeln" switch row matching app settings rows (`AppTheme.modeRest`)
        convertRow.backgroundColor = AppTheme.modeRest
        convertRow.layer.cornerRadius = 14
        convertRow.layer.cornerCurve = .continuous
        card.addSubview(convertRow)

        convertLabel.text = "Zu einem Bild umwandeln"
        convertLabel.font = AppTheme.futuraDemi(14.5)
        convertLabel.textColor = AppTheme.ink
        convertRow.addSubview(convertLabel)

        convertSwitch.isOn = false
        convertSwitch.onTintColor = AppTheme.penSelection
        convertRow.addSubview(convertSwitch)

        // Native two-card mode selector matching PenSettings / SelectionStrokeSettings cards
        isCreateNewMode = ObjectsLibraryStore.shared.categories.isEmpty
        configureModeCard(existingModeCard, title: "Kategorie auswählen",
                          action: #selector(selectExistingMode))
        configureModeCard(createModeCard, title: "Neue Kategorie",
                          action: #selector(selectCreateMode))
        card.addSubview(existingModeCard)
        card.addSubview(createModeCard)

        // Mode 0: Existing category picker
        categoryListScroll.backgroundColor = .clear
        categoryListScroll.showsVerticalScrollIndicator = true
        categoryListScroll.alwaysBounceVertical = true
        card.addSubview(categoryListScroll)

        emptyCategoriesLabel.text = "Noch keine Kategorien vorhanden.\nErstelle eine neue Kategorie mit diesem Objekt."
        emptyCategoriesLabel.font = AppTheme.futuraDemi(13)
        emptyCategoriesLabel.textColor = AppTheme.muted
        emptyCategoriesLabel.textAlignment = .center
        emptyCategoriesLabel.numberOfLines = 0
        card.addSubview(emptyCategoriesLabel)

        // Mode 1: New category name field
        newCategoryContainer.backgroundColor = .clear
        card.addSubview(newCategoryContainer)

        nameField.placeholder = "Kategoriename eingeben"
        nameField.font = AppTheme.futuraDemi(15)
        nameField.textColor = AppTheme.ink
        nameField.backgroundColor = AppTheme.modeRest
        nameField.layer.cornerRadius = 14
        nameField.layer.cornerCurve = .continuous
        nameField.layer.borderWidth = 1
        nameField.layer.borderColor = AppTheme.border.cgColor
        nameField.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 1))
        nameField.leftViewMode = .always
        nameField.clearButtonMode = .whileEditing
        nameField.returnKeyType = .done
        nameField.autocapitalizationType = .sentences
        nameField.delegate = self
        nameField.addTarget(self, action: #selector(nameFieldChanged), for: .editingChanged)
        newCategoryContainer.addSubview(nameField)

        limitHintLabel.font = AppTheme.futuraDemi(12)
        limitHintLabel.textColor = AppTheme.muted
        limitHintLabel.textAlignment = .left
        limitHintLabel.numberOfLines = 0
        newCategoryContainer.addSubview(limitHintLabel)

        // Confirm primary action button matching app's green pill button language
        confirmButton.restingColor = AppTheme.penSelection
        confirmButton.hoverSurfaceColor = AppTheme.penSelection.withAlphaComponent(0.88)
        confirmButton.pressedSurfaceColor = UIColor(red: 0.25, green: 0.50, blue: 0.30, alpha: 1)
        confirmButton.layer.cornerRadius = 15
        confirmButton.layer.cornerCurve = .continuous
        confirmButton.titleLabel?.font = AppTheme.futuraDemi(15.5)
        confirmButton.setTitleColor(.white, for: .normal)
        confirmButton.addTarget(self, action: #selector(tappedConfirm), for: .touchUpInside)
        card.addSubview(confirmButton)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleKeyboard(_:)),
            name: UIResponder.keyboardWillChangeFrameNotification,
            object: nil)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.card.layer.borderColor = AppTheme.border.cgColor
            self.headerDivider.backgroundColor = AppTheme.border
            self.previewBorder.layer.borderColor = AppTheme.border.cgColor
            self.nameField.layer.borderColor = AppTheme.border.cgColor
            self.syncModeVisibility()
        }

        rebuildCategoryRows()
        syncModeVisibility()
    }

    public required init?(coder: NSCoder) { fatalError("Use init(previewImage:skippedIncompatibleCount:)") }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func configureModeCard(_ button: AccessoryButton, title: String, action: Selector) {
        button.restingColor = AppTheme.modeRest
        button.selectedSurfaceColor = AppTheme.penSelection
        button.hoverSurfaceColor = AppTheme.pressed.withAlphaComponent(0.75)
        button.pressedSurfaceColor = AppTheme.pressed
        button.layer.cornerRadius = 13
        button.layer.cornerCurve = .continuous
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = AppTheme.futuraDemi(13.5)
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.85
        button.addTarget(self, action: action, for: .touchUpInside)
    }

    private func rebuildCategoryRows() {
        categoryOptionViews.forEach { $0.removeFromSuperview() }
        categoryOptionViews.removeAll()

        let store = ObjectsLibraryStore.shared
        let cats = store.categories
        emptyCategoriesLabel.isHidden = !cats.isEmpty

        if selectedCategoryID == nil {
            selectedCategoryID = cats.first(where: { $0.objects.count < ObjectsLibraryStore.maxObjectsPerCategory })?.id
        }

        for cat in cats {
            let isFull = cat.objects.count >= ObjectsLibraryStore.maxObjectsPerCategory
            let btn = CreateCategoryRowButton(frame: .zero)
            let thumb = cat.objects.first.flatMap { store.thumbnailImage(for: $0) }
            btn.configure(
                name: cat.name,
                countText: isFull
                    ? "Voll (\(cat.objects.count)/\(ObjectsLibraryStore.maxObjectsPerCategory))"
                    : "\(cat.objects.count) / \(ObjectsLibraryStore.maxObjectsPerCategory)",
                thumbnail: thumb,
                selected: selectedCategoryID == cat.id,
                disabled: isFull)
            let cid = cat.id
            btn.addAction(UIAction { [weak self] _ in
                guard let self, !isFull else { return }
                self.selectedCategoryID = cid
                self.updateCategoryRowSelections()
                self.updateConfirmState()
            }, for: .touchUpInside)
            categoryListScroll.addSubview(btn)
            categoryOptionViews.append(btn)
        }
    }

    private func updateCategoryRowSelections() {
        let cats = ObjectsLibraryStore.shared.categories
        for (idx, row) in categoryOptionViews.enumerated() where idx < cats.count {
            row.setSelected(cats[idx].id == selectedCategoryID)
        }
    }

    @objc private func selectExistingMode() {
        guard isCreateNewMode else { return }
        isCreateNewMode = false
        nameField.resignFirstResponder()
        syncModeVisibility()
    }

    @objc private func selectCreateMode() {
        guard !isCreateNewMode else { return }
        isCreateNewMode = true
        syncModeVisibility()
    }

    private func syncModeVisibility() {
        existingModeCard.isSelectedMode = !isCreateNewMode
        createModeCard.isSelectedMode = isCreateNewMode
        existingModeCard.setTitleColor(!isCreateNewMode ? .white : AppTheme.ink, for: .normal)
        createModeCard.setTitleColor(isCreateNewMode ? .white : AppTheme.ink, for: .normal)

        categoryListScroll.isHidden = isCreateNewMode
        emptyCategoriesLabel.isHidden = isCreateNewMode || !ObjectsLibraryStore.shared.categories.isEmpty
        newCategoryContainer.isHidden = !isCreateNewMode

        let store = ObjectsLibraryStore.shared
        if store.canCreateCategory {
            limitHintLabel.text = "\(store.categories.count) von \(ObjectsLibraryStore.maxCategories) Kategorien verwendet."
            limitHintLabel.textColor = AppTheme.muted
            nameField.isEnabled = true
            nameField.alpha = 1
        } else {
            limitHintLabel.text = "Maximale Anzahl von \(ObjectsLibraryStore.maxCategories) Kategorien erreicht."
            limitHintLabel.textColor = .systemRed
            nameField.isEnabled = false
            nameField.alpha = 0.5
        }
        confirmButton.setTitle(isCreateNewMode ? "Kategorie mit Objekt erstellen" : "In Kategorie sichern", for: .normal)
        updateConfirmState()
        setNeedsLayout()
    }

    @objc private func nameFieldChanged() {
        updateConfirmState()
    }

    private func updateConfirmState() {
        let enabled: Bool
        if isCreateNewMode {
            let trimmed = (nameField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            enabled = !trimmed.isEmpty && ObjectsLibraryStore.shared.canCreateCategory
        } else {
            if let cid = selectedCategoryID {
                enabled = ObjectsLibraryStore.shared.canAddObject(toCategoryID: cid)
            } else {
                enabled = false
            }
        }
        confirmButton.isEnabled = enabled
        confirmButton.alpha = enabled ? 1.0 : 0.42
    }

    public func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    @objc private func handleKeyboard(_ note: Notification) {
        guard let info = note.userInfo,
              let endFrame = info[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let local = convert(endFrame, from: nil)
        let overlap = max(0, bounds.maxY - local.minY)
        keyboardHeight = overlap
        let dur = (info[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25
        UIView.animate(withDuration: dur, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
            self.layoutCard()
        }
    }

    @objc private func tappedBackdrop() {
        // V110 (#5): Tapping dimmed backdrop never dismisses centered modal windows (only closes keyboard).
        if nameField.isFirstResponder {
            nameField.resignFirstResponder()
        }
    }

    @objc private func tappedClose() {
        nameField.resignFirstResponder()
        onClose?()
    }

    @objc private func tappedConfirm() {
        let convertToImg = convertSwitch.isOn
        if isCreateNewMode {
            let trimmed = (nameField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, ObjectsLibraryStore.shared.canCreateCategory else { return }
            nameField.resignFirstResponder()
            onConfirm?(convertToImg, .newCategory(name: trimmed))
        } else {
            guard let cid = selectedCategoryID,
                  ObjectsLibraryStore.shared.canAddObject(toCategoryID: cid) else { return }
            onConfirm?(convertToImg, .existingCategory(cid))
        }
    }

    // V99 (#7): Fully absorb all touches so nothing in the background can react while open.
    public override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {}
    public override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {}
    public override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {}
    public override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {}

    public override func layoutSubviews() {
        super.layoutSubviews()
        backdrop.frame = bounds
        layoutCard()
    }

    private func layoutCard() {
        let safeTop = max(safeAreaInsets.top, 20) + 12
        let safeBottom = max(safeAreaInsets.bottom + 12, keyboardHeight + 12)
        let maxH = max(380, bounds.height - safeTop - safeBottom)
        let cardW = min(426, bounds.width - 32)
        let desiredH: CGFloat = skippedIncompatibleCount > 0 ? 596 : 574
        let cardH = min(maxH, desiredH)
        let cardY = safeTop + max(0, (maxH - cardH) * 0.5)
        cardShadow.frame = CGRect(x: (bounds.width - cardW) * 0.5, y: cardY, width: cardW, height: cardH)
        card.frame = cardShadow.bounds

        let pad: CGFloat = 18
        closeButton.frame = CGRect(x: cardW - 62, y: 8, width: 50, height: 50)
        titleLabel.frame = CGRect(x: 62, y: 16, width: max(80, cardW - 124), height: 34)
        let sepH = 1 / max(1, window?.screen.scale ?? 2)
        headerDivider.frame = CGRect(x: 16, y: 60, width: max(0, cardW - 32), height: sepH)

        let previewSide: CGFloat = min(172, max(110, cardH - 392))
        let previewY: CGFloat = 74
        previewChecker.frame = CGRect(x: (cardW - previewSide) * 0.5, y: previewY,
                                      width: previewSide, height: previewSide)
        previewImageView.frame = previewChecker.bounds
        previewBorder.frame = previewChecker.frame

        var cursorY = previewChecker.frame.maxY + 10
        if skippedIncompatibleCount > 0 {
            skippedHintLabel.frame = CGRect(x: pad, y: cursorY, width: cardW - pad * 2, height: 18)
            cursorY += 22
        }

        let innerW = cardW - pad * 2
        convertRow.frame = CGRect(x: pad, y: cursorY, width: innerW, height: 48)
        let swSize = CGSize(width: 56, height: 32)
        convertSwitch.frame = CGRect(x: innerW - 14 - swSize.width,
                                     y: (48 - swSize.height) * 0.5,
                                     width: swSize.width, height: swSize.height)
        convertLabel.frame = CGRect(x: 14, y: 0, width: max(40, convertSwitch.frame.minX - 22), height: 48)
        cursorY = convertRow.frame.maxY + 12

        let tabGap: CGFloat = 8
        let tabW = (innerW - tabGap) * 0.5
        existingModeCard.setRestingFrame(CGRect(x: pad, y: cursorY, width: tabW, height: 40))
        createModeCard.setRestingFrame(CGRect(x: pad + tabW + tabGap, y: cursorY, width: tabW, height: 40))
        cursorY = existingModeCard.frame.maxY + 12

        let confirmH: CGFloat = 48
        confirmButton.setRestingFrame(CGRect(x: pad, y: cardH - pad - confirmH, width: innerW, height: confirmH))

        let bodyH = max(72, confirmButton.frame.minY - cursorY - 12)
        let bodyRect = CGRect(x: pad, y: cursorY, width: innerW, height: bodyH)

        categoryListScroll.frame = bodyRect
        emptyCategoriesLabel.frame = bodyRect.insetBy(dx: 12, dy: 8)
        let rowH: CGFloat = 50
        let gap: CGFloat = 6
        for (idx, row) in categoryOptionViews.enumerated() {
            row.frame = CGRect(x: 0, y: CGFloat(idx) * (rowH + gap), width: innerW, height: rowH)
        }
        let listH = categoryOptionViews.isEmpty ? 0 : CGFloat(categoryOptionViews.count) * (rowH + gap)
        categoryListScroll.contentSize = CGSize(width: innerW, height: listH)

        newCategoryContainer.frame = bodyRect
        nameField.frame = CGRect(x: 0, y: 4, width: innerW, height: 48)
        limitHintLabel.frame = CGRect(x: 4, y: 60, width: innerW - 8, height: 36)
    }
}

private final class CreateCategoryRowButton: UIControl {
    private let thumbCard = UIView()
    private let thumbView = UIImageView()
    private let nameLabel = UILabel()
    private let countLabel = UILabel()
    private let checkView = UIImageView()
    private var isSelectedRow = false
    private var isHovered = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = 13
        layer.cornerCurve = .continuous

        thumbCard.backgroundColor = .white
        thumbCard.layer.cornerRadius = 8
        thumbCard.layer.borderWidth = 0.5
        thumbCard.layer.borderColor = UIColor.black.withAlphaComponent(0.10).cgColor
        thumbCard.isUserInteractionEnabled = false
        addSubview(thumbCard)

        thumbView.contentMode = .scaleAspectFit
        thumbView.isUserInteractionEnabled = false
        thumbCard.addSubview(thumbView)

        nameLabel.font = AppTheme.futuraDemi(14)
        nameLabel.textColor = AppTheme.ink
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.isUserInteractionEnabled = false
        addSubview(nameLabel)

        countLabel.font = AppTheme.futuraDemi(11.5)
        countLabel.textColor = AppTheme.muted
        countLabel.textAlignment = .right
        countLabel.isUserInteractionEnabled = false
        addSubview(countLabel)

        checkView.image = UIImage(systemName: "checkmark.circle.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold))
        checkView.tintColor = AppTheme.penSelection
        checkView.isUserInteractionEnabled = false
        addSubview(checkView)

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        addGestureRecognizer(hover)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func configure(name: String, countText: String, thumbnail: UIImage?,
                   selected: Bool, disabled: Bool) {
        nameLabel.text = name
        countLabel.text = countText
        isEnabled = !disabled
        alpha = disabled ? 0.45 : 1.0
        if let thumb = thumbnail {
            thumbView.image = thumb.withRenderingMode(.alwaysOriginal)
        } else {
            thumbView.image = UIImage(systemName: "square.grid.2x2")
            thumbView.tintColor = UIColor(white: 0.45, alpha: 1)
        }
        setSelected(selected && !disabled)
    }

    func setSelected(_ selected: Bool) {
        isSelectedRow = selected
        updateSurface()
    }

    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        let active = (gesture.state == .began || gesture.state == .changed)
        guard active != isHovered else { return }
        isHovered = active
        updateSurface()
    }

    override var isHighlighted: Bool {
        didSet { updateSurface() }
    }

    private func updateSurface() {
        if isSelectedRow {
            backgroundColor = AppTheme.penSelection.withAlphaComponent(0.15)
            layer.borderWidth = 1.5
            layer.borderColor = AppTheme.penSelection.cgColor
        } else if isHighlighted {
            backgroundColor = AppTheme.pressed
            layer.borderWidth = 0
            layer.borderColor = UIColor.clear.cgColor
        } else if isHovered {
            backgroundColor = AppTheme.pressed.withAlphaComponent(0.65)
            layer.borderWidth = 1
            layer.borderColor = AppTheme.border.cgColor
        } else {
            backgroundColor = AppTheme.modeRest
            layer.borderWidth = 0
            layer.borderColor = UIColor.clear.cgColor
        }
        checkView.isHidden = !isSelectedRow
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let h = bounds.height
        let side: CGFloat = 34
        thumbCard.frame = CGRect(x: 10, y: (h - side) * 0.5, width: side, height: side)
        thumbView.frame = thumbCard.bounds.insetBy(dx: 4, dy: 4)
        checkView.frame = CGRect(x: bounds.width - 32, y: (h - 20) * 0.5, width: 20, height: 20)
        countLabel.frame = CGRect(x: checkView.frame.minX - 76, y: 0, width: 70, height: h)
        let nameX = thumbCard.frame.maxX + 10
        nameLabel.frame = CGRect(x: nameX, y: 0, width: max(40, countLabel.frame.minX - nameX - 6), height: h)
    }
}
