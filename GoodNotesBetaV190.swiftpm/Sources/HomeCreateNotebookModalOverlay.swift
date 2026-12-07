import PhotosUI
import UIKit
import UniformTypeIdentifiers

// MARK: - V190 (#13): "Notizbuch erstellen" Modal
// Duplicated from `MoreTemplatesOverlayView`'s chrome & template browsing layout with:
// • NO "Bearbeiten" button (templates cannot be edited here)
// • Top-right Liquid Glass checkmark (gray/disabled until name >= 1 char, max 50 chars; green when ready)
// • "Allgemein:" section -> inline "Name" text field (max 50 chars) above paper settings
// • Dashed gray "+" box to the LEFT of "Papier" titled "Umschlag" / "Noch keiner"
//   - Empty aspect ratio tracks the selected paper template
//   - Filled aspect ratio switches to the chosen cover image's aspect ratio
//   - Tap empty: "Aus Fotos" / "Aus Dateien"
//   - Tap filled: "Entfernen" / "Aus Fotos" / "Aus Dateien"
// • Slimmer, compact paper-setting rows (Größe, Ausrichtung, Farbe, Mit Rand, Liniendicke)
// • Defaults to the last-used paper template (`DocumentLibraryStore.shared.lastUsedNotebookTemplate`)

