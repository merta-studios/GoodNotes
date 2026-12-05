import UIKit

// MARK: - 7. Bar 2 Rightmost "..." ("Mehr") Popover (V93 / V105 #24)

enum PageRotationDirection {
    case clockwise90
    case counterClockwise90
    case rotate180
}

final class MorePopoverViewController: UIViewController, BubbleHostedPanel, UITextFieldDelegate {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?
    /// Copies the active page onto the app's page clipboard, closes the menu, and shows "Kopiert".
    var onCopyPage: (() -> Void)?
    /// V105 (#22): Opens "Mehr Vorlagen" to change the active page's template.
    var onChangeTemplate: (() -> Void)?
    /// V108 (#11): Rotates the active page + all its strokes/objects by 90° CW, 90° CCW, or 180° (undoable).
    var onRotatePage: ((PageRotationDirection) -> Void)?
    /// Jumps smoothly to the entered 0-based page index.
    var onGoToPage: ((Int) -> Void)?
    /// Immediately (and undoably) deletes all objects matching the chosen categories on the active page.
    var onDeleteSelectedObjectCategories: ((Set<PageObjectCategory>) -> Void)?
    /// Prompts confirmation and clears all objects on the active page.
    var onClearPage: (() -> Void)?
    /// Moves the active page to trash (same undoable delete as sidebar).
    var onDeletePage: (() -> Void)?
    /// Hides the top navigation bars (along with any open sidebar).
    var onHideTopBars: (() -> Void)?
    /// Prompts adding/editing the active page's outline entry ("Gliederung").
    var onAddToOutline: (() -> Void)?
    /// V109 (#11): Opens the large centered square `"Einstellungen"` modal window.
    var onOpenSettings: (() -> Void)?
    /// Toggles bookmark state of the active page without closing the More popover.
    var onToggleBookmark: (() -> Bool)?

    private enum SubPage {
        case main
        case rotate
        case deleteObjects
    }

    private let currentPageNumber: Int
    private let totalPages: Int
    private let pagePreviewImage: UIImage?
    private let pageAspectRatio: CGFloat
    private let objectCountsByCategory: [PageObjectCategory: Int]
    private let maxAvailableHeight: CGFloat
    private var isPageBookmarked: Bool
    private var currentSubPage: SubPage = .main
    private var isTearingDown = false

    private let titleLabel = UILabel()
    private let backButton = GlassBackButton(frame: .zero)
    private let closeButton = GlassCloseButton(frame: .zero)
    private let selectAllObjectsButton = UIButton(type: .system)
    private let pageClipContainer = UIView()

    // Main subpage (scrollable when needed on smaller viewports)
    private let mainContainer = BubbleScrollView()
    private let pageNumberRow = UIView()
    private let pagePreviewShadowWrap = UIView()
    private let pagePreviewImageView = UIImageView()
    private let pageNumberLabel = UILabel()

    private let mainDivider0 = UIView()
    private let bookmarkButton = RoundedActionButton(frame: .zero)
    private let mainDividerBookmark = UIView()
    private let copyPageButton = RoundedActionButton(frame: .zero)
    private let mainDivider1 = UIView()
    private let rotatePageButton = RoundedActionButton(frame: .zero)
    private let mainDivider2 = UIView()
    private let addToOutlineButton = RoundedActionButton(frame: .zero)
    private let mainDivider3 = UIView()
    private let changeTemplateButton = RoundedActionButton(frame: .zero)
    private let mainDivider4 = UIView()

    // "Gehe zu Seite" non-animated input row
    private let goToPageRow = UIView()
    private let goToPageIconView = UIImageView()
    private let goToPageTitleLabel = UILabel()
    private let goToPageField = UITextField()
    private let mainDivider5 = UIView()
    private let openInNewWindowButton = RoundedActionButton(frame: .zero)

    private let clearSectionLabel = UILabel()
    private let deleteObjectsButton = RoundedActionButton(frame: .zero)
    private let clearDivider1 = UIView()
    private let clearPageButton = RoundedActionButton(frame: .zero)
    private let clearDivider2 = UIView()
    private let trashPageButton = RoundedActionButton(frame: .zero)

    private let settingsSectionLabel = UILabel()
    private let settingsButton = RoundedActionButton(frame: .zero)
    private let settingsDivider = UIView()
    private let hideTopBarsButton = RoundedActionButton(frame: .zero)

    // "Seite drehen" subpage
    private let rotateContainer = UIView()
    private let rotateRightButton = RoundedActionButton(frame: .zero)
    private let rotateDivider1 = UIView()
    private let rotateLeftButton = RoundedActionButton(frame: .zero)
    private let rotateDivider2 = UIView()
    private let rotate180Button = RoundedActionButton(frame: .zero)

    // "Bestimmte Objekte löschen" subpage
    private let deleteObjectsContainer = BubbleScrollView()
    private var categoryRows: [UIView] = []
    private var lastContentLayoutSize: CGSize = .zero
    private var categoryIcons: [UIImageView] = []
    private var categoryLabels: [UILabel] = []
    private var categorySwitches: [PencilSwitch] = []
    private var categoryDividers: [UIView] = []
    private let deleteObjectsActionButton = AccessoryButton(frame: .zero)
    private let noObjectsFoundLabel = UILabel()

