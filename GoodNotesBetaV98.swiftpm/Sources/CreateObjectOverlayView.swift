import UIKit

/// V98 (#13): Centered modal window for "Objekt erstellen" (launched from the Lasso `…` menu).
/// Shows an edge-to-edge tight transparency-checkerboard preview of compatible selected elements,
/// a "Zu einem Bild umwandeln" switch (default OFF), and clean flows for
/// "Kategorie auswählen" or "Kategorie mit Objekt erstellen".
final class CreateObjectOverlayView: UIView, UITextFieldDelegate {
    enum SaveDestination {
        case existingCategory(UUID)
        case newCategory(name: String)
    }

    var onClose: (() -> Void)?
    var onConfirm: ((Bool, SaveDestination) -> Void)?

    private let backdrop = UIControl()
    private let card = UIView()
    private let titleLabel = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)

    private let previewChecker = TransparencyCheckerboardView(frame: .zero)
    private let previewImageView = UIImageView()
    private let previewBorder = UIView()
    private let skippedHintLabel = UILabel()

    private let convertRow = UIView()
    private let convertLabel = UILabel()
    private let convertSwitch = UISwitch()

    private let modeControl = UISegmentedControl(items: [
        "Kategorie auswählen",
        "Kategorie mit Objekt erstellen"
    ])

    // Mode 0: Select existing category
    private let categoryListScroll = UIScrollView()
    private var categoryOptionViews: [CreateCategoryRowButton] = []
    private let emptyCategoriesLabel = UILabel()
    private var selectedCategoryID: UUID?

    // Mode 1: Create new category with object
    private let newCategoryContainer = UIView()
    private let nameField = UITextField()
    private let limitHintLabel = UILabel()

    private let confirmButton = UIButton(type: .system)
    private var keyboardHeight: CGFloat = 0
    private let skippedIncompatibleCount: Int

    init(previewImage: UIImage, skippedIncompatibleCount: Int) {
        self.skippedIncompatibleCount = skippedIncompatibleCount
        super.init(frame: .zero)
        backgroundColor = .clear

        backdrop.backgroundColor = UIColor.black.withAlphaComponent(0.36)
        backdrop.addTarget(self, action: #selector(tappedBackdrop), for: .touchUpInside)
        addSubview(backdrop)

        card.backgroundColor = AppTheme.surface
        card.layer.cornerRadius = 22
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 1
        card.layer.borderColor = AppTheme.border.cgColor
        card.layer.shadowColor = UIColor.black.cgColor
        card.layer.shadowOpacity = 0.22
        card.layer.shadowRadius = 24
        card.layer.shadowOffset = CGSize(width: 0, height: 10)
        card.clipsToBounds = true
        addSubview(card)

        titleLabel.text = "Objekt erstellen"
        titleLabel.font = AppTheme.futuraDemi(20)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        card.addSubview(titleLabel)

        closeButton.addTarget(self, action: #selector(tappedClose), for: .touchUpInside)
        card.addSubview(closeButton)

        // Square transparency checkerboard preview (NO inner shadow)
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
        skippedHintLabel.font = UIFont.systemFont(ofSize: 12, weight: .regular)
        skippedHintLabel.textColor = AppTheme.muted
        skippedHintLabel.textAlignment = .center
        skippedHintLabel.isHidden = skippedIncompatibleCount <= 0
        card.addSubview(skippedHintLabel)

        // "Zu einem Bild umwandeln" switch row (default OFF)
        convertRow.backgroundColor = UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor.white.withAlphaComponent(0.07)
                : UIColor.black.withAlphaComponent(0.04)
        }
        convertRow.layer.cornerRadius = 12
        convertRow.layer.cornerCurve = .continuous
        card.addSubview(convertRow)

        convertLabel.text = "Zu einem Bild umwandeln"
        convertLabel.font = AppTheme.futuraDemi(14.5)
        convertLabel.textColor = AppTheme.ink
        convertRow.addSubview(convertLabel)

        convertSwitch.isOn = false
        convertSwitch.onTintColor = AppTheme.penSelection
        convertRow.addSubview(convertSwitch)

        // Mode selector
        let hasExisting = !ObjectsLibraryStore.shared.categories.isEmpty
        modeControl.selectedSegmentIndex = hasExisting ? 0 : 1
        modeControl.selectedSegmentTintColor = AppTheme.penSelection
        modeControl.setTitleTextAttributes([
            .font: AppTheme.futuraDemi(12.5),
            .foregroundColor: AppTheme.ink
        ], for: .normal)
        modeControl.setTitleTextAttributes([
            .font: AppTheme.futuraDemi(12.5),
            .foregroundColor: UIColor.white
        ], for: .selected)
        modeControl.addTarget(self, action: #selector(modeChanged), for: .valueChanged)
        card.addSubview(modeControl)

        // Mode 0: Existing category picker
        categoryListScroll.backgroundColor = .clear
        categoryListScroll.showsVerticalScrollIndicator = true
        categoryListScroll.alwaysBounceVertical = true
        card.addSubview(categoryListScroll)

        emptyCategoriesLabel.text = "Noch keine Kategorien vorhanden.\nErstelle eine neue Kategorie mit diesem Objekt."
        emptyCategoriesLabel.font = UIFont.systemFont(ofSize: 13, weight: .regular)
        emptyCategoriesLabel.textColor = AppTheme.muted
        emptyCategoriesLabel.textAlignment = .center
        emptyCategoriesLabel.numberOfLines = 0
        card.addSubview(emptyCategoriesLabel)

        // Mode 1: New category name field
        newCategoryContainer.backgroundColor = .clear
        card.addSubview(newCategoryContainer)

        nameField.placeholder = "Kategoriename eingeben"
        nameField.font = UIFont.systemFont(ofSize: 15, weight: .medium)
        nameField.textColor = AppTheme.ink
        nameField.backgroundColor = UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor.white.withAlphaComponent(0.09)
                : UIColor.black.withAlphaComponent(0.05)
        }
        nameField.layer.cornerRadius = 12
        nameField.layer.cornerCurve = .continuous
        nameField.layer.borderWidth = 1
        nameField.layer.borderColor = AppTheme.border.cgColor
        nameField.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 12, height: 1))
        nameField.leftViewMode = .always
        nameField.clearButtonMode = .whileEditing
        nameField.returnKeyType = .done
        nameField.autocapitalizationType = .sentences
        nameField.delegate = self
        nameField.addTarget(self, action: #selector(nameFieldChanged), for: .editingChanged)
        newCategoryContainer.addSubview(nameField)

        limitHintLabel.font = UIFont.systemFont(ofSize: 12.5, weight: .regular)
        limitHintLabel.textColor = AppTheme.muted
        limitHintLabel.textAlignment = .left
        limitHintLabel.numberOfLines = 0
        newCategoryContainer.addSubview(limitHintLabel)

        // Confirm button
        confirmButton.titleLabel?.font = AppTheme.futuraDemi(15.5)
        confirmButton.setTitleColor(.white, for: .normal)
        confirmButton.backgroundColor = AppTheme.penSelection
        confirmButton.layer.cornerRadius = 13
        confirmButton.layer.cornerCurve = .continuous
        confirmButton.addTarget(self, action: #selector(tappedConfirm), for: .touchUpInside)
        card.addSubview(confirmButton)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleKeyboard(_:)),
            name: UIResponder.keyboardWillChangeFrameNotification,
            object: nil)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.card.layer.borderColor = AppTheme.border.cgColor
            self.previewBorder.layer.borderColor = AppTheme.border.cgColor
            self.nameField.layer.borderColor = AppTheme.border.cgColor
        }

        rebuildCategoryRows()
        syncModeVisibility()
    }

    required init?(coder: NSCoder) { fatalError("Use init(previewImage:skippedIncompatibleCount:)") }

    deinit {
        NotificationCenter.default.removeObserver(self)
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

    @objc private func modeChanged() {
        if modeControl.selectedSegmentIndex == 0 {
            nameField.resignFirstResponder()
        }
        syncModeVisibility()
    }

    private func syncModeVisibility() {
        let isCreateNew = modeControl.selectedSegmentIndex == 1
        categoryListScroll.isHidden = isCreateNew
        emptyCategoriesLabel.isHidden = isCreateNew || !ObjectsLibraryStore.shared.categories.isEmpty
        newCategoryContainer.isHidden = !isCreateNew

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
        confirmButton.setTitle(isCreateNew ? "Kategorie erstellen & sichern" : "In Kategorie sichern", for: .normal)
        updateConfirmState()
        setNeedsLayout()
    }

    @objc private func nameFieldChanged() {
        updateConfirmState()
    }

    private func updateConfirmState() {
        let isCreateNew = modeControl.selectedSegmentIndex == 1
        let enabled: Bool
        if isCreateNew {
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

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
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
        if nameField.isFirstResponder {
            nameField.resignFirstResponder()
        } else {
            onClose?()
        }
    }

    @objc private func tappedClose() {
        nameField.resignFirstResponder()
        onClose?()
    }

    @objc private func tappedConfirm() {
        let convertToImg = convertSwitch.isOn
        if modeControl.selectedSegmentIndex == 1 {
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

    override func layoutSubviews() {
        super.layoutSubviews()
        backdrop.frame = bounds
        layoutCard()
    }

    private func layoutCard() {
        let safeTop = max(safeAreaInsets.top, 20) + 12
        let safeBottom = max(safeAreaInsets.bottom + 12, keyboardHeight + 12)
        let maxH = max(360, bounds.height - safeTop - safeBottom)
        let cardW = min(430, bounds.width - 32)
        let desiredH: CGFloat = skippedIncompatibleCount > 0 ? 576 : 556
        let cardH = min(maxH, desiredH)
        let cardY = safeTop + max(0, (maxH - cardH) * 0.5)
        card.frame = CGRect(x: (bounds.width - cardW) * 0.5, y: cardY, width: cardW, height: cardH)

        let pad: CGFloat = 18
        let closeSide: CGFloat = 40
        closeButton.frame = CGRect(x: cardW - pad - closeSide, y: 14, width: closeSide, height: closeSide)
        titleLabel.frame = CGRect(x: pad + closeSide, y: 18,
                                  width: max(80, cardW - (pad + closeSide) * 2), height: 32)

        let previewSide: CGFloat = min(176, max(112, cardH - 372))
        let previewY: CGFloat = 62
        previewChecker.frame = CGRect(x: (cardW - previewSide) * 0.5, y: previewY,
                                      width: previewSide, height: previewSide)
        previewImageView.frame = previewChecker.bounds
        previewBorder.frame = previewChecker.frame

        var cursorY = previewChecker.frame.maxY + 8
        if skippedIncompatibleCount > 0 {
            skippedHintLabel.frame = CGRect(x: pad, y: cursorY, width: cardW - pad * 2, height: 18)
            cursorY += 22
        }

        let innerW = cardW - pad * 2
        convertRow.frame = CGRect(x: pad, y: cursorY, width: innerW, height: 48)
        let swSize = convertSwitch.sizeThatFits(.zero)
        convertSwitch.frame = CGRect(x: innerW - 14 - swSize.width,
                                     y: (48 - swSize.height) * 0.5,
                                     width: swSize.width, height: swSize.height)
        convertLabel.frame = CGRect(x: 14, y: 0, width: max(40, convertSwitch.frame.minX - 22), height: 48)
        cursorY = convertRow.frame.maxY + 12

        modeControl.frame = CGRect(x: pad, y: cursorY, width: innerW, height: 34)
        cursorY = modeControl.frame.maxY + 12

        let confirmH: CGFloat = 46
        confirmButton.frame = CGRect(x: pad, y: cardH - pad - confirmH, width: innerW, height: confirmH)

        let bodyH = max(72, confirmButton.frame.minY - cursorY - 12)
        let bodyRect = CGRect(x: pad, y: cursorY, width: innerW, height: bodyH)

        categoryListScroll.frame = bodyRect
        emptyCategoriesLabel.frame = bodyRect.insetBy(dx: 12, dy: 8)
        let rowH: CGFloat = 48
        let gap: CGFloat = 6
        for (idx, row) in categoryOptionViews.enumerated() {
            row.frame = CGRect(x: 0, y: CGFloat(idx) * (rowH + gap), width: innerW, height: rowH)
        }
        let listH = categoryOptionViews.isEmpty ? 0 : CGFloat(categoryOptionViews.count) * (rowH + gap)
        categoryListScroll.contentSize = CGSize(width: innerW, height: listH)

        newCategoryContainer.frame = bodyRect
        nameField.frame = CGRect(x: 0, y: 4, width: innerW, height: 46)
        limitHintLabel.frame = CGRect(x: 4, y: 58, width: innerW - 8, height: 36)
    }
}

private final class CreateCategoryRowButton: UIControl {
    private let thumbCard = UIView()
    private let thumbView = UIImageView()
    private let nameLabel = UILabel()
    private let countLabel = UILabel()
    private let checkView = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = 11
        layer.cornerCurve = .continuous

        thumbCard.backgroundColor = .white
        thumbCard.layer.cornerRadius = 7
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

        countLabel.font = UIFont.systemFont(ofSize: 12, weight: .regular)
        countLabel.textColor = AppTheme.muted
        countLabel.textAlignment = .right
        countLabel.isUserInteractionEnabled = false
        addSubview(countLabel)

        checkView.image = UIImage(systemName: "checkmark.circle.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold))
        checkView.tintColor = AppTheme.penSelection
        checkView.isUserInteractionEnabled = false
        addSubview(checkView)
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
        backgroundColor = selected
            ? AppTheme.penSelection.withAlphaComponent(0.14)
            : UIColor { trait in
                trait.userInterfaceStyle == .dark
                    ? UIColor.white.withAlphaComponent(0.06)
                    : UIColor.black.withAlphaComponent(0.035)
            }
        layer.borderWidth = selected ? 1.5 : 0
        layer.borderColor = selected ? AppTheme.penSelection.cgColor : UIColor.clear.cgColor
        checkView.isHidden = !selected
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let h = bounds.height
        let side: CGFloat = 32
        thumbCard.frame = CGRect(x: 10, y: (h - side) * 0.5, width: side, height: side)
        thumbView.frame = thumbCard.bounds.insetBy(dx: 4, dy: 4)
        checkView.frame = CGRect(x: bounds.width - 32, y: (h - 20) * 0.5, width: 20, height: 20)
        countLabel.frame = CGRect(x: checkView.frame.minX - 76, y: 0, width: 70, height: h)
        let nameX = thumbCard.frame.maxX + 10
        nameLabel.frame = CGRect(x: nameX, y: 0, width: max(40, countLabel.frame.minX - nameX - 6), height: h)
    }
}