final class HomeCreateNotebookModalOverlay: UIView,
                                            UITextFieldDelegate,
                                            PHPickerViewControllerDelegate,
                                            UIDocumentPickerDelegate,
                                            UIColorPickerViewControllerDelegate {
    var onClose: (() -> Void)?
    /// Fired when the user confirms with the green checkmark: (name, template, optionalCoverImage).
    var onCreate: ((String, PageTemplateDescriptor, UIImage?) -> Void)?
    weak var hostViewController: UIViewController?

    private var selectedSize: PagePaperSize
    private var selectedOrientation: PageOrientation
    private var selectedColor: PagePaperColor
    private var customColorHex: String?
    private var customWidthMM: Double
    private var customHeightMM: Double
    private var selectedPattern: PageTemplatePattern
    private var selectedCustomItem: TemplateLibraryItem?
    private var selectedBorderless: Bool
    private var selectedLineWidthMultiplier: Double
    private var coverImage: UIImage?

    private let backdropView = UIView()
    private let panel = UIView()
    private let panelClip = UIView()
    private let headerBar = UIView()
    private let headerDivider = UIView()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let titleLabel = UILabel()
    private let confirmButton = GlassCloseButton(frame: .zero)

    private let scrollView = UIScrollView()

    // Section 1: "Allgemein:" -> "Name"
    private let generalHeaderLabel = UILabel()
    private let generalCard = UIView()
    private let nameRowTitleLabel = UILabel()
    private let nameField = UITextField()
    private let charCountLabel = UILabel()

    // Section 2: Umschlag (left) + Papier + slim paper settings (right)
    private let previewSectionHeaderLeft = UILabel()
    private let previewSectionHeaderRight = UILabel()
    private let coverBoxButton = DashedCoverPickerButton(frame: .zero)
    private let paperPreviewCard = UIView()
    private let paperPreviewImageView = UIImageView()

    private let paperSettingsCard = UIView()
    private let sizeRow = SlimSettingPopupRow(title: "Größe")
    private let orientRow = SlimSettingPopupRow(title: "Ausrichtung")
    private let colorRow = SlimSettingPopupRow(title: "Farbe")
    private let marginRow = UIView()
    private let marginTitleLabel = UILabel()
    private let marginSwitch = UISwitch()
    private let thicknessRow = UIView()
    private let thicknessTitleLabel = UILabel()
    private let thicknessValueLabel = UILabel()
    private let thicknessSlider = UISlider()
    private var settingDividers: [UIView] = []

    // Section 3: Template library categories (non-editable)
    private final class CategoryBlock {
        let headerLabel = UILabel()
        let rowScroll = UIScrollView()
        var cards: [(item: TemplateLibraryItem, button: TemplateCardButton)] = []
    }
    private var categoryBlocks: [CategoryBlock] = []
    private var keyboardInset: CGFloat = 0

    init(initialTemplate: PageTemplateDescriptor = DocumentLibraryStore.shared.lastUsedNotebookTemplate) {
        self.selectedSize = initialTemplate.paperSize == .custom ? .a5 : initialTemplate.paperSize
        self.selectedOrientation = initialTemplate.orientation
        self.selectedColor = initialTemplate.paperColor
        self.customColorHex = initialTemplate.customColorHex
        self.customWidthMM = initialTemplate.widthMillimeters
        self.customHeightMM = initialTemplate.heightMillimeters
        self.selectedPattern = initialTemplate.pattern == .importedImage ? .blank : initialTemplate.pattern
        self.selectedBorderless = initialTemplate.borderless
        self.selectedLineWidthMultiplier = initialTemplate.lineWidthMultiplier

        if initialTemplate.pattern == .importedImage, let imgID = initialTemplate.importedImageID {
            for cat in PageTemplateStore.shared.categories {
                if let match = cat.items.first(where: { $0.customImageID == imgID }) {
                    self.selectedCustomItem = match
                    self.selectedPattern = .importedImage
                    break
                }
            }
        }

        super.init(frame: .zero)
        backgroundColor = .clear
        isUserInteractionEnabled = true

        // Backdrop blocks touches to Home (does NOT accidentally dismiss while filling out name)
        backdropView.backgroundColor = UIColor.black.withAlphaComponent(0.36)
        backdropView.alpha = 0
        backdropView.isUserInteractionEnabled = true
        let endEditTap = UITapGestureRecognizer(target: self, action: #selector(endTextEditing))
        endEditTap.cancelsTouchesInView = false
        backdropView.addGestureRecognizer(endEditTap)
        addSubview(backdropView)

        panel.backgroundColor = .clear
        panel.layer.cornerRadius = 32
        panel.layer.cornerCurve = .continuous
        panel.layer.shadowColor = UIColor.black.cgColor
        panel.layer.shadowOpacity = 0.24
        panel.layer.shadowRadius = 28
        panel.layer.shadowOffset = CGSize(width: 0, height: 14)
        panel.alpha = 0
        addSubview(panel)

        panelClip.layer.cornerRadius = 32
        panelClip.layer.cornerCurve = .continuous
        panelClip.layer.borderWidth = 0.8
        panelClip.clipsToBounds = true
        panel.addSubview(panelClip)

        // Header bar (NO "Bearbeiten" button!)
        panelClip.addSubview(headerBar)
        headerBar.addSubview(headerDivider)

        closeButton.setSymbol(name: "xmark", pointSize: 13.5, weight: .semibold)
        closeButton.accessibilityLabel = "Schließen"
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        headerBar.addSubview(closeButton)

        titleLabel.text = "Notizbuch erstellen"
        titleLabel.font = AppTheme.futuraDemi(17.5)
        titleLabel.textAlignment = .center
        headerBar.addSubview(titleLabel)

        confirmButton.setSymbol(name: "checkmark", pointSize: 13.5, weight: .bold)
        confirmButton.accessibilityLabel = "Notizbuch erstellen"
        confirmButton.addTarget(self, action: #selector(confirmTapped), for: .touchUpInside)
        headerBar.addSubview(confirmButton)

        // Scrollable content
        scrollView.showsVerticalScrollIndicator = true
        scrollView.alwaysBounceVertical = true
        scrollView.keyboardDismissMode = .onDrag
        panelClip.addSubview(scrollView)

        // 1. "Allgemein:" -> "Name"
        generalHeaderLabel.text = "Allgemein:"
        generalHeaderLabel.font = AppTheme.futuraDemi(14.5)
        scrollView.addSubview(generalHeaderLabel)

        generalCard.layer.cornerRadius = 15
        generalCard.layer.cornerCurve = .continuous
        scrollView.addSubview(generalCard)

        nameRowTitleLabel.text = "Name"
        nameRowTitleLabel.font = AppTheme.futuraDemi(15)
        generalCard.addSubview(nameRowTitleLabel)

        nameField.placeholder = "Name eingeben"
        nameField.font = AppTheme.futuraMedium(15)
        nameField.textAlignment = .right
        nameField.borderStyle = .none
        nameField.clearButtonMode = .whileEditing
        nameField.autocorrectionType = .no
        nameField.returnKeyType = .done
        nameField.delegate = self
        nameField.addTarget(self, action: #selector(nameChanged), for: .editingChanged)
        let kbBar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 40))
        kbBar.items = [
            UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil),
            UIBarButtonItem(title: "Fertig", style: .done, target: self, action: #selector(endTextEditing))
        ]
        nameField.inputAccessoryView = kbBar
        generalCard.addSubview(nameField)

        charCountLabel.font = AppTheme.futuraMedium(11)
        charCountLabel.textAlignment = .right
        charCountLabel.text = "0/\(HomeDocumentItem.maxNameLength)"
        scrollView.addSubview(charCountLabel)

        // 2. Umschlag (left) + Papier & Slim Settings (right)
        previewSectionHeaderLeft.text = "Umschlag"
        previewSectionHeaderLeft.font = AppTheme.futuraDemi(13.5)
        previewSectionHeaderLeft.textAlignment = .center
        scrollView.addSubview(previewSectionHeaderLeft)

        previewSectionHeaderRight.text = "Papier"
        previewSectionHeaderRight.font = AppTheme.futuraDemi(13.5)
        previewSectionHeaderRight.textAlignment = .center
        scrollView.addSubview(previewSectionHeaderRight)

        coverBoxButton.addTarget(self, action: #selector(coverBoxTapped), for: .touchUpInside)
        coverBoxButton.accessibilityLabel = "Umschlag auswählen"
        scrollView.addSubview(coverBoxButton)

        paperPreviewCard.backgroundColor = .white
        paperPreviewCard.layer.cornerRadius = 10
        paperPreviewCard.layer.cornerCurve = .continuous
        paperPreviewCard.layer.shadowColor = UIColor.black.cgColor
        paperPreviewCard.layer.shadowOffset = CGSize(width: 4, height: 2.5)
        paperPreviewCard.layer.shadowRadius = 7
        paperPreviewCard.layer.shadowOpacity = 0.16
        scrollView.addSubview(paperPreviewCard)

        paperPreviewImageView.contentMode = .scaleAspectFill
        paperPreviewImageView.layer.cornerRadius = 10
        paperPreviewImageView.layer.cornerCurve = .continuous
        paperPreviewImageView.clipsToBounds = true
        paperPreviewImageView.layer.borderWidth = 0.6
        paperPreviewCard.addSubview(paperPreviewImageView)

        paperSettingsCard.layer.cornerRadius = 15
        paperSettingsCard.layer.cornerCurve = .continuous
        scrollView.addSubview(paperSettingsCard)

        paperSettingsCard.addSubview(sizeRow)
        paperSettingsCard.addSubview(orientRow)
        paperSettingsCard.addSubview(colorRow)

        marginTitleLabel.text = "Mit Rand"
        marginTitleLabel.font = AppTheme.futuraMedium(13.5)
        marginRow.addSubview(marginTitleLabel)
        marginSwitch.onTintColor = AppTheme.penSelection
        marginSwitch.transform = CGAffineTransform(scaleX: 0.78, y: 0.78)
        marginSwitch.isOn = !selectedBorderless
        marginSwitch.addTarget(self, action: #selector(marginSwitchChanged), for: .valueChanged)
        marginRow.addSubview(marginSwitch)
        paperSettingsCard.addSubview(marginRow)

        thicknessTitleLabel.text = "Liniendicke"
        thicknessTitleLabel.font = AppTheme.futuraMedium(13.5)
        thicknessRow.addSubview(thicknessTitleLabel)
        thicknessValueLabel.font = AppTheme.futuraMedium(12)
        thicknessValueLabel.textAlignment = .right
        thicknessRow.addSubview(thicknessValueLabel)
        thicknessSlider.minimumValue = 0.2
        thicknessSlider.maximumValue = 2.0
        thicknessSlider.value = Float(max(0.2, min(2.0, selectedLineWidthMultiplier)))
        thicknessSlider.minimumTrackTintColor = AppTheme.penSelection
        thicknessSlider.addTarget(self, action: #selector(thicknessChanged), for: .valueChanged)
        thicknessRow.addSubview(thicknessSlider)
        paperSettingsCard.addSubview(thicknessRow)

        for _ in 0..<4 {
            let d = UIView()
            d.isUserInteractionEnabled = false
            paperSettingsCard.addSubview(d)
            settingDividers.append(d)
        }

        rebuildSettingMenus()
        buildCategorySections()

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.refreshTheme()
        }
        NotificationCenter.default.addObserver(self, selector: #selector(handleKeyboardFrame(_:)),
                                               name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleKeyboardHide(_:)),
                                               name: UIResponder.keyboardWillHideNotification, object: nil)

        refreshTheme()
        refreshPaperControlsAndPreviews()
        updateConfirmButtonState()
    }

    required init?(coder: NSCoder) { fatalError("Use init(initialTemplate:)") }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Current Descriptor

    private func currentDescriptor() -> PageTemplateDescriptor {
        if let custom = selectedCustomItem {
            return custom.descriptor(
                size: selectedSize,
                orientation: selectedOrientation,
                paperColor: selectedColor,
                customWidthMM: customWidthMM,
                customHeightMM: customHeightMM,
                customColorHex: customColorHex,
                borderless: selectedBorderless,
                lineWidthMultiplier: selectedLineWidthMultiplier
            )
        }
        let dims = selectedSize.dimensions(for: selectedOrientation)
        return PageTemplateDescriptor.standard(
            size: selectedSize,
            orientation: selectedOrientation,
            pattern: selectedPattern,
            paperColor: selectedColor,
            customWidthMM: dims.width,
            customHeightMM: dims.height,
            customColorHex: customColorHex,
            borderless: selectedBorderless,
            lineWidthMultiplier: selectedLineWidthMultiplier
        )
    }

    // MARK: - Menus & Template Categories

    private func rebuildSettingMenus() {
        let sizes: [PagePaperSize] = [.a3, .a4, .a5, .a6, .a7, .letter, .square, .widescreen]
        let sizeActions = sizes.map { sz in
            UIAction(title: sz.title, state: sz == selectedSize ? .on : .off) { [weak self] _ in
                guard let self else { return }
                self.selectedSize = sz
                let dims = sz.dimensions(for: self.selectedOrientation)
                self.customWidthMM = dims.width
                self.customHeightMM = dims.height
                self.selectedCustomItem = nil
                self.rebuildSettingMenus()
                self.refreshPaperControlsAndPreviews()
                self.setNeedsLayout()
            }
        }
        sizeRow.setValue(selectedSize.title, menu: UIMenu(children: sizeActions))

        let orients: [PageOrientation] = [.portrait, .landscape]
        let orientActions = orients.map { o in
            UIAction(title: o.title, state: o == selectedOrientation ? .on : .off) { [weak self] _ in
                guard let self else { return }
                self.selectedOrientation = o
                let dims = self.selectedSize.dimensions(for: o)
                self.customWidthMM = dims.width
                self.customHeightMM = dims.height
                self.rebuildSettingMenus()
                self.refreshPaperControlsAndPreviews()
                self.setNeedsLayout()
            }
        }
        orientRow.setValue(selectedOrientation.title, menu: UIMenu(children: orientActions))

        let colors: [PagePaperColor] = [.white, .cream, .dark, .custom]
        let colorActions = colors.map { col in
            UIAction(title: col.title, state: col == selectedColor ? .on : .off) { [weak self] _ in
                guard let self else { return }
                if col == .custom {
                    self.presentCustomPaperColorPicker()
                } else {
                    self.selectedColor = col
                    self.rebuildSettingMenus()
                    self.refreshPaperControlsAndPreviews()
                }
            }
        }
        colorRow.setValue(selectedColor.title, menu: UIMenu(children: colorActions))
    }

    private func buildCategorySections() {
        for b in categoryBlocks {
            b.headerLabel.removeFromSuperview()
            b.rowScroll.removeFromSuperview()
        }
        categoryBlocks.removeAll()

        let categories = PageTemplateStore.shared.categories
        for cat in categories where !cat.items.isEmpty {
            let block = CategoryBlock()
            block.headerLabel.text = cat.name
            block.headerLabel.font = AppTheme.futuraDemi(14.5)
            scrollView.addSubview(block.headerLabel)

            block.rowScroll.showsHorizontalScrollIndicator = false
            block.rowScroll.alwaysBounceHorizontal = true
            block.rowScroll.clipsToBounds = false
            scrollView.addSubview(block.rowScroll)

            for item in cat.items {
                let desc = item.descriptor(
                    size: selectedSize,
                    orientation: selectedOrientation,
                    paperColor: selectedColor,
                    customWidthMM: customWidthMM,
                    customHeightMM: customHeightMM,
                    customColorHex: customColorHex,
                    borderless: selectedBorderless,
                    lineWidthMultiplier: selectedLineWidthMultiplier
                )
                let img = PageTemplateRenderer.previewImage(
                    for: desc,
                    boundingBox: CGSize(width: 96, height: 122),
                    scale: max(2.0, traitCollection.displayScale)
                )
                let isSelected = isItemSelected(item)
                let btn = TemplateCardButton(title: item.title, subtitle: nil, preview: img, highlighted: isSelected)
                btn.addAction(UIAction { [weak self] _ in
                    guard let self else { return }
                    HomePencilHaptics.tap(in: btn)
                    if item.isCustomImported {
                        self.selectedCustomItem = item
                        self.selectedPattern = .importedImage
                    } else {
                        self.selectedCustomItem = nil
                        self.selectedPattern = item.pattern
                    }
                    self.refreshPaperControlsAndPreviews()
                    self.setNeedsLayout()
                }, for: .touchUpInside)
                block.rowScroll.addSubview(btn)
                block.cards.append((item: item, button: btn))
            }
            categoryBlocks.append(block)
        }
    }

    private func isItemSelected(_ item: TemplateLibraryItem) -> Bool {
        if let custom = selectedCustomItem {
            return item.id == custom.id
        }
        return !item.isCustomImported && item.pattern == selectedPattern
    }

    private func refreshPaperControlsAndPreviews() {
        let desc = currentDescriptor()
        let isCustom = (selectedCustomItem != nil)
        let supportsMargin = !isCustom && desc.pattern.supportsBorderlessOption
        let hasLines = !isCustom && desc.pattern != .blank

        sizeRow.alpha = isCustom ? 0.45 : 1.0
        sizeRow.isUserInteractionEnabled = !isCustom
        orientRow.alpha = isCustom ? 0.45 : 1.0
        orientRow.isUserInteractionEnabled = !isCustom
        colorRow.alpha = isCustom ? 0.45 : 1.0
        colorRow.isUserInteractionEnabled = !isCustom

        marginRow.alpha = supportsMargin ? 1.0 : 0.45
        marginSwitch.isEnabled = supportsMargin
        marginSwitch.isOn = supportsMargin ? !selectedBorderless : false

        thicknessRow.alpha = hasLines ? 1.0 : 0.45
        thicknessSlider.isEnabled = hasLines
        thicknessValueLabel.text = String(format: "%.1f×", selectedLineWidthMultiplier)

        paperPreviewImageView.image = PageTemplateRenderer.previewImage(
            for: desc,
            boundingBox: CGSize(width: 150, height: 196),
            scale: max(2.0, traitCollection.displayScale)
        )
        coverBoxButton.coverImage = coverImage

        for block in categoryBlocks {
            for entry in block.cards {
                let cardDesc = entry.item.descriptor(
                    size: selectedSize,
                    orientation: selectedOrientation,
                    paperColor: selectedColor,
                    customWidthMM: customWidthMM,
                    customHeightMM: customHeightMM,
                    customColorHex: customColorHex,
                    borderless: selectedBorderless,
                    lineWidthMultiplier: selectedLineWidthMultiplier
                )
                let thumb = PageTemplateRenderer.previewImage(
                    for: cardDesc,
                    boundingBox: CGSize(width: 96, height: 122),
                    scale: max(2.0, traitCollection.displayScale)
                )
                entry.button.updatePreview(thumb)
                entry.button.isSelectedCard = isItemSelected(entry.item)
            }
        }
    }

    private func updateConfirmButtonState() {
        let raw = nameField.text ?? ""
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let enabled = !trimmed.isEmpty
        charCountLabel.text = "\(raw.count)/\(HomeDocumentItem.maxNameLength)"
        confirmButton.isEnabled = enabled
        confirmButton.isUserInteractionEnabled = enabled
        if enabled {
            confirmButton.applyTintedGlass(background: .systemGreen, foreground: .white)
            confirmButton.alpha = 1.0
        } else {
            let dark = traitCollection.userInterfaceStyle == .dark
            confirmButton.applyTintedGlass(
                background: dark ? UIColor(white: 0.28, alpha: 0.9) : UIColor(white: 0.78, alpha: 0.95),
                foreground: dark ? UIColor(white: 0.56, alpha: 1.0) : UIColor.white.withAlphaComponent(0.88)
            )
            confirmButton.alpha = 0.75
        }
    }

    private func refreshTheme() {
        let dark = traitCollection.userInterfaceStyle == .dark
        panelClip.backgroundColor = dark
            ? UIColor(red: 0.11, green: 0.114, blue: 0.122, alpha: 0.985)
            : UIColor(red: 0.953, green: 0.957, blue: 0.965, alpha: 0.99)
        panelClip.layer.borderColor = (dark ? UIColor.white : UIColor.black)
            .withAlphaComponent(dark ? 0.14 : 0.08).cgColor
        headerBar.backgroundColor = dark
            ? UIColor(white: 0.14, alpha: 0.98)
            : UIColor(white: 0.985, alpha: 0.98)
        headerDivider.backgroundColor = (dark ? UIColor.white : UIColor.black)
            .withAlphaComponent(dark ? 0.10 : 0.08)
        titleLabel.textColor = AppTheme.ink.resolvedColor(with: traitCollection)
        let cardBg = dark ? UIColor(white: 0.165, alpha: 1.0) : .white
        generalCard.backgroundColor = cardBg
        paperSettingsCard.backgroundColor = cardBg
        generalHeaderLabel.textColor = AppTheme.ink.resolvedColor(with: traitCollection)
        nameRowTitleLabel.textColor = AppTheme.ink.resolvedColor(with: traitCollection)
        nameField.textColor = AppTheme.ink.resolvedColor(with: traitCollection)
        nameField.tintColor = AppTheme.penSelection
        charCountLabel.textColor = AppTheme.muted.resolvedColor(with: traitCollection)
        previewSectionHeaderLeft.textColor = AppTheme.muted.resolvedColor(with: traitCollection)
        previewSectionHeaderRight.textColor = AppTheme.muted.resolvedColor(with: traitCollection)
        marginTitleLabel.textColor = AppTheme.ink.resolvedColor(with: traitCollection)
        thicknessTitleLabel.textColor = AppTheme.ink.resolvedColor(with: traitCollection)
        thicknessValueLabel.textColor = AppTheme.muted.resolvedColor(with: traitCollection)
        paperPreviewImageView.layer.borderColor = (dark ? UIColor.white : UIColor.black)
            .withAlphaComponent(dark ? 0.18 : 0.12).cgColor
        let divColor = (dark ? UIColor.white : UIColor.black).withAlphaComponent(dark ? 0.10 : 0.08)
        for d in settingDividers { d.backgroundColor = divColor }
        sizeRow.refreshTheme()
        orientRow.refreshTheme()
        colorRow.refreshTheme()
        coverBoxButton.refreshTheme()
        for b in categoryBlocks {
            b.headerLabel.textColor = AppTheme.ink.resolvedColor(with: traitCollection)
        }
        updateConfirmButtonState()
    }

    // MARK: - Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        backdropView.frame = bounds
        let w = bounds.width
        let h = bounds.height
        guard w > 40, h > 40 else { return }

        let safeW = max(320, w - 48)
        let safeH = max(360, h - 56 - max(0, keyboardInset * 0.25))
        let side = min(740, max(360, min(safeW, safeH) * 0.90))
        let panelW = min(safeW, max(side, min(700, safeW * 0.86)))
        let panelH = min(safeH, max(side, min(740, safeH * 0.90)))
        let px = round((w - panelW) * 0.5)
        let py = round((h - panelH) * 0.5)
        panel.frame = CGRect(x: px, y: py, width: panelW, height: panelH)
        panelClip.frame = panel.bounds

        let headerH: CGFloat = 58
        headerBar.frame = CGRect(x: 0, y: 0, width: panelW, height: headerH)
        headerDivider.frame = CGRect(x: 0, y: headerH - 0.5, width: panelW, height: 0.5)
        let btnSide: CGFloat = 38
        let btnY = round((headerH - btnSide) * 0.5)
        closeButton.frame = CGRect(x: 14, y: btnY, width: btnSide, height: btnSide)
        confirmButton.frame = CGRect(x: panelW - 14 - btnSide, y: btnY, width: btnSide, height: btnSide)
        titleLabel.frame = CGRect(x: 64, y: 0, width: panelW - 128, height: headerH)

        scrollView.frame = CGRect(x: 0, y: headerH, width: panelW, height: max(40, panelH - headerH))
        let padX: CGFloat = 22
        let innerW = panelW - padX * 2
        var curY: CGFloat = 16

        // 1. "Allgemein:" + Name row
        generalHeaderLabel.frame = CGRect(x: padX + 4, y: curY, width: innerW - 60, height: 20)
        charCountLabel.frame = CGRect(x: panelW - padX - 56, y: curY + 2, width: 52, height: 17)
        curY += 25
        let nameCardH: CGFloat = 42
        generalCard.frame = CGRect(x: padX, y: curY, width: innerW, height: nameCardH)
        nameRowTitleLabel.frame = CGRect(x: 14, y: 0, width: 78, height: nameCardH)
        nameField.frame = CGRect(x: 96, y: 0, width: innerW - 110, height: nameCardH)
        curY += nameCardH + 18

        // 2. Top-Row: Umschlag (left) + Papier preview (center) + SLIM paper settings (right)
        let desc = currentDescriptor()
        let paperAspect = max(0.45, min(2.0, desc.aspectRatio)) // H / W
        let coverAspect: CGFloat
        if let img = coverImage, img.size.width > 1, img.size.height > 1 {
            coverAspect = max(0.45, min(2.0, img.size.height / img.size.width))
        } else {
            coverAspect = paperAspect
        }

        let slimRowH: CGFloat = 34
        let settingsH: CGFloat = slimRowH * 5
        let compact = innerW < 520

        let boxMaxH: CGFloat = compact ? 128 : 148
        let boxSlotW: CGFloat = compact ? floor((innerW - 16) * 0.5) : min(132, floor((innerW - 260) * 0.48))

        func fitBox(aspect: CGFloat, maxW: CGFloat, maxH: CGFloat) -> CGSize {
            var bw = maxW
            var bh = bw * aspect
            if bh > maxH {
                bh = maxH
                bw = bh / aspect
            }
            return CGSize(width: max(48, round(bw)), height: max(48, round(bh)))
        }

        let coverSize = fitBox(aspect: coverAspect, maxW: boxSlotW - 4, maxH: boxMaxH)
        let paperSize = fitBox(aspect: paperAspect, maxW: boxSlotW - 4, maxH: boxMaxH)

        let leftSlotX = padX
        let midSlotX = leftSlotX + boxSlotW + 12
        previewSectionHeaderLeft.frame = CGRect(x: leftSlotX, y: curY, width: boxSlotW, height: 18)
        previewSectionHeaderRight.frame = CGRect(x: midSlotX, y: curY, width: boxSlotW, height: 18)
        let boxAreaTop = curY + 22

        coverBoxButton.frame = CGRect(
            x: leftSlotX + round((boxSlotW - coverSize.width) * 0.5),
            y: boxAreaTop + round((boxMaxH - coverSize.height) * 0.5),
            width: coverSize.width,
            height: coverSize.height
        )
        paperPreviewCard.frame = CGRect(
            x: midSlotX + round((boxSlotW - paperSize.width) * 0.5),
            y: boxAreaTop + round((boxMaxH - paperSize.height) * 0.5),
            width: paperSize.width,
            height: paperSize.height
        )
        paperPreviewImageView.frame = paperPreviewCard.bounds
        paperPreviewCard.layer.shadowPath = UIBezierPath(
            roundedRect: paperPreviewCard.bounds, cornerRadius: 10
        ).cgPath

        let settingsX: CGFloat
        let settingsY: CGFloat
        let settingsW: CGFloat
        if compact {
            settingsX = padX
            settingsY = boxAreaTop + boxMaxH + 14
            settingsW = innerW
            curY = settingsY + settingsH + 20
        } else {
            settingsX = midSlotX + boxSlotW + 18
            settingsY = curY
            settingsW = max(210, panelW - padX - settingsX)
            curY = max(boxAreaTop + boxMaxH, settingsY + settingsH) + 22
        }

        paperSettingsCard.frame = CGRect(x: settingsX, y: settingsY, width: settingsW, height: settingsH)
        sizeRow.frame = CGRect(x: 0, y: 0, width: settingsW, height: slimRowH)
        orientRow.frame = CGRect(x: 0, y: slimRowH, width: settingsW, height: slimRowH)
        colorRow.frame = CGRect(x: 0, y: slimRowH * 2, width: settingsW, height: slimRowH)
        marginRow.frame = CGRect(x: 0, y: slimRowH * 3, width: settingsW, height: slimRowH)
        marginTitleLabel.frame = CGRect(x: 13, y: 0, width: settingsW - 72, height: slimRowH)
        marginSwitch.center = CGPoint(x: settingsW - 31, y: slimRowH * 0.5)

        thicknessRow.frame = CGRect(x: 0, y: slimRowH * 4, width: settingsW, height: slimRowH)
        thicknessTitleLabel.frame = CGRect(x: 13, y: 0, width: 76, height: slimRowH)
        thicknessValueLabel.frame = CGRect(x: settingsW - 44, y: 0, width: 32, height: slimRowH)
        thicknessSlider.frame = CGRect(x: 92, y: 2, width: max(50, settingsW - 140), height: slimRowH - 4)

        for (i, d) in settingDividers.enumerated() {
            d.frame = CGRect(x: 13, y: slimRowH * CGFloat(i + 1) - 0.3, width: settingsW - 26, height: 0.6)
        }

        // 3. Template library category rows
        let cardW: CGFloat = 104
        let cardH: CGFloat = 148
        let cardGap: CGFloat = 12
        for block in categoryBlocks {
            block.headerLabel.frame = CGRect(x: padX + 4, y: curY, width: innerW, height: 21)
            curY += 26
            block.rowScroll.frame = CGRect(x: 0, y: curY, width: panelW, height: cardH)
            var rx: CGFloat = padX
            for entry in block.cards {
                entry.button.frame = CGRect(x: rx, y: 0, width: cardW, height: cardH)
                rx += cardW + cardGap
            }
            block.rowScroll.contentSize = CGSize(width: max(panelW, rx - cardGap + padX), height: cardH)
            curY += cardH + 18
        }

        scrollView.contentSize = CGSize(width: panelW, height: curY + 14 + keyboardInset * 0.45)
    }

    // MARK: - Presentation

    func presentAnimated(in host: UIView) {
        frame = host.bounds
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.addSubview(self)
        setNeedsLayout()
        layoutIfNeeded()
        panel.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
        UIView.animate(withDuration: 0.24, delay: 0,
                       usingSpringWithDamping: 0.90, initialSpringVelocity: 0.08,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.backdropView.alpha = 1
            self.panel.alpha = 1
            self.panel.transform = .identity
        }
    }

    func dismissAnimated(completion: (() -> Void)? = nil) {
        endEditing(true)
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseIn]) {
            self.backdropView.alpha = 0
            self.panel.alpha = 0
            self.panel.transform = CGAffineTransform(scaleX: 0.95, y: 0.95)
        } completion: { _ in
            self.removeFromSuperview()
            completion?()
        }
    }

    // MARK: - Actions

    @objc private func endTextEditing() {
        endEditing(true)
    }

    @objc private func nameChanged() {
        if let txt = nameField.text, txt.count > HomeDocumentItem.maxNameLength {
            nameField.text = String(txt.prefix(HomeDocumentItem.maxNameLength))
        }
        updateConfirmButtonState()
    }

    func textField(_ textField: UITextField,
                   shouldChangeCharactersIn range: NSRange,
                   replacementString string: String) -> Bool {
        let current = textField.text ?? ""
        guard let r = Range(range, in: current) else { return true }
        return current.replacingCharacters(in: r, with: string).count <= HomeDocumentItem.maxNameLength
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    @objc private func marginSwitchChanged() {
        HomePencilHaptics.tap(in: marginSwitch)
        selectedBorderless = !marginSwitch.isOn
        refreshPaperControlsAndPreviews()
    }

    @objc private func thicknessChanged() {
        let snapped = (Double(thicknessSlider.value) * 10.0).rounded() / 10.0
        selectedLineWidthMultiplier = max(0.2, min(2.0, snapped))
        refreshPaperControlsAndPreviews()
    }

    @objc private func closeTapped() {
        HomePencilHaptics.tap(in: closeButton)
        onClose?()
    }

    @objc private func confirmTapped() {
        let raw = (nameField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        HomePencilHaptics.confirmImpact(in: confirmButton)
        let cleanName = String(raw.prefix(HomeDocumentItem.maxNameLength))
        let desc = currentDescriptor()
        onCreate?(cleanName, desc, coverImage)
    }

    @objc private func coverBoxTapped() {
        endEditing(true)
        HomePencilHaptics.tap(in: coverBoxButton)
        guard let presenter = resolvedPresenter() else { return }
        let sheet = UIAlertController(title: "Umschlag", message: nil, preferredStyle: .actionSheet)
        if coverImage != nil {
            sheet.addAction(UIAlertAction(title: "Entfernen", style: .destructive) { [weak self] _ in
                guard let self else { return }
                self.coverImage = nil
                self.coverBoxButton.coverImage = nil
                UIView.animate(withDuration: 0.25) {
                    self.setNeedsLayout()
                    self.layoutIfNeeded()
                }
            })
        }
        sheet.addAction(UIAlertAction(title: "Aus Fotos", style: .default) { [weak self] _ in
            self?.presentCoverPhotoPicker()
        })
        sheet.addAction(UIAlertAction(title: "Aus Dateien", style: .default) { [weak self] _ in
            self?.presentCoverFilePicker()
        })
        sheet.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = coverBoxButton
            pop.sourceRect = coverBoxButton.bounds
            pop.permittedArrowDirections = [.up, .down, .left, .right]
        }
        presenter.present(sheet, animated: true)
    }

    private func presentCoverPhotoPicker() {
        guard let presenter = resolvedPresenter() else { return }
        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.selectionLimit = 1
        config.filter = .images
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        presenter.present(picker, animated: true)
    }

    private func presentCoverFilePicker() {
        guard let presenter = resolvedPresenter() else { return }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.image], asCopy: true)
        picker.allowsMultipleSelection = false
        picker.delegate = self
        presenter.present(picker, animated: true)
    }

    private func presentCustomPaperColorPicker() {
        guard let presenter = resolvedPresenter() else { return }
        let picker = UIColorPickerViewController()
        picker.supportsAlpha = false
        picker.selectedColor = customColorHex.map { PenPalette.color($0) } ?? .white
        picker.delegate = self
        if let pop = picker.popoverPresentationController {
            pop.sourceView = colorRow
            pop.sourceRect = colorRow.bounds
        }
        presenter.present(picker, animated: true)
    }

    private func applyChosenCover(_ image: UIImage) {
        self.coverImage = image
        self.coverBoxButton.coverImage = image
        UIView.animate(withDuration: 0.26, delay: 0,
                       usingSpringWithDamping: 0.88, initialSpringVelocity: 0.05) {
            self.setNeedsLayout()
            self.layoutIfNeeded()
        }
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let provider = results.first?.itemProvider,
              provider.canLoadObject(ofClass: UIImage.self) else { return }
        provider.loadObject(ofClass: UIImage.self) { [weak self] obj, _ in
            guard let img = obj as? UIImage else { return }
            DispatchQueue.main.async {
                self?.applyChosenCover(img)
            }
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        if url.pathExtension.lowercased() == "gif" { return }
        if let data = try? Data(contentsOf: url), let img = UIImage(data: data) {
            applyChosenCover(img)
        }
    }

    func colorPickerViewControllerDidSelectColor(_ viewController: UIColorPickerViewController) {
        var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
        viewController.selectedColor.getRed(&r, green: &g, blue: &b, alpha: &a)
        customColorHex = String(format: "%02X%02X%02X",
                                Int(max(0, min(255, round(r * 255)))),
                                Int(max(0, min(255, round(g * 255)))),
                                Int(max(0, min(255, round(b * 255)))))
        selectedColor = .custom
        rebuildSettingMenus()
        refreshPaperControlsAndPreviews()
    }

    private func resolvedPresenter() -> UIViewController? {
        if let host = hostViewController { return host }
        var resp: UIResponder? = next
        while let r = resp {
            if let vc = r as? UIViewController { return vc }
            resp = r.next
        }
        return window?.rootViewController
    }

    @objc private func handleKeyboardFrame(_ note: Notification) {
        guard let end = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue else { return }
        let local = convert(end, from: nil)
        keyboardInset = max(0, bounds.maxY - local.minY)
        setNeedsLayout()
    }

    @objc private func handleKeyboardHide(_ note: Notification) {
        keyboardInset = 0
        setNeedsLayout()
    }
}