    init(height: CGFloat,
         currentPageNumber: Int = 1,
         totalPages: Int = 1,
         pagePreviewImage: UIImage? = nil,
         pageAspectRatio: CGFloat = 1.414,
         isBookmarked: Bool = false,
         objectCountsByCategory: [PageObjectCategory: Int] = [:]) {
        self.currentPageNumber = max(1, currentPageNumber)
        self.totalPages = max(1, totalPages)
        self.maxAvailableHeight = max(260, height)
        self.pagePreviewImage = pagePreviewImage
        self.pageAspectRatio = max(0.35, min(2.6, pageAspectRatio))
        self.isPageBookmarked = isBookmarked
        self.objectCountsByCategory = objectCountsByCategory
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 348, height: targetHeight(for: .main))
    }
    required init?(coder: NSCoder) { fatalError("Use init(height:currentPageNumber:totalPages:pagePreviewImage:pageAspectRatio:isBookmarked:objectCountsByCategory:)") }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isTearingDown = true
        if goToPageField.isFirstResponder {
            goToPageField.resignFirstResponder()
        }
    }

    private var mainContentHeight: CGFloat {
        let rowH: CGFloat = 50
        let pageHeaderH: CGFloat = rowH * 2
        // Top header (100) + 7 rows in Group 1 (350) + section gap (14) + header (22) +
        // 3 rows in Group 2 (150) + section gap (14) + header (22) + 2 rows in Group 3 (100) + bottom pad (16)
        return 4 + pageHeaderH + rowH * 7 + 14 + 22 + rowH * 3 + 14 + 22 + rowH * 2 + 16
    }

    private var deleteObjectsContentHeight: CGFloat {
        let rowH: CGFloat = 46
        // 9 category rows + gap (16) + CTA button (46) + status message space (28) + bottom pad (14)
        return 4 + rowH * CGFloat(PageObjectCategory.allCases.count) + 16 + 46 + 28 + 14
    }

    private func targetHeight(for subPage: SubPage) -> CGFloat {
        switch subPage {
        case .main:
            return min(maxAvailableHeight, 68 + mainContentHeight)
        case .rotate:
            return min(maxAvailableHeight, 240)
        case .deleteObjects:
            return min(maxAvailableHeight, 68 + deleteObjectsContentHeight)
        }
    }

    private func makeRowIcon(assetName: String, fallbackSymbol: String, size: CGFloat = 22) -> UIImage? {
        if let raw = UIImage(named: assetName, in: .module, compatibleWith: nil) {
            return UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { _ in
                raw.draw(in: CGRect(x: 0, y: 0, width: size, height: size))
            }.withRenderingMode(.alwaysOriginal)
        }
        return UIImage(systemName: fallbackSymbol,
                       withConfiguration: UIImage.SymbolConfiguration(pointSize: size * 0.72, weight: .medium))?
            .withTintColor(AppTheme.penSelection, renderingMode: .alwaysOriginal)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        titleLabel.text = "Mehr"
        titleLabel.font = AppTheme.futuraDemi(20)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.68
        view.addSubview(titleLabel)

        backButton.isHidden = true
        backButton.alpha = 0
        backButton.addTarget(self, action: #selector(backTapped), for: .touchUpInside)
        view.addSubview(backButton)

        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        view.addSubview(closeButton)

        selectAllObjectsButton.titleLabel?.font = AppTheme.futuraDemi(13)
        selectAllObjectsButton.setTitle("Alle auswählen", for: .normal)
        selectAllObjectsButton.setTitleColor(AppTheme.penSelection, for: .normal)
        selectAllObjectsButton.contentHorizontalAlignment = .right
        selectAllObjectsButton.isHidden = true
        selectAllObjectsButton.alpha = 0
        selectAllObjectsButton.addTarget(self, action: #selector(toggleSelectAllObjectsTapped), for: .touchUpInside)
        view.addSubview(selectAllObjectsButton)

        pageClipContainer.backgroundColor = .clear
        pageClipContainer.clipsToBounds = true
        view.addSubview(pageClipContainer)

        // --- Main Subpage ---
        mainContainer.backgroundColor = .clear
        mainContainer.showsHorizontalScrollIndicator = false
        mainContainer.alwaysBounceVertical = false
        mainContainer.delaysContentTouches = false
        mainContainer.canCancelContentTouches = true
        pageClipContainer.addSubview(mainContainer)

        pageNumberRow.backgroundColor = AppTheme.modeRest
        pageNumberRow.layer.cornerRadius = 25
        pageNumberRow.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        pageNumberRow.isUserInteractionEnabled = true
        mainContainer.addSubview(pageNumberRow)

        pagePreviewShadowWrap.backgroundColor = .clear
        pagePreviewShadowWrap.layer.shadowColor = UIColor.black.cgColor
        pagePreviewShadowWrap.layer.shadowOpacity = 0.16
        pagePreviewShadowWrap.layer.shadowRadius = 6
        pagePreviewShadowWrap.layer.shadowOffset = CGSize(width: 0, height: 2)
        pagePreviewShadowWrap.isUserInteractionEnabled = false
        pageNumberRow.addSubview(pagePreviewShadowWrap)

        pagePreviewImageView.image = pagePreviewImage
        pagePreviewImageView.backgroundColor = .white
        pagePreviewImageView.contentMode = .scaleToFill
        pagePreviewImageView.layer.cornerRadius = 4.5
        pagePreviewImageView.layer.borderWidth = 0.5
        pagePreviewImageView.layer.borderColor = UIColor.black.withAlphaComponent(0.12).cgColor
        pagePreviewImageView.clipsToBounds = true
        pagePreviewImageView.isUserInteractionEnabled = false
        pagePreviewShadowWrap.addSubview(pagePreviewImageView)

        pageNumberLabel.text = "Seite \(currentPageNumber)"
        pageNumberLabel.font = AppTheme.futuraDemi(16)
        pageNumberLabel.textColor = AppTheme.ink
        pageNumberLabel.textAlignment = .left
        pageNumberRow.addSubview(pageNumberLabel)

        // Group 1 (V169 order: Bookmark row directly below page preview header)
        bookmarkButton.layer.maskedCorners = []
        bookmarkButton.addTarget(self, action: #selector(toggleBookmarkTapped), for: .touchUpInside)
        mainContainer.addSubview(bookmarkButton)
        refreshBookmarkRow()

        copyPageButton.setLabel("Seite kopieren")
        copyPageButton.setLeadingIcon(makeRowIcon(assetName: "B01Copy", fallbackSymbol: "doc.on.doc"))
        copyPageButton.layer.maskedCorners = []
        copyPageButton.addTarget(self, action: #selector(copyPageTapped), for: .touchUpInside)
        mainContainer.addSubview(copyPageButton)

        rotatePageButton.setLabel("Seite drehen")
        rotatePageButton.setLeadingIcon(makeRowIcon(assetName: "G13RotatePageGreen", fallbackSymbol: "rotate.right"))
        rotatePageButton.showsArrow = true
        rotatePageButton.arrowTintColor = AppTheme.muted
        rotatePageButton.layer.maskedCorners = []
        rotatePageButton.addTarget(self, action: #selector(openRotateSubpage), for: .touchUpInside)
        mainContainer.addSubview(rotatePageButton)

        addToOutlineButton.setLabel("Seite zur Gliederung hinzufügen")
        addToOutlineButton.setLeadingIcon(makeRowIcon(assetName: "B02AddToOutlineGreen", fallbackSymbol: "list.bullet.indent"))
        addToOutlineButton.layer.maskedCorners = []
        addToOutlineButton.addTarget(self, action: #selector(addToOutlineTapped), for: .touchUpInside)
        mainContainer.addSubview(addToOutlineButton)

        changeTemplateButton.setLabel("Vorlage wechseln")
        changeTemplateButton.setLeadingIcon(makeRowIcon(assetName: "G14ChangeTemplateGreen", fallbackSymbol: "doc.plaintext"))
        changeTemplateButton.layer.maskedCorners = []
        changeTemplateButton.addTarget(self, action: #selector(changeTemplateTapped), for: .touchUpInside)
        mainContainer.addSubview(changeTemplateButton)

        // "Gehe zu Seite": NO button animations!
        goToPageRow.backgroundColor = AppTheme.modeRest
        goToPageRow.isUserInteractionEnabled = true
        let goTap = UITapGestureRecognizer(target: self, action: #selector(goToPageRowTapped))
        goToPageRow.addGestureRecognizer(goTap)
        mainContainer.addSubview(goToPageRow)

        goToPageIconView.image = makeRowIcon(assetName: "B01GoToPageGreen", fallbackSymbol: "arrow.right.doc.on.clipboard")
        goToPageIconView.contentMode = .scaleAspectFit
        goToPageIconView.isUserInteractionEnabled = false
        goToPageRow.addSubview(goToPageIconView)

        goToPageTitleLabel.text = "Gehe zu Seite"
        goToPageTitleLabel.font = AppTheme.futuraDemi(16)
        goToPageTitleLabel.textColor = AppTheme.ink
        goToPageTitleLabel.adjustsFontSizeToFitWidth = true
        goToPageTitleLabel.minimumScaleFactor = 0.8
        goToPageTitleLabel.isUserInteractionEnabled = false
        goToPageRow.addSubview(goToPageTitleLabel)

        goToPageField.delegate = self
        goToPageField.keyboardType = .numberPad
        goToPageField.returnKeyType = .go
        goToPageField.textAlignment = .right
        goToPageField.font = AppTheme.futuraMedium(15)
        goToPageField.textColor = AppTheme.ink
        goToPageField.tintColor = AppTheme.penSelection
        goToPageField.borderStyle = .none
        goToPageField.backgroundColor = .clear
        goToPageField.attributedPlaceholder = NSAttributedString(
            string: "(1-\(totalPages))",
            attributes: [
                .foregroundColor: UIColor.tertiaryLabel,
                .font: AppTheme.futuraMedium(14.5)
            ]
        )
        let kbBar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 42))
        kbBar.items = [
            UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil),
            UIBarButtonItem(title: "Fertig", style: .done, target: self, action: #selector(goToPageDoneTapped))
        ]
        goToPageField.inputAccessoryView = kbBar
        goToPageRow.addSubview(goToPageField)

        openInNewWindowButton.setLabel("Seite in neuem Fenster öffnen")
        openInNewWindowButton.setLeadingIcon(makeRowIcon(assetName: "B03OpenInNewWindowGreen", fallbackSymbol: "rectangle.badge.plus"))
        openInNewWindowButton.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        mainContainer.addSubview(openInNewWindowButton)

        // Category: Seite leeren oder löschen
        clearSectionLabel.text = "Seite leeren oder löschen"
        clearSectionLabel.font = AppTheme.futuraDemi(13)
        clearSectionLabel.textColor = AppTheme.muted
        mainContainer.addSubview(clearSectionLabel)

        deleteObjectsButton.setLabel("Bestimmte Objekte löschen")
        deleteObjectsButton.setLeadingIcon(makeRowIcon(assetName: "B01DeleteObjectsGreen", fallbackSymbol: "eraser"))
        deleteObjectsButton.showsArrow = true
        deleteObjectsButton.arrowTintColor = AppTheme.muted
        deleteObjectsButton.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        deleteObjectsButton.addTarget(self, action: #selector(openDeleteObjectsSubpage), for: .touchUpInside)
        mainContainer.addSubview(deleteObjectsButton)

        clearPageButton.setLabel("Seite leeren", destructive: true)
        clearPageButton.setLeadingIcon(makeRowIcon(assetName: "B01ClearPageRed", fallbackSymbol: "xmark.bin"))
        clearPageButton.layer.maskedCorners = []
        clearPageButton.addTarget(self, action: #selector(clearPageTapped), for: .touchUpInside)
        mainContainer.addSubview(clearPageButton)

        let canDeletePage = totalPages > 1
        trashPageButton.setLabel("Seite in den Papierkorb legen", destructive: true)
        trashPageButton.setLeadingIcon(makeRowIcon(assetName: "B01Delete", fallbackSymbol: "trash"))
        trashPageButton.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        trashPageButton.isEnabled = canDeletePage
        trashPageButton.alpha = canDeletePage ? 1.0 : 0.42
        trashPageButton.addTarget(self, action: #selector(deletePageTapped), for: .touchUpInside)
        mainContainer.addSubview(trashPageButton)

        // Category: Einstellungen
        settingsSectionLabel.text = "Einstellungen"
        settingsSectionLabel.font = AppTheme.futuraDemi(13)
        settingsSectionLabel.textColor = AppTheme.muted
        mainContainer.addSubview(settingsSectionLabel)

        hideTopBarsButton.setLabel("Obere Leisten ausblenden")
        hideTopBarsButton.setLeadingIcon(makeRowIcon(assetName: "G17CollapseGreen", fallbackSymbol: "arrow.up.left.and.arrow.down.right"))
        hideTopBarsButton.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        hideTopBarsButton.addTarget(self, action: #selector(hideTopBarsTapped), for: .touchUpInside)
        mainContainer.addSubview(hideTopBarsButton)

        settingsButton.setLabel("Einstellungen")
        settingsButton.setLeadingIcon(makeRowIcon(assetName: "G15SettingsGreen", fallbackSymbol: "gearshape"))
        settingsButton.showsArrow = true
        settingsButton.arrowTintColor = AppTheme.muted
        settingsButton.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        settingsButton.addTarget(self, action: #selector(openSettingsTapped), for: .touchUpInside)
        mainContainer.addSubview(settingsButton)

        for div in [mainDivider0, mainDividerBookmark, mainDivider1, mainDivider2, mainDivider3, mainDivider4, mainDivider5,
                    clearDivider1, clearDivider2, settingsDivider, rotateDivider1, rotateDivider2] {
            div.backgroundColor = AppTheme.border
            div.isUserInteractionEnabled = false
        }
        for div in [mainDivider0, mainDividerBookmark, mainDivider1, mainDivider2, mainDivider3, mainDivider4, mainDivider5,
                    clearDivider1, clearDivider2, settingsDivider] {
            mainContainer.addSubview(div)
        }

        // --- "Seite drehen" Subpage ---
        rotateContainer.backgroundColor = .clear
        rotateContainer.isHidden = true
        pageClipContainer.addSubview(rotateContainer)

        rotateRightButton.setLabel("90° nach rechts drehen")
        rotateRightButton.setLeadingIcon(makeRowIcon(assetName: "G13RotateRightGreen", fallbackSymbol: "rotate.right"))
        rotateRightButton.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        rotateRightButton.addTarget(self, action: #selector(rotateRightTapped), for: .touchUpInside)
        rotateContainer.addSubview(rotateRightButton)

        rotateLeftButton.setLabel("90° nach links drehen")
        rotateLeftButton.setLeadingIcon(makeRowIcon(assetName: "G13RotateLeftGreen", fallbackSymbol: "rotate.left"))
        rotateLeftButton.layer.maskedCorners = []
        rotateLeftButton.addTarget(self, action: #selector(rotateLeftTapped), for: .touchUpInside)
        rotateContainer.addSubview(rotateLeftButton)

        rotate180Button.setLabel("Um 180° drehen")
        rotate180Button.setLeadingIcon(makeRowIcon(assetName: "G13Rotate180Green", fallbackSymbol: "arrow.triangle.2.circlepath"))
        rotate180Button.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        rotate180Button.addTarget(self, action: #selector(rotate180Tapped), for: .touchUpInside)
        rotateContainer.addSubview(rotate180Button)

        rotateContainer.addSubview(rotateDivider1)
        rotateContainer.addSubview(rotateDivider2)

        // --- "Bestimmte Objekte löschen" Subpage ---
        deleteObjectsContainer.backgroundColor = .clear
        deleteObjectsContainer.isHidden = true
        deleteObjectsContainer.showsHorizontalScrollIndicator = false
        deleteObjectsContainer.alwaysBounceVertical = false
        deleteObjectsContainer.delaysContentTouches = false
        deleteObjectsContainer.canCancelContentTouches = true
        pageClipContainer.addSubview(deleteObjectsContainer)

        let cats = PageObjectCategory.allCases
        for (i, cat) in cats.enumerated() {
            let row = UIView()
            row.backgroundColor = AppTheme.modeRest
            row.layer.cornerRadius = 23
            row.layer.cornerCurve = .continuous
            if i == 0 {
                row.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            } else if i + 1 == cats.count {
                row.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            } else {
                row.layer.maskedCorners = []
            }
            deleteObjectsContainer.addSubview(row)
            categoryRows.append(row)

            let iconView = UIImageView()
            let (assetName, fallbackSym) = categoryIconSpec(for: cat)
            iconView.image = makeRowIcon(assetName: assetName, fallbackSymbol: fallbackSym, size: 22)
            iconView.contentMode = .scaleAspectFit
            iconView.isUserInteractionEnabled = false
            row.addSubview(iconView)
            categoryIcons.append(iconView)

            let lbl = UILabel()
            lbl.text = cat.title
            lbl.font = AppTheme.futuraDemi(15.5)
            lbl.textColor = AppTheme.ink
            row.addSubview(lbl)
            categoryLabels.append(lbl)

            let sw = PencilSwitch(frame: CGRect(x: 0, y: 0, width: 58, height: 34))
            sw.isOn = false
            sw.tag = i
            sw.onTintColor = AppTheme.penSelection
            sw.addTarget(self, action: #selector(categorySwitchChanged), for: .valueChanged)
            row.addSubview(sw)
            categorySwitches.append(sw)

            if i + 1 < cats.count {
                let div = UIView()
                div.backgroundColor = AppTheme.border
                div.isUserInteractionEnabled = false
                deleteObjectsContainer.addSubview(div)
                categoryDividers.append(div)
            }
        }

        deleteObjectsActionButton.animatePressScale = true
        deleteObjectsActionButton.titleLabel?.font = AppTheme.futuraDemi(15.5)
        deleteObjectsActionButton.layer.cornerRadius = 22
        deleteObjectsActionButton.layer.cornerCurve = .continuous
        deleteObjectsActionButton.addTarget(self, action: #selector(confirmDeleteObjectsTapped), for: .touchUpInside)
        deleteObjectsContainer.addSubview(deleteObjectsActionButton)

        noObjectsFoundLabel.text = "Keine Objekte gefunden"
        noObjectsFoundLabel.font = AppTheme.futuraMedium(13)
        noObjectsFoundLabel.textColor = AppTheme.muted
        noObjectsFoundLabel.textAlignment = .center
        noObjectsFoundLabel.isHidden = true
        deleteObjectsContainer.addSubview(noObjectsFoundLabel)

        refreshDeleteObjectsUI()
    }

    private func container(for subPage: SubPage) -> UIView {
        switch subPage {
        case .main: return mainContainer
        case .rotate: return rotateContainer
        case .deleteObjects: return deleteObjectsContainer
        }
    }

    private func headerTitle(for subPage: SubPage) -> String {
        switch subPage {
        case .main: return "Mehr"
        case .rotate: return "Seite drehen"
        case .deleteObjects: return "Bestimmte Objekte löschen"
        }
    }

    private func navigate(to target: SubPage, forward: Bool) {
        guard target != currentSubPage else { return }
        if goToPageField.isFirstResponder {
            goToPageField.resignFirstResponder()
        }
        let outgoing = container(for: currentSubPage)
        let incoming = container(for: target)
        currentSubPage = target
        if target == .deleteObjects {
            for sw in categorySwitches { sw.isOn = false }
            refreshDeleteObjectsUI()
            deleteObjectsContainer.contentOffset = .zero
        }
        let width = max(1, pageClipContainer.bounds.width)
        let offset = forward ? width : -width

        incoming.isHidden = false
        incoming.alpha = 0
        incoming.transform = CGAffineTransform(translationX: offset, y: 0)
        let showBack = (target != .main)
        let showSelectAll = (target == .deleteObjects)
        if showBack { backButton.isHidden = false }
        if showSelectAll { selectAllObjectsButton.isHidden = false }
        else { closeButton.isHidden = false }
        titleLabel.text = headerTitle(for: target)
        titleLabel.font = target == .deleteObjects ? AppTheme.futuraDemi(15.5) : AppTheme.futuraDemi(20)

        preferredContentSize = CGSize(width: 348, height: targetHeight(for: target))
        onBubbleSizeChange?()

        UIView.animate(
            withDuration: 0.28,
            delay: 0,
            usingSpringWithDamping: 0.90,
            initialSpringVelocity: 0.12,
            options: [.beginFromCurrentState, .allowUserInteraction]
        ) {
            outgoing.transform = CGAffineTransform(translationX: -offset * 0.45, y: 0)
            outgoing.alpha = 0
            incoming.transform = .identity
            incoming.alpha = 1
            self.backButton.alpha = showBack ? 1 : 0
            self.selectAllObjectsButton.alpha = showSelectAll ? 1 : 0
            self.closeButton.alpha = showSelectAll ? 0 : 1
        } completion: { _ in
            outgoing.isHidden = true
            outgoing.transform = .identity
            outgoing.alpha = 1
            if !showBack { self.backButton.isHidden = true }
            if !showSelectAll { self.selectAllObjectsButton.isHidden = true }
            else { self.closeButton.isHidden = true }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        let h = view.bounds.height
        guard w > 1, h > 1 else { return }

        backButton.frame = CGRect(x: 14, y: 10, width: 50, height: 50)
        if currentSubPage == .deleteObjects {
            selectAllObjectsButton.frame = CGRect(x: w - 122, y: 16, width: 110, height: 38)
            titleLabel.frame = CGRect(x: 64, y: 15, width: max(60, w - 188), height: 38)
        } else {
            titleLabel.frame = CGRect(x: 68, y: 15, width: max(1, w - 136), height: 38)
        }
        closeButton.frame = CGRect(x: w - 64, y: 10, width: 50, height: 50)

        let clipY: CGFloat = 68
        let clipFrame = CGRect(x: 0, y: clipY, width: w, height: max(1, h - clipY))
        if pageClipContainer.frame != clipFrame {
            pageClipContainer.frame = clipFrame
        }
        let targetCenter = CGPoint(x: clipFrame.width * 0.5, y: clipFrame.height * 0.5)
        for sub in [mainContainer, rotateContainer, deleteObjectsContainer] as [UIView] {
            if sub.bounds.size != clipFrame.size {
                let preservedOrigin = (sub as? UIScrollView)?.contentOffset ?? .zero
                sub.bounds = CGRect(origin: preservedOrigin, size: clipFrame.size)
            }
            if sub.center != targetCenter {
                sub.center = targetCenter
            }
        }

        // V175: Never re-apply scroll contentSize / resting button frames during active
        // UIScrollView deceleration/panning when the container dimensions have not changed!
        guard lastContentLayoutSize != clipFrame.size else { return }
        lastContentLayoutSize = clipFrame.size

        let rowH: CGFloat = 50
        let pageHeaderH: CGFloat = rowH * 2
        let listW = max(120, w - 24)
        let topY: CGFloat = 4

        // Main subpage layout
        pageNumberRow.frame = CGRect(x: 12, y: topY, width: listW, height: pageHeaderH)
        let previewSlot = CGRect(x: 16, y: 10, width: 66, height: pageHeaderH - 20)
        let fitW: CGFloat
        let fitH: CGFloat
        if previewSlot.width * pageAspectRatio <= previewSlot.height {
            fitW = previewSlot.width
            fitH = round(fitW * pageAspectRatio)
        } else {
            fitH = previewSlot.height
            fitW = round(fitH / pageAspectRatio)
        }
        pagePreviewShadowWrap.frame = CGRect(
            x: round(previewSlot.midX - fitW * 0.5),
            y: round(previewSlot.midY - fitH * 0.5),
            width: fitW,
            height: fitH)
        pagePreviewImageView.frame = pagePreviewShadowWrap.bounds
        pagePreviewShadowWrap.layer.shadowPath = UIBezierPath(
            roundedRect: pagePreviewShadowWrap.bounds, cornerRadius: 4.5).cgPath

        let labelX = previewSlot.maxX + 14
        pageNumberLabel.frame = CGRect(
            x: labelX,
            y: 0,
            width: max(60, listW - labelX - 16),
            height: pageHeaderH)

        let g1Start = topY + pageHeaderH
        mainDivider0.frame = CGRect(x: 12, y: g1Start - 0.5, width: listW, height: 1)
        bookmarkButton.setRestingFrame(CGRect(x: 12, y: g1Start, width: listW, height: rowH))
        mainDividerBookmark.frame = CGRect(x: 12, y: g1Start + rowH - 0.5, width: listW, height: 1)
        copyPageButton.setRestingFrame(CGRect(x: 12, y: g1Start + rowH, width: listW, height: rowH))
        mainDivider1.frame = CGRect(x: 12, y: g1Start + rowH * 2 - 0.5, width: listW, height: 1)
        rotatePageButton.setRestingFrame(CGRect(x: 12, y: g1Start + rowH * 2, width: listW, height: rowH))
        mainDivider2.frame = CGRect(x: 12, y: g1Start + rowH * 3 - 0.5, width: listW, height: 1)
        addToOutlineButton.setRestingFrame(CGRect(x: 12, y: g1Start + rowH * 3, width: listW, height: rowH))
        mainDivider3.frame = CGRect(x: 12, y: g1Start + rowH * 4 - 0.5, width: listW, height: 1)
        changeTemplateButton.setRestingFrame(CGRect(x: 12, y: g1Start + rowH * 4, width: listW, height: rowH))
        mainDivider4.frame = CGRect(x: 12, y: g1Start + rowH * 5 - 0.5, width: listW, height: 1)

        goToPageRow.frame = CGRect(x: 12, y: g1Start + rowH * 5, width: listW, height: rowH)
        goToPageIconView.frame = CGRect(x: 16, y: round((rowH - 22) * 0.5), width: 22, height: 22)
        let fieldW: CGFloat = 92
        goToPageField.frame = CGRect(x: listW - fieldW - 17, y: 0, width: fieldW, height: rowH)
        goToPageTitleLabel.frame = CGRect(x: 50, y: 0, width: max(60, goToPageField.frame.minX - 56), height: rowH)

        mainDivider5.frame = CGRect(x: 12, y: g1Start + rowH * 6 - 0.5, width: listW, height: 1)
        openInNewWindowButton.setRestingFrame(CGRect(x: 12, y: g1Start + rowH * 6, width: listW, height: rowH))

        let clearHeaderY = g1Start + rowH * 7 + 14
        clearSectionLabel.frame = CGRect(x: 18, y: clearHeaderY, width: listW - 12, height: 18)
        let g2Start = clearHeaderY + 22
        deleteObjectsButton.setRestingFrame(CGRect(x: 12, y: g2Start, width: listW, height: rowH))
        clearDivider1.frame = CGRect(x: 12, y: g2Start + rowH - 0.5, width: listW, height: 1)
        clearPageButton.setRestingFrame(CGRect(x: 12, y: g2Start + rowH, width: listW, height: rowH))
        clearDivider2.frame = CGRect(x: 12, y: g2Start + rowH * 2 - 0.5, width: listW, height: 1)
        trashPageButton.setRestingFrame(CGRect(x: 12, y: g2Start + rowH * 2, width: listW, height: rowH))

        let settingsHeaderY = g2Start + rowH * 3 + 14
        settingsSectionLabel.frame = CGRect(x: 18, y: settingsHeaderY, width: listW - 12, height: 18)
        let g3Start = settingsHeaderY + 22
        hideTopBarsButton.setRestingFrame(CGRect(x: 12, y: g3Start, width: listW, height: rowH))
        settingsDivider.frame = CGRect(x: 12, y: g3Start + rowH - 0.5, width: listW, height: 1)
        settingsButton.setRestingFrame(CGRect(x: 12, y: g3Start + rowH, width: listW, height: rowH))

        let mainTotalH = g3Start + rowH * 2 + 16
        mainContainer.contentSize = CGSize(width: w, height: mainTotalH)
        mainContainer.isScrollEnabled = mainTotalH > clipFrame.height + 1

        // Rotate subpage rows
        rotateRightButton.setRestingFrame(CGRect(x: 12, y: topY, width: listW, height: rowH))
        rotateDivider1.frame = CGRect(x: 12, y: topY + rowH - 0.5, width: listW, height: 1)
        rotateLeftButton.setRestingFrame(CGRect(x: 12, y: topY + rowH, width: listW, height: rowH))
        rotateDivider2.frame = CGRect(x: 12, y: topY + rowH * 2 - 0.5, width: listW, height: 1)
        rotate180Button.setRestingFrame(CGRect(x: 12, y: topY + rowH * 2, width: listW, height: rowH))

        // Delete objects subpage rows
        let objRowH: CGFloat = 46
        for (i, row) in categoryRows.enumerated() {
            let y = topY + CGFloat(i) * objRowH
            row.frame = CGRect(x: 12, y: y, width: listW, height: objRowH)
            categoryIcons[i].frame = CGRect(x: 16, y: round((objRowH - 22) * 0.5), width: 22, height: 22)
            let sw = categorySwitches[i]
            sw.frame = CGRect(
                x: listW - 58 - 14,
                y: round((objRowH - 34) * 0.5),
                width: 58,
                height: 34)
            categoryLabels[i].frame = CGRect(x: 50, y: 0, width: max(60, sw.frame.minX - 58), height: objRowH)
            if i < categoryDividers.count {
                categoryDividers[i].frame = CGRect(x: 12, y: y + objRowH - 0.5, width: listW, height: 1)
            }
        }
        let ctaY = topY + CGFloat(categoryRows.count) * objRowH + 16
        deleteObjectsActionButton.setRestingFrame(CGRect(x: 12, y: ctaY, width: listW, height: 46))
        noObjectsFoundLabel.frame = CGRect(x: 12, y: ctaY + 52, width: listW, height: 20)
        let delTotalH = ctaY + 46 + 28 + 14
        deleteObjectsContainer.contentSize = CGSize(width: w, height: delTotalH)
        deleteObjectsContainer.isScrollEnabled = delTotalH > clipFrame.height + 1
    }

    // MARK: - Actions

    @objc private func copyPageTapped() {
        onInteraction?(copyPageButton, copyPageButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onCopyPage?()
    }

    @objc private func addToOutlineTapped() {
        onInteraction?(addToOutlineButton, addToOutlineButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onAddToOutline?()
    }

    @objc private func changeTemplateTapped() {
        onInteraction?(changeTemplateButton, changeTemplateButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onChangeTemplate?()
    }

    @objc private func openRotateSubpage() {
        onInteraction?(rotatePageButton, rotatePageButton.wasPressedByPencil)
        navigate(to: .rotate, forward: true)
    }

    @objc private func openDeleteObjectsSubpage() {
        onInteraction?(deleteObjectsButton, deleteObjectsButton.wasPressedByPencil)
        navigate(to: .deleteObjects, forward: true)
    }

    @objc private func clearPageTapped() {
        onInteraction?(clearPageButton, clearPageButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onClearPage?()
    }

    @objc private func deletePageTapped() {
        guard totalPages > 1 else { return }
        onInteraction?(trashPageButton, trashPageButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onDeletePage?()
    }

    @objc private func openSettingsTapped() {
        onInteraction?(settingsButton, settingsButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onOpenSettings?()
    }

    @objc private func backTapped() {
        onInteraction?(backButton, backButton.wasPressedByPencil)
        navigate(to: .main, forward: false)
    }

    @objc private func rotateRightTapped() {
        onInteraction?(rotateRightButton, rotateRightButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onRotatePage?(.clockwise90)
    }

    @objc private func rotateLeftTapped() {
        onInteraction?(rotateLeftButton, rotateLeftButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onRotatePage?(.counterClockwise90)
    }

    @objc private func rotate180Tapped() {
        onInteraction?(rotate180Button, rotate180Button.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onRotatePage?(.rotate180)
    }

    private func categoryIconSpec(for category: PageObjectCategory) -> (String, String) {
        switch category {
        case .pen: return ("BWPenColor", "pencil.tip")
        case .highlighter: return ("BWHighlighterColor", "highlighter")
        case .crayon: return ("BWPencilColor", "pencil")
        case .tape: return ("BWTapeColor", "bandage")
        case .shapes: return ("BWFormsToolColor", "square.on.circle")
        case .text: return ("BWTextColor", "textformat")
        case .images: return ("BWImagesColor", "photo")
        case .notes: return ("BWNoteColor", "note.text")
        case .tables: return ("B01TableColor", "tablecells")
        }
    }

    private func refreshBookmarkRow() {
        let title = isPageBookmarked ? "Lesezeichen entfernen" : "Lesezeichen hinzufügen"
        let iconName = isPageBookmarked ? "B01BookmarkDeleteRed" : "B01BookmarkGreen"
        let fallback = isPageBookmarked ? "bookmark.slash.fill" : "bookmark.fill"
        bookmarkButton.setLabel(title, destructive: isPageBookmarked)
        bookmarkButton.setLeadingIcon(makeRowIcon(assetName: iconName, fallbackSymbol: fallback, size: 22))
    }

    @objc private func toggleBookmarkTapped() {
        onInteraction?(bookmarkButton, bookmarkButton.wasPressedByPencil)
        if let updated = onToggleBookmark?() {
            isPageBookmarked = updated
        } else {
            isPageBookmarked.toggle()
        }
        refreshBookmarkRow()
    }

    @objc private func goToPageRowTapped() {
        goToPageField.becomeFirstResponder()
    }

    @objc private func goToPageDoneTapped() {
        goToPageField.resignFirstResponder()
    }

    func textField(_ textField: UITextField,
                   shouldChangeCharactersIn range: NSRange,
                   replacementString string: String) -> Bool {
        if string.isEmpty { return true }
        guard string.unicodeScalars.allSatisfy({ CharacterSet.decimalDigits.contains($0) }) else {
            return false
        }
        let current = textField.text ?? ""
        return current.count - range.length + string.count <= 5
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    func textFieldDidEndEditing(_ textField: UITextField) {
        let raw = (textField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        guard let pageNumber = Int(raw), pageNumber >= 1, pageNumber <= totalPages else {
            textField.text = ""
            return
        }
        if !isTearingDown {
            PopoverChrome.dismiss(self)
            onGoToPage?(pageNumber - 1)
        }
    }

    private var selectedObjectCategories: Set<PageObjectCategory> {
        let cats = PageObjectCategory.allCases
        var selected = Set<PageObjectCategory>()
        for (i, sw) in categorySwitches.enumerated() where sw.isOn && cats.indices.contains(i) {
            selected.insert(cats[i])
        }
        return selected
    }

    private func refreshDeleteObjectsUI() {
        let selected = selectedObjectCategories
        let allSelected = selected.count == PageObjectCategory.allCases.count
        selectAllObjectsButton.setTitle(allSelected ? "Alle abwählen" : "Alle auswählen", for: .normal)

        let matchedCount = selected.reduce(0) { $0 + (objectCountsByCategory[$1] ?? 0) }
        if !selected.isEmpty && matchedCount > 0 {
            deleteObjectsActionButton.isEnabled = true
            deleteObjectsActionButton.restingColor = AppTheme.penSelection
            deleteObjectsActionButton.hoverSurfaceColor = AppTheme.penSelection.withAlphaComponent(0.88)
            deleteObjectsActionButton.pressedSurfaceColor = AppTheme.penSelection.withAlphaComponent(0.76)
            deleteObjectsActionButton.setTitleColor(.white, for: .normal)
            let label = matchedCount == 1 ? "1 Seitenobjekt löschen" : "\(matchedCount) Seitenobjekte löschen"
            deleteObjectsActionButton.setTitle(label, for: .normal)
            noObjectsFoundLabel.isHidden = true
        } else {
            deleteObjectsActionButton.isEnabled = false
            deleteObjectsActionButton.restingColor = AppTheme.modeRest
            deleteObjectsActionButton.hoverSurfaceColor = AppTheme.modeRest
            deleteObjectsActionButton.pressedSurfaceColor = AppTheme.modeRest
            deleteObjectsActionButton.setTitleColor(AppTheme.muted, for: .normal)
            deleteObjectsActionButton.setTitle("Seitenobjekte löschen", for: .normal)
            noObjectsFoundLabel.isHidden = selected.isEmpty
        }
    }

    @objc private func categorySwitchChanged() {
        refreshDeleteObjectsUI()
    }

    @objc private func toggleSelectAllObjectsTapped() {
        onInteraction?(selectAllObjectsButton, false)
        let allOn = categorySwitches.allSatisfy(\.isOn)
        let next = !allOn
        for sw in categorySwitches {
            sw.isOn = next
        }
        refreshDeleteObjectsUI()
    }

    @objc private func confirmDeleteObjectsTapped() {
        let selected = selectedObjectCategories
        let matchedCount = selected.reduce(0) { $0 + (objectCountsByCategory[$1] ?? 0) }
        guard !selected.isEmpty, matchedCount > 0 else { return }
        onInteraction?(deleteObjectsActionButton, deleteObjectsActionButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onDeleteSelectedObjectCategories?(selected)
    }

    @objc private func closeTapped() {
        onInteraction?(closeButton, closeButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
    }

    @objc private func hideTopBarsTapped() {
        onInteraction?(hideTopBarsButton, hideTopBarsButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onHideTopBars?()
    }
}

// MARK: - 7b. Sidebar Page Card Chevron Speech-Bubble Menu (V169 #13)

final class SidebarPageMenuPopoverViewController: UIViewController, BubbleHostedPanel {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?

    var onPasteAbove: (() -> Void)?
    var onPasteBelow: (() -> Void)?
    var onCopyPage: (() -> Void)?
    var onDuplicatePage: (() -> Void)?
    var onRotateRight: (() -> Void)?
    var onAddToOutline: (() -> Void)?
    var onExportPage: (() -> Void)?
    var onClearPage: (() -> Void)?
    var onTrashPage: (() -> Void)?

    private let canPastePage: Bool
    private let canDeletePage: Bool
    private let maxAvailableHeight: CGFloat

    private let scrollView = BubbleScrollView()
    private var rowButtons: [RoundedActionButton] = []
    private var dividers: [UIView] = []
    private var groupRanges: [Range<Int>] = []

    init(canPastePage: Bool, canDeletePage: Bool, maxAvailableHeight: CGFloat = 620) {
        self.canPastePage = canPastePage
        self.canDeletePage = canDeletePage
        self.maxAvailableHeight = max(240, maxAvailableHeight)
        super.init(nibName: nil, bundle: nil)
        let rowH: CGFloat = 46
        // 11 rows (506) + 2 group gaps (20) + top/bottom padding (24) = 550 pt
        let idealH = rowH * 11 + 20 + 24
        preferredContentSize = CGSize(width: 286, height: min(self.maxAvailableHeight, idealH))
    }

    required init?(coder: NSCoder) { fatalError("Use init(canPastePage:canDeletePage:maxAvailableHeight:)") }

    private func makeRowIcon(assetName: String, fallbackSymbol: String, size: CGFloat = 20) -> UIImage? {
        if let raw = UIImage(named: assetName, in: .module, compatibleWith: nil) {
            return UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { _ in
                raw.draw(in: CGRect(x: 0, y: 0, width: size, height: size))
            }.withRenderingMode(.alwaysOriginal)
        }
        return UIImage(systemName: fallbackSymbol,
                       withConfiguration: UIImage.SymbolConfiguration(pointSize: size * 0.72, weight: .medium))?
            .withTintColor(AppTheme.penSelection, renderingMode: .alwaysOriginal)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        scrollView.backgroundColor = .clear
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.alwaysBounceVertical = false
        scrollView.delaysContentTouches = false
        scrollView.canCancelContentTouches = true
        view.addSubview(scrollView)

        struct RowSpec {
            let title: String
            let icon: UIImage?
            let destructive: Bool
            let enabled: Bool
            let action: Selector?
        }

        let specs: [[RowSpec]] = [
            [
                RowSpec(title: "Seite oberhalb einfügen",
                        icon: makeRowIcon(assetName: "B01InsertPageAboveGreen", fallbackSymbol: "doc.badge.plus"),
                        destructive: false,
                        enabled: canPastePage, action: #selector(pasteAboveTapped)),
                RowSpec(title: "Seite unterhalb einfügen",
                        icon: makeRowIcon(assetName: "B01InsertPageBelowGreen", fallbackSymbol: "doc.badge.plus"),
                        destructive: false,
                        enabled: canPastePage, action: #selector(pasteBelowTapped))
            ],
            [
                RowSpec(title: "Kopieren",
                        icon: makeRowIcon(assetName: "B01Copy", fallbackSymbol: "doc.on.doc"),
                        destructive: false, enabled: true, action: #selector(copyTapped)),
                RowSpec(title: "Duplizieren",
                        icon: makeRowIcon(assetName: "B01DuplicateGreen", fallbackSymbol: "plus.square.on.square"),
                        destructive: false, enabled: true, action: #selector(duplicateTapped)),
                RowSpec(title: "Drehen",
                        icon: makeRowIcon(assetName: "G13RotateRightGreen", fallbackSymbol: "rotate.right"),
                        destructive: false, enabled: true, action: #selector(rotateTapped)),
                RowSpec(title: "Bewegen in…",
                        icon: makeRowIcon(assetName: "B01MoveToGreen", fallbackSymbol: "folder"),
                        destructive: false, enabled: true, action: nil),
                RowSpec(title: "Seite zur Gliederung hinzufügen",
                        icon: makeRowIcon(assetName: "B02AddToOutlineGreen", fallbackSymbol: "list.bullet.indent"),
                        destructive: false, enabled: true, action: #selector(addToOutlineTapped)),
                RowSpec(title: "Exportieren",
                        icon: makeRowIcon(assetName: "G15ExportPageGreen", fallbackSymbol: "square.and.arrow.up"),
                        destructive: false, enabled: true, action: #selector(exportTapped)),
                RowSpec(title: "In neuem Fenster öffnen",
                        icon: makeRowIcon(assetName: "B03OpenInNewWindowGreen", fallbackSymbol: "rectangle.badge.plus"),
                        destructive: false, enabled: true, action: nil)
            ],
            [
                RowSpec(title: "Seite leeren",
                        icon: makeRowIcon(assetName: "B01ClearPageRed", fallbackSymbol: "xmark.bin"),
                        destructive: true, enabled: true, action: #selector(clearTapped)),
                RowSpec(title: "In den Papierkorb",
                        icon: makeRowIcon(assetName: "B01Delete", fallbackSymbol: "trash"),
                        destructive: true, enabled: canDeletePage, action: #selector(trashTapped))
            ]
        ]

        for group in specs {
            let startIdx = rowButtons.count
            for (i, item) in group.enumerated() {
                let btn = RoundedActionButton(frame: .zero)
                btn.setLabel(item.title, destructive: item.destructive)
                btn.setLeadingIcon(item.icon)
                btn.isEnabled = item.enabled
                btn.alpha = item.enabled ? 1.0 : 0.42
                if group.count == 1 {
                    btn.layer.maskedCorners = [
                        .layerMinXMinYCorner, .layerMaxXMinYCorner,
                        .layerMinXMaxYCorner, .layerMaxXMaxYCorner
                    ]
                } else if i == 0 {
                    btn.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
                } else if i + 1 == group.count {
                    btn.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
                } else {
                    btn.layer.maskedCorners = []
                }
                if let action = item.action {
                    btn.addTarget(self, action: action, for: .touchUpInside)
                }
                scrollView.addSubview(btn)
                rowButtons.append(btn)

                if i + 1 < group.count {
                    let div = UIView()
                    div.backgroundColor = AppTheme.border
                    div.isUserInteractionEnabled = false
                    scrollView.addSubview(div)
                    dividers.append(div)
                }
            }
            groupRanges.append(startIdx..<rowButtons.count)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        let h = view.bounds.height
        guard w > 1, h > 1 else { return }

        scrollView.frame = view.bounds
        let pad: CGFloat = 14
        let listW = max(120, w - pad * 2)
        let rowH: CGFloat = 46
        var y: CGFloat = 12
        var divIdx = 0

        for (gIdx, range) in groupRanges.enumerated() {
            for idx in range {
                rowButtons[idx].setRestingFrame(CGRect(x: pad, y: y, width: listW, height: rowH))
                y += rowH
                if idx + 1 < range.upperBound && divIdx < dividers.count {
                    dividers[divIdx].frame = CGRect(x: pad, y: y - 0.5, width: listW, height: 1)
                    divIdx += 1
                }
            }
            if gIdx + 1 < groupRanges.count {
                y += 10
            }
        }
        let totalH = y + 12
        scrollView.contentSize = CGSize(width: w, height: totalH)
        scrollView.isScrollEnabled = totalH > h + 1
    }

    @objc private func pasteAboveTapped(_ sender: RoundedActionButton) {
        guard canPastePage else { return }
        onInteraction?(sender, sender.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onPasteAbove?()
    }

    @objc private func pasteBelowTapped(_ sender: RoundedActionButton) {
        guard canPastePage else { return }
        onInteraction?(sender, sender.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onPasteBelow?()
    }

    @objc private func copyTapped(_ sender: RoundedActionButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onCopyPage?()
    }

    @objc private func duplicateTapped(_ sender: RoundedActionButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onDuplicatePage?()
    }

    @objc private func rotateTapped(_ sender: RoundedActionButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onRotateRight?()
    }

    @objc private func addToOutlineTapped(_ sender: RoundedActionButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onAddToOutline?()
    }

    @objc private func exportTapped(_ sender: RoundedActionButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
        let cb = onExportPage
        PopoverChrome.dismiss(self)
        cb?()
    }

    @objc private func clearTapped(_ sender: RoundedActionButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onClearPage?()
    }

    @objc private func trashTapped(_ sender: RoundedActionButton) {
        guard canDeletePage else { return }
        onInteraction?(sender, sender.wasPressedByPencil)
        PopoverChrome.dismiss(self)
        onTrashPage?()
    }
}

// MARK: - 8. Bar 2 "Teilen" Export & Share Popover (V175)

final class SharePopoverViewController: UIViewController, BubbleHostedPanel {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?
    var onExportCurrentPage: ((UIView) -> Void)?
    var onExportAllPages: ((UIView) -> Void)?

    private let titleLabel = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let exportCurrentButton = RoundedActionButton(frame: .zero)
    private let divider1 = UIView()
    private let exportAllButton = RoundedActionButton(frame: .zero)

    init(currentPageNumber: Int = 1, totalPages: Int = 1) {
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 316, height: 186)
    }
    required init?(coder: NSCoder) { fatalError("Use init(currentPageNumber:totalPages:)") }

    private func makeRowIcon(assetName: String, fallbackSymbol: String, size: CGFloat = 22) -> UIImage? {
        if let raw = UIImage(named: assetName, in: .module, compatibleWith: nil) {
            return UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { _ in
                raw.draw(in: CGRect(x: 0, y: 0, width: size, height: size))
            }.withRenderingMode(.alwaysOriginal)
        }
        return UIImage(systemName: fallbackSymbol,
                       withConfiguration: UIImage.SymbolConfiguration(pointSize: size * 0.72, weight: .medium))?
            .withTintColor(AppTheme.penSelection, renderingMode: .alwaysOriginal)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        titleLabel.text = "Teilen & Exportieren"
        titleLabel.font = AppTheme.futuraDemi(18.5)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.75
        view.addSubview(titleLabel)

        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        view.addSubview(closeButton)

        exportCurrentButton.setLabel("Seite exportieren")
        exportCurrentButton.setLeadingIcon(makeRowIcon(assetName: "G15ExportPageGreen", fallbackSymbol: "doc.richtext"))
        exportCurrentButton.usesFullPillCorners = false
        exportCurrentButton.customCornerRadius = 20
        exportCurrentButton.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        exportCurrentButton.showsArrow = false
        exportCurrentButton.addTarget(self, action: #selector(exportCurrentTapped), for: .touchUpInside)
        view.addSubview(exportCurrentButton)

        divider1.backgroundColor = AppTheme.border
        view.addSubview(divider1)

        exportAllButton.setLabel("Alles exportieren")
        exportAllButton.setLeadingIcon(makeRowIcon(assetName: "G15ExportAllGreen", fallbackSymbol: "square.stack"))
        exportAllButton.usesFullPillCorners = false
        exportAllButton.customCornerRadius = 20
        exportAllButton.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        exportAllButton.showsArrow = false
        exportAllButton.addTarget(self, action: #selector(exportAllTapped), for: .touchUpInside)
        view.addSubview(exportAllButton)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        guard w > 1 else { return }
        titleLabel.frame = CGRect(x: 60, y: 15, width: max(1, w - 120), height: 38)
        closeButton.frame = CGRect(x: w - 64, y: 10, width: 50, height: 50)

        let pad: CGFloat = 14
        let listW = max(120, w - pad * 2)
        let rowH: CGFloat = 52
        let y0: CGFloat = 68
        exportCurrentButton.setRestingFrame(CGRect(x: pad, y: y0, width: listW, height: rowH))
        divider1.frame = CGRect(x: pad + 18, y: y0 + rowH - 0.5, width: max(20, listW - 36), height: 0.6)
        exportAllButton.setRestingFrame(CGRect(x: pad, y: y0 + rowH, width: listW, height: rowH))
    }

    @objc private func exportCurrentTapped() {
        onInteraction?(exportCurrentButton, exportCurrentButton.wasPressedByPencil)
        let anchor = exportCurrentButton
        let cb = onExportCurrentPage
        PopoverChrome.dismiss(self)
        cb?(anchor)
    }

    @objc private func exportAllTapped() {
        onInteraction?(exportAllButton, exportAllButton.wasPressedByPencil)
        let anchor = exportAllButton
        let cb = onExportAllPages
        PopoverChrome.dismiss(self)
        cb?(anchor)
    }

    @objc private func closeTapped() {
        onInteraction?(closeButton, closeButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
    }
}

// MARK: - 8b. V175 Centered Square "Ausgewählte Seiten exportieren" Modal Window

private final class ExportFormatOptionCard: UIControl {
    let option: ExportFormatOption
    var wasPressedByPencil = false
    var isSelectedOption = false {
        didSet {
            if oldValue != isSelectedOption {
                updateAppearance(animated: window != nil)
            }
        }
    }
    private var isHovered = false
    private let titleLabel = UILabel()
    private let iconView = UIImageView()

    init(option: ExportFormatOption) {
        self.option = option
        super.init(frame: .zero)
        layer.cornerRadius = 22
        layer.cornerCurve = .continuous
        layer.borderWidth = 1.6

        titleLabel.text = option.title
        titleLabel.font = AppTheme.futuraDemi(14.5)
        titleLabel.textAlignment = .left
        titleLabel.numberOfLines = 2
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.76
        titleLabel.isUserInteractionEnabled = false
        addSubview(titleLabel)

        let cfg = UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)
        iconView.image = UIImage(systemName: option.symbolName, withConfiguration: cfg)
        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        addSubview(iconView)

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        addGestureRecognizer(hover)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateAppearance(animated: false)
        }
        updateAppearance(animated: false)
    }

    required init?(coder: NSCoder) { fatalError("Use init(option:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let h = bounds.height
        guard w > 1, h > 1 else { return }
        let padX: CGFloat = 15
        let padY: CGFloat = 13
        let iconSize: CGFloat = 22
        let maxTitleW = max(40, w - padX * 2)
        let titleFit = titleLabel.sizeThatFits(CGSize(width: maxTitleW, height: max(20, h - padY * 2 - 12)))
        let titleH = min(max(18, ceil(titleFit.height)), max(20, h - padY * 2 - 12))
        titleLabel.frame = CGRect(x: padX, y: padY, width: maxTitleW, height: titleH)
        iconView.frame = CGRect(x: w - padX - iconSize, y: h - padY - iconSize,
                                width: iconSize, height: iconSize)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        wasPressedByPencil = touches.contains { $0.type == .pencil }
        super.touchesBegan(touches, with: event)
        UIView.animate(withDuration: 0.12, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.transform = CGAffineTransform(scaleX: 0.975, y: 0.975)
        }
        updateAppearance(animated: true)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        UIView.animate(withDuration: 0.18, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.transform = .identity
        }
        updateAppearance(animated: true)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.transform = .identity
        }
        updateAppearance(animated: true)
    }

    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        let hovered = gesture.state == .began || gesture.state == .changed
        guard hovered != isHovered else { return }
        isHovered = hovered
        updateAppearance(animated: true)
    }

    private func updateAppearance(animated: Bool) {
        let accent = option.accentColor
        let selectedInk: UIColor = (option == .image)
            ? UIColor(red: 0.52, green: 0.36, blue: 0.0, alpha: 1)
            : accent
        let apply = {
            if self.isSelectedOption {
                let fillAlpha: CGFloat = self.isHighlighted ? 0.30 : 0.20
                self.backgroundColor = accent.withAlphaComponent(fillAlpha)
                self.layer.borderColor = accent.cgColor
                self.titleLabel.textColor = selectedInk
                self.iconView.tintColor = selectedInk
            } else {
                let bg: UIColor = self.isHighlighted
                    ? accent.withAlphaComponent(0.12)
                    : (self.isHovered ? AppTheme.hover.withAlphaComponent(0.65) : .clear)
                self.backgroundColor = bg
                self.layer.borderColor = AppTheme.ink.resolvedColor(with: self.traitCollection)
                    .withAlphaComponent(0.45).cgColor
                self.titleLabel.textColor = AppTheme.ink
                self.iconView.tintColor = accent.withAlphaComponent(0.85)
            }
        }
        if animated {
            UIView.animate(withDuration: 0.18, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: apply)
        } else {
            apply()
        }
    }
}

final class ExportPagesModalOverlayView: UIView {
    var onDismiss: (() -> Void)?
    var onConfirm: (() -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?

    private let backdropView = UIView()
    private let panel = UIView()
    private let panelClip = UIView()
    private let headerBar = UIView()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let confirmButton = GlassCloseButton(frame: .zero)
    private let titleLabel = UILabel()
    private let headerDivider = UIView()
    private var formatCards: [ExportFormatOptionCard] = []
    private var selectedFormat: ExportFormatOption = AppSettingsStore.shared.selectedExportFormat

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isMultipleTouchEnabled = true

        backdropView.backgroundColor = UIColor.black.withAlphaComponent(0.42)
        backdropView.isUserInteractionEnabled = true
        addSubview(backdropView)

        panel.backgroundColor = .clear
        panel.layer.cornerRadius = 24
        panel.layer.shadowColor = UIColor.black.cgColor
        panel.layer.shadowOpacity = 0.24
        panel.layer.shadowRadius = 28
        panel.layer.shadowOffset = CGSize(width: 0, height: 14)
        panel.clipsToBounds = false
        addSubview(panel)

        panelClip.backgroundColor = AppTheme.surface
        panelClip.layer.cornerRadius = 24
        panelClip.layer.cornerCurve = .continuous
        panelClip.layer.borderWidth = 0.8
        panelClip.layer.borderColor = AppTheme.border.cgColor
        panelClip.clipsToBounds = true
        panel.addSubview(panelClip)

        headerBar.backgroundColor = AppTheme.surface
        panelClip.addSubview(headerBar)

        closeButton.setSymbol(name: "xmark", pointSize: 13.5, weight: .semibold)
        closeButton.accessibilityLabel = "Export schließen"
        closeButton.addTarget(self, action: #selector(closeButtonTapped), for: .touchUpInside)
        headerBar.addSubview(closeButton)

        confirmButton.setSymbol(name: "checkmark", pointSize: 13.5, weight: .bold)
        confirmButton.applyTintedGlass(background: AppTheme.penSelection, foreground: .white)
        confirmButton.accessibilityLabel = "Export bestätigen"
        confirmButton.addTarget(self, action: #selector(confirmButtonTapped), for: .touchUpInside)
        headerBar.addSubview(confirmButton)

        titleLabel.text = "Ausgewählte Seiten exportieren"
        titleLabel.font = AppTheme.futuraDemi(18.5)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.72
        headerBar.addSubview(titleLabel)

        headerDivider.backgroundColor = AppTheme.border
        panelClip.addSubview(headerDivider)

        for opt in ExportFormatOption.allCases {
            let card = ExportFormatOptionCard(option: opt)
            card.isSelectedOption = (opt == selectedFormat)
            card.addTarget(self, action: #selector(formatCardTapped(_:)), for: .touchUpInside)
            panelClip.addSubview(card)
            formatCards.append(card)
        }

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.panelClip.backgroundColor = AppTheme.surface
            self.panelClip.layer.borderColor = AppTheme.border.cgColor
            self.headerBar.backgroundColor = AppTheme.surface
            self.headerDivider.backgroundColor = AppTheme.border
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdropView.frame = bounds

        let side = min(min(bounds.width - 56, bounds.height - 72), 620)
        let clampedSide = max(280, round(side))
        panel.frame = CGRect(
            x: round((bounds.width - clampedSide) * 0.5),
            y: round((bounds.height - clampedSide) * 0.5),
            width: clampedSide,
            height: clampedSide)
        panelClip.frame = panel.bounds
        panel.layer.shadowPath = UIBezierPath(roundedRect: panel.bounds, cornerRadius: 24).cgPath

        let headerH: CGFloat = 58
        headerBar.frame = CGRect(x: 0, y: 0, width: clampedSide, height: headerH)
        let btnSide: CGFloat = 38
        closeButton.frame = CGRect(x: 14, y: (headerH - btnSide) * 0.5, width: btnSide, height: btnSide)
        confirmButton.frame = CGRect(x: clampedSide - 14 - btnSide, y: (headerH - btnSide) * 0.5, width: btnSide, height: btnSide)
        titleLabel.frame = CGRect(x: 62, y: 0, width: max(100, clampedSide - 124), height: headerH)
        headerDivider.frame = CGRect(x: 0, y: headerH - 0.6, width: clampedSide, height: 0.6)

        let bodyH = max(120, clampedSide - headerH)
        let pad: CGFloat = 24
        let availW = max(120, clampedSide - pad * 2)
        let availH = max(120, bodyH - pad * 2)
        let gap: CGFloat = 16
        let cardW = min(192, floor((availW - gap) * 0.5))
        let cardH = min(116, max(78, floor(min(cardW * 0.58, (availH - gap) * 0.5))))
        let totalW = cardW * 2 + gap
        let totalH = cardH * 2 + gap
        let startX = round((clampedSide - totalW) * 0.5)
        let startY = round(headerH + (bodyH - totalH) * 0.5)
        for (idx, card) in formatCards.enumerated() {
            let col = idx % 2
            let row = idx / 2
            let x = startX + CGFloat(col) * (cardW + gap)
            let y = startY + CGFloat(row) * (cardH + gap)
            card.frame = CGRect(x: x, y: y, width: cardW, height: cardH)
        }
    }

    @objc private func formatCardTapped(_ sender: ExportFormatOptionCard) {
        onInteraction?(sender, sender.wasPressedByPencil)
        selectedFormat = sender.option
        AppSettingsStore.shared.selectedExportFormat = sender.option
        for card in formatCards {
            card.isSelectedOption = (card.option == sender.option)
        }
    }

    func presentAnimated() {
        backdropView.alpha = 0
        panel.alpha = 0
        panel.transform = .identity
        UIView.animate(withDuration: 0.22, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
            self.backdropView.alpha = 1
            self.panel.alpha = 1
        }
    }

    func dismissAnimated(completion: @escaping () -> Void) {
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseIn]) {
            self.backdropView.alpha = 0
            self.panel.alpha = 0
        } completion: { _ in
            self.removeFromSuperview()
            completion()
        }
    }

    @objc private func closeButtonTapped() {
        onInteraction?(closeButton, closeButton.wasPressedByPencil)
        onDismiss?()
    }

    @objc private func confirmButtonTapped() {
        onInteraction?(confirmButton, confirmButton.wasPressedByPencil)
        onConfirm?()
    }
}