// MARK: - Private Subviews for `HomeCreateNotebookModalOverlay`

private final class DashedCoverPickerButton: UIControl {
    var coverImage: UIImage? {
        didSet {
            imageView.image = coverImage
            let hasImg = (coverImage != nil)
            imageView.isHidden = !hasImg
            plusIconView.isHidden = hasImg
            emptyLabel.isHidden = hasImg
            dashLayer.isHidden = hasImg
            layer.shadowOpacity = hasImg ? 0.18 : 0.0
            refreshTheme()
        }
    }

    private let dashLayer = CAShapeLayer()
    private let imageView = UIImageView()
    private let plusIconView = UIImageView()
    private let emptyLabel = UILabel()
    private var isHovered = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = 10
        layer.cornerCurve = .continuous
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOffset = CGSize(width: 4, height: 2.5)
        layer.shadowRadius = 7
        layer.shadowOpacity = 0

        dashLayer.fillColor = UIColor.clear.cgColor
        dashLayer.lineWidth = 1.6
        dashLayer.lineDashPattern = [5, 4]
        layer.addSublayer(dashLayer)

        imageView.contentMode = .scaleAspectFill
        imageView.layer.cornerRadius = 10
        imageView.layer.cornerCurve = .continuous
        imageView.clipsToBounds = true
        imageView.isUserInteractionEnabled = false
        imageView.isHidden = true
        addSubview(imageView)

        let plusCfg = UIImage.SymbolConfiguration(pointSize: 22, weight: .semibold)
        plusIconView.image = UIImage(systemName: "plus", withConfiguration: plusCfg)?.withRenderingMode(.alwaysTemplate)
        plusIconView.contentMode = .scaleAspectFit
        plusIconView.isUserInteractionEnabled = false
        addSubview(plusIconView)

        emptyLabel.text = "Noch keiner"
        emptyLabel.font = AppTheme.futuraMedium(11)
        emptyLabel.textAlignment = .center
        emptyLabel.numberOfLines = 2
        emptyLabel.adjustsFontSizeToFitWidth = true
        emptyLabel.minimumScaleFactor = 0.72
        emptyLabel.isUserInteractionEnabled = false
        addSubview(emptyLabel)

        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:))))
        refreshTheme()
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.12) {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.96, y: 0.96) : .identity
            }
            refreshTheme()
        }
    }

    @objc private func handleHover(_ g: UIHoverGestureRecognizer) {
        isHovered = (g.state == .began || g.state == .changed)
        refreshTheme()
    }

    func refreshTheme() {
        let dark = traitCollection.userInterfaceStyle == .dark
        let gray = UIColor.systemGray
        if coverImage == nil {
            let bgAlpha: CGFloat = isHighlighted ? (dark ? 0.22 : 0.14) : (isHovered ? (dark ? 0.14 : 0.08) : (dark ? 0.08 : 0.04))
            backgroundColor = (dark ? UIColor.white : UIColor.black).withAlphaComponent(bgAlpha)
            dashLayer.strokeColor = gray.withAlphaComponent(dark ? 0.65 : 0.72).cgColor
            plusIconView.tintColor = gray
            emptyLabel.textColor = gray
        } else {
            backgroundColor = .clear
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dashLayer.frame = bounds
        dashLayer.path = UIBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), cornerRadius: 10).cgPath
        CATransaction.commit()
        imageView.frame = bounds
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 10).cgPath
        let cy = bounds.height * 0.5
        plusIconView.frame = CGRect(x: round((bounds.width - 26) * 0.5), y: round(cy - 20), width: 26, height: 24)
        emptyLabel.frame = CGRect(x: 6, y: round(cy + 6), width: max(20, bounds.width - 12), height: 26)
    }
}

private final class SlimSettingPopupRow: UIView {
    private let titleLabel = UILabel()
    private let valueButton = UIButton(type: .system)

    init(title: String) {
        super.init(frame: .zero)
        titleLabel.text = title
        titleLabel.font = AppTheme.futuraMedium(13.5)
        addSubview(titleLabel)

        valueButton.showsMenuAsPrimaryAction = true
        valueButton.contentHorizontalAlignment = .trailing
        var cfg = UIButton.Configuration.plain()
        cfg.image = UIImage(systemName: "chevron.up.chevron.down",
                            withConfiguration: UIImage.SymbolConfiguration(pointSize: 9.5, weight: .semibold))
        cfg.imagePlacement = .trailing
        cfg.imagePadding = 5
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 0)
        cfg.baseForegroundColor = AppTheme.penSelection
        valueButton.configuration = cfg
        addSubview(valueButton)
    }

    required init?(coder: NSCoder) { fatalError("Use init(title:)") }

    func setValue(_ text: String, menu: UIMenu) {
        var cfg = valueButton.configuration ?? .plain()
        var attr = AttributedString(text)
        attr.font = AppTheme.futuraDemi(13)
        cfg.attributedTitle = attr
        cfg.baseForegroundColor = AppTheme.penSelection
        valueButton.configuration = cfg
        valueButton.menu = menu
    }

    func refreshTheme() {
        titleLabel.textColor = AppTheme.ink.resolvedColor(with: traitCollection)
        valueButton.tintColor = AppTheme.penSelection
        if var cfg = valueButton.configuration {
            cfg.baseForegroundColor = AppTheme.penSelection
            valueButton.configuration = cfg
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        titleLabel.frame = CGRect(x: 13, y: 0, width: max(70, bounds.width * 0.44), height: bounds.height)
        valueButton.frame = CGRect(x: titleLabel.frame.maxX + 4, y: 0,
                                   width: max(60, bounds.width - titleLabel.frame.maxX - 17), height: bounds.height)
    }
}
