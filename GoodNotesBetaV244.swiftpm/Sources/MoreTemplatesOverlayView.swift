import UIKit

// MARK: - Selection Circle Badge (V107 #11)

final class SelectionCircleBadge: UIControl {
    var isChecked: Bool = false {
        didSet { updateAppearance(animated: window != nil) }
    }
    /// When `true`, displays the Browse-mode blue circle with subtle light-blue shadow
    /// and white checkmark ONLY when selected (hidden when unselected).
    /// When `false` (Edit mode), always displays a gray circle outline when unchecked
    /// and a blue filled checkmark circle when checked.
    var browseSelectedStyle: Bool = false {
        didSet { updateAppearance(animated: false) }
    }
    /// V109 (#12): When `true`, `updateAppearance` never overwrites `self.isHidden` (used by
    /// `PagesSidebarView` so Dark Mode trait updates cannot reveal checkboxes outside Multi-Select!).
    var respectsExternalHidden: Bool = false

    private let circleView = UIView()
    private let checkImageView = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        circleView.isUserInteractionEnabled = false
        addSubview(circleView)

        let cfg = UIImage.SymbolConfiguration(pointSize: 14, weight: .bold)
        checkImageView.image = UIImage(systemName: "checkmark", withConfiguration: cfg)
        checkImageView.tintColor = .white
        checkImageView.contentMode = .scaleAspectFit
        checkImageView.isUserInteractionEnabled = false
        circleView.addSubview(checkImageView)

        updateAppearance(animated: false)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateAppearance(animated: false)
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let side = min(bounds.width, bounds.height)
        circleView.frame = CGRect(
            x: (bounds.width - side) * 0.5,
            y: (bounds.height - side) * 0.5,
            width: side, height: side)
        circleView.layer.cornerRadius = side * 0.5
        circleView.layer.shadowPath = UIBezierPath(ovalIn: circleView.bounds).cgPath
        let iconSide = side * 0.54
        checkImageView.frame = CGRect(
            x: (side - iconSide) * 0.5,
            y: (side - iconSide) * 0.5,
            width: iconSide, height: iconSide)
    }

    private func updateAppearance(animated: Bool) {
        let dark = traitCollection.userInterfaceStyle == .dark
        let accentGreen = AppTheme.penSelection
        let apply = {
            if self.browseSelectedStyle {
                self.isHidden = !self.isChecked
                self.circleView.backgroundColor = accentGreen
                self.circleView.layer.borderWidth = 1.8
                self.circleView.layer.borderColor = UIColor.white.cgColor
                self.circleView.layer.shadowColor = accentGreen.cgColor
                self.circleView.layer.shadowOpacity = dark ? 0.62 : 0.48
                self.circleView.layer.shadowRadius = 7
                self.circleView.layer.shadowOffset = CGSize(width: 0, height: 2.5)
                self.checkImageView.alpha = 1
            } else {
                if !self.respectsExternalHidden {
                    self.isHidden = false
                }
                if self.isChecked {
                    self.circleView.backgroundColor = accentGreen
                    self.circleView.layer.borderWidth = 1.6
                    self.circleView.layer.borderColor = UIColor.white.cgColor
                    self.circleView.layer.shadowColor = accentGreen.cgColor
                    self.circleView.layer.shadowOpacity = dark ? 0.55 : 0.42
                    self.circleView.layer.shadowRadius = 6
                    self.circleView.layer.shadowOffset = CGSize(width: 0, height: 2)
                    self.checkImageView.alpha = 1
                } else {
                    self.circleView.backgroundColor = dark
                        ? UIColor(white: 0.18, alpha: 0.88)
                        : UIColor(white: 0.96, alpha: 0.94)
                    // V203 (#5b): unchecked = a THIN ring ("nicht so dick wenn er nicht
                    // angekreuzt ist") — the checked state keeps the strong 1.6pt ring.
                    self.circleView.layer.borderWidth = 1.0
                    self.circleView.layer.borderColor = (dark
                        ? UIColor.white.withAlphaComponent(0.32)
                        : UIColor.black.withAlphaComponent(0.22)).cgColor
                    self.circleView.layer.shadowOpacity = 0
                    self.checkImageView.alpha = 0
                }
            }
        }
        if animated {
            UIView.animate(withDuration: 0.16, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: apply)
        } else {
            apply()
        }
    }
}

// MARK: - Green Dashed Unfilled "+ Importieren" Card (V107 #11)

final class DashedImportCardButton: AccessoryButton {
    private let dashedBoxView = UIView()
    private let dashedBorderLayer = CAShapeLayer()
    private let plusImageView = UIImageView()
    private let titleLbl = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        restingColor = .clear
        hoverSurfaceColor = AppTheme.penSelection.withAlphaComponent(0.08)
        pressedSurfaceColor = AppTheme.penSelection.withAlphaComponent(0.14)
        layer.cornerRadius = 12
        animatePressScale = true

        // Unfilled transparent rounded box with green dashed outline
        dashedBoxView.backgroundColor = .clear
        dashedBoxView.isUserInteractionEnabled = false
        addSubview(dashedBoxView)

        dashedBorderLayer.fillColor = UIColor.clear.cgColor
        dashedBorderLayer.strokeColor = AppTheme.penSelection.cgColor
        dashedBorderLayer.lineWidth = 1.8
        dashedBorderLayer.lineDashPattern = [6, 4]
        dashedBoxView.layer.addSublayer(dashedBorderLayer)

        let plusCfg = UIImage.SymbolConfiguration(pointSize: 22, weight: .semibold)
        plusImageView.image = UIImage(systemName: "plus", withConfiguration: plusCfg)
        plusImageView.tintColor = AppTheme.penSelection
        plusImageView.contentMode = .scaleAspectFit
        plusImageView.isUserInteractionEnabled = false
        dashedBoxView.addSubview(plusImageView)

        titleLbl.text = "Importieren"
        titleLbl.font = AppTheme.futuraDemi(11.5)
        titleLbl.textColor = AppTheme.penSelection
        titleLbl.textAlignment = .center
        titleLbl.isUserInteractionEnabled = false
        dashedBoxView.addSubview(titleLbl)

        accessibilityLabel = "Vorlage importieren"
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.dashedBorderLayer.strokeColor = AppTheme.penSelection.cgColor
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let h = bounds.height
        let boxRect = CGRect(x: 8, y: 8, width: max(20, w - 16), height: max(30, h - 38))
        dashedBoxView.frame = boxRect
        dashedBorderLayer.frame = dashedBoxView.bounds
        dashedBorderLayer.path = UIBezierPath(
            roundedRect: dashedBoxView.bounds.insetBy(dx: 1, dy: 1),
            cornerRadius: 9).cgPath
        dashedBorderLayer.strokeColor = AppTheme.penSelection.cgColor

        let midY = boxRect.height * 0.5
        plusImageView.frame = CGRect(x: (boxRect.width - 26) * 0.5, y: midY - 22, width: 26, height: 26)
        titleLbl.frame = CGRect(x: 4, y: midY + 8, width: boxRect.width - 8, height: 16)
    }
}

// MARK: - Soft-Shadow Template Card Button (V107 #10 & #11)

final class TemplateCardButton: AccessoryButton {
    let previewShadowWrap = UIView()
    private let previewImageView = UIImageView()
    private let titleLbl = UILabel()
    private let subtitleLbl = UILabel()
    private let selectionBadge = SelectionCircleBadge(frame: .zero)
    private let renameButton = UIButton(type: .system)

    var categoryID: String = ""
    var itemID: String = ""
    var onRenameTapped: (() -> Void)?

    /// Browse-mode selected state (renders blue circle with light-blue shadow & white checkmark;
    /// NEVER draws a green border!).
    var isSelectedCard: Bool = false {
        didSet { updateBadges() }
    }

    /// Edit-mode state (shows gray selectable circle + rename pencil beside title).
    var isEditingCard: Bool = false {
        didSet { updateBadges(); setNeedsLayout() }
    }

    /// Edit-mode checked state for multi-select deletion.
    var isEditChecked: Bool = false {
        didSet { updateBadges() }
    }

    /// V223 (#4): „Umschläge links nicht abgerundet … nur bei den Umschlägen" —
    /// Cover-Vorschauen haben flache linke Kanten, Papier-Vorschauen bleiben rund.
    var isCoverPreview: Bool = false {
        didSet {
            previewImageView.layer.maskedCorners = isCoverPreview
                ? [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
                : [.layerMinXMinYCorner, .layerMaxXMinYCorner,
                   .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        }
    }

    init(title: String, subtitle: String?, preview: UIImage, highlighted: Bool = false) {
        self.isSelectedCard = highlighted
        super.init(frame: .zero)
        restingColor = .clear
        hoverSurfaceColor = AppTheme.hover.withAlphaComponent(0.55)
        pressedSurfaceColor = AppTheme.pressed
        layer.cornerRadius = 12
        animatePressScale = true

        previewShadowWrap.isUserInteractionEnabled = false
        previewShadowWrap.backgroundColor = .clear
        // V207 (#6b): Schatten NUR am Umschlag — Papier-Kacheln bleiben schattenlos.
        previewShadowWrap.layer.shadowOpacity = 0
        addSubview(previewShadowWrap)

        previewImageView.image = preview
        previewImageView.contentMode = .scaleAspectFit
        previewImageView.layer.cornerRadius = 6
        previewImageView.clipsToBounds = true
        previewImageView.isUserInteractionEnabled = false
        previewShadowWrap.addSubview(previewImageView)

        titleLbl.text = title
        titleLbl.font = AppTheme.futuraDemi(11.5)
        titleLbl.textColor = AppTheme.ink
        titleLbl.textAlignment = .center
        titleLbl.lineBreakMode = .byTruncatingTail
        titleLbl.isUserInteractionEnabled = false
        addSubview(titleLbl)

        subtitleLbl.text = subtitle
        subtitleLbl.font = AppTheme.futuraMedium(10.5)
        subtitleLbl.textColor = AppTheme.muted
        subtitleLbl.textAlignment = .center
        subtitleLbl.lineBreakMode = .byTruncatingTail
        subtitleLbl.isHidden = (subtitle == nil || subtitle?.isEmpty == true)
        subtitleLbl.isUserInteractionEnabled = false
        addSubview(subtitleLbl)

        selectionBadge.isUserInteractionEnabled = false
        addSubview(selectionBadge)

        let pencilCfg = UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        renameButton.setImage(UIImage(systemName: "pencil", withConfiguration: pencilCfg), for: .normal)
        renameButton.tintColor = AppTheme.muted
        renameButton.accessibilityLabel = "Vorlage umbenennen"
        renameButton.isHidden = true
        renameButton.addTarget(self, action: #selector(renamePressed), for: .touchUpInside)
        addSubview(renameButton)

        updateBorder()
        updateBadges()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateBorder()
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(title:subtitle:preview:)") }

    func updatePreview(_ image: UIImage) {
        previewImageView.image = image
        setNeedsLayout()
    }

    func updateTitle(_ title: String) {
        titleLbl.text = title
        setNeedsLayout()
    }

    private func updateBorder() {
        let dark = traitCollection.userInterfaceStyle == .dark
        previewImageView.layer.borderWidth = 0.55
        previewImageView.layer.borderColor = dark
            ? UIColor.white.withAlphaComponent(0.15).cgColor
            : UIColor.black.withAlphaComponent(0.09).cgColor
        previewShadowWrap.layer.shadowOpacity = 0  // V207 (#6b): kein Schatten am Papier
    }

    private func updateBadges() {
        if isEditingCard {
            selectionBadge.browseSelectedStyle = false
            selectionBadge.isChecked = isEditChecked
            renameButton.isHidden = false
        } else {
            selectionBadge.browseSelectedStyle = true
            selectionBadge.isChecked = isSelectedCard
            renameButton.isHidden = true
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let h = bounds.height
        let hasSub = !subtitleLbl.isHidden
        let textH: CGFloat = hasSub ? 32 : 24
        let previewArea = CGRect(x: 6, y: 6, width: max(12, w - 12), height: max(20, h - textH - 12))
        if let img = previewImageView.image, img.size.width > 0, img.size.height > 0 {
            let ratio = img.size.width / img.size.height
            let fitW: CGFloat
            let fitH: CGFloat
            if previewArea.width / max(1, previewArea.height) > ratio {
                fitH = previewArea.height
                fitW = fitH * ratio
            } else {
                fitW = previewArea.width
                fitH = fitW / ratio
            }
            let fitted = CGRect(
                x: previewArea.minX + (previewArea.width - fitW) * 0.5,
                y: previewArea.minY + (previewArea.height - fitH) * 0.5,
                width: fitW, height: fitH)
            previewShadowWrap.frame = fitted
            previewImageView.frame = previewShadowWrap.bounds
            previewShadowWrap.layer.shadowPath = UIBezierPath(
                roundedRect: previewShadowWrap.bounds, cornerRadius: 6).cgPath
        } else {
            previewShadowWrap.frame = previewArea
            previewImageView.frame = previewShadowWrap.bounds
            previewShadowWrap.layer.shadowPath = nil
        }

        let titleY = previewArea.maxY + 6
        if isEditingCard {
            let pencilW: CGFloat = 22
            let textSize = titleLbl.sizeThatFits(CGSize(width: max(20, w - pencilW - 6), height: 18))
            let clampedTextW = min(max(20, w - pencilW - 6), ceil(textSize.width) + 2)
            let groupW = clampedTextW + 2 + pencilW
            let startX = max(2, (w - groupW) * 0.5)
            titleLbl.frame = CGRect(x: startX, y: titleY, width: clampedTextW, height: 18)
            renameButton.frame = CGRect(x: titleLbl.frame.maxX + 1, y: titleY - 3, width: pencilW, height: 24)
        } else {
            titleLbl.frame = CGRect(x: 2, y: titleY, width: w - 4, height: 16)
            if hasSub {
                subtitleLbl.frame = CGRect(x: 2, y: titleY + 16, width: w - 4, height: 14)
            }
        }

        // V110 (#6): Larger green checkmark badge (Browse) or edit circle (Edit), positioned
        // cleanly HIGHER inside the lower portion of the paper preview!
        let badgeSize: CGFloat = 32
        let bx = round(previewShadowWrap.frame.midX - badgeSize * 0.5)
        let by = round(max(previewShadowWrap.frame.minY + 4,
                           previewShadowWrap.frame.maxY - badgeSize - 10))
        selectionBadge.frame = CGRect(x: bx, y: by, width: badgeSize, height: badgeSize)
    }

    @objc private func renamePressed() { onRenameTapped?() }
}

// MARK: - V107 (#11) / V109 (#7) Faithfully Redesigned "Mehr Vorlagen" Modal

final class MoreTemplatesOverlayView: UIView, UITextFieldDelegate, UIColorPickerViewControllerDelegate, UIGestureRecognizerDelegate, UIScrollViewDelegate {
    var onConfirm: ((PageTemplateDescriptor) -> Void)?
    var onDismiss: (() -> Void)?
    /// V191 (#19): When embedded inside `"Notizbuch erstellen"`, fills its host container,
    /// swaps browse header buttons to Liquid Glass Back (top-left, commits selection back to
    /// the 3-item summary) and Liquid Glass Close (top-right, closes the whole modal), while
    /// preserving the EXACT original editable `MoreTemplatesOverlayView` experience.
    var isEmbeddedInModal: Bool = false {
        didSet { updateEmbeddedChrome() }
    }
    var onEmbeddedBack: ((PageTemplateDescriptor) -> Void)?
    /// V223 (#4f): „Notizbuch erstellen … nimm da auch die neue Version" — im
    /// eingebetteten Umschlag-Modus gibt der Zurück-Knopf den gewählten
    /// `CoverTemplateDescriptor` zurück (parallel zu `onEmbeddedBack` für Papier).
    var onEmbeddedCoverBack: ((CoverTemplateDescriptor) -> Void)?
    var onEmbeddedClose: (() -> Void)?
    /// V204 (#7a/#7c): die letzte Bestätigung kam aus dem Umschlag-Modus — der Empfänger
    /// setzt den Umschlag als ERSTE SEITE des Dokuments („Nach dem Erstellen taucht der
    /// Umschlag nicht als erste Seite auf"). Vor jedem onConfirm/onEmbeddedBack gesetzt.
    var confirmIsCover: Bool = false
    /// Called when the user requests importing a custom template from Photos or Files.
    /// Parameters: `(source: AddPageImportSource, categoryID: String)`
    var onRequestImportTemplate: ((AddPageImportSource, String) -> Void)?
    /// V159 (P6): Größe / Ausrichtung / Dicke are the EXISTING classic
    /// `TemplateSettingsWindow`s (backdrop + card + liquid-glass close),
    /// presented right inside this overlay — duplicated, not re-hosted.
    /// Host view controller used to present native alerts & UIColorPickerViewController.
    weak var hostViewController: UIViewController?

    private enum ModalMode {
        case browse
        case edit
        case importPreview
    }

    private struct PendingImportDraft {
        let image: UIImage
        let categoryID: String
        let naturalSizeMM: CGSize
        let dominantColor: UIColor
        let dominantColorHex: String
        var title: String
        var selectedSize: PagePaperSize? // nil == Originalgröße
        var orientation: PageOrientation
        var customWidthMM: Double
        var customHeightMM: Double

        var resolvedPhysicalMM: CGSize {
            if let preset = selectedSize {
                if preset == .custom {
                    let lo = max(20.0, min(customWidthMM, customHeightMM))
                    let hi = max(20.0, max(customWidthMM, customHeightMM))
                    if orientation == .landscape {
                        return CGSize(width: hi, height: lo)
                    } else {
                        return CGSize(width: lo, height: hi)
                    }
                } else {
                    let dims = preset.dimensions(for: orientation)
                    return CGSize(width: CGFloat(dims.width), height: CGFloat(dims.height))
                }
            } else {
                let lo = max(20.0, min(naturalSizeMM.width, naturalSizeMM.height))
                let hi = max(20.0, max(naturalSizeMM.width, naturalSizeMM.height))
                return orientation == .landscape
                    ? CGSize(width: hi, height: lo)
                    : CGSize(width: lo, height: hi)
            }
        }
    }

    private final class CategorySectionEntry {
        let categoryID: String
        let containerView = UIView()
        let headerView = UIView()
        let selectCircle = SelectionCircleBadge(frame: .zero)
        let titleLabel = UILabel()
        let renameButton = UIButton(type: .system)
        let dragHandleButton = UIButton(type: .system)
        let cardsScroll = ButtonScrollView()
        var cards: [TemplateCardButton] = []
        var importCard: DashedImportCardButton?

        init(categoryID: String) {
            self.categoryID = categoryID
        }
    }

    private var mode: ModalMode = .browse
    private var selectedSize: PagePaperSize
    private var customWidthMM: Double
    private var customHeightMM: Double
    private var selectedOrientation: PageOrientation
    private var selectedColor: PagePaperColor
    private var customColorHex: String
    private var selectedBorderless: Bool
    private var selectedLineWidthMultiplier: Double
    private var selectedItem: TemplateLibraryItem
    /// V238 (#12): ID der synthetischen Auswahl für einen importierten Fall,
    /// der NICHT (mehr) in der Vorlagen-Bibliothek existiert. Solange sie
    /// selektiert ist, gilt der „Importiert"-Sonderzustand (Papier zeigt die
    /// Sache, unten „Importiert", in den Vorlagen nichts ausgewählt, nur
    /// Größe + Ausrichtung einstellbar). Jede andere Auswahl löscht ihn.
    private var orphanImportedItemID: String?
    private var isOrphanImported: Bool {
        orphanImportedItemID != nil && selectedItem.id == orphanImportedItemID
    }
    // V203 (#7): "Papier"/"Umschlag" segmented selector with sliding pill above the hero
    // ("Papier und Einstellungen leicht runtergeschoben und darüber die seitliche Auswahl
    // Papier/Umschlag mit Rutsch-Animation zwischen beiden Seiten"). An Umschlag is a
    // completely normal page template — applying one bakes the cover artwork into the page.
    private var coverModeActive = false
    private var selectedCoverItem: CoverTemplateDescriptor?
    // V213 (#6): „seitliche Auswahl mit Seite und Vorlage" — Labels wie benannt.
    private let paperCoverSegment = UISegmentedControl(items: ["Papier", "Umschlag"])

    /// V210 (#8): Träger der seitlichen Auswahl (Papier/Umschlag) — der Slider-Pill
    /// rutscht zwischen beiden Hälften („Rutsch-Animation"). Zuvor waren Slider +
    /// Buttons nur DEKLARIERT (tot) und das System-Segment lag HINTER dem grauen Hero.

    // Edit-mode multi-selection state
    private var selectedEditCategoryIDs: Set<String> = []
    private var selectedEditItemsByCategory: [String: Set<String>] = [:]

    // Pending custom template import draft ("Vorlage importieren" screen)
    private var pendingImportDraft: PendingImportDraft?

    // Drag-and-drop state (categories & long-press paper reordering across categories)
    private var draggingCategoryIndex: Int?
    private var categoryDragGhostView: UIView?
    private var draggingPaperSource: (categoryID: String, itemID: String, card: TemplateCardButton)?
    private var draggingPaperGhostView: UIView?
    private var draggingPaperTouchOffset: CGPoint = .zero
    private var highlightedDropCategoryID: String?
    /// V108 (#8): Crisp vertical insertion bar + edge auto-scroll timer during Edit paper drag-and-drop.
    private let paperDropIndicatorView: UIView = {
        let v = UIView()
        v.backgroundColor = .systemBlue
        v.layer.cornerRadius = 1.5
        v.isUserInteractionEnabled = false
        v.isHidden = true
        return v
    }()
    private var paperDragAutoScrollLink: CADisplayLink?
    private var paperDragLastPanelY: CGFloat = 0

    // Modal Chrome
    private let backdropView = UIView()
    private let panel = UIView()

    // Fixed Header Bar (NEVER scrolls)
    private let headerBar = UIView()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let confirmButton = GlassCloseButton(frame: .zero)
    private let editDoneButton = GlassCloseButton(frame: .zero)
    private let deleteSelectedButton = UIButton(type: .system)
    private let importBackButton = GlassBackButton(frame: .zero)
    private let importConfirmButton = UIButton(type: .system)
    private let titleLabel = UILabel()
    private let headerDivider = UIView()

    // Single Vertical Scroll View below fixed header (Browse & Edit modes)
    private let bodyScrollView = ButtonScrollView()

    // Browse Mode — Upper Half: Gray Preview + Vertically Centered "Papier Einstellungen:"
    private let heroGraySection = UIView()
    private let heroTopCaptionLabel = UILabel()
    private let heroPreviewShadowWrap = UIView()
    private let heroPreviewImageView = UIImageView()
    private let heroBottomTypeLabel = UILabel()

    private let settingsCaptionLabel = UILabel()
    private let sizeRowButton = RoundedActionButton(title: "Größe", value: "A5", showsChevron: true)
    private let orientationRowButton = RoundedActionButton(title: "Ausrichtung", value: "Hochformat", showsChevron: true)
    private let colorRowButton = RoundedActionButton(title: "Papierfarbe", value: "Weiß", showsChevron: true)
    /// V221 (#8): Umschlag-Farbreihen („Farbe 1/2/3") — je nach Cover-Template 1–3 Zeilen,
    /// EXAKT im Stil von Größe/Ausrichtung (geteilte Properties s. `openSizeWindow`).
    private var coverColorRowButtons: [RoundedActionButton] = []
    private var coverColorRowDividers: [UIView] = []
    /// V221 (#8): welcher Farb-Slot gerade sein Fenster offen hat (Toggle).
    private var coverColorSlotOpen: Int? = nil
    /// V223 (#4): V222-6e zurückgenommen — die Template-Auswahlreihe bleibt beim
    /// Öffnen einer Option sichtbar („mach sie da wieder hin").
    private var settingsHidesTemplateStrip = false
    /// V221 (#8): Slot für den Apple-Farbwähler (Umschlag-Farbe 1/2/3).
    private var coverColorPickerSlot: Int? = nil
    private let settingsDivider1 = UIView()
    private let settingsDivider2 = UIView()
    private let settingsDivider3 = UIView()
    private let settingsDivider4 = UIView()
    private let settingsDivider5 = UIView()

    /// V109 (#7) / V110 (#6): `"Ohne Rand"` custom switch row (animates `0 <-> 46` vertically centered).
    private let borderlessRowView = UIView()
    private let borderlessLabel = UILabel()
    private let borderlessSwitch = PencilSwitch(frame: .zero)

    /// V110 (#6): `"Dicke der Linien"` dropdown-style option row (value + downward arrow)
    /// that smoothly expands/collapses `lineThicknessSliderContainer` directly below!
    private let lineThicknessRowButton = RoundedActionButton(title: "Dicke der Linien", value: "1,0", showsChevron: true)
    private let lineThicknessSliderContainer = UIView()
    private let lineThicknessSlider = UISlider(frame: .zero)
    private var isLineThicknessSliderExpanded = false
    private var showsBorderlessSetting = false
    private var showsLineThicknessSetting = false
    private var showsCustomSizeSetting = false
    private var showsNoSettingsState = false
    /// V224 (#2): letzte ausgelayoutete Umschlag-Zeilenstruktur — nur damit der
    /// Höhen-Animation-Trigger weg-/dazukommende Farbreihen erkennt.
    private var lastLaidOutCoverSlotCount: Int = -1
    private var lastLaidOutCoverNoSettings = false
    private var hasCompletedInitialHeroLayout = false

    /// V109 (#7): Shown in place of hidden paper settings when an imported/custom template is selected.
    private let noSettingsLabel = UILabel()

    private let customSizeContainer = UIView()
    private let customWidthLabel = UILabel()
    private let customWidthField = UITextField()
    private let customTimesLabel = UILabel()
    private let customHeightLabel = UILabel()
    private let customHeightField = UITextField()

    // Browse & Edit Mode — Lower Light Section ("Papier Vorlagen" + "Bearbeiten" + Categories)
    private let templatesLightSection = UIView()
    private let sectionTopDivider = UIView()
    private let templatesTitleLabel = UILabel()
    private let editModeButton = UIButton(type: .system)
    private let categoriesContainer = UIView()
    private var categoryEntries: [CategorySectionEntry] = []

    // Edit Mode Bottom Footer Controls (inside vertical scroll)
    private let editFooterContainer = UIView()
    private let createCategoryButton = RoundedActionButton(
        title: "Kategorie erstellen",
        icon: UIImage(systemName: "plus.circle.fill",
                      withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold))?
            .withTintColor(AppTheme.penSelection, renderingMode: .alwaysOriginal))
    private let editFooterDivider = UIView()
    private let resetAllButton = RoundedActionButton(title: "Kategorien und Vorlagen zurücksetzen")

    // In-Modal "Vorlage importieren" View (mode == .importPreview)
    private let importScrollView = ButtonScrollView()
    private let importPreviewShadowWrap = UIView()
    private let importPreviewImageView = UIImageView()
    private let importTitleContainer = UIView()
    private let importTitleCaption = UILabel()
    private let importTitleField = UITextField()
    private let importFormDivider = UIView()
    private let importSizeButton = RoundedActionButton(title: "Größe", value: "Originalgröße", showsChevron: true)
    private let importFormDivider2 = UIView()
    private let importOrientationButton = RoundedActionButton(title: "Ausrichtung", value: "Hochformat", showsChevron: true)
    private let importFormDivider3 = UIView()
    private let importDominantColorContainer = UIView()
    private let importDominantColorTitle = UILabel()
    private let importDominantColorDot = UIView()
    private let importDominantColorValue = UILabel()
    private let importCustomSizeContainer = UIView()
    private let importCustomWLabel = UILabel()
    private let importCustomWField = UITextField()
    private let importCustomTimesLabel = UILabel()
    private let importCustomHLabel = UILabel()
    private let importCustomHField = UITextField()

    init(initialTemplate: PageTemplateDescriptor) {
        self.customColorHex = initialTemplate.customColorHex ?? PageTemplateStore.shared.lastCustomPaperColorHex
        self.selectedBorderless = initialTemplate.borderless
        self.selectedLineWidthMultiplier = max(0.1, min(2.0, initialTemplate.lineWidthMultiplier))
        if initialTemplate.isImported {
            self.selectedSize = .custom
            self.customWidthMM = initialTemplate.effectiveWidthMM
            self.customHeightMM = initialTemplate.effectiveHeightMM
            self.selectedOrientation = initialTemplate.orientation
            self.selectedColor = .white
            if let existing = PageTemplateStore.shared.categories
                .flatMap(\.items)
                .first(where: { $0.customImageID == initialTemplate.importedImageID }) {
                self.selectedItem = existing
            } else {
                // V238 (#12): Importierte Sache ohne (existierenden) Vorlagen-
                // Eintrag — synthetische Auswahl, die in keiner Karte steckt:
                // Papier zeigt das Importierte, unten steht „Importiert",
                // in den Vorlagen ist nichts selektiert, einstellbar bleiben
                // nur Größe + Ausrichtung (Startwerte vom Blatt selbst).
                let orphanID = "orphan-imported-\(initialTemplate.importedImageID?.uuidString ?? "unknown")"
                self.selectedItem = TemplateLibraryItem(
                    id: orphanID,
                    title: initialTemplate.customTitle ?? "Importiert",
                    pattern: .importedImage,
                    customImageID: initialTemplate.importedImageID,
                    customWidthMM: initialTemplate.effectiveWidthMM,
                    customHeightMM: initialTemplate.effectiveHeightMM,
                    dominantColorHex: initialTemplate.customColorHex)
                self.orphanImportedItemID = orphanID
            }
        } else {
            self.selectedSize = initialTemplate.paperSize
            self.customWidthMM = initialTemplate.effectiveWidthMM
            self.customHeightMM = initialTemplate.effectiveHeightMM
            self.selectedOrientation = initialTemplate.orientation
            self.selectedColor = initialTemplate.paperColor
            self.selectedItem = .builtIn(initialTemplate.pattern == .importedImage ? .blank : initialTemplate.pattern)
        }
        super.init(frame: .zero)
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError("Use init(initialTemplate:)") }

    // MARK: - Public Import Hooks (called from NotebookView after Photo/File picker)

    /// Transitions the modal smoothly into the in-modal `"Vorlage importieren"` preview & editor screen!
    func beginImportPreview(image: UIImage,
                            suggestedTitle: String,
                            suggestedSizeMM: CGSize?,
                            categoryID: String) {
        let naturalMM: CGSize
        if let suggestedSizeMM, suggestedSizeMM.width >= 20, suggestedSizeMM.height >= 20 {
            naturalMM = suggestedSizeMM
        } else {
            let desc = PageTemplateDescriptor.importedImage(from: image)
            naturalMM = CGSize(width: desc.widthMillimeters, height: desc.heightMillimeters)
        }
        let domColor = PageTemplateRenderer.dominantColor(of: image)
        let domHex = PaperHexColor.hexString(from: domColor)
        let naturalOrient: PageOrientation = naturalMM.width > naturalMM.height ? .landscape : .portrait
        let cleanTitle = suggestedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        pendingImportDraft = PendingImportDraft(
            image: image,
            categoryID: categoryID,
            naturalSizeMM: naturalMM,
            dominantColor: domColor,
            dominantColorHex: domHex,
            title: cleanTitle.isEmpty ? "Eigene Vorlage" : cleanTitle,
            selectedSize: nil,
            orientation: naturalOrient,
            customWidthMM: Double(naturalMM.width),
            customHeightMM: Double(naturalMM.height))
        refreshImportPreviewUI()
        transitionMode(to: .importPreview, animated: true)
    }

    /// Legacy hook kept for compatibility if a template is added directly.
    func didImportCustomTemplate(_ item: TemplateLibraryItem) {
        selectedItem = item
        rebuildCategorySections()
        refreshHeroAndSettings()
        setNeedsLayout()
        layoutIfNeeded()
    }

    private var currentDescriptor: PageTemplateDescriptor {
        // V203 (#7): an applied "Umschlag" becomes a normal page template.
        if coverModeActive && mode == .browse, let cover = selectedCoverItem, !cover.isNoCover,
           let img = CoverTemplateRenderer.renderNotebookCoverImage(for: cover),
           img.size.width > 1, img.size.height > 1 {
            return .importedImage(from: img)
        }
        var desc = selectedItem.descriptor(
            size: selectedSize,
            orientation: selectedOrientation,
            paperColor: selectedColor,
            customWidthMM: customWidthMM,
            customHeightMM: customHeightMM,
            customColorHex: customColorHex,
            borderless: selectedBorderless,
            lineWidthMultiplier: selectedLineWidthMultiplier)
        // V238 (#12): Beim verwaisten Import steuern die Overlay-Werte
        // (Größe/Ausrichtung) das Ergebnis — die Item-Dims sind nur Startwerte.
        if isOrphanImported {
            desc.widthMillimeters = max(20, customWidthMM)
            desc.heightMillimeters = max(20, customHeightMM)
            desc.orientation = selectedOrientation
        }
        return desc
    }

    private var heroGrayColor: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(white: 0.145, alpha: 1)
                : UIColor(white: 0.945, alpha: 1)
        }
    }

    // MARK: - Setup UI

    private func setupUI() {
        backgroundColor = .clear

        // V110 (#5): Unified dimmed backdrop — tapping outside never dismisses or bounces centered modals.
        backdropView.backgroundColor = UIColor.black.withAlphaComponent(0.42)
        backdropView.isUserInteractionEnabled = true
        let outsideTap = UITapGestureRecognizer(target: self, action: #selector(backdropTappedBounce))
        backdropView.addGestureRecognizer(outsideTap)
        addSubview(backdropView)

        panel.backgroundColor = AppTheme.surface
        panel.layer.cornerRadius = 26
        panel.layer.borderWidth = 0.8
        panel.layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
        panel.layer.shadowColor = UIColor.black.cgColor
        panel.layer.shadowOpacity = 0.28
        panel.layer.shadowRadius = 30
        panel.layer.shadowOffset = CGSize(width: 0, height: 14)
        panel.clipsToBounds = true
        addSubview(panel)

        settingsSheetBackdrop.backgroundColor = UIColor.black.withAlphaComponent(0.42)
        settingsSheetBackdrop.alpha = 0
        settingsSheetBackdrop.isHidden = true
        let sheetBackdropTap = UITapGestureRecognizer(target: self, action: #selector(settingsSheetBackdropTapped))
        settingsSheetBackdrop.addGestureRecognizer(sheetBackdropTap)
        addSubview(settingsSheetBackdrop)

        // V163: Standard app-window outside tap — dismisses any open settings
        // window when tapping elsewhere, while excluding the opener buttons so
        // re-tapping an active opener cleanly toggles it closed.
        let bubbleOutsideTap = UITapGestureRecognizer(
            target: self, action: #selector(settingsBubbleOutsideTapped))
        bubbleOutsideTap.cancelsTouchesInView = false
        bubbleOutsideTap.delaysTouchesBegan = false
        bubbleOutsideTap.delegate = self
        addGestureRecognizer(bubbleOutsideTap)

        // --- Fixed Header Bar ---
        headerBar.backgroundColor = AppTheme.surface
        panel.addSubview(headerBar)

        // Browse top-left: Liquid Glass X with smaller icon
        closeButton.setSymbol(name: "xmark", pointSize: 13.5, weight: .semibold)
        closeButton.accessibilityLabel = "Schließen"
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        headerBar.addSubview(closeButton)

        // V109 (#7): Green-background Liquid Glass Checkmark!
        confirmButton.setSymbol(name: "checkmark", pointSize: 13.5, weight: .bold)
        confirmButton.applyTintedGlass(background: AppTheme.penSelection, foreground: .white)
        confirmButton.accessibilityLabel = "Vorlage anwenden"
        confirmButton.addTarget(self, action: #selector(confirmTapped), for: .touchUpInside)
        headerBar.addSubview(confirmButton)

        // Edit mode top-left: Green Liquid Glass Checkmark moves to top-left!
        editDoneButton.setSymbol(name: "checkmark", pointSize: 13.5, weight: .bold)
        editDoneButton.applyTintedGlass(background: AppTheme.penSelection, foreground: .white)
        editDoneButton.accessibilityLabel = "Bearbeitung beenden"
        editDoneButton.isHidden = true
        editDoneButton.addTarget(self, action: #selector(exitEditModeTapped), for: .touchUpInside)
        headerBar.addSubview(editDoneButton)

        // Edit mode top-right: Wider darkened "Löschen" button
        deleteSelectedButton.isHidden = true
        deleteSelectedButton.addTarget(self, action: #selector(deleteSelectedTapped), for: .touchUpInside)
        headerBar.addSubview(deleteSelectedButton)

        // Import preview top-left: Liquid Glass Back button
        importBackButton.setSymbol(name: "chevron.left", pointSize: 14.5, weight: .semibold)
        importBackButton.isHidden = true
        importBackButton.addTarget(self, action: #selector(importBackTapped), for: .touchUpInside)
        headerBar.addSubview(importBackButton)

        // Import preview top-right: Green Liquid Glass "Importieren" button
        configureHeaderPillButton(importConfirmButton, title: "Importieren",
                                  bg: AppTheme.penSelection, fg: .white, prominent: true)
        importConfirmButton.isHidden = true
        importConfirmButton.addTarget(self, action: #selector(importConfirmTapped), for: .touchUpInside)
        headerBar.addSubview(importConfirmButton)

        titleLabel.text = "Mehr Vorlagen"
        titleLabel.font = AppTheme.futuraDemi(18)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        headerBar.addSubview(titleLabel)

        headerDivider.backgroundColor = AppTheme.border
        panel.addSubview(headerDivider)

        // --- Single Vertical Scroll View (Browse & Edit) ---
        bodyScrollView.showsVerticalScrollIndicator = true
        bodyScrollView.alwaysBounceVertical = true
        bodyScrollView.delaysContentTouches = false
        bodyScrollView.canCancelContentTouches = true
        bodyScrollView.keyboardDismissMode = .onDrag
        bodyScrollView.delegate = self
        panel.addSubview(bodyScrollView)

        // --- Upper Gray Section (Browse mode only) ---
        heroGraySection.backgroundColor = heroGrayColor
        // V205 (#7h): APPLE-seitiges UISegmentedControl statt selbstgebauter Pille —
        // sitzt IM Frame, „darunter" (zwischen Hero und Vorlagen), nicht oben als Extra.
        // V210 (#8): seitliche Auswahl als eigener Sliding-Pill (System-Segment bleibt
        // als State-Halter erhalten, ist aber unsichtbar).
        // V211 (#7): „bei der seitlichen Auswahl … soll es wie alle anderen seitlichen
        // Auswahlen der App sein — die sind Apple auswahlen" — der Sliding-Pill (V208/V210)
        // ist WEG; sichtbar ist das Apple-UISegmentedControl.
        paperCoverSegment.selectedSegmentIndex = 0
        paperCoverSegment.isHidden = false
        paperCoverSegment.addTarget(self, action: #selector(segmentChanged),
                                    for: .valueChanged)
        updateSegmentChrome()
        // V207 (#6f): Segment als FESTES Element auf bodyScrollView — es darf beim
        // Seiten-Wechsel NICHT mitschieben/verrutschen („das Segment nicht mehr verrutschen").
        bodyScrollView.addSubview(paperCoverSegment)
        bodyScrollView.addSubview(heroGraySection)

        heroTopCaptionLabel.text = "Papier"
        heroTopCaptionLabel.font = AppTheme.futuraMedium(12.5)
        heroTopCaptionLabel.textColor = AppTheme.muted
        heroTopCaptionLabel.textAlignment = .center
        heroGraySection.addSubview(heroTopCaptionLabel)

        heroPreviewShadowWrap.backgroundColor = .clear
        heroPreviewShadowWrap.layer.shadowColor = UIColor.black.cgColor
        heroPreviewShadowWrap.layer.shadowOpacity = 0.16
        heroPreviewShadowWrap.layer.shadowRadius = 11
        heroPreviewShadowWrap.layer.shadowOffset = CGSize(width: 0, height: 4)
        heroGraySection.addSubview(heroPreviewShadowWrap)

        heroPreviewImageView.contentMode = .scaleAspectFit
        heroPreviewImageView.layer.cornerRadius = 8
        heroPreviewImageView.clipsToBounds = true
        heroPreviewImageView.layer.borderWidth = 0.6
        heroPreviewImageView.layer.borderColor = UIColor.black.withAlphaComponent(0.10).cgColor
        heroPreviewShadowWrap.addSubview(heroPreviewImageView)

        heroBottomTypeLabel.font = AppTheme.futuraMedium(12.5)
        heroBottomTypeLabel.textColor = AppTheme.muted
        heroBottomTypeLabel.textAlignment = .center
        heroGraySection.addSubview(heroBottomTypeLabel)

        settingsCaptionLabel.text = "Papier Einstellungen:"
        settingsCaptionLabel.font = AppTheme.futuraMedium(12.5)
        settingsCaptionLabel.textColor = AppTheme.muted
        heroGraySection.addSubview(settingsCaptionLabel)

        // PenPalette-style grouped settings buttons with gray downward arrows!
        configureSettingsDropdownRow(sizeRowButton, position: .top)
        configureSettingsDropdownRow(orientationRowButton, position: .middle)
        configureSettingsDropdownRow(colorRowButton, position: .bottom)
        // V116 (#8): Größe & Ausrichtung open their own small windows (grid / two choices)
        // instead of long system menus; Papierfarbe keeps its menu but shows the selected
        // colour as a circle before the label.
        sizeRowButton.showsMenuAsPrimaryAction = false
        sizeRowButton.addTarget(self, action: #selector(openSizeWindow), for: .touchUpInside)
        orientationRowButton.showsMenuAsPrimaryAction = false
        orientationRowButton.addTarget(self, action: #selector(openOrientationWindow), for: .touchUpInside)
        colorRowButton.showsMenuAsPrimaryAction = false
        colorRowButton.addTarget(self, action: #selector(openColorWindow), for: .touchUpInside)
        for row in [sizeRowButton, orientationRowButton, colorRowButton] {
            row.usesFullPillCorners = false
            row.customCornerRadius = 23
            row.clipsToBounds = true
            heroGraySection.addSubview(row)
        }
        // V221 (#8): Umschlag-Farbreihen („Farbe 1/2/3") — Größe/Ausrichtung-Design.
        for i in 0..<3 {
            let row = RoundedActionButton(title: "Farbe \(i + 1)", value: nil, showsChevron: true)
            row.showsMenuAsPrimaryAction = false
            row.usesFullPillCorners = false
            row.customCornerRadius = 23
            row.clipsToBounds = true
            // V222 (#6a): „Farb-Optionen designen wie Größe/Ausrichtung + rechts ein
            // grauer Pfeil-nach-unten wie bei den anderen Optionen" — EXAKT dieselbe
            // Gruppen-Optik wie `configureSettingsDropdownRow`.
            row.animatePressScale = true
            row.restingColor = AppTheme.surface
            row.hoverSurfaceColor = AppTheme.pressed.withAlphaComponent(0.68)
            row.pressedSurfaceColor = AppTheme.pressed
            row.showsArrow = true
            row.arrowDirection = .down
            row.arrowTintColor = AppTheme.muted
            row.swatchBeforeValue = true
            row.swatchOnlyValue = true
            row.tag = 3100 + i
            row.addTarget(self, action: #selector(coverColorRowTapped(_:)), for: .touchUpInside)
            row.isHidden = true
            heroGraySection.addSubview(row)
            coverColorRowButtons.append(row)
            let div = UIView()
            div.backgroundColor = AppTheme.border
            div.isHidden = true
            heroGraySection.addSubview(div)
            coverColorRowDividers.append(div)
        }

        // V109 (#7) / V110 (#6): `"Ohne Rand"` custom switch row (clips cleanly for 0 <-> 46 height animation)
        borderlessRowView.backgroundColor = AppTheme.surface
        borderlessRowView.layer.cornerRadius = 23
        borderlessRowView.layer.maskedCorners = []
        borderlessRowView.clipsToBounds = true
        heroGraySection.addSubview(borderlessRowView)

        // V116 (#8): Inverted meaning — the switch now says "Mit Rand" and is OFF by
        // default, so every compatible template starts borderless.
        borderlessLabel.text = "Mit Rand"
        borderlessLabel.font = AppTheme.futuraMedium(14.5)
        borderlessLabel.textColor = AppTheme.ink
        borderlessRowView.addSubview(borderlessLabel)

        borderlessSwitch.isOn = borderlessSwitchState
        borderlessSwitch.addTarget(self, action: #selector(borderlessSwitchChanged), for: .valueChanged)
        borderlessRowView.addSubview(borderlessSwitch)

        // V110 (#6): `"Dicke der Linien"` styled identically to Größe/Ausrichtung/Papierfarbe
        // (right-aligned value + downward chevron); tapping reveals the inline slider directly below!
        configureSettingsDropdownRow(lineThicknessRowButton, position: .bottom)
        lineThicknessRowButton.usesFullPillCorners = false
        lineThicknessRowButton.customCornerRadius = 23
        lineThicknessRowButton.clipsToBounds = true
        lineThicknessRowButton.showsMenuAsPrimaryAction = false
        lineThicknessRowButton.addTarget(self, action: #selector(openThicknessWindow), for: .touchUpInside)
        heroGraySection.addSubview(lineThicknessRowButton)

        lineThicknessSliderContainer.backgroundColor = AppTheme.surface
        lineThicknessSliderContainer.layer.cornerRadius = 23
        lineThicknessSliderContainer.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        lineThicknessSliderContainer.clipsToBounds = true
        heroGraySection.addSubview(lineThicknessSliderContainer)

        lineThicknessSlider.minimumValue = 0.1
        lineThicknessSlider.maximumValue = 2.0
        lineThicknessSlider.value = Float(selectedLineWidthMultiplier)
        lineThicknessSlider.minimumTrackTintColor = AppTheme.penSelection
        lineThicknessSlider.addTarget(self, action: #selector(lineThicknessChanged), for: .valueChanged)
        lineThicknessSliderContainer.addSubview(lineThicknessSlider)

        // V110 (#6): Add ALL five 1pt row dividers STRICTLY ABOVE the white row surfaces
        // so `"Ohne Rand"`, `"Dicke der Linien"`, and the expanded slider ALWAYS display crisp dividers!
        for div in [settingsDivider1, settingsDivider2, settingsDivider3, settingsDivider4, settingsDivider5] {
            div.backgroundColor = AppTheme.border
            div.isUserInteractionEnabled = false
            heroGraySection.addSubview(div)
        }

        // V109 (#7): Shown when an imported/custom template is selected (replaces hidden settings).
        noSettingsLabel.text = "Keine Einstellungen verfügbar."
        noSettingsLabel.font = AppTheme.futuraMedium(13.5)
        noSettingsLabel.textColor = AppTheme.muted
        noSettingsLabel.textAlignment = .center
        noSettingsLabel.alpha = 0
        noSettingsLabel.isUserInteractionEnabled = false
        heroGraySection.addSubview(noSettingsLabel)

        // V164: Custom size inputs live exclusively inside `TemplateSizeWindow`; hide
        // the legacy inline box beneath Papier Einstellungen.
        customSizeContainer.isHidden = true

        // --- Lower Light Section ("Papier Vorlagen" + "Bearbeiten" + Categories) ---
        templatesLightSection.backgroundColor = AppTheme.surface
        bodyScrollView.addSubview(templatesLightSection)

        sectionTopDivider.backgroundColor = AppTheme.border.withAlphaComponent(0.75)
        templatesLightSection.addSubview(sectionTopDivider)

        templatesTitleLabel.text = "Papier Vorlagen"
        templatesTitleLabel.font = AppTheme.futuraDemi(22)
        templatesTitleLabel.textColor = AppTheme.ink
        templatesLightSection.addSubview(templatesTitleLabel)

        editModeButton.setTitle("Bearbeiten", for: .normal)
        editModeButton.titleLabel?.font = AppTheme.futuraDemi(16)
        editModeButton.setTitleColor(.systemBlue, for: .normal)
        editModeButton.setTitleColor(UIColor.systemBlue.withAlphaComponent(0.55), for: .highlighted)
        editModeButton.contentHorizontalAlignment = .right
        editModeButton.addTarget(self, action: #selector(enterEditModeTapped), for: .touchUpInside)
        templatesLightSection.addSubview(editModeButton)

        templatesLightSection.addSubview(categoriesContainer)

        // --- Edit Mode Bottom Footer Controls ---
        editFooterContainer.backgroundColor = .clear
        editFooterContainer.isHidden = true
        templatesLightSection.addSubview(editFooterContainer)

        createCategoryButton.usesFullPillCorners = true
        createCategoryButton.animatePressScale = true
        createCategoryButton.restingColor = AppTheme.modeRest
        createCategoryButton.hoverSurfaceColor = AppTheme.pressed.withAlphaComponent(0.75)
        createCategoryButton.pressedSurfaceColor = AppTheme.pressed
        createCategoryButton.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        createCategoryButton.addTarget(self, action: #selector(createCategoryTapped), for: .touchUpInside)
        editFooterContainer.addSubview(createCategoryButton)

        editFooterDivider.backgroundColor = AppTheme.border
        editFooterDivider.isUserInteractionEnabled = false
        editFooterContainer.addSubview(editFooterDivider)

        resetAllButton.setLabel("Kategorien und Vorlagen zurücksetzen", destructive: true)
        resetAllButton.usesFullPillCorners = true
        resetAllButton.animatePressScale = true
        resetAllButton.restingColor = AppTheme.modeRest
        resetAllButton.hoverSurfaceColor = AppTheme.pressed.withAlphaComponent(0.75)
        resetAllButton.pressedSurfaceColor = AppTheme.pressed
        resetAllButton.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        resetAllButton.addTarget(self, action: #selector(resetAllTapped), for: .touchUpInside)
        editFooterContainer.addSubview(resetAllButton)

        // --- In-Modal "Vorlage importieren" Screen ---
        importScrollView.backgroundColor = AppTheme.surface
        importScrollView.showsVerticalScrollIndicator = true
        importScrollView.alwaysBounceVertical = true
        importScrollView.delaysContentTouches = false
        importScrollView.canCancelContentTouches = true
        importScrollView.keyboardDismissMode = .onDrag
        importScrollView.isHidden = true
        panel.addSubview(importScrollView)

        importPreviewShadowWrap.backgroundColor = .clear
        importPreviewShadowWrap.layer.shadowColor = UIColor.black.cgColor
        importPreviewShadowWrap.layer.shadowOpacity = 0.18
        importPreviewShadowWrap.layer.shadowRadius = 14
        importPreviewShadowWrap.layer.shadowOffset = CGSize(width: 0, height: 5)
        importScrollView.addSubview(importPreviewShadowWrap)

        importPreviewImageView.contentMode = .scaleAspectFit
        importPreviewImageView.layer.cornerRadius = 10
        importPreviewImageView.clipsToBounds = true
        importPreviewImageView.layer.borderWidth = 0.6
        importPreviewImageView.layer.borderColor = UIColor.black.withAlphaComponent(0.10).cgColor
        importPreviewShadowWrap.addSubview(importPreviewImageView)

        importTitleContainer.backgroundColor = AppTheme.modeRest
        importTitleContainer.layer.cornerRadius = 25
        importTitleContainer.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        importScrollView.addSubview(importTitleContainer)

        importTitleCaption.text = "Titel"
        importTitleCaption.font = AppTheme.futuraMedium(14.5)
        importTitleCaption.textColor = AppTheme.ink
        importTitleContainer.addSubview(importTitleCaption)

        importTitleField.font = AppTheme.futuraDemi(14.5)
        importTitleField.textColor = AppTheme.ink
        importTitleField.placeholder = "Name der Vorlage"
        importTitleField.textAlignment = .right
        importTitleField.returnKeyType = .done
        importTitleField.clearButtonMode = .whileEditing
        importTitleField.delegate = self
        importTitleField.addTarget(self, action: #selector(importTitleEdited), for: .editingChanged)
        importTitleContainer.addSubview(importTitleField)

        importFormDivider.backgroundColor = AppTheme.border
        importFormDivider.isUserInteractionEnabled = false
        importScrollView.addSubview(importFormDivider)

        configureSettingsDropdownRow(importSizeButton, position: .middle)
        importSizeButton.restingColor = AppTheme.modeRest
        importScrollView.addSubview(importSizeButton)

        importFormDivider2.backgroundColor = AppTheme.border
        importFormDivider2.isUserInteractionEnabled = false
        importScrollView.addSubview(importFormDivider2)

        configureSettingsDropdownRow(importOrientationButton, position: .middle)
        importOrientationButton.restingColor = AppTheme.modeRest
        importScrollView.addSubview(importOrientationButton)

        importFormDivider3.backgroundColor = AppTheme.border
        importFormDivider3.isUserInteractionEnabled = false
        importScrollView.addSubview(importFormDivider3)

        // V109 (#7): Dimmed, non-editable dominant color extracted from imported image.
        importDominantColorContainer.backgroundColor = AppTheme.modeRest
        importDominantColorContainer.layer.cornerRadius = 25
        importDominantColorContainer.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        importDominantColorContainer.isUserInteractionEnabled = false
        importDominantColorContainer.alpha = 0.56
        importScrollView.addSubview(importDominantColorContainer)

        importDominantColorTitle.text = "Papierfarbe"
        importDominantColorTitle.font = AppTheme.futuraMedium(14.5)
        importDominantColorTitle.textColor = AppTheme.ink
        importDominantColorContainer.addSubview(importDominantColorTitle)

        importDominantColorDot.layer.cornerRadius = 9
        importDominantColorDot.layer.borderWidth = 1.0
        importDominantColorDot.layer.borderColor = UIColor.black.withAlphaComponent(0.18).cgColor
        importDominantColorContainer.addSubview(importDominantColorDot)

        importDominantColorValue.font = AppTheme.futuraMedium(13.5)
        importDominantColorValue.textColor = AppTheme.muted
        importDominantColorValue.textAlignment = .right
        importDominantColorContainer.addSubview(importDominantColorValue)

        importCustomSizeContainer.backgroundColor = AppTheme.modeRest
        importCustomSizeContainer.layer.cornerRadius = 16
        importCustomSizeContainer.isHidden = true
        importScrollView.addSubview(importCustomSizeContainer)

        importCustomWLabel.text = "B (cm)"
        importCustomWLabel.font = AppTheme.futuraMedium(12)
        importCustomWLabel.textColor = AppTheme.muted
        importCustomSizeContainer.addSubview(importCustomWLabel)
        configureCmTextField(importCustomWField, targetAction: #selector(importCustomDimEdited))
        importCustomSizeContainer.addSubview(importCustomWField)

        importCustomTimesLabel.text = "×"
        importCustomTimesLabel.font = AppTheme.futuraDemi(14)
        importCustomTimesLabel.textColor = AppTheme.muted
        importCustomTimesLabel.textAlignment = .center
        importCustomSizeContainer.addSubview(importCustomTimesLabel)

        importCustomHLabel.text = "H (cm)"
        importCustomHLabel.font = AppTheme.futuraMedium(12)
        importCustomHLabel.textColor = AppTheme.muted
        importCustomSizeContainer.addSubview(importCustomHLabel)
        configureCmTextField(importCustomHField, targetAction: #selector(importCustomDimEdited))
        importCustomSizeContainer.addSubview(importCustomHField)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.panel.layer.borderColor = AppTheme.border.resolvedColor(with: self.traitCollection).cgColor
            self.customSizeContainer.layer.borderColor = AppTheme.border.resolvedColor(with: self.traitCollection).cgColor
            self.updateDeleteButtonAppearance()
        }

        updateDeleteButtonAppearance()
        rebuildCategorySections()
        refreshHeroAndSettings()

        // V108 (#8): Keep custom-size and import-title text fields visible above the iPad keyboard.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleKeyboardFrameChange(_:)),
            name: UIResponder.keyboardWillChangeFrameNotification,
            object: nil)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleKeyboardWillHide(_:)),
            name: UIResponder.keyboardWillHideNotification,
            object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        paperDragAutoScrollLink?.invalidate()
        paperDragAutoScrollLink = nil
    }

    @objc private func handleKeyboardFrameChange(_ note: Notification) {
        guard let endFrame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let localEnd = convert(endFrame, from: nil)
        let overlap = max(0, panel.frame.maxY - localEnd.minY)
        let bottomInset = overlap > 0 ? (overlap + 16) : 0
        bodyScrollView.contentInset.bottom = bottomInset
        bodyScrollView.verticalScrollIndicatorInsets.bottom = bottomInset
        importScrollView.contentInset.bottom = bottomInset
        importScrollView.verticalScrollIndicatorInsets.bottom = bottomInset
        if overlap > 0 {
            let activeScroll = importScrollView.isHidden ? bodyScrollView : importScrollView
            if let responder = findFirstResponder(in: activeScroll) {
                let rect = responder.convert(responder.bounds, to: activeScroll).insetBy(dx: 0, dy: -20)
                activeScroll.scrollRectToVisible(rect, animated: true)
            }
        }
    }

    @objc private func handleKeyboardWillHide(_ note: Notification) {
        bodyScrollView.contentInset.bottom = 0
        bodyScrollView.verticalScrollIndicatorInsets.bottom = 0
        importScrollView.contentInset.bottom = 0
        importScrollView.verticalScrollIndicatorInsets.bottom = 0
    }

    private func findFirstResponder(in view: UIView) -> UIView? {
        if view.isFirstResponder { return view }
        for sub in view.subviews {
            if let found = findFirstResponder(in: sub) { return found }
        }
        return nil
    }

    private enum GroupedRowPosition { case top, middle, bottom, single }

    private func configureSettingsDropdownRow(_ row: RoundedActionButton, position: GroupedRowPosition) {
        row.usesFullPillCorners = true
        row.animatePressScale = true
        row.restingColor = AppTheme.surface
        row.hoverSurfaceColor = AppTheme.pressed.withAlphaComponent(0.68)
        row.pressedSurfaceColor = AppTheme.pressed
        row.showsArrow = true
        row.arrowDirection = .down
        row.arrowTintColor = AppTheme.muted
        row.showsMenuAsPrimaryAction = true
        switch position {
        case .top:
            row.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        case .middle:
            row.layer.maskedCorners = []
        case .bottom:
            row.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        case .single:
            row.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner,
                                       .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        }
    }

    private func configureHeaderPillButton(_ btn: UIButton,
                                           title: String,
                                           bg: UIColor,
                                           fg: UIColor,
                                           prominent: Bool) {
        #if compiler(>=6.0)
        if #available(iOS 26.0, *) {
            var glass = prominent ? UIButton.Configuration.prominentGlass() : UIButton.Configuration.glass()
            glass.title = title
            glass.cornerStyle = .capsule
            glass.baseBackgroundColor = bg
            glass.baseForegroundColor = fg
            glass.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 16, bottom: 7, trailing: 16)
            glass.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = AppTheme.futuraDemi(14.5)
                return out
            }
            btn.configuration = glass
            btn.isPointerInteractionEnabled = true
            return
        }
        #endif
        var filled = UIButton.Configuration.filled()
        filled.title = title
        filled.cornerStyle = .capsule
        filled.baseBackgroundColor = bg
        filled.baseForegroundColor = fg
        filled.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 16, bottom: 7, trailing: 16)
        filled.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = AppTheme.futuraDemi(14.5)
            return out
        }
        btn.configuration = filled
        btn.isPointerInteractionEnabled = true
    }

    private func configureCmTextField(_ field: UITextField, targetAction: Selector) {
        field.font = AppTheme.futuraDemi(13.5)
        field.textColor = AppTheme.ink
        field.backgroundColor = AppTheme.modeRest
        field.layer.cornerRadius = 8
        field.layer.borderWidth = 0.8
        field.layer.borderColor = AppTheme.border.cgColor
        field.textAlignment = .center
        field.keyboardType = .decimalPad
        field.returnKeyType = .done
        field.delegate = self
        field.addTarget(self, action: targetAction, for: .editingChanged)
    }

    // MARK: - Dropdown Menus for "Papier Einstellungen:"

    private static func colorSwatchImage(for color: UIColor) -> UIImage {
        let size = CGSize(width: 18, height: 18)
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = UIScreen.main.scale
        fmt.opaque = false
        return UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
            let rect = CGRect(origin: .zero, size: size).insetBy(dx: 1.2, dy: 1.2)
            ctx.cgContext.setFillColor(color.cgColor)
            ctx.cgContext.fillEllipse(in: rect)
            ctx.cgContext.setStrokeColor(UIColor.label.withAlphaComponent(0.28).cgColor)
            ctx.cgContext.setLineWidth(1.0)
            ctx.cgContext.strokeEllipse(in: rect)
        }.withRenderingMode(.alwaysOriginal)
    }

    private func buildColorMenu() -> UIMenu {
        var actions: [UIAction] = PagePaperColor.presetSwatches.map { preset in
            UIAction(
                title: preset.title,
                image: Self.colorSwatchImage(for: preset.backgroundColor),
                state: selectedColor == preset ? .on : .off
            ) { [weak self] _ in
                guard let self else { return }
                self.selectedColor = preset
                self.refreshHeroAndSettings()
                self.refreshAllCategoryPreviews()
            }
        }
        let customImg: UIImage? = selectedColor == .custom
            ? Self.colorSwatchImage(for: PaperHexColor.color(fromHex: customColorHex) ?? .white)
            : UIImage(systemName: "paintpalette")
        actions.append(UIAction(
            title: "Eigene Farbe wählen…",
            image: customImg,
            state: selectedColor == .custom ? .on : .off
        ) { [weak self] _ in
            self?.presentCustomColorPicker()
        })
        return UIMenu(title: "Papierfarbe", children: actions)
    }

    private func buildImportSizeMenu() -> UIMenu {
        guard let draft = pendingImportDraft else { return UIMenu(children: []) }
        var actions: [UIAction] = []
        let origLo = Double(min(draft.naturalSizeMM.width, draft.naturalSizeMM.height))
        let origHi = Double(max(draft.naturalSizeMM.width, draft.naturalSizeMM.height))
        let origW = draft.orientation == .landscape ? origHi : origLo
        let origH = draft.orientation == .landscape ? origLo : origHi
        actions.append(UIAction(
            title: "Originalgröße",
            subtitle: PageTemplateDescriptor.formatCentimeters(widthMM: origW, heightMM: origH),
            state: draft.selectedSize == nil ? .on : .off
        ) { [weak self] _ in
            guard let self else { return }
            self.pendingImportDraft?.selectedSize = nil
            self.refreshImportPreviewUI()
            self.setNeedsLayout()
            self.layoutIfNeeded()
        })
        for preset in PagePaperSize.standardPresets {
            let dims = preset.dimensions(for: draft.orientation)
            actions.append(UIAction(
                title: preset.title,
                subtitle: PageTemplateDescriptor.formatCentimeters(widthMM: dims.width, heightMM: dims.height),
                state: draft.selectedSize == preset ? .on : .off
            ) { [weak self] _ in
                guard let self else { return }
                self.pendingImportDraft?.selectedSize = preset
                self.pendingImportDraft?.customWidthMM = dims.width
                self.pendingImportDraft?.customHeightMM = dims.height
                self.refreshImportPreviewUI()
                self.setNeedsLayout()
                self.layoutIfNeeded()
            })
        }
        actions.append(UIAction(
            title: PagePaperSize.custom.title,
            state: draft.selectedSize == .custom ? .on : .off
        ) { [weak self] _ in
            guard let self else { return }
            self.pendingImportDraft?.selectedSize = .custom
            self.refreshImportPreviewUI()
            self.setNeedsLayout()
            self.layoutIfNeeded()
        })
        return UIMenu(title: "Größe", children: actions)
    }

    private func buildImportOrientationMenu() -> UIMenu {
        guard let draft = pendingImportDraft else { return UIMenu(children: []) }
        let actions = PageOrientation.allCases.map { orient in
            UIAction(title: orient.title, state: draft.orientation == orient ? .on : .off) { [weak self] _ in
                guard let self, var d = self.pendingImportDraft else { return }
                d.orientation = orient
                if let preset = d.selectedSize, preset != .custom {
                    let dims = preset.dimensions(for: orient)
                    d.customWidthMM = dims.width
                    d.customHeightMM = dims.height
                } else {
                    let lo = min(d.customWidthMM, d.customHeightMM)
                    let hi = max(d.customWidthMM, d.customHeightMM)
                    d.customWidthMM = orient == .landscape ? hi : lo
                    d.customHeightMM = orient == .landscape ? lo : hi
                }
                self.pendingImportDraft = d
                self.refreshImportPreviewUI()
                self.setNeedsLayout()
                self.layoutIfNeeded()
            }
        }
        return UIMenu(title: "Ausrichtung", children: actions)
    }

    /// V116 (#8): `selectedBorderless` stores "no margin"; the "Mit Rand" switch is its inverse.
    private var borderlessSwitchState: Bool { !selectedBorderless }

    // MARK: - V116 (#8): Nested Größe / Ausrichtung / Dicke windows

    private var activeSettingsWindow: TemplateSettingsWindow?
    private weak var activeSettingsSource: UIView?
    private let settingsSheetBackdrop = UIView()
    private var settingsBubble: AccessoryBubble?

    private var usesBottomSheetSettings: Bool {
        bounds.width < 520 || bounds.height < 520
    }

    private func settingsBottomSheetFrame(preferredSize: CGSize) -> CGRect {
        let naturalW = max(260, preferredSize.width + 16)
        let sheetW = min(bounds.width, naturalW)
        let sheetX = floor((bounds.width - sheetW) * 0.5)
        let topClearance = max(safeAreaInsets.top + 16, 44)
        let maxSheetH = max(180, bounds.height - topClearance)
        let bottomSafe = max(safeAreaInsets.bottom, 8)
        let desiredH = preferredSize.height + 24 + bottomSafe
        let sheetH = min(maxSheetH, desiredH)
        return CGRect(x: sheetX, y: max(topClearance, bounds.height - sheetH),
                      width: sheetW, height: sheetH)
    }

    /// V163: Replicates the app's standard `showPenPanel` / `AccessoryBubble` architecture:
    /// arrow popover anchored to the tapped row at normal sizes, modal dimmed bottom sheet
    /// sliding up from the bottom at compact app sizes, Liquid Glass close button, and
    /// reliable outside-tap / scroll-to-dismiss + button re-tap toggle.
    private func presentSettingsWindow(from source: UIView,
                                       makeWindow: @escaping (Bool) -> TemplateSettingsWindow) {
        dismissSettingsWindow(animated: false)
        guard bounds.width > 40, bounds.height > 40 else { return }
        let window = makeWindow(true)
        activeSettingsWindow = window
        activeSettingsSource = source
        // V223 (#4): V222-6e ZURÜCKGENOMMEN — „klickt man eine Option an, dann sind
        // unten die Papiervorlagen/Umschlagvorlagen weg … mach sie da wieder hin" —
        // die Auswahlreihe bleibt beim Öffnen einer Option sichtbar.
        window.onClose = { [weak self] in
            self?.dismissSettingsWindow(animated: true)
        }
        window.onContentSizeChange = { [weak self] in
            self?.layoutSettingsBubble(animated: true)
        }

        let bubble = AccessoryBubble(frame: .zero)
        bubble.clipsContentToBody = true
        bubble.isHidden = false
        bubble.isUserInteractionEnabled = true
        bubble.alpha = 0
        bubble.contentView.contentInsetAdjustmentBehavior = .never
        bubble.contentView.contentOffset = .zero
        bubble.contentView.addSubview(window)
        bubble.onSheetDismiss = { [weak self] in
            self?.dismissSettingsWindow(animated: true)
        }
        bubble.onSheetDragProgress = { [weak self] progress in
            self?.settingsSheetBackdrop.alpha = max(0, min(1, 1 - progress))
        }
        addSubview(bubble)
        settingsBubble = bubble
        layoutSettingsBubble(animated: false)

        if bubble.isBottomSheet {
            settingsSheetBackdrop.frame = bounds
            settingsSheetBackdrop.isHidden = false
            settingsSheetBackdrop.isUserInteractionEnabled = true
            bringSubviewToFront(settingsSheetBackdrop)
            bringSubviewToFront(bubble)
            settingsSheetBackdrop.alpha = 0
            bubble.alpha = 1
            bubble.transform = CGAffineTransform(translationX: 0, y: bubble.frame.height + 24)
            UIView.animate(withDuration: 0.34, delay: 0,
                           usingSpringWithDamping: 0.88, initialSpringVelocity: 0.14,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.settingsSheetBackdrop.alpha = 1
                bubble.transform = .identity
            }
        } else {
            settingsSheetBackdrop.isHidden = true
            settingsSheetBackdrop.alpha = 0
            settingsSheetBackdrop.isUserInteractionEnabled = false
            bringSubviewToFront(bubble)
            bubble.pinAnimationToPointer()
            bubble.transform = CGAffineTransform(scaleX: 0.82, y: 0.82)
            UIView.animate(withDuration: 0.28, delay: 0,
                           usingSpringWithDamping: 0.79, initialSpringVelocity: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                bubble.alpha = 1
                bubble.transform = .identity
            }
        }
    }

    private func layoutSettingsBubble(animated: Bool) {
        guard let bubble = settingsBubble, let window = activeSettingsWindow,
              let source = activeSettingsSource,
              bounds.width > 40, bounds.height > 40 else { return }
        if bubble.isInteractivelyDraggingSheet { return }
        let isSheet = usesBottomSheetSettings
        let wasSheet = bubble.isBottomSheet
        bubble.isBottomSheet = isSheet
        let prefSize = window.preferredWindowSize

        if isSheet {
            let target = settingsBottomSheetFrame(preferredSize: prefSize)
            let bodyH = max(1, target.height - 18)
            let innerW = max(1, target.width - 8)
            let panelW = min(prefSize.width, innerW)
            let panelX = floor((target.width - panelW) * 0.5)
            let panelHeight = prefSize.height
            let panelFrame = CGRect(x: panelX, y: 0, width: panelW, height: panelHeight)
            let allowScroll = panelHeight > bodyH + 1
            let contentSize = CGSize(width: target.width, height: max(bodyH, panelHeight))
            if !wasSheet {
                settingsSheetBackdrop.frame = bounds
                settingsSheetBackdrop.isHidden = false
                settingsSheetBackdrop.isUserInteractionEnabled = true
                settingsSheetBackdrop.alpha = 1
                bringSubviewToFront(settingsSheetBackdrop)
                bringSubviewToFront(bubble)
            }
            let applySheet = {
                bubble.resetAnchorToCenter()
                bubble.setAnchorSafeFrame(target)
                bubble.contentView.contentSize = contentSize
                bubble.contentView.isScrollEnabled = allowScroll
                bubble.contentView.alwaysBounceVertical = allowScroll
                if !allowScroll && bubble.contentView.contentOffset.y != 0 {
                    bubble.contentView.contentOffset = .zero
                }
                window.frame = panelFrame
                bubble.layoutIfNeeded()
                window.layoutIfNeeded()
            }
            if animated {
                UIView.animate(withDuration: 0.24, delay: 0,
                               usingSpringWithDamping: 0.92, initialSpringVelocity: 0,
                               options: [.beginFromCurrentState, .allowUserInteraction],
                               animations: applySheet)
            } else {
                applySheet()
            }
            return
        }

        if wasSheet {
            settingsSheetBackdrop.isHidden = true
            settingsSheetBackdrop.alpha = 0
            settingsSheetBackdrop.isUserInteractionEnabled = false
        }

        let width = min(prefSize.width + 8, bounds.width - 24)
        let pointerReserve: CGFloat = 12
        let bottomBreath: CGFloat = 4
        let desiredHeight = prefSize.height + pointerReserve + bottomBreath
        let anchor = source.convert(source.bounds, to: self)
        let minY = max(12, safeAreaInsets.top + 5)
        let bottomLimit = bounds.height - max(safeAreaInsets.bottom, 12) - 8
        let spaceBelow = max(0, bottomLimit - (anchor.maxY + 9))
        let spaceAbove = max(0, (anchor.minY - 9) - minY)
        let below: Bool
        if spaceBelow >= desiredHeight { below = true }
        else if spaceAbove >= desiredHeight { below = false }
        else { below = spaceBelow >= spaceAbove }
        let available = max(120, below ? spaceBelow : spaceAbove)
        let height = min(desiredHeight, available)
        let maxY = max(minY, bottomLimit - height)
        let x = min(bounds.width - width - 12, max(12, anchor.midX - width * 0.5))
        let y = min(maxY, max(minY, below ? anchor.maxY + 9 : anchor.minY - height - 9))
        let target = CGRect(x: x, y: y, width: width, height: height)

        let bodyHeight = max(1, height - pointerReserve)
        let panelWidth = max(1, width - 8)
        let contentNeededH = bottomBreath + prefSize.height
        let allowScroll = contentNeededH > bodyHeight + 1
        let applyPopover = {
            bubble.pointerEdge = below ? .top : .bottom
            bubble.pointerX = anchor.midX - target.minX
            bubble.pointerY = 0
            bubble.contentView.contentSize = CGSize(width: width,
                                                    height: allowScroll ? contentNeededH : bodyHeight)
            bubble.contentView.isScrollEnabled = allowScroll
            bubble.contentView.alwaysBounceVertical = allowScroll
            if !allowScroll && bubble.contentView.contentOffset.y != 0 {
                bubble.contentView.contentOffset = .zero
            }
            window.frame = CGRect(x: 4, y: 0, width: panelWidth, height: prefSize.height)
            bubble.setAnchorSafeFrame(target)
            bubble.layoutIfNeeded()
            window.layoutIfNeeded()
        }
        if animated {
            UIView.animate(withDuration: 0.24, delay: 0,
                           usingSpringWithDamping: 0.92, initialSpringVelocity: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: applyPopover)
        } else {
            applyPopover()
        }
    }

    private func dismissSettingsWindow(animated: Bool) {
        coverColorSlotOpen = nil
        guard let bubble = settingsBubble else {
            settingsBubble = nil
            activeSettingsWindow = nil
            activeSettingsSource = nil
            settingsSheetBackdrop.isHidden = true
            settingsSheetBackdrop.alpha = 0
            settingsSheetBackdrop.isUserInteractionEnabled = false
            return
        }
        let wasSheet = bubble.isBottomSheet
        settingsBubble = nil
        activeSettingsWindow = nil
        activeSettingsSource = nil
        bubble.isUserInteractionEnabled = false
        settingsSheetBackdrop.isUserInteractionEnabled = false
        let finish = { [weak self] in
            bubble.contentView.subviews.forEach { $0.removeFromSuperview() }
            bubble.removeFromSuperview()
            if self?.settingsBubble == nil {
                self?.settingsSheetBackdrop.isHidden = true
                self?.settingsSheetBackdrop.alpha = 0
            }
        }
        guard animated else {
            finish()
            return
        }
        if wasSheet {
            UIView.animate(withDuration: 0.26, delay: 0,
                           usingSpringWithDamping: 0.92, initialSpringVelocity: 0.1,
                           options: [.beginFromCurrentState, .curveEaseIn]) {
                self.settingsSheetBackdrop.alpha = 0
                bubble.transform = CGAffineTransform(translationX: 0, y: bubble.frame.height + 24)
            } completion: { _ in finish() }
        } else {
            bubble.pinAnimationToPointer()
            UIView.animate(withDuration: 0.16, delay: 0,
                           options: [.beginFromCurrentState, .curveEaseIn]) {
                bubble.alpha = 0
                bubble.transform = CGAffineTransform(scaleX: 0.84, y: 0.84)
            } completion: { _ in finish() }
        }
    }

    func hostedSettingsPanelClosedExternally() {
        dismissSettingsWindow(animated: false)
    }

    @objc private func settingsSheetBackdropTapped() {
        dismissSettingsWindow(animated: true)
    }

    @objc private func settingsBubbleOutsideTapped() {
        guard settingsBubble != nil else { return }
        dismissSettingsWindow(animated: true)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldReceive touch: UITouch) -> Bool {
        guard let bubble = settingsBubble else { return false }
        if let view = touch.view {
            if view.isDescendant(of: bubble) { return false }
            if view.isDescendant(of: sizeRowButton) ||
               view.isDescendant(of: orientationRowButton) ||
               view.isDescendant(of: colorRowButton) ||
               view.isDescendant(of: lineThicknessRowButton) {
                return false
            }
            // V223 (#4): „Farb-Option erneut klickt bei offenem Fenster MUSS schließen"
            // — ROOT CAUSE: die Cover-Farbreihen waren NICHT vom Auflösungs-Gesture
            // ausgenommen; der Tap löste das Fenster AUF und der Zeilen-Handler öffnete
            // es sofort wieder (Toggle sah nie den offenen Zustand). Jetzt entscheidet
            // die Zeile selbst (Toggle-Guard).
            if coverColorRowButtons.contains(where: { view.isDescendant(of: $0) }) {
                return false
            }
        }
        return true
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        if scrollView === bodyScrollView, settingsBubble != nil {
            dismissSettingsWindow(animated: true)
        }
    }

    @objc private func openSizeWindow() {
        // V239 (#13): Der verwaiste Import hat showsNoSettingsState == true,
        // zeigt aber (Layout: sizeOrientOnly) Größe + Ausrichtung — die
        // Fenster müssen dort aufgehen (vorher: Guard → kein Fenster).
        guard !showsNoSettingsState || (isOrphanImported && !coverModeActive) else { return }
        // V154 (P6): tapping the same row again toggles its bubble closed.
        if activeSettingsWindow is TemplateSizeWindow {
            dismissSettingsWindow(animated: true)
            return
        }
        presentSettingsWindow(from: sizeRowButton) { [weak self] hosted in
            guard let self else {
                return TemplateSizeWindow(selected: .a5, orientation: .portrait,
                                          customWidthMM: 148, customHeightMM: 210,
                                          hosted: hosted)
            }
            let window = TemplateSizeWindow(selected: self.selectedSize,
                                            orientation: self.selectedOrientation,
                                            customWidthMM: self.customWidthMM,
                                            customHeightMM: self.customHeightMM,
                                            hosted: hosted)
            window.onSelect = { [weak self] size, width, height, orientation in
                guard let self else { return }
                self.selectedSize = size
                self.selectedOrientation = orientation
                self.customWidthMM = width
                self.customHeightMM = height
                if size == .widescreen { self.selectedOrientation = .landscape }
                // V221 (#8): Umschlag TEILT die Größen-Properties („kopieren, Properties
                // teilen").
                self.syncCoverGeometryFromPageSettings()
                self.refreshHeroAndSettings()
                self.refreshAllCategoryPreviews()
                self.setNeedsLayout()
            }
            window.onCustomEdited = { [weak self] width, height in
                guard let self else { return }
                self.selectedSize = .custom
                self.customWidthMM = width
                self.customHeightMM = height
                if abs(width - height) > 0.5 {
                    self.selectedOrientation = width > height ? .landscape : .portrait
                }
                // V221 (#8): Umschlag TEILT die Größen-Properties.
                self.syncCoverGeometryFromPageSettings()
                self.refreshHeroAndSettings()
                self.refreshAllCategoryPreviews()
                self.setNeedsLayout()
            }
            return window
        }
    }

    @objc private func openColorWindow() {
        guard !showsNoSettingsState else { return }
        if activeSettingsWindow is TemplatePaperColorWindow {
            dismissSettingsWindow(animated: true)
            return
        }
        presentSettingsWindow(from: colorRowButton) { [weak self] hosted in
            guard let self else {
                return TemplatePaperColorWindow(selected: .white, customColor: .white, hosted: hosted)
            }
            let currentCustom = PaperHexColor.color(fromHex: self.customColorHex) ?? .white
            let window = TemplatePaperColorWindow(selected: self.selectedColor,
                                                  customColor: currentCustom,
                                                  hosted: hosted)
            window.onSelectPreset = { [weak self] preset in
                guard let self else { return }
                self.selectedColor = preset
                self.refreshHeroAndSettings()
                self.refreshAllCategoryPreviews()
            }
            window.onPickCustomColor = { [weak self] in
                self?.presentCustomColorPicker()
            }
            return window
        }
    }

    // MARK: - V221 (#8) Umschlag-Einstellungen (Größe/Ausrichtung geteilt + Farbe 1/2/3)

    @objc private func coverColorRowTapped(_ sender: UIControl) {
        let slot = sender.tag - 3100
        openCoverColorWindow(slot: slot, from: sender)
    }

    private func openCoverColorWindow(slot: Int, from source: UIView) {
        guard coverModeActive, let cover = selectedCoverItem, cover.hasEditableSettings else { return }
        // V154 (P6): erneuter Tap auf dieselbe Zeile klappt das Fenster zu.
        if activeSettingsWindow is TemplateCoverColorWindow, coverColorSlotOpen == slot {
            coverColorSlotOpen = nil
            dismissSettingsWindow(animated: true)
            return
        }
        // V222 (#6b): „erneuter Klick auf dieselbe Option soll es SCHLIESSEN (Toggle)"
        // — ROOT CAUSE: `presentSettingsWindow` leitet mit `dismissSettingsWindow`
        // ein, das `coverColorSlotOpen = nil` setzte — der Toggle-Guard oben sah danach
        // `nil != slot` und öffnete ERNEUT statt zu schließen. Der Slot wird erst
        // NACH dem Present gesetzt.
        // V221 (#8): „Fenster darunter EXAKT wie Größe/Ausrichtung-Fenster" — dieselbe
        // `presentSettingsWindow`-Sprechblase (Pen-Bubble-Shell: „aussendend wie
        // Pen-Palette", aber ohne seitliche Auswahl/Einstellungen-Knopf/Plus).
        presentSettingsWindow(from: source) { [weak self] hosted in
            guard let self else {
                return TemplateCoverColorWindow(title: "Farbe \(slot + 1)",
                                                selectedHex: "", hosted: hosted)
            }
            let hex = self.selectedCoverItem?.colorHex(at: slot) ?? "316E28"
            let window = TemplateCoverColorWindow(title: "Farbe \(slot + 1)",
                                                  selectedHex: hex, hosted: hosted)
            window.onSelectHex = { [weak self] newHex in
                self?.applyCoverColor(hex: newHex, slot: slot)
                if let win = self?.activeSettingsWindow as? TemplateCoverColorWindow {
                    win.updateSelection(hex: newHex)
                }
            }
            window.onPickCustomColor = { [weak self] in
                self?.presentCoverColorPicker(slot: slot)
            }
            return window
        }
        coverColorSlotOpen = slot
    }

    private func applyCoverColor(hex: String, slot: Int) {
        guard var cover = selectedCoverItem else { return }
        cover.setColorHex(hex, at: slot)
        selectedCoverItem = cover
        if let win = activeSettingsWindow as? TemplateCoverColorWindow, coverColorSlotOpen == slot {
            win.updateSelection(hex: hex.uppercased())
        }
        refreshCoverHero()
        setNeedsLayout()
    }

    /// V221 (#8): „Regenbogenkreis → Apple-Farbwähler" — Standard-Picker als Popover.
    private func presentCoverColorPicker(slot: Int) {
        guard let presenter = resolvedPresenter else { return }
        coverColorPickerSlot = slot
        let picker = UIColorPickerViewController()
        picker.supportsAlpha = false
        picker.selectedColor = PenPalette.color(selectedCoverItem?.colorHex(at: slot) ?? "316E28")
        picker.delegate = self
        picker.modalPresentationStyle = .popover
        if let pop = picker.popoverPresentationController {
            pop.sourceView = activeSourceViewForCoverPicker ?? self
            pop.sourceRect = (activeSourceViewForCoverPicker ?? self).bounds
            pop.permittedArrowDirections = [.up, .down, .any]
        }
        presenter.present(picker, animated: true)
    }

    /// Quell-Ansicht für das Farbwähler-Popover (die aktive Farbzeile).
    private var activeSourceViewForCoverPicker: UIView? {
        if let slot = coverColorSlotOpen, slot < coverColorRowButtons.count {
            return coverColorRowButtons[slot]
        }
        return nil
    }

    /// V221 (#8): „Größe + Ausrichtung exakt wie Papier bekommen (kopieren, Properties
    /// teilen)" — die Umschlag-Seite TEILT die Seitengrößen-Properties.
    private func syncCoverGeometryFromPageSettings() {
        guard coverModeActive, var cover = selectedCoverItem else { return }
        cover.paperSize = selectedSize
        cover.widthMillimeters = customWidthMM
        cover.heightMillimeters = customHeightMM
        cover.orientation = selectedOrientation
        selectedCoverItem = cover
    }

    @objc private func openOrientationWindow() {
        guard !showsNoSettingsState || (isOrphanImported && !coverModeActive) else { return } // V239 (#13)
        // V154 (P6): toggle closed when this row's bubble is already open.
        if activeSettingsWindow is TemplateOrientationWindow {
            dismissSettingsWindow(animated: true)
            return
        }
        presentSettingsWindow(from: orientationRowButton) { [weak self] hosted in
            guard let self else {
                return TemplateOrientationWindow(selected: .portrait, hosted: hosted)
            }
            let window = TemplateOrientationWindow(selected: self.selectedOrientation,
                                                   hosted: hosted)
            window.onSelect = { [weak self] orient in
                guard let self else { return }
                self.selectedOrientation = orient
                if self.selectedSize == .custom {
                    let lo = min(self.customWidthMM, self.customHeightMM)
                    let hi = max(self.customWidthMM, self.customHeightMM)
                    self.customWidthMM = (orient == .portrait) ? lo : hi
                    self.customHeightMM = (orient == .portrait) ? hi : lo
                } else {
                    let d = self.selectedSize.dimensions(for: orient)
                    self.customWidthMM = d.width
                    self.customHeightMM = d.height
                }
                // V221 (#8): Umschlag TEILT die Größen-Properties.
                self.syncCoverGeometryFromPageSettings()
                self.refreshHeroAndSettings()
                self.refreshAllCategoryPreviews()
                self.setNeedsLayout()
            }
            return window
        }
    }

    @objc private func openThicknessWindow() {
        guard showsLineThicknessSetting else { return }
        // V154 (P6): toggle closed when this row's bubble is already open.
        if activeSettingsWindow is TemplateThicknessWindow {
            dismissSettingsWindow(animated: true)
            return
        }
        presentSettingsWindow(from: lineThicknessRowButton) { [weak self] hosted in
            guard let self else {
                return TemplateThicknessWindow(value: 1.0,
                                               template: PageTemplateDescriptor.standard(
                                                   size: .a5, orientation: .portrait,
                                                   pattern: .squared, paperColor: .white,
                                                   customWidthMM: 148, customHeightMM: 210,
                                                   customColorHex: nil, borderless: false,
                                                   lineWidthMultiplier: 1.0),
                                               hosted: hosted)
            }
            var preview = self.templateFromSelection()
            preview.lineWidthMultiplier = self.selectedLineWidthMultiplier
            let window = TemplateThicknessWindow(value: self.selectedLineWidthMultiplier,
                                                 template: preview,
                                                 hosted: hosted)
            window.onValueChanged = { [weak self] value in
                guard let self else { return }
                self.selectedLineWidthMultiplier = value
                self.refreshHeroAndSettings(animated: false)
                self.refreshAllCategoryPreviews()
            }
            return window
        }
    }

    /// Builds the descriptor of the currently selected template (without committing it).
    private func templateFromSelection() -> PageTemplateDescriptor {
        let pattern = selectedItem.pattern
        return PageTemplateDescriptor.standard(
            size: selectedSize,
            orientation: selectedOrientation,
            pattern: pattern,
            paperColor: selectedColor,
            customWidthMM: customWidthMM,
            customHeightMM: customHeightMM,
            customColorHex: customColorHex,
            borderless: selectedBorderless,
            lineWidthMultiplier: selectedLineWidthMultiplier)
    }

    @objc private func borderlessSwitchChanged() {
        dismissSettingsWindow(animated: true)
        selectedBorderless = !borderlessSwitch.isOn
        refreshHeroAndSettings(animated: false)
        refreshAllCategoryPreviews()
    }

    /// V116 (#8): The inline slider was replaced by its own small window; kept as a
    /// no-op entry point so old targets stay harmless.
    @objc private func toggleLineThicknessSlider() {
        openThicknessWindow()
        refreshHeroAndSettings(animated: true)
    }

    @objc private func lineThicknessChanged() {
        let stepped = (Double(lineThicknessSlider.value) * 10.0).rounded() / 10.0
        selectedLineWidthMultiplier = max(0.1, min(2.0, stepped))
        let formatted = String(format: "%.1f", selectedLineWidthMultiplier)
            .replacingOccurrences(of: ".", with: ",")
        lineThicknessRowButton.setDetailValue(formatted, color: AppTheme.muted)
        refreshHeroAndSettings(animated: false)
        refreshAllCategoryPreviews()
    }

    private func presentCustomColorPicker() {
        guard let presenter = resolvedPresenter else { return }
        coverColorPickerSlot = nil  // V221 (#8): Papier-Picker ≠ Umschlag-Slot.
        let picker = UIColorPickerViewController()
        picker.supportsAlpha = false
        picker.selectedColor = PaperHexColor.color(fromHex: customColorHex) ?? .white
        picker.delegate = self
        picker.modalPresentationStyle = .popover
        if let pop = picker.popoverPresentationController {
            pop.sourceView = colorRowButton
            pop.sourceRect = colorRowButton.bounds
            pop.permittedArrowDirections = [.up, .down, .any]
        }
        presenter.present(picker, animated: true)
    }

    // MARK: - Refresh Browse Hero & Settings

    // MARK: - V203 (#7) Papier / Umschlag segmented selector

    private func updateSegmentChrome() {
        paperCoverSegment.selectedSegmentIndex = coverModeActive ? 1 : 0
        // V206 (#6): Titel wechseln MIT dem Modus — „Papier Vorlagen"/„Umschlag Vorlagen".
        templatesTitleLabel.text = coverModeActive ? "Umschlag Vorlagen" : "Papier Vorlagen"
        // V223 (#4): „bei den Umschlageinstellungen steht noch Papiereinstellungen,
        // nenne das um zu Umschlageinstellungen" — Caption folgt dem Modus.
        // V224 (#2): Caption EXAKT wie „Papier Einstellungen:" (Leerzeichen + Doppelpunkt)
        // — vorher „Umschlageinstellungen" ohne Raum und ohne Doppelpunkt.
        settingsCaptionLabel.text = coverModeActive ? "Umschlag Einstellungen:" : "Papier Einstellungen:"
        // V223 (#4): „die Umschläge links nicht abgerundet … da darf es keine
        // Abrundung links geben" — NUR bei Umschlägen flache linke Kante.
        heroPreviewImageView.layer.maskedCorners = coverModeActive
            ? [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
            : [.layerMinXMinYCorner, .layerMaxXMinYCorner,
               .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        if isEmbeddedInModal, mode == .browse {
            titleLabel.text = coverModeActive ? "Umschlag" : "Papier"
        }
    }

    @objc private func segmentChanged() {
        setCoverMode(paperCoverSegment.selectedSegmentIndex == 1, animated: true)
    }

    /// Slides between the "Papier" and "Umschlag" pages (hero + catalog slide horizontally)
    /// while the segmented pill itself glides to its new slot.
    private func setCoverMode(_ cover: Bool, animated: Bool) {
        guard cover != coverModeActive else { return }
        // V211 (#7): „Das Mehr Vorlagen Fenster und das Vorlage bearbeiten Fenster" — die
        // seitliche Auswahl gilt in BEIDEN Fenstern.
        guard mode == .browse || mode == .edit else { return }
        // V204 (#7e): alte Animationen/Transforms NIE liegen lassen — sonst „verrutscht es
        // bis zur nächsten Interaktion".
        templatesLightSection.layer.removeAllAnimations()
        heroGraySection.layer.removeAllAnimations()
        templatesLightSection.transform = .identity
        heroGraySection.transform = .identity
        templatesLightSection.alpha = 1
        heroGraySection.alpha = 1
        coverModeActive = cover
        // V204 (#7a): im Umschlag-Modus ist IMMER ein Umschlag ausgewählt — „die Auswahl
        // erlaubt immer noch keinen Umschlag" entfiel, weil nichts vorselektiert war.
        if cover, selectedCoverItem == nil {
            selectedCoverItem = CoverTemplateStore.shared.categories
                .flatMap(\.items).first(where: { !$0.isNoCover })
        }
        updateSegmentChrome()
        if animated {
            // V211 (#7/#8): „Links und rechts rutsch animierten … schrecklich" — die
            // Seiten-Wechsel-Animation ist jetzt ein sauberer Überblend-Crossfade
            // (ausblenden → umbauen → einblenden), kein Slide mit Snapshots.
            UIView.animate(withDuration: 0.18, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseInOut]) {
                self.templatesLightSection.alpha = 0
                self.heroGraySection.alpha = 0
            } completion: { _ in
                self.rebuildCategorySections()
                self.refreshHeroAndSettings(animated: false)
                self.setNeedsLayout()
                self.layoutIfNeeded()
                UIView.animate(withDuration: 0.22, delay: 0,
                               options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseInOut]) {
                    self.templatesLightSection.alpha = 1
                    self.heroGraySection.alpha = 1
                } completion: { _ in
                    self.templatesLightSection.alpha = 1
                    self.heroGraySection.alpha = 1
                    self.setNeedsLayout()
                }
            }
        } else {
            rebuildCategorySections()
            refreshHeroAndSettings(animated: false)
            setNeedsLayout()
        }
    }

    private func refreshCoverHero() {
        // V221 (#8): „Umschlag-Fenster zeigt keine Einstellungen verfügbar — MUSS Größe +
        // Ausrichtung exakt wie Papier bekommen … nur bei EIGENER Umschlagsvorlage
        // wirklich keine" — Standard-Cover haben Größe + Ausrichtung + 1–3 Farben
        // (s. `CoverTemplateDescriptor.hasEditableSettings`).
        let cover = selectedCoverItem
        showsNoSettingsState = !(cover?.hasEditableSettings ?? false)
        heroTopCaptionLabel.text = "Umschlag"
        if let cover {
            setHeroPreview(CoverTemplateRenderer.previewImage(
                for: cover,
                boundingBox: CGSize(width: 176, height: 214),
                scale: max(2.0, traitCollection.displayScale)))
            heroBottomTypeLabel.text = cover.title
            // V221 (#8): Farbreihen „Farbe 1/2/3" — Swatch + Hex als Wert.
            // V224 (#2): KEIN isHidden-Gepoppe mehr (das ignoriert Höhen-Animationen) —
            // Sichtbarkeit steuert allein `layoutSettingsGroup` über Höhe/Alpha.
            for (i, row) in coverColorRowButtons.enumerated() {
                let visible = i < cover.colorSlotCount
                row.isHidden = false
                coverColorRowDividers[i].isHidden = false
                if visible {
                    let hex = cover.colorHex(at: i)
                    // V222 (#6a): „KEIN Farbcode, nur Farbkreis" — kein Hex-Text mehr.
                    row.setDetailValue(nil)
                    row.setLeadingSwatch(PenPalette.color(hex))
                    row.swatchBeforeValue = true
                    row.isEnabled = true
                    row.menu = nil
                }
            }
            // V222 (#6a): Gruppen-Ecken EXAKT wie Größe/Ausrichtung — nur die
            // SICHTBAREN Reihen bilden die Gruppe (oben/mitte/unten bzw. allein).
            let visibleRows = coverColorRowButtons.enumerated()
                .filter { $0.offset < cover.colorSlotCount }.map { $0.element }
            // V223 (#4): „die erste Farboption ist oben abgerundet, obwohl sie mit
            // Ausrichtung verbunden sein müsste" — die Farbreihen FÜHREN die Gruppe
            // (Größe/Ausrichtung) fort: erste = .middle, letzte = .bottom.
            for (idx, row) in visibleRows.enumerated() {
                if visibleRows.count == 1 || idx == visibleRows.count - 1 {
                    row.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
                } else {
                    row.layer.maskedCorners = []
                }
            }
        } else {
            setHeroPreview(nil)
            heroBottomTypeLabel.text = "Umschlag wählen"
            // V224 (#2): Höhen-/Alpha-Steuerung über das Layout (kein isHidden-Poppen).
            for row in coverColorRowButtons {
                row.isHidden = false
                row.alpha = 0
                row.isUserInteractionEnabled = false
            }
            for div in coverColorRowDividers {
                div.isHidden = false
                div.alpha = 0
            }
        }
        setNeedsLayout()
    }

    private func rebuildCoverCategorySections() {
        // V206 (#6): die Umschlag-Vorlagen liegen in ihren EIGENEN Kategorien (vorher alle
        // nebeneinander in einer Reihe — „nicht alle Vorlagen in ihren Kategorien") und
        // werden im Bearbeiten-Modus am UMSCHLAG-Store bearbeitet (vorher wurden die
        // Papier-Vorlagen gelöscht/umbenannt!). Die Bearbeitung läuft über dieselben
        // Edit-Variablen (IDs als Strings = UUID-Strings der Covers).
        let scale = UIScreen.main.scale
        let editing = (mode == .edit)
        for (catIdx, cat) in CoverTemplateStore.shared.categories.enumerated() {
            let covers = cat.items.filter { !$0.isNoCover }
            guard !covers.isEmpty else { continue }
            let entry = CategorySectionEntry(categoryID: cat.id)
            entry.containerView.backgroundColor = .clear
            entry.containerView.layer.cornerRadius = 14
            categoriesContainer.addSubview(entry.containerView)
            // V212 (#8): „es soll exakt wie das Papierfenster sein" — der Kategorie-Header
            // (Titel + Umbenennen + Drag-Handle) war im Umschlag-Modus NICHT im View-Baum
            // (das Papier-Original hat `containerView.addSubview(entry.headerView)`, hier
            // fehlte es) = Überschrift/Buttons IMMER unsichtbar. Jetzt identisch.
            entry.headerView.backgroundColor = .clear
            entry.containerView.addSubview(entry.headerView)

            entry.selectCircle.browseSelectedStyle = false
            entry.selectCircle.isHidden = !editing
            entry.selectCircle.isChecked = selectedEditCategoryIDs.contains(cat.id)
            entry.selectCircle.addAction(UIAction { [weak self] _ in
                self?.toggleCategorySelection(catID: cat.id)
            }, for: .touchUpInside)
            entry.headerView.addSubview(entry.selectCircle)

            entry.titleLabel.text = cat.title
            entry.titleLabel.font = AppTheme.futuraDemi(15.5)
            entry.titleLabel.textColor = AppTheme.ink
            entry.titleLabel.lineBreakMode = .byTruncatingTail
            entry.headerView.addSubview(entry.titleLabel)

            let pencilCfg = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
            entry.renameButton.setImage(UIImage(systemName: "pencil", withConfiguration: pencilCfg), for: .normal)
            entry.renameButton.tintColor = AppTheme.muted
            entry.renameButton.isHidden = !editing
            entry.renameButton.addAction(UIAction { [weak self] _ in
                self?.promptRenameCategory(catID: cat.id, currentName: cat.title)
            }, for: .touchUpInside)
            entry.headerView.addSubview(entry.renameButton)

            // V211 (#8): Drag-Handle EXAKT wie im Papier-Fenster (editierbar sichtbar).
            let dragCfg = UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)
            entry.dragHandleButton.setImage(UIImage(systemName: "line.3.horizontal", withConfiguration: dragCfg), for: .normal)
            entry.dragHandleButton.tintColor = AppTheme.muted
            entry.dragHandleButton.accessibilityLabel = "Kategorie verschieben"
            entry.dragHandleButton.isHidden = !editing
            entry.dragHandleButton.tag = catIdx
            let catPan = UIPanGestureRecognizer(target: self, action: #selector(handleCategoryDragPan(_:)))
            entry.dragHandleButton.addGestureRecognizer(catPan)
            bodyScrollView.panGestureRecognizer.require(toFail: catPan)
            entry.headerView.addSubview(entry.dragHandleButton)

            entry.cardsScroll.showsHorizontalScrollIndicator = false
            entry.cardsScroll.showsVerticalScrollIndicator = false
            entry.cardsScroll.alwaysBounceHorizontal = true
            entry.cardsScroll.delaysContentTouches = true
            entry.cardsScroll.canCancelContentTouches = true
            entry.containerView.addSubview(entry.cardsScroll)

            for cover in covers {
                let preview = CoverTemplateRenderer.previewImage(
                    for: cover, boundingBox: CGSize(width: 96, height: 120), scale: scale)
                let card = TemplateCardButton(
                    title: cover.title,
                    subtitle: nil,
                    preview: preview,
                    highlighted: selectedCoverItem?.id == cover.id)
                card.isCoverPreview = true
                card.categoryID = cat.id
                card.itemID = cover.id.uuidString
                card.isEditingCard = editing
                card.isEditChecked = selectedEditItemsByCategory[cat.id]?.contains(cover.id.uuidString) ?? false
                // V212 (#8): Long-Press-Umsortierung EXAKT wie im Papier-Fenster.
                if editing {
                    let lp = UILongPressGestureRecognizer(target: self, action: #selector(handlePaperLongPress(_:)))
                    lp.minimumPressDuration = 0.28
                    card.addGestureRecognizer(lp)
                }
                if editing {
                    card.addAction(UIAction { [weak self] _ in
                        self?.toggleItemSelection(categoryID: cat.id, itemID: cover.id.uuidString)
                    }, for: .touchUpInside)
                    card.onRenameTapped = { [weak self] in
                        self?.promptRenameTemplate(itemID: cover.id.uuidString,
                                                   categoryID: cat.id, currentTitle: cover.title)
                    }
                } else {
                    card.addAction(UIAction { [weak self] _ in
                        guard let self else { return }
                        // V211 (#8): „exakt wie das Papierfenster" — Auswahl-Wechsel OHNE
                        // Full-Rebuild (der war der ruckelige Teil): nur Badges + Hero.
                        self.selectedCoverItem = cover
                        for entry in self.categoryEntries {
                            for c in entry.cards {
                                c.isSelectedCard = (c.itemID == cover.id.uuidString)
                            }
                        }
                        // V224 (#2): Höhen-Animation beim Vorlagenwechsel (Umschlag).
                        self.refreshHeroAndSettings(animated: true)
                    }, for: .touchUpInside)
                }
                entry.cardsScroll.addSubview(card)
                entry.cards.append(card)
            }
            categoryEntries.append(entry)
        }
    }

    /// V212 (#8): Hero-Vorschau IMMER weich überblenden („hässliche Animationen,
    /// Standarddesigns") — identisch für Papier- UND Umschlag-Modus.
    private func setHeroPreview(_ image: UIImage?) {
        UIView.transition(with: heroPreviewImageView, duration: 0.18,
                          options: [.transitionCrossDissolve, .beginFromCurrentState,
                                    .allowUserInteraction]) {
            self.heroPreviewImageView.image = image
        }
    }

    private func refreshHeroAndSettings(animated: Bool = false) {
        if coverModeActive {
            // V224 (#2): „die Optionen, die weg und dazukommen, wenn man die Vorlagen
            // wechselt, sollen mit einer Animation ein und ausgeblendet werden" — auch
            // im Umschlag-Modus (Farbe 1–3 ↔ „Keine Einstellungen") mit Höhen-Feder.
            let beforeSlots = lastLaidOutCoverSlotCount
            let beforeNoSettings = lastLaidOutCoverNoSettings
            refreshCoverHero()
            let afterSlots = showsNoSettingsState ? 0 : (selectedCoverItem?.colorSlotCount ?? 0)
            let afterNoSettings = showsNoSettingsState
            lastLaidOutCoverSlotCount = afterSlots
            lastLaidOutCoverNoSettings = afterNoSettings
            let coverLayoutChanged = (beforeSlots != afterSlots) || (beforeNoSettings != afterNoSettings)
            if animated && window != nil && hasCompletedInitialHeroLayout && coverLayoutChanged {
                UIView.animate(
                    withDuration: 0.28,
                    delay: 0,
                    usingSpringWithDamping: 0.88,
                    initialSpringVelocity: 0.12,
                    options: [.beginFromCurrentState, .allowUserInteraction]
                ) {
                    self.setNeedsLayout()
                    self.layoutIfNeeded()
                }
            }
            return
        }
        // V206 (#6): im Papier-Modus heißt es „Papier" — vorher blieb „Umschlag" vom
        // Umschlag-Modus stehen („bei Papier wird das Papier Umschlag genannt").
        heroTopCaptionLabel.text = "Papier"
        let desc = currentDescriptor
        let scale = UIScreen.main.scale
        setHeroPreview(PageTemplateRenderer.previewImage(
            for: desc,
            boundingBox: CGSize(width: 176, height: 214),
            scale: scale))

        // Small gray template type label below preview (e.g. "Gepunktet", "Kariert", "Eigene")
        // V238 (#12): Unten steht „Importiert" (statt „Eigene"/Blank-Titel).
        heroBottomTypeLabel.text = isOrphanImported ? "Importiert"
            : (selectedItem.isCustomImported ? "Eigene" : selectedItem.title)

        let isCustomItem = selectedItem.isCustomImported
        let showBorderless = !isCustomItem && selectedItem.pattern.supportsBorderlessOption
        let showThickness = !isCustomItem && selectedItem.pattern.supportsLineThicknessOption
        // V164: Custom paper size fields are shown exclusively inside `TemplateSizeWindow`.
        let showCustomSize = false
        // V116 (#8): thickness now opens its own window; no inline slider row anymore.
        isLineThicknessSliderExpanded = false
        let showSlider = false

        let layoutChanged = (showsNoSettingsState != isCustomItem) ||
            (showsBorderlessSetting != showBorderless) ||
            (showsLineThicknessSetting != showThickness) ||
            (showsCustomSizeSetting != showCustomSize)

        showsNoSettingsState = isCustomItem
        showsBorderlessSetting = showBorderless
        showsLineThicknessSetting = showThickness
        showsCustomSizeSetting = showCustomSize

        if !isCustomItem {
            sizeRowButton.setDetailValue(selectedSize.title, color: AppTheme.muted)
            sizeRowButton.isEnabled = true
            // V157 (P6): Größe opens the overlay's own arrow bubble — the
            // system menu on long-press ("die schlechte Standard Auswahl")
            // is gone for good.
            sizeRowButton.menu = nil

            orientationRowButton.setDetailValue(selectedOrientation.title, color: AppTheme.muted)
            orientationRowButton.isEnabled = true
            // V157 (P6): same for Ausrichtung — no system menu anymore.
            orientationRowButton.menu = nil

            let colorDisplay: String = (selectedColor == .custom ? "Eigene" : selectedColor.title)
            colorRowButton.setDetailValue(colorDisplay, color: AppTheme.muted)
            // V116 (#8): Selected paper colour as a circle before the option text.
            let swatchColor = selectedColor == .custom
                ? (PaperHexColor.color(fromHex: customColorHex) ?? .white)
                : selectedColor.backgroundColor
            colorRowButton.setLeadingSwatch(swatchColor)
            // V155 (P6): the colour dot belongs BEFORE the value ("Weiß"),
            // not before the option title ("Papierfarbe").
            colorRowButton.swatchBeforeValue = true
            colorRowButton.isEnabled = true
            colorRowButton.menu = nil

            // Round bottom corners ONLY on the bottom-most visible settings row.
            let bottomCorners: CACornerMask = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            orientationRowButton.layer.maskedCorners = [] // V239 (#13): Reset — im Normalfall steht die Farbe darunter.
            colorRowButton.layer.maskedCorners = (!showBorderless && !showThickness) ? bottomCorners : []
            borderlessRowView.layer.maskedCorners = (showBorderless && !showThickness) ? bottomCorners : []
            lineThicknessRowButton.layer.maskedCorners = (showThickness && !showSlider) ? bottomCorners : []
            lineThicknessSliderContainer.layer.maskedCorners = bottomCorners

            if borderlessSwitch.isOn != borderlessSwitchState {
                borderlessSwitch.isOn = borderlessSwitchState
            }
            if !lineThicknessSlider.isTracking {
                lineThicknessSlider.value = Float(selectedLineWidthMultiplier)
            }
            let formatted = String(format: "%.1f", selectedLineWidthMultiplier)
                .replacingOccurrences(of: ".", with: ",")
            lineThicknessRowButton.setDetailValue(formatted, color: AppTheme.muted)
        }

        // V238 (#12): Verwaister Import — Größe + Ausrichtung bleiben aktiv
        // (Werte wie bei normalen Vorlagen in die Zeilen spiegeln).
        if isOrphanImported {
            sizeRowButton.setDetailValue(selectedSize.title, color: AppTheme.muted)
            sizeRowButton.isEnabled = true
            sizeRowButton.menu = nil
            orientationRowButton.setDetailValue(selectedOrientation.title, color: AppTheme.muted)
            orientationRowButton.isEnabled = true
            orientationRowButton.menu = nil
            // V239 (#13): Nur Größe + Ausrichtung sichtbar → Ausrichtung ist
            // die unterste Zeile und braucht die unteren Ecken (vorher eckig).
            orientationRowButton.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        }

        if !customWidthField.isFirstResponder {
            customWidthField.text = String(format: "%.1f", customWidthMM / 10.0)
        }
        if !customHeightField.isFirstResponder {
            customHeightField.text = String(format: "%.1f", customHeightMM / 10.0)
        }

        // Sync Browse selection badges across all category cards
        for entry in categoryEntries {
            for card in entry.cards {
                card.isSelectedCard = (card.itemID == selectedItem.id)
            }
        }

        let shouldAnimate = animated && window != nil && hasCompletedInitialHeroLayout &&
            (layoutChanged || lineThicknessRowButton.arrowFlipped != showSlider)
        if shouldAnimate {
            UIView.animate(
                withDuration: 0.28,
                delay: 0,
                usingSpringWithDamping: 0.88,
                initialSpringVelocity: 0.12,
                options: [.beginFromCurrentState, .allowUserInteraction]
            ) {
                self.lineThicknessRowButton.arrowFlipped = showSlider
                self.setNeedsLayout()
                self.layoutIfNeeded()
            }
        } else {
            lineThicknessRowButton.arrowFlipped = showSlider
            setNeedsLayout()
        }
    }

    private func refreshAllCategoryPreviews() {
        let scale = UIScreen.main.scale
        let cats = PageTemplateStore.shared.categories
        for entry in categoryEntries {
            guard let cat = cats.first(where: { $0.id == entry.categoryID }) else { continue }
            for card in entry.cards {
                guard let item = cat.items.first(where: { $0.id == card.itemID }) else { continue }
                let desc = item.descriptor(
                    size: selectedSize,
                    orientation: selectedOrientation,
                    paperColor: selectedColor,
                    customWidthMM: customWidthMM,
                    customHeightMM: customHeightMM,
                    customColorHex: customColorHex,
                    borderless: selectedBorderless,
                    lineWidthMultiplier: selectedLineWidthMultiplier)
                card.updatePreview(PageTemplateRenderer.previewImage(
                    for: desc,
                    boundingBox: CGSize(width: 96, height: 120),
                    scale: scale))
            }
        }
    }

    private func compositeImportedImage(for draft: PendingImportDraft, maxCanvasSide: CGFloat) -> UIImage {
        let targetMM = draft.resolvedPhysicalMM
        let targetAspect = max(0.2, min(4.0, targetMM.height / max(1, targetMM.width)))
        let naturalAspect = draft.image.size.height / max(1, draft.image.size.width)
        let canvasW: CGFloat
        let canvasH: CGFloat
        if targetAspect >= 1 {
            canvasH = maxCanvasSide
            canvasW = max(24, round(maxCanvasSide / targetAspect))
        } else {
            canvasW = maxCanvasSide
            canvasH = max(24, round(maxCanvasSide * targetAspect))
        }
        let fmt = UIGraphicsImageRendererFormat()
        fmt.opaque = true
        fmt.scale = UIScreen.main.scale
        return UIGraphicsImageRenderer(size: CGSize(width: canvasW, height: canvasH), format: fmt).image { ctx in
            draft.dominantColor.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: canvasW, height: canvasH))
            let fitW: CGFloat
            let fitH: CGFloat
            if canvasW / canvasH > (1 / naturalAspect) {
                fitH = canvasH
                fitW = fitH / naturalAspect
            } else {
                fitW = canvasW
                fitH = fitW * naturalAspect
            }
            draft.image.draw(in: CGRect(
                x: (canvasW - fitW) * 0.5,
                y: (canvasH - fitH) * 0.5,
                width: fitW, height: fitH))
        }
    }

    private func refreshImportPreviewUI() {
        guard let draft = pendingImportDraft else { return }
        let targetMM = draft.resolvedPhysicalMM
        // V109 (#7): Live preview renders the image fitted cleanly onto the target size + orientation
        // with the dominant background color filling any aspect-ratio margin.
        importPreviewImageView.image = compositeImportedImage(for: draft, maxCanvasSide: 440)
        if !importTitleField.isFirstResponder {
            importTitleField.text = draft.title
        }
        let cmStr = PageTemplateDescriptor.formatCentimeters(
            widthMM: Double(targetMM.width),
            heightMM: Double(targetMM.height))
        let sizeText: String
        if let preset = draft.selectedSize {
            sizeText = preset == .custom ? "\(preset.title) (\(cmStr))" : "\(preset.title) · \(cmStr)"
        } else {
            sizeText = "Originalgröße · \(cmStr)"
        }
        importSizeButton.setDetailValue(sizeText, color: AppTheme.muted)
        importSizeButton.menu = buildImportSizeMenu()

        importOrientationButton.setDetailValue(draft.orientation.title, color: AppTheme.muted)
        importOrientationButton.menu = buildImportOrientationMenu()

        importDominantColorDot.backgroundColor = draft.dominantColor
        importDominantColorValue.text = draft.dominantColorHex

        importCustomSizeContainer.isHidden = (draft.selectedSize != .custom)
        if !importCustomWField.isFirstResponder {
            importCustomWField.text = String(format: "%.1f", draft.customWidthMM / 10.0)
        }
        if !importCustomHField.isFirstResponder {
            importCustomHField.text = String(format: "%.1f", draft.customHeightMM / 10.0)
        }
        setNeedsLayout()
    }

    // MARK: - Build Category Sections (Browse + Edit)

    private func rebuildCategorySections() {
        // V206 (#6): Rebuild NIE animiert — sonst „wackelt's beim Zurückgehen alles komisch".
        UIView.performWithoutAnimation {
            self.rebuildCategorySectionsInner()
        }
    }

    private func rebuildCategorySectionsInner() {
        for entry in categoryEntries {
            entry.containerView.removeFromSuperview()
        }
        categoryEntries.removeAll()
        if coverModeActive {
            rebuildCoverCategorySections()
            return
        }

        let editing = (mode == .edit)
        let categories = PageTemplateStore.shared.categories
        let scale = UIScreen.main.scale

        for (catIdx, cat) in categories.enumerated() {
            let entry = CategorySectionEntry(categoryID: cat.id)
            entry.containerView.backgroundColor = .clear
            entry.containerView.layer.cornerRadius = 14
            categoriesContainer.addSubview(entry.containerView)

            // Full-width header row OUTSIDE horizontal scroll so drag handle stays pinned to right edge!
            entry.headerView.backgroundColor = .clear
            entry.containerView.addSubview(entry.headerView)

            entry.selectCircle.browseSelectedStyle = false
            entry.selectCircle.isHidden = !editing
            entry.selectCircle.isChecked = isCategoryFullySelected(cat)
            entry.selectCircle.addAction(UIAction { [weak self] _ in
                self?.toggleCategorySelection(catID: cat.id)
            }, for: .touchUpInside)
            entry.headerView.addSubview(entry.selectCircle)

            entry.titleLabel.text = cat.name
            entry.titleLabel.font = AppTheme.futuraDemi(15.5)
            entry.titleLabel.textColor = AppTheme.ink
            entry.titleLabel.lineBreakMode = .byTruncatingTail
            entry.headerView.addSubview(entry.titleLabel)

            let pencilCfg = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
            entry.renameButton.setImage(UIImage(systemName: "pencil", withConfiguration: pencilCfg), for: .normal)
            entry.renameButton.tintColor = AppTheme.muted
            entry.renameButton.accessibilityLabel = "Kategorie umbenennen"
            entry.renameButton.isHidden = !editing
            entry.renameButton.addAction(UIAction { [weak self] _ in
                self?.promptRenameCategory(catID: cat.id, currentName: cat.name)
            }, for: .touchUpInside)
            entry.headerView.addSubview(entry.renameButton)

            let dragCfg = UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)
            entry.dragHandleButton.setImage(UIImage(systemName: "line.3.horizontal", withConfiguration: dragCfg), for: .normal)
            entry.dragHandleButton.tintColor = AppTheme.muted
            entry.dragHandleButton.accessibilityLabel = "Kategorie verschieben"
            entry.dragHandleButton.isHidden = !editing
            entry.dragHandleButton.tag = catIdx
            let catPan = UIPanGestureRecognizer(target: self, action: #selector(handleCategoryDragPan(_:)))
            entry.dragHandleButton.addGestureRecognizer(catPan)
            // Let category drag-handle pan cleanly win over vertical body scrolling when touching the handle.
            bodyScrollView.panGestureRecognizer.require(toFail: catPan)
            entry.headerView.addSubview(entry.dragHandleButton)

            // Horizontal card scroll row
            entry.cardsScroll.showsHorizontalScrollIndicator = false
            entry.cardsScroll.showsVerticalScrollIndicator = false
            entry.cardsScroll.alwaysBounceHorizontal = true
            entry.cardsScroll.delaysContentTouches = true
            entry.cardsScroll.canCancelContentTouches = true
            entry.containerView.addSubview(entry.cardsScroll)

            for item in cat.items {
                let desc = item.descriptor(
                    size: selectedSize,
                    orientation: selectedOrientation,
                    paperColor: selectedColor,
                    customWidthMM: customWidthMM,
                    customHeightMM: customHeightMM,
                    customColorHex: customColorHex,
                    borderless: selectedBorderless,
                    lineWidthMultiplier: selectedLineWidthMultiplier)
                let preview = PageTemplateRenderer.previewImage(
                    for: desc,
                    boundingBox: CGSize(width: 96, height: 120),
                    scale: scale)
                let card = TemplateCardButton(
                    title: item.title,
                    subtitle: nil,
                    preview: preview,
                    highlighted: item.id == selectedItem.id)
                card.categoryID = cat.id
                card.itemID = item.id
                card.isEditingCard = editing
                card.isEditChecked = isItemSelectedInEdit(categoryID: cat.id, itemID: item.id)
                card.onRenameTapped = { [weak self] in
                    self?.promptRenameTemplate(itemID: item.id, categoryID: cat.id, currentTitle: item.title)
                }
                card.addAction(UIAction { [weak self] _ in
                    guard let self else { return }
                    if self.mode == .edit {
                        self.toggleItemSelection(categoryID: cat.id, itemID: item.id)
                    } else {
                        self.selectedItem = item
                        if item.isCustomImported, let w = item.customWidthMM, let h = item.customHeightMM {
                            self.customWidthMM = w
                            self.customHeightMM = h
                            self.selectedOrientation = w > h ? .landscape : .portrait
                        }
                        // V211 (#8): Auswahl-Badge SOFORT (vorher erst beim nächsten Rebuild).
                        for entry in self.categoryEntries {
                            for c in entry.cards {
                                c.isSelectedCard = (c.itemID == item.id)
                            }
                        }
                        // V224 (#2): Höhen-Animation beim Vorlagenwechsel.
                        self.refreshHeroAndSettings(animated: true)
                    }
                }, for: .touchUpInside)

                if editing {
                    let lp = UILongPressGestureRecognizer(target: self, action: #selector(handlePaperLongPress(_:)))
                    lp.minimumPressDuration = 0.28
                    card.addGestureRecognizer(lp)
                }
                entry.cardsScroll.addSubview(card)
                entry.cards.append(card)
            }

            if editing {
                // Green dashed unfilled "+ Importieren" box at the end of EVERY category!
                let importBox = DashedImportCardButton(frame: .zero)
                importBox.showsMenuAsPrimaryAction = true
                importBox.menu = UIMenu(title: "Vorlage importieren", children: [
                    UIAction(title: "Aus Fotos", image: UIImage(systemName: "photo.on.rectangle")) { [weak self] _ in
                        self?.onRequestImportTemplate?(.photoLibrary, cat.id)
                    },
                    UIAction(title: "Aus Dateien", image: UIImage(systemName: "folder")) { [weak self] _ in
                        self?.onRequestImportTemplate?(.importFile, cat.id)
                    }
                ])
                entry.cardsScroll.addSubview(importBox)
                entry.importCard = importBox
            }

            categoryEntries.append(entry)
        }

        updateResetButtonState()
        updateDeleteButtonAppearance()
    }

    // MARK: - Edit Mode Multi-Select Logic (Category <-> Papers Linked!)

    private func isItemSelectedInEdit(categoryID: String, itemID: String) -> Bool {
        selectedEditItemsByCategory[categoryID]?.contains(itemID) ?? false
    }

    private func isCategoryFullySelected(_ cat: TemplateCategory) -> Bool {
        if cat.items.isEmpty {
            return selectedEditCategoryIDs.contains(cat.id)
        }
        let chosen = selectedEditItemsByCategory[cat.id] ?? []
        return chosen.count == cat.items.count
    }

    private var totalSelectedEditCount: Int {
        let cats = PageTemplateStore.shared.categories
        var count = 0
        for cat in cats {
            if cat.items.isEmpty {
                if selectedEditCategoryIDs.contains(cat.id) { count += 1 }
            } else {
                let itemCount = selectedEditItemsByCategory[cat.id]?.count ?? 0
                if itemCount > 0 {
                    count += itemCount
                } else if selectedEditCategoryIDs.contains(cat.id) {
                    count += 1
                }
            }
        }
        return count
    }

    private func toggleCategorySelection(catID: String) {
        // V206 (#6): funktioniert für Papier- UND Umschlag-Kategorien.
        let itemIDs: Set<String>
        if coverModeActive {
            guard let cat = CoverTemplateStore.shared.categories.first(where: { $0.id == catID }) else { return }
            itemIDs = Set(cat.items.filter { !$0.isNoCover }.map { $0.id.uuidString })
        } else {
            guard let cat = PageTemplateStore.shared.categories.first(where: { $0.id == catID }) else { return }
            itemIDs = Set(cat.items.map(\.id))
        }
        if selectedEditCategoryIDs.contains(catID) {
            selectedEditCategoryIDs.remove(catID)
            selectedEditItemsByCategory.removeValue(forKey: catID)
        } else {
            selectedEditCategoryIDs.insert(catID)
            if !itemIDs.isEmpty {
                selectedEditItemsByCategory[catID] = itemIDs
            }
        }
        syncEditSelectionVisuals()
    }

    private func toggleItemSelection(categoryID: String, itemID: String) {
        var set = selectedEditItemsByCategory[categoryID] ?? []
        if set.contains(itemID) {
            set.remove(itemID)
        } else {
            set.insert(itemID)
        }
        if set.isEmpty {
            selectedEditItemsByCategory.removeValue(forKey: categoryID)
        } else {
            selectedEditItemsByCategory[categoryID] = set
        }
        let itemCount: Int
        if coverModeActive {
            itemCount = CoverTemplateStore.shared.categories
                .first(where: { $0.id == categoryID })?.items.filter { !$0.isNoCover }.count ?? 0
        } else {
            itemCount = PageTemplateStore.shared.categories
                .first(where: { $0.id == categoryID })?.items.count ?? 0
        }
        if itemCount > 0 && set.count == itemCount {
            selectedEditCategoryIDs.insert(categoryID)
        } else {
            selectedEditCategoryIDs.remove(categoryID)
        }
        syncEditSelectionVisuals()
    }

    private func syncEditSelectionVisuals() {
        // V206 (#6): store-agnostisch (Papier- UND Umschlag-Modus).
        for entry in categoryEntries {
            let allIDs = Set(entry.cards.map { $0.itemID })
            let selected = selectedEditItemsByCategory[entry.categoryID] ?? []
            entry.selectCircle.isChecked = !allIDs.isEmpty && selected.isSuperset(of: allIDs)
            for card in entry.cards {
                card.isEditChecked = selected.contains(card.itemID)
            }
        }
        updateDeleteButtonAppearance()
    }

    private func updateDeleteButtonAppearance() {
        let count = totalSelectedEditCount
        let hasSelection = count > 0
        let dark = traitCollection.userInterfaceStyle == .dark
        let bg: UIColor
        let fg: UIColor
        if hasSelection {
            // V108 (#8): Clear destructive red pill with live selection count so deleting is unmistakable.
            bg = UIColor.systemRed
            fg = .white
        } else {
            bg = dark ? UIColor(white: 0.22, alpha: 1) : UIColor(white: 0.86, alpha: 1)
            fg = AppTheme.muted
        }
        let title = hasSelection ? "Löschen (\(count))" : "Löschen"
        configureHeaderPillButton(deleteSelectedButton, title: title,
                                  bg: bg, fg: fg, prominent: hasSelection)
        deleteSelectedButton.isEnabled = hasSelection
        deleteSelectedButton.alpha = hasSelection ? 1.0 : 0.48
        setNeedsLayout()
    }

    private func updateResetButtonState() {
        let atDefault = PageTemplateStore.shared.isAtDefaultState
        resetAllButton.isEnabled = !atDefault
        resetAllButton.alpha = atDefault ? 0.38 : 1.0
    }

    // MARK: - Category Reordering (Right-Pinned Drag Handle)

    @objc private func handleCategoryDragPan(_ gesture: UIPanGestureRecognizer) {
        guard mode == .edit, let handle = gesture.view else { return }
        let idx = handle.tag
        guard categoryEntries.indices.contains(idx) else { return }

        switch gesture.state {
        case .began:
            draggingCategoryIndex = idx
            bodyScrollView.isScrollEnabled = false
            let entry = categoryEntries[idx]
            UISelectionFeedbackGenerator().selectionChanged()
            if let snap = entry.containerView.snapshotView(afterScreenUpdates: false) {
                snap.frame = entry.containerView.convert(entry.containerView.bounds, to: panel)
                snap.layer.cornerRadius = 14
                snap.layer.shadowColor = UIColor.black.cgColor
                snap.layer.shadowOpacity = 0.22
                snap.layer.shadowRadius = 12
                snap.layer.shadowOffset = CGSize(width: 0, height: 6)
                panel.addSubview(snap)
                categoryDragGhostView = snap
                entry.containerView.alpha = 0.18
                UIView.animate(withDuration: 0.15) {
                    snap.transform = CGAffineTransform(scaleX: 1.015, y: 1.015)
                }
            }
        case .changed:
            guard let activeIdx = draggingCategoryIndex, let ghost = categoryDragGhostView else { return }
            let dy = gesture.translation(in: panel).y
            gesture.setTranslation(.zero, in: panel)
            ghost.center.y += dy
            let ghostCenterInCats = panel.convert(ghost.center, to: categoriesContainer)
            var targetIdx = activeIdx
            for (i, other) in categoryEntries.enumerated() where i != activeIdx {
                if i < activeIdx && ghostCenterInCats.y < other.containerView.center.y {
                    targetIdx = min(targetIdx, i)
                } else if i > activeIdx && ghostCenterInCats.y > other.containerView.center.y {
                    targetIdx = max(targetIdx, i)
                }
            }
            if targetIdx != activeIdx {
                if coverModeActive {
                    CoverTemplateStore.shared.moveCategory(from: activeIdx, to: targetIdx)
                } else {
                    PageTemplateStore.shared.moveCategory(from: activeIdx, to: targetIdx)
                }
                let moved = categoryEntries.remove(at: activeIdx)
                categoryEntries.insert(moved, at: targetIdx)
                for (i, e) in categoryEntries.enumerated() { e.dragHandleButton.tag = i }
                draggingCategoryIndex = targetIdx
                UISelectionFeedbackGenerator().selectionChanged()
                updateResetButtonState()
                UIView.animate(withDuration: 0.20, delay: 0,
                               options: [.beginFromCurrentState, .curveEaseOut]) {
                    self.setNeedsLayout()
                    self.layoutIfNeeded()
                }
            }
        case .ended, .cancelled, .failed:
            bodyScrollView.isScrollEnabled = true
            if let activeIdx = draggingCategoryIndex, categoryEntries.indices.contains(activeIdx) {
                categoryEntries[activeIdx].containerView.alpha = 1
            }
            categoryDragGhostView?.removeFromSuperview()
            categoryDragGhostView = nil
            draggingCategoryIndex = nil
            setNeedsLayout()
        default: break
        }
    }

    // MARK: - Paper Long-Press Reorder (Live Animated Empty-Gap Slot Within & Across Categories!)

    @objc private func handlePaperLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard mode == .edit, let card = gesture.view as? TemplateCardButton else { return }
        let locInPanel = gesture.location(in: panel)

        switch gesture.state {
        case .began:
            draggingPaperSource = (card.categoryID, card.itemID, card)
            bodyScrollView.isScrollEnabled = false
            for entry in categoryEntries { entry.cardsScroll.isScrollEnabled = false }
            UISelectionFeedbackGenerator().selectionChanged()
            if let snap = card.snapshotView(afterScreenUpdates: false) {
                let startFrame = card.convert(card.bounds, to: panel)
                snap.frame = startFrame
                snap.layer.shadowColor = UIColor.black.cgColor
                snap.layer.shadowOpacity = 0.28
                snap.layer.shadowRadius = 14
                snap.layer.shadowOffset = CGSize(width: 0, height: 8)
                panel.addSubview(snap)
                draggingPaperGhostView = snap
                draggingPaperTouchOffset = CGPoint(x: startFrame.midX - locInPanel.x,
                                                   y: startFrame.midY - locInPanel.y)
                // V109 (#7): Hide original card completely so its slot appears as a live empty gap!
                card.alpha = 0
                UIView.animate(withDuration: 0.16) {
                    snap.transform = CGAffineTransform(scaleX: 1.07, y: 1.07)
                }
            }
        case .changed:
            guard let ghost = draggingPaperGhostView else { return }
            ghost.center = CGPoint(x: locInPanel.x + draggingPaperTouchOffset.x,
                                   y: locInPanel.y + draggingPaperTouchOffset.y)
            paperDragLastPanelY = locInPanel.y
            startPaperDragAutoScrollIfNeeded()
            updatePaperDropFeedback(atPanelPoint: ghost.center)
        case .ended:
            if let source = draggingPaperSource, let ghost = draggingPaperGhostView {
                // Spring-animate floating card smoothly into its live empty gap slot!
                let landingFrame = source.card.convert(source.card.bounds, to: panel)
                paperDragAutoScrollLink?.invalidate()
                paperDragAutoScrollLink = nil
                paperDropIndicatorView.isHidden = true
                UIView.animate(withDuration: 0.26, delay: 0,
                               usingSpringWithDamping: 0.84, initialSpringVelocity: 0.1,
                               options: [.beginFromCurrentState, .allowUserInteraction]) {
                    ghost.transform = .identity
                    ghost.frame = landingFrame
                    ghost.layer.shadowOpacity = 0.08
                } completion: { _ in
                    self.finishPaperDragCleanup(rebuild: true)
                }
            } else {
                finishPaperDragCleanup(rebuild: true)
            }
        case .cancelled, .failed:
            finishPaperDragCleanup(rebuild: false)
        default: break
        }
    }

    private func layoutCardsHorizontally(in entry: CategorySectionEntry) {
        let sidePad: CGFloat = 22
        let cardW: CGFloat = 112
        let cardH: CGFloat = 162
        let cardGap: CGFloat = 12
        let panelW = panel.bounds.width
        var cx = sidePad
        for c in entry.cards {
            c.setRestingFrame(CGRect(x: cx, y: 2, width: cardW, height: cardH - 4))
            cx += cardW + cardGap
        }
        if let imp = entry.importCard {
            imp.setRestingFrame(CGRect(x: cx, y: 2, width: cardW, height: cardH - 4))
            cx += cardW + cardGap
        }
        let totalW = max(panelW, cx - cardGap + sidePad)
        entry.cardsScroll.contentSize = CGSize(width: totalW, height: cardH)
    }

    /// V212 (#8): Reorder-Ziel je Modus — Papier- oder Umschlag-Store (Parität).
    private func moveTemplateItem(itemID: String, fromCategory: String, toCategory: String,
                                  atIndex: Int?) {
        if coverModeActive {
            CoverTemplateStore.shared.moveTemplate(itemID: itemID, fromCategory: fromCategory,
                                                   toCategory: toCategory, atIndex: atIndex)
        } else {
            PageTemplateStore.shared.moveTemplate(itemID: itemID, fromCategory: fromCategory,
                                                  toCategory: toCategory, atIndex: atIndex)
        }
    }

    private func updatePaperDropFeedback(atPanelPoint dropPt: CGPoint) {
        guard let source = draggingPaperSource else { return }
        guard let destEntry = categoryEntry(atPanelPoint: dropPt) else {
            if highlightedDropCategoryID != nil {
                highlightedDropCategoryID = nil
                for entry in categoryEntries {
                    entry.containerView.backgroundColor = .clear
                }
            }
            paperDropIndicatorView.isHidden = true
            return
        }

        let destCatID = destEntry.categoryID
        if highlightedDropCategoryID != destCatID {
            highlightedDropCategoryID = destCatID
            for entry in categoryEntries {
                entry.containerView.backgroundColor = (entry.categoryID == destCatID && destCatID != source.categoryID)
                    ? AppTheme.penSelection.withAlphaComponent(0.06)
                    : .clear
            }
        }
        paperDropIndicatorView.isHidden = true

        let currentCatID = source.categoryID
        guard let srcEntry = categoryEntries.first(where: { $0.categoryID == currentCatID }),
              let srcIdx = srcEntry.cards.firstIndex(where: { $0 === source.card }) else {
            return
        }

        // Compute target slot index using slot geometry (cardW + gap) for flicker-free hysteresis.
        let sidePad: CGFloat = 22
        let slotStride: CGFloat = 112 + 12
        let ptInScroll = panel.convert(dropPt, to: destEntry.cardsScroll)
        let rawSlot = Int(floor((ptInScroll.x - sidePad + slotStride * 0.5) / slotStride))

        if destCatID == currentCatID {
            let clampedDest = max(0, min(max(0, srcEntry.cards.count - 1), rawSlot))
            guard clampedDest != srcIdx else { return }
            let movedCard = srcEntry.cards.remove(at: srcIdx)
            srcEntry.cards.insert(movedCard, at: clampedDest)
            moveTemplateItem(itemID: source.itemID, fromCategory: currentCatID,
                             toCategory: currentCatID, atIndex: clampedDest)
            UISelectionFeedbackGenerator().selectionChanged()
            updateResetButtonState()
            UIView.animate(withDuration: 0.24, delay: 0,
                           usingSpringWithDamping: 0.82, initialSpringVelocity: 0.2,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.layoutCardsHorizontally(in: srcEntry)
            }
        } else {
            let clampedDest = max(0, min(destEntry.cards.count, rawSlot))
            let movedCard = srcEntry.cards.remove(at: srcIdx)
            let frameInDest = srcEntry.cardsScroll.convert(movedCard.frame, to: destEntry.cardsScroll)
            movedCard.categoryID = destCatID
            destEntry.cardsScroll.addSubview(movedCard)
            movedCard.frame = frameInDest
            destEntry.cards.insert(movedCard, at: clampedDest)
            draggingPaperSource = (destCatID, source.itemID, source.card)
            moveTemplateItem(itemID: source.itemID, fromCategory: currentCatID,
                             toCategory: destCatID, atIndex: clampedDest)
            UISelectionFeedbackGenerator().selectionChanged()
            updateResetButtonState()
            UIView.animate(withDuration: 0.24, delay: 0,
                           usingSpringWithDamping: 0.82, initialSpringVelocity: 0.2,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.layoutCardsHorizontally(in: srcEntry)
                self.layoutCardsHorizontally(in: destEntry)
            }
        }
    }

    private func startPaperDragAutoScrollIfNeeded() {
        let topZone = headerBar.frame.maxY + 48
        let bottomZone = panel.bounds.height - 48
        let needsScroll = paperDragLastPanelY < topZone || paperDragLastPanelY > bottomZone
        if needsScroll && paperDragAutoScrollLink == nil {
            let link = CADisplayLink(target: self, selector: #selector(stepPaperDragAutoScroll))
            link.add(to: .main, forMode: .common)
            paperDragAutoScrollLink = link
        } else if !needsScroll, let link = paperDragAutoScrollLink {
            link.invalidate()
            paperDragAutoScrollLink = nil
        }
    }

    @objc private func stepPaperDragAutoScroll() {
        guard let ghost = draggingPaperGhostView else {
            paperDragAutoScrollLink?.invalidate()
            paperDragAutoScrollLink = nil
            return
        }
        let topZone = headerBar.frame.maxY + 48
        let bottomZone = panel.bounds.height - 48
        var deltaY: CGFloat = 0
        if paperDragLastPanelY < topZone {
            let t = min(1, (topZone - paperDragLastPanelY) / 48)
            deltaY = -7.5 * t
        } else if paperDragLastPanelY > bottomZone {
            let t = min(1, (paperDragLastPanelY - bottomZone) / 48)
            deltaY = 7.5 * t
        }
        guard abs(deltaY) > 0.1 else { return }
        let maxY = max(0, bodyScrollView.contentSize.height - bodyScrollView.bounds.height)
        let nextY = min(maxY, max(0, bodyScrollView.contentOffset.y + deltaY))
        if abs(nextY - bodyScrollView.contentOffset.y) > 0.1 {
            bodyScrollView.contentOffset.y = nextY
            updatePaperDropFeedback(atPanelPoint: ghost.center)
        }
    }

    private func categoryEntry(atPanelPoint pt: CGPoint) -> CategorySectionEntry? {
        for entry in categoryEntries {
            let rectInPanel = entry.containerView.convert(entry.containerView.bounds, to: panel)
            if rectInPanel.insetBy(dx: -12, dy: -8).contains(pt) {
                return entry
            }
        }
        return nil
    }

    private func categoryID(atPanelPoint pt: CGPoint) -> String? {
        categoryEntry(atPanelPoint: pt)?.categoryID
    }

    private func finishPaperDragCleanup(rebuild: Bool) {
        paperDragAutoScrollLink?.invalidate()
        paperDragAutoScrollLink = nil
        paperDropIndicatorView.isHidden = true
        paperDropIndicatorView.removeFromSuperview()
        bodyScrollView.isScrollEnabled = true
        for entry in categoryEntries {
            entry.cardsScroll.isScrollEnabled = entry.cardsScroll.contentSize.width > entry.cardsScroll.bounds.width + 1
        }
        draggingPaperSource?.card.alpha = 1
        draggingPaperGhostView?.removeFromSuperview()
        draggingPaperGhostView = nil
        draggingPaperSource = nil
        highlightedDropCategoryID = nil
        for entry in categoryEntries { entry.containerView.backgroundColor = .clear }
        if rebuild {
            rebuildCategorySections()
            setNeedsLayout()
            layoutIfNeeded()
        }
    }

    // MARK: - Mode Cross-Fade Transitions

    private func transitionMode(to newMode: ModalMode, animated: Bool) {
        guard mode != newMode else { return }
        endEditing(true)
        mode = newMode

        let applyState = {
            let isBrowse = (newMode == .browse)
            let isEdit = (newMode == .edit)
            let isImport = (newMode == .importPreview)

            self.closeButton.isHidden = !isBrowse
            self.confirmButton.isHidden = !isBrowse
            self.editDoneButton.isHidden = !isEdit
            self.deleteSelectedButton.isHidden = !isEdit
            self.importBackButton.isHidden = !isImport
            self.importConfirmButton.isHidden = !isImport

            switch newMode {
            case .browse: self.titleLabel.text = "Mehr Vorlagen"
            case .edit: self.titleLabel.text = "Vorlagen bearbeiten"
            case .importPreview: self.titleLabel.text = "Vorlage importieren"
            }

            self.bodyScrollView.isHidden = isImport
            self.importScrollView.isHidden = !isImport
            self.heroGraySection.isHidden = !isBrowse
            self.sectionTopDivider.isHidden = !isBrowse
            self.templatesTitleLabel.isHidden = !isBrowse
            self.editModeButton.isHidden = !isBrowse
            self.editFooterContainer.isHidden = !isEdit

            if isBrowse {
                self.selectedEditCategoryIDs.removeAll()
                self.selectedEditItemsByCategory.removeAll()
            }
            if !isImport {
                self.rebuildCategorySections()
                self.refreshHeroAndSettings()
            } else {
                self.refreshImportPreviewUI()
            }
            self.bodyScrollView.contentOffset = .zero
            self.setNeedsLayout()
            self.layoutIfNeeded()
        }

        if animated {
            // V155 (P6): Rich mode-switch animation — the flat 0.25 s
            // cross-dissolve is replaced by a two-phase transition: the old
            // header controls quickly fade/scale out, then the new ones spring
            // in, the category cards pop in staggered, and the edit footer
            // slides up. Entering AND leaving edit mode, and the import
            // preview, all share this choreography ("hier hast du gar keine
            // Animationen geändert" — now there is real motion everywhere).
            let controls = [closeButton, confirmButton, editDoneButton,
                            deleteSelectedButton, importBackButton, importConfirmButton]
            UIView.animate(withDuration: 0.10, delay: 0,
                           options: [.beginFromCurrentState, .curveEaseIn],
                           animations: {
                for control in controls {
                    control.alpha = 0
                    control.transform = CGAffineTransform(scaleX: 0.88, y: 0.88)
                }
                self.titleLabel.alpha = 0
            }, completion: { _ in
                for control in controls { control.transform = .identity }
                applyState()
                let visible = controls.filter { !$0.isHidden }
                for control in visible {
                    control.alpha = 0
                    control.transform = CGAffineTransform(scaleX: 0.88, y: 0.88)
                }
                self.titleLabel.alpha = 0
                UIView.animate(withDuration: 0.26, delay: 0,
                               usingSpringWithDamping: 0.82, initialSpringVelocity: 0,
                               options: [.beginFromCurrentState, .allowUserInteraction]) {
                    for control in visible {
                        control.alpha = 1
                        control.transform = .identity
                    }
                    self.titleLabel.alpha = 1
                }
                // Staggered card pop (capped so huge libraries stay snappy).
                var cardIndex = 0
                for entry in self.categoryEntries {
                    for card in entry.cards {
                        if cardIndex >= 14 { break }
                        card.alpha = 0
                        card.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
                        let delay = 0.022 * Double(cardIndex)
                        UIView.animate(withDuration: 0.24, delay: delay,
                                       usingSpringWithDamping: 0.85,
                                       initialSpringVelocity: 0,
                                       options: [.beginFromCurrentState, .allowUserInteraction]) {
                            card.alpha = 1
                            card.transform = .identity
                        }
                        cardIndex += 1
                    }
                }
                // Edit footer slides up when entering edit mode.
                if self.mode == .edit {
                    self.editFooterContainer.alpha = 0
                    self.editFooterContainer.transform =
                        CGAffineTransform(translationX: 0, y: 16)
                    UIView.animate(withDuration: 0.26, delay: 0.05,
                                   usingSpringWithDamping: 0.85,
                                   initialSpringVelocity: 0,
                                   options: [.beginFromCurrentState, .allowUserInteraction]) {
                        self.editFooterContainer.alpha = 1
                        self.editFooterContainer.transform = .identity
                    }
                }
            })
        } else {
            applyState()
        }
    }

    private var embeddedBackButton: GlassBackButton?
    private var embeddedCloseButton: GlassCloseButton?

    private func updateEmbeddedChrome() {
        backdropView.isHidden = isEmbeddedInModal
        if isEmbeddedInModal {
            panel.layer.cornerRadius = 0
            panel.layer.shadowOpacity = 0
            if embeddedBackButton == nil {
                let back = GlassBackButton(frame: .zero)
                back.accessibilityLabel = "Zurück"
                back.addTarget(self, action: #selector(embeddedBackTapped), for: .touchUpInside)
                headerBar.addSubview(back)
                embeddedBackButton = back
            }
            if embeddedCloseButton == nil {
                let close = GlassCloseButton(frame: .zero)
                close.setSymbol(name: "xmark", pointSize: 13.5, weight: .semibold)
                close.accessibilityLabel = "Schließen"
                close.addTarget(self, action: #selector(embeddedCloseTapped), for: .touchUpInside)
                headerBar.addSubview(close)
                embeddedCloseButton = close
            }
            if mode == .browse {
                titleLabel.text = coverModeActive ? "Umschlag" : "Papier"
            }
        } else {
            panel.layer.cornerRadius = 28
            panel.layer.shadowOpacity = 0.24
            embeddedBackButton?.isHidden = true
            embeddedCloseButton?.isHidden = true
        }
        setNeedsLayout()
    }

    @objc private func embeddedBackTapped() {
        dismissSettingsWindow(animated: false)
        // V223 (#4f): im eingebetteten Umschlag-Modus geht die gewählte Umschlag-
        // Vorlage zurück (kein gerendertes Bild-Template).
        if coverModeActive, let cover = selectedCoverItem, !cover.isNoCover {
            // V224 (#2): „Empfohlen soll auch Umschläge merken" — auch dieser Pfad.
            CoverTemplateStore.shared.recordUsed(cover)
            onEmbeddedCoverBack?(cover)
            return
        }
        let desc = currentDescriptor
        PageTemplateStore.shared.recordUsed(desc)
        confirmIsCover = coverModeActive
        onEmbeddedBack?(desc)
    }

    /// V223 (#4f): „kopiere exakt die neue Version" — der Erstellen-Fenster-Umschlag-
    /// Picker startet wie der Papier-Picker in diesem Overlay, nur im Umschlag-Modus.
    func startInCoverMode(initialCover: CoverTemplateDescriptor?) {
        if let initialCover, !initialCover.isNoCover {
            selectedCoverItem = initialCover
        }
        setCoverMode(true, animated: false)
    }

    @objc private func embeddedCloseTapped() {
        dismissSettingsWindow(animated: false)
        onEmbeddedClose?()
    }

    func activeSelectedTemplate() -> PageTemplateDescriptor {
        currentDescriptor
    }

    // MARK: - Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        backdropView.frame = bounds

        // Larger generous modal window with comfortable margins on every iPad size
        let panelW: CGFloat
        let panelH: CGFloat
        if isEmbeddedInModal {
            panelW = bounds.width
            panelH = bounds.height
            panel.frame = bounds
        } else {
            panelW = min(bounds.width - 36, 760)
            panelH = min(bounds.height - 40, 740)
            panel.frame = CGRect(
                x: round((bounds.width - panelW) * 0.5),
                y: round((bounds.height - panelH) * 0.5),
                width: panelW, height: panelH)
        }

        let headerH: CGFloat = 58
        headerBar.frame = CGRect(x: 0, y: 0, width: panelW, height: headerH)
        let btnSide: CGFloat = 38
        let btnY = (headerH - btnSide) * 0.5

        closeButton.frame = CGRect(x: 14, y: btnY, width: btnSide, height: btnSide)
        confirmButton.frame = CGRect(x: panelW - 14 - btnSide, y: btnY, width: btnSide, height: btnSide)
        if isEmbeddedInModal {
            let showBrowseNav = (mode == .browse)
            embeddedBackButton?.frame = CGRect(x: 14, y: btnY, width: btnSide, height: btnSide)
            embeddedBackButton?.isHidden = !showBrowseNav
            embeddedCloseButton?.frame = CGRect(x: panelW - 14 - btnSide, y: btnY, width: btnSide, height: btnSide)
            embeddedCloseButton?.isHidden = !showBrowseNav
            if showBrowseNav {
                closeButton.isHidden = true
                confirmButton.isHidden = true
                titleLabel.text = coverModeActive ? "Umschlag" : "Papier"
            }
        }

        editDoneButton.frame = CGRect(x: 14, y: btnY, width: btnSide, height: btnSide)
        let delFitW = ceil(deleteSelectedButton.sizeThatFits(CGSize(width: 170, height: btnSide)).width)
        let delW = max(104, min(156, delFitW + 6))
        deleteSelectedButton.frame = CGRect(x: panelW - 14 - delW, y: btnY, width: delW, height: btnSide)

        importBackButton.frame = CGRect(x: 14, y: btnY, width: btnSide, height: btnSide)
        let impW: CGFloat = 118
        importConfirmButton.frame = CGRect(x: panelW - 14 - impW, y: btnY, width: impW, height: btnSide)

        titleLabel.frame = CGRect(x: 126, y: 0, width: max(120, panelW - 252), height: headerH)
        headerDivider.frame = CGRect(x: 0, y: headerH - 0.6, width: panelW, height: 0.6)

        let contentRect = CGRect(x: 0, y: headerH, width: panelW, height: max(1, panelH - headerH))
        bodyScrollView.frame = contentRect
        importScrollView.frame = contentRect

        if mode == .importPreview {
            layoutImportPreviewContent(width: panelW, viewportHeight: contentRect.height)
            return
        }

        var cursorY: CGFloat = 0
        let sidePad: CGFloat = 22

        // V207 (#6d): Segment so NAH WIE MÖGLICH NACH UNTEN Richtung Mitte — an den
        // unteren Rand des grauen Frames („ist es zu hoch … das sollte so nah wie möglich
        // nach unten Richtung Mitte"). Kein segShift mehr, die Inhalte rücken hoch.
        // V211 (#7): Apple-UISegmentedControl ÜBER „Papier" und „Papier Einstellungen"
        // („nicht darunter") — in BEIDEN Fenstern (Mehr Vorlagen + Vorlage bearbeiten).
        // V213 (#6): „IST WIEDER KOMPLETT WEG" — Segment im Embedded-Modus sichtbar.
        // V214 (#5): „warum ist die seitliche Auswahl … im Notizbuch erstellen Fenster …
        // das sollte in Seite hinzufügen oder Vorlage ändern Fenster sein" — das
        // [Seite|Vorlage]-Modus-Segment sitzt jetzt IM „Seite hinzufügen"-Popover
        // (AddPagePopoverViewController); hier bleibt Papier/Umschlag und ist im
        // Erstellen-Fenster (Embedded) wieder AUS.
        // V216 (G5): Auswahl überall sichtbar. V218 (#14/#15): IM ERSTELLEN-FENSTER
        // DARF ES KEINE seitliche Auswahl geben („bei dem Fenster wo es um das
        // erstellen geht soll es die auswahl nicht geben"), überall sonst MUSS sie da
        // sein („Seite hinzufügen/Vorlage ändern … fehlt auch noch").
        let segNowVisible = !isEmbeddedInModal
        paperCoverSegment.isHidden = !segNowVisible
        let segH2: CGFloat = 32
        var segShift: CGFloat = 0
        if segNowVisible {
            let segW2: CGFloat = min(300, panelW - sidePad * 2)
            paperCoverSegment.frame = CGRect(x: round((panelW - segW2) * 0.5), y: 14,
                                             width: segW2, height: segH2)
            segShift = 14 + segH2 + 12
        }
        // V220 (#12): „die seitliche Auswahl, wo ich zwischen Papier und Umschlag
        // wechseln kann, fehlt" — das Segment wurde beim Setup VOR dem grauen Hero
        // addiert (bodyScrollView: Segment zuerst, heroGraySection danach) und von
        // ihm verdeckt (opak, y:0…grayH überlappt y:14…46). Beweis: es gibt vorher
        // KEIN bringSubviewToFront(paperCoverSegment). Jetzt wie im Umschlag-Fenster
        // (sideSegment, CoverTemplatesFeature) IM Layout nach oben holen — dann liegt
        // es sichtbar AUF dem grauen Hero (V211: „über Papier und Papier Einstellungen").
        bodyScrollView.bringSubviewToFront(paperCoverSegment)
        let heroShift: CGFloat = 0

        // --- Upper Gray Section (Browse Mode Only) ---
        if mode == .browse {
            // V203 (#7): covers had no paper settings — "Keine Einstellungen verfügbar."
            // V221 (#8): „MUSS Größe + Ausrichtung exakt wie Papier bekommen (kopieren,
            // Properties teilen), darunter Farbe 1/2/3 … nur bei EIGENER Umschlagsvorlage
            // wirklich keine" — Standard-Cover haben JETZT echte Einstellungen.
            // V238 (#12): Verwaister Import = nur Größe + Ausrichtung (keine
            // Farb-/Linien-Einstellungen, kein „Keine Einstellungen"-Text).
            let sizeOrientOnly = isOrphanImported && !coverModeActive
            let isCustomItem = showsNoSettingsState && !sizeOrientOnly
            let showBorderless = !isCustomItem && !coverModeActive && showsBorderlessSetting
            let showThickness = !isCustomItem && !coverModeActive && showsLineThicknessSetting
            let showSlider = showThickness && isLineThicknessSliderExpanded
            let showCustomSize = !isCustomItem && !coverModeActive && showsCustomSizeSetting
            let isCompact = panelW < 520
            let rowH: CGFloat = 46
            let sliderRowH: CGFloat = 48
            let customSizeH: CGFloat = 44
            let rowsTotalH: CGFloat
            if sizeOrientOnly {
                rowsTotalH = rowH * 2
            } else if isCustomItem {
                rowsTotalH = 0
            } else if coverModeActive {
                // V221 (#8): Größe + Ausrichtung + Farbe 1..N.
                rowsTotalH = rowH * CGFloat(2 + (selectedCoverItem?.colorSlotCount ?? 1))
            } else {
                rowsTotalH = rowH * 3
                    + (showBorderless ? rowH : 0)
                    + (showThickness ? rowH : 0)
                    // V215 (#7): Slider-Zeile IMMER reservieren („Papier Einstellungen
                    // nicht mehr auf der richtigen Höhe") — das Aufklappen verschiebt
                    // sonst nichts mehr, aber die Höhe bleibt immer passend.
                    + (showThickness ? sliderRowH : 0)
                    + (showCustomSize ? (customSizeH + 8) : 0)
            }

            if isCompact {
                // V110 (#6): Constant gray hero height — never jumps when settings appear/disappear!
                // V215 (#7): …aber WACHSEND, falls die Einstellungen nicht in die feste
                // Höhe passen („Papier Einstellungen nicht mehr auf der richtigen Höhe").
                // V218 (#15): „Papier nicht mehr mittig von der Höhe her" — die
                // Einstellungen sind UNTEN verankert, der Vorschau-Block (Caption +
                // Vorschau + Typzeile) wird VERTIKAL MITTIG dazwischen gesetzt.
                let topCapY: CGFloat = 16 + segShift
                // V219 (#9/#10): `topCapY` trägt das Segment-SHIFT bereits — das
                // zweite `segReserve` machte das Band ~46 pt zu hoch („Umschlag zu
                // riesig", „Optionen nicht höhenmittig"). Reserve ist hier MITGEZÄHLT.
                let settingsBlockH = isCustomItem ? 0 : (22 + rowsTotalH)
                let settingsBandH = max(120, settingsBlockH + 24)
                let grayH: CGFloat = max(564, topCapY + 18 + 8 + 162 + 8 + 18 + 10 + settingsBandH)
                // V219 (#9/#10): „Optionen höhenmäßig NICHT mittig (oben)" — das
                // Einstellungen-Band ist jetzt VERTIKAL MITTIG im Restbereich.
                let blockH: CGFloat = 18 + 8 + 162 + 8 + 18
                let settingsBandTop = topCapY + blockH
                    + max(0, round((grayH - topCapY - blockH - settingsBandH) * 0.5))
                let blockY = topCapY + max(0, round((settingsBandTop - 10 - topCapY - blockH) * 0.5))
                heroTopCaptionLabel.frame = CGRect(x: sidePad, y: blockY, width: panelW - sidePad * 2, height: 18)
                let previewArea = CGRect(x: (panelW - 150) * 0.5, y: blockY + 26, width: 150, height: 162)
                layoutFittedPreview(heroPreviewImageView, shadowWrap: heroPreviewShadowWrap, in: previewArea)
                heroBottomTypeLabel.frame = CGRect(x: sidePad, y: previewArea.maxY + 8, width: panelW - sidePad * 2, height: 18)
                heroGraySection.frame = CGRect(x: 0, y: heroShift, width: panelW, height: grayH)
                let setY = round(settingsBandTop + (settingsBandH - settingsBlockH) * 0.5)
                noSettingsLabel.frame = CGRect(x: sidePad,
                                               y: round(settingsBandTop + (settingsBandH - 28) * 0.5),
                                               width: panelW - sidePad * 2, height: 28)
                noSettingsLabel.alpha = isCustomItem ? 1 : 0
                // V211 (#7): „Papier und Papier Einstellungen zentriert" — beide Captions
                // zentriert (vorher war „Papier Einstellungen:" linksbündig + versetzt).
                settingsCaptionLabel.frame = CGRect(x: sidePad, y: setY,
                                                    width: panelW - sidePad * 2,
                                                    height: isCustomItem ? 0 : 18)
                settingsCaptionLabel.alpha = isCustomItem ? 0 : 1
                layoutSettingsGroup(x: sidePad, y: setY + (isCustomItem ? 0 : 22),
                                    width: panelW - sidePad * 2,
                                    rowH: rowH, sliderRowH: sliderRowH, customSizeH: customSizeH,
                                    isCustomItem: isCustomItem,
                                    showBorderless: showBorderless,
                                    showThickness: showThickness,
                                    showSlider: showSlider,
                                    showCustomSize: showCustomSize, sizeOrientOnly: sizeOrientOnly)
                cursorY = grayH + heroShift
            } else {
                let leftColW = min(244, round(panelW * 0.36))
                let rightX = sidePad + leftColW + 18
                let rightW = panelW - rightX - sidePad
                // V110 (#6): Generous constant gray hero height so the rear gray area NEVER
                // resizes regardless of which template options or inline slider are visible!
                // V215 (#7): …aber WACHSEND, falls die Einstellungen nicht passen.
                let grayH: CGFloat = max(382, max(260, 22 + rowsTotalH) + 48)
                heroGraySection.frame = CGRect(x: 0, y: heroShift, width: panelW, height: grayH)

                // Left: "Papier" above, large preview centered, template type below
                let previewBoxW = min(176, leftColW - 24)
                let previewBoxH: CGFloat = 204
                let leftBlockH: CGFloat = 20 + 8 + previewBoxH + 10 + 18
                // V211 (#7): „denk dran dass Papier und Papier Einstellungen zentriert auf
                // der selben Höhe sind" — BEIDE Captions auf SELBEM y, jeweils zentriert
                // über ihrer Spalte (vorher war jede Spalte für sich vertikal zentriert).
                let rightBlockH: CGFloat = max(28, 22 + rowsTotalH)
                let capY = segShift + round((grayH - segShift - max(leftBlockH, rightBlockH)) * 0.5)
                let leftTopY = capY
                heroTopCaptionLabel.frame = CGRect(x: sidePad, y: leftTopY, width: leftColW, height: 20)
                let previewArea = CGRect(
                    x: sidePad + (leftColW - previewBoxW) * 0.5,
                    y: leftTopY + 28,
                    width: previewBoxW, height: previewBoxH)
                layoutFittedPreview(heroPreviewImageView, shadowWrap: heroPreviewShadowWrap, in: previewArea)
                heroBottomTypeLabel.frame = CGRect(
                    x: sidePad, y: previewArea.maxY + 10, width: leftColW, height: 18)

                // Right: VERTICALLY CENTERED "Papier Einstellungen:" + animated 0 <-> targetHeight rows,
                // OR vertically centered "Keine Einstellungen verfügbar." for custom/imported templates.
                noSettingsLabel.frame = CGRect(x: rightX, y: round((grayH - 28) * 0.5), width: rightW, height: 28)
                noSettingsLabel.alpha = isCustomItem ? 1 : 0
                let settingsBlockH = isCustomItem ? 0 : (22 + rowsTotalH)
                // V219 (#9/#10): „Optionen nicht höhenmäßig in der Mitte (oben)" — die
                // rechte Optionen-Spalte ist jetzt EIGENSTÄNDIG vertikal mittig
                // (vorher saß sie oben auf `capY` der linken Spalte).
                let rightTopY = segShift + round((grayH - segShift - settingsBlockH) * 0.5)
                settingsCaptionLabel.frame = CGRect(x: rightX, y: rightTopY,
                                                    width: rightW,
                                                    height: isCustomItem ? 0 : 18)
                settingsCaptionLabel.alpha = isCustomItem ? 0 : 1
                layoutSettingsGroup(x: rightX, y: rightTopY + (isCustomItem ? 0 : 22),
                                    width: rightW,
                                    rowH: rowH, sliderRowH: sliderRowH, customSizeH: customSizeH,
                                    isCustomItem: isCustomItem,
                                    showBorderless: showBorderless,
                                    showThickness: showThickness,
                                    showSlider: showSlider,
                                    showCustomSize: showCustomSize, sizeOrientOnly: sizeOrientOnly)

                cursorY = grayH + heroShift
            }
            hasCompletedInitialHeroLayout = true
        }

        // --- Lower Light Section ("Papier Vorlagen" + "Bearbeiten" + Categories) ---
        let lightStartY = cursorY
        var innerY: CGFloat = 0

        if mode == .browse {
            sectionTopDivider.frame = CGRect(x: 0, y: 0, width: panelW, height: 0.6)
            innerY = 18
            let editW: CGFloat = 112
            templatesTitleLabel.frame = CGRect(x: sidePad, y: innerY, width: panelW - sidePad * 2 - editW - 8, height: 30)
            editModeButton.frame = CGRect(x: panelW - sidePad - editW, y: innerY, width: editW, height: 30)
            innerY += 42
        } else {
            innerY = 14
        }

        // Categories
        let catsTopY = innerY
        var catY: CGFloat = 0
        let editing = (mode == .edit)
        let cardW: CGFloat = 112
        let cardH: CGFloat = 162
        let cardGap: CGFloat = 12
        let headerRowH: CGFloat = 36

        for entry in categoryEntries {
            let sectionH = headerRowH + cardH + 10
            entry.containerView.frame = CGRect(x: 0, y: catY, width: panelW, height: sectionH)
            entry.headerView.frame = CGRect(x: 0, y: 0, width: panelW, height: headerRowH)

            var hx = sidePad
            if editing {
                entry.selectCircle.frame = CGRect(x: hx, y: (headerRowH - 24) * 0.5, width: 24, height: 24)
                hx += 32
            }
            // Pin category drag handle ALWAYS to the right edge of the modal window!
            let handleW: CGFloat = 38
            entry.dragHandleButton.frame = CGRect(
                x: panelW - sidePad - handleW + 6,
                y: (headerRowH - 34) * 0.5,
                width: handleW, height: 34)

            let rightLimit = editing ? (entry.dragHandleButton.frame.minX - 6) : (panelW - sidePad)
            if editing {
                let pencilW: CGFloat = 28
                let maxTitleW = max(40, rightLimit - hx - pencilW - 4)
                let fitW = min(maxTitleW, ceil(entry.titleLabel.sizeThatFits(CGSize(width: maxTitleW, height: headerRowH)).width) + 2)
                entry.titleLabel.frame = CGRect(x: hx, y: 0, width: fitW, height: headerRowH)
                entry.renameButton.frame = CGRect(x: entry.titleLabel.frame.maxX + 4,
                                                  y: (headerRowH - 28) * 0.5,
                                                  width: pencilW, height: 28)
            } else {
                entry.titleLabel.frame = CGRect(x: hx, y: 0, width: max(40, rightLimit - hx), height: headerRowH)
            }

            // Horizontal scrolling paper cards (+ green dashed "+ Importieren" at the end in Edit mode)
            entry.cardsScroll.frame = CGRect(x: 0, y: headerRowH, width: panelW, height: cardH)
            var cx = sidePad
            for card in entry.cards {
                card.setRestingFrame(CGRect(x: cx, y: 2, width: cardW, height: cardH - 4))
                cx += cardW + cardGap
            }
            if let imp = entry.importCard {
                imp.setRestingFrame(CGRect(x: cx, y: 2, width: cardW, height: cardH - 4))
                cx += cardW + cardGap
            }
            let totalW = max(panelW, cx - cardGap + sidePad)
            entry.cardsScroll.contentSize = CGSize(width: totalW, height: cardH)
            entry.cardsScroll.isScrollEnabled = totalW > panelW + 1

            catY += sectionH + 8
        }
        categoriesContainer.frame = CGRect(x: 0, y: catsTopY, width: panelW, height: catY)
        innerY = catsTopY + catY

        // Edit mode bottom actions: "Kategorie erstellen" & red "Kategorien und Vorlagen zurücksetzen"
        if editing {
            innerY += 8
            let footerW = panelW - sidePad * 2
            let rowH: CGFloat = 50
            editFooterContainer.frame = CGRect(x: sidePad, y: innerY, width: footerW, height: rowH * 2)
            createCategoryButton.setRestingFrame(CGRect(x: 0, y: 0, width: footerW, height: rowH))
            editFooterDivider.frame = CGRect(x: 0, y: rowH, width: footerW, height: 1)
            resetAllButton.setRestingFrame(CGRect(x: 0, y: rowH, width: footerW, height: rowH))
            innerY += rowH * 2 + 28
        } else {
            innerY += 20
        }

        let lightH = max(contentRect.height - lightStartY, innerY)
        // V223 (#4): Auswahlreihe bleibt sichtbar (V222-6e zurückgenommen).
        templatesLightSection.isHidden = false
        templatesLightSection.frame = CGRect(x: 0, y: lightStartY, width: panelW, height: lightH)
        bodyScrollView.contentSize = CGSize(width: panelW, height: lightStartY + lightH)
        settingsSheetBackdrop.frame = bounds
        if settingsBubble != nil {
            layoutSettingsBubble(animated: false)
        }
    }

    private func layoutSettingsGroup(x: CGFloat, y: CGFloat, width: CGFloat,
                                     rowH: CGFloat, sliderRowH: CGFloat, customSizeH: CGFloat,
                                     isCustomItem: Bool,
                                     showBorderless: Bool,
                                     showThickness: Bool,
                                     showSlider: Bool,
                                     showCustomSize: Bool,
                                     sizeOrientOnly: Bool = false) {
        var cy = y
        let baseH: CGFloat = isCustomItem ? 0 : rowH
        let baseAlpha: CGFloat = isCustomItem ? 0 : 1

        // V221 (#8): Umschlag-Einstellungen — Größe + Ausrichtung (EXAKT wie Papier,
        // GETEILTE Properties) + Farbe 1..N darunter; Papier-Zeilen entfallen.
        if coverModeActive && !isCustomItem {
            sizeRowButton.setRestingFrame(CGRect(x: x, y: cy, width: width, height: baseH))
            sizeRowButton.alpha = baseAlpha
            sizeRowButton.isUserInteractionEnabled = true
            cy += baseH
            settingsDivider1.frame = CGRect(x: x, y: cy - 0.5, width: width, height: 1)
            settingsDivider1.alpha = 1
            orientationRowButton.setRestingFrame(CGRect(x: x, y: cy, width: width, height: baseH))
            orientationRowButton.alpha = baseAlpha
            orientationRowButton.isUserInteractionEnabled = true
            cy += baseH
            let slots = selectedCoverItem?.colorSlotCount ?? 0
            for (i, row) in coverColorRowButtons.enumerated() {
                let vis = (i < slots) ? 1.0 : 0.0
                let h = rowH * vis
                // Erste Farbzeile nutzt settingsDivider2, weitere eigene Trenner.
                if i == 0 {
                    settingsDivider2.frame = CGRect(x: x, y: cy - 0.5, width: width, height: 1)
                    settingsDivider2.alpha = vis
                } else {
                    let div = coverColorRowDividers[i]
                    div.frame = CGRect(x: x, y: cy - 0.5, width: width, height: 1)
                    div.alpha = vis
                }
                coverColorRowDividers[0].alpha = 0
                row.setRestingFrame(CGRect(x: x, y: cy, width: width, height: h))
                row.alpha = vis
                row.isUserInteractionEnabled = (i < slots)
                cy += h
            }
            colorRowButton.alpha = 0
            colorRowButton.isUserInteractionEnabled = false
            settingsDivider3.alpha = 0
            borderlessRowView.alpha = 0
            borderlessRowView.isUserInteractionEnabled = false
            settingsDivider4.alpha = 0
            lineThicknessRowButton.alpha = 0
            lineThicknessRowButton.isUserInteractionEnabled = false
            settingsDivider5.alpha = 0
            lineThicknessSliderContainer.alpha = 0
            lineThicknessSliderContainer.isUserInteractionEnabled = false
            customSizeContainer.alpha = 0
            customSizeContainer.isUserInteractionEnabled = false
            for div in [settingsDivider1, settingsDivider2, settingsDivider3, settingsDivider4, settingsDivider5] {
                heroGraySection.bringSubviewToFront(div)
            }
            for div in coverColorRowDividers { heroGraySection.bringSubviewToFront(div) }
            return
        }
        for row in coverColorRowButtons { row.alpha = 0; row.isUserInteractionEnabled = false }
        for div in coverColorRowDividers { div.alpha = 0 }

        sizeRowButton.setRestingFrame(CGRect(x: x, y: cy, width: width, height: baseH))
        sizeRowButton.alpha = baseAlpha
        sizeRowButton.isUserInteractionEnabled = !isCustomItem
        cy += baseH

        settingsDivider1.frame = CGRect(x: x, y: cy - 0.5, width: width, height: 1)
        settingsDivider1.alpha = baseAlpha

        orientationRowButton.setRestingFrame(CGRect(x: x, y: cy, width: width, height: baseH))
        orientationRowButton.alpha = baseAlpha
        orientationRowButton.isUserInteractionEnabled = !isCustomItem
        cy += baseH

        settingsDivider2.frame = CGRect(x: x, y: cy - 0.5, width: width, height: 1)
        settingsDivider2.alpha = sizeOrientOnly ? 0 : baseAlpha // V238 (#12)

        // V238 (#12): Beim verwaisten Import entfällt die Farbzeile komplett.
        let colorH: CGFloat = sizeOrientOnly ? 0 : baseH
        colorRowButton.setRestingFrame(CGRect(x: x, y: cy, width: width, height: colorH))
        colorRowButton.alpha = sizeOrientOnly ? 0 : baseAlpha
        colorRowButton.isUserInteractionEnabled = !isCustomItem && !sizeOrientOnly
        cy += colorH

        // V110 (#6): `"Ohne Rand"` row with dedicated top divider (`settingsDivider3`) and 0 <-> rowH animation
        let borderlessH: CGFloat = showBorderless ? rowH : 0
        settingsDivider3.frame = CGRect(x: x, y: cy - 0.5, width: width, height: 1)
        settingsDivider3.alpha = showBorderless ? 1 : 0
        borderlessRowView.frame = CGRect(x: x, y: cy, width: width, height: borderlessH)
        borderlessRowView.alpha = showBorderless ? 1 : 0
        borderlessRowView.isUserInteractionEnabled = showBorderless
        let swW: CGFloat = 52
        let swH: CGFloat = 30
        borderlessLabel.frame = CGRect(x: 18, y: (borderlessH - rowH) * 0.5,
                                       width: max(60, width - swW - 38), height: rowH)
        borderlessSwitch.frame = CGRect(x: width - swW - 14, y: (borderlessH - swH) * 0.5,
                                        width: swW, height: swH)
        cy += borderlessH

        // V110 (#6): `"Dicke der Linien"` dropdown row with dedicated top divider (`settingsDivider4`)
        let thicknessH: CGFloat = showThickness ? rowH : 0
        settingsDivider4.frame = CGRect(x: x, y: cy - 0.5, width: width, height: 1)
        settingsDivider4.alpha = showThickness ? 1 : 0
        lineThicknessRowButton.setRestingFrame(CGRect(x: x, y: cy, width: width, height: thicknessH))
        lineThicknessRowButton.alpha = showThickness ? 1 : 0
        lineThicknessRowButton.isUserInteractionEnabled = showThickness
        cy += thicknessH

        // V110 (#6): Expandable inline slider directly under `"Dicke der Linien"` with top divider (`settingsDivider5`)
        let curSliderH: CGFloat = showSlider ? sliderRowH : 0
        settingsDivider5.frame = CGRect(x: x, y: cy - 0.5, width: width, height: 1)
        settingsDivider5.alpha = showSlider ? 1 : 0
        lineThicknessSliderContainer.frame = CGRect(x: x, y: cy, width: width, height: curSliderH)
        lineThicknessSliderContainer.alpha = showSlider ? 1 : 0
        lineThicknessSliderContainer.isUserInteractionEnabled = showSlider
        lineThicknessSlider.frame = CGRect(x: 16, y: (curSliderH - 30) * 0.5,
                                           width: max(80, width - 32), height: 30)
        cy += curSliderH

        // Custom cm fields (animates 0 <-> customSizeH below the settings group)
        let customGap: CGFloat = showCustomSize ? 8 : 0
        let curCustomH: CGFloat = showCustomSize ? customSizeH : 0
        customSizeContainer.frame = CGRect(x: x, y: cy + customGap, width: width, height: curCustomH)
        customSizeContainer.alpha = showCustomSize ? 1 : 0
        customSizeContainer.isUserInteractionEnabled = showCustomSize
        if showCustomSize {
            layoutCmFields(in: customSizeContainer,
                           wLbl: customWidthLabel, wField: customWidthField,
                           timesLbl: customTimesLabel,
                           hLbl: customHeightLabel, hField: customHeightField)
        }

        // Keep all 5 crisp 1pt dividers strictly above the white row surfaces.
        for div in [settingsDivider1, settingsDivider2, settingsDivider3, settingsDivider4, settingsDivider5] {
            heroGraySection.bringSubviewToFront(div)
        }
    }

    private func layoutImportPreviewContent(width: CGFloat, viewportHeight: CGFloat) {
        let sidePad: CGFloat = 28
        let maxPreviewH = max(200, min(320, viewportHeight - 280))
        let fullPreviewArea = CGRect(
            x: sidePad,
            y: 22,
            width: width - sidePad * 2,
            height: maxPreviewH)
        // V109 (#7): Scale the import preview proportionally to the chosen physical paper size
        // relative to A4 (297mm long edge) so switching e.g. A5 <-> A7 visibly changes page size!
        if let draft = pendingImportDraft {
            let mm = draft.resolvedPhysicalMM
            let longSideMM = max(mm.width, mm.height)
            let physicalScale = max(0.38, min(1.0, longSideMM / 297.0))
            let scaledW = fullPreviewArea.width * physicalScale
            let scaledH = fullPreviewArea.height * physicalScale
            let scaledArea = CGRect(
                x: fullPreviewArea.midX - scaledW * 0.5,
                y: fullPreviewArea.midY - scaledH * 0.5,
                width: scaledW, height: scaledH)
            layoutFittedPreview(importPreviewImageView, shadowWrap: importPreviewShadowWrap, in: scaledArea)
        } else {
            layoutFittedPreview(importPreviewImageView, shadowWrap: importPreviewShadowWrap, in: fullPreviewArea)
        }

        let formW = min(width - sidePad * 2, 480)
        let formX = round((width - formW) * 0.5)
        var fy = fullPreviewArea.maxY + 20
        let rowH: CGFloat = 48

        importTitleContainer.frame = CGRect(x: formX, y: fy, width: formW, height: rowH)
        importTitleCaption.frame = CGRect(x: 18, y: 0, width: 70, height: rowH)
        importTitleField.frame = CGRect(x: 92, y: 6, width: formW - 108, height: rowH - 12)
        fy += rowH

        importFormDivider.frame = CGRect(x: formX, y: fy, width: formW, height: 1)
        importSizeButton.setRestingFrame(CGRect(x: formX, y: fy, width: formW, height: rowH))
        fy += rowH

        importFormDivider2.frame = CGRect(x: formX, y: fy, width: formW, height: 1)
        importOrientationButton.setRestingFrame(CGRect(x: formX, y: fy, width: formW, height: rowH))
        fy += rowH

        importFormDivider3.frame = CGRect(x: formX, y: fy, width: formW, height: 1)
        importDominantColorContainer.frame = CGRect(x: formX, y: fy, width: formW, height: rowH)
        importDominantColorTitle.frame = CGRect(x: 18, y: 0, width: 130, height: rowH)
        let hexW: CGFloat = 76
        importDominantColorValue.frame = CGRect(x: formW - hexW - 18, y: 0, width: hexW, height: rowH)
        importDominantColorDot.frame = CGRect(x: importDominantColorValue.frame.minX - 24,
                                              y: (rowH - 18) * 0.5,
                                              width: 18, height: 18)
        fy += rowH

        if !importCustomSizeContainer.isHidden {
            fy += 10
            importCustomSizeContainer.frame = CGRect(x: formX, y: fy, width: formW, height: 46)
            layoutCmFields(in: importCustomSizeContainer,
                           wLbl: importCustomWLabel, wField: importCustomWField,
                           timesLbl: importCustomTimesLabel,
                           hLbl: importCustomHLabel, hField: importCustomHField)
            fy += 46
        }
        importScrollView.contentSize = CGSize(width: width, height: max(viewportHeight, fy + 28))
    }

    private func layoutCmFields(in container: UIView,
                                wLbl: UILabel, wField: UITextField,
                                timesLbl: UILabel,
                                hLbl: UILabel, hField: UITextField) {
        let cw = container.bounds.width
        let ch = container.bounds.height
        let fieldW = max(56, min(84, (cw - 140) * 0.5))
        let total = 44 + fieldW + 24 + 44 + fieldW
        var sx = max(12, (cw - total) * 0.5)
        wLbl.frame = CGRect(x: sx, y: 0, width: 42, height: ch); sx += 44
        wField.frame = CGRect(x: sx, y: (ch - 30) * 0.5, width: fieldW, height: 30); sx += fieldW + 4
        timesLbl.frame = CGRect(x: sx, y: 0, width: 16, height: ch); sx += 20
        hLbl.frame = CGRect(x: sx, y: 0, width: 42, height: ch); sx += 44
        hField.frame = CGRect(x: sx, y: (ch - 30) * 0.5, width: fieldW, height: 30)
    }

    private func layoutFittedPreview(_ imageView: UIImageView,
                                     shadowWrap: UIView,
                                     in area: CGRect) {
        if let img = imageView.image, img.size.width > 0, img.size.height > 0 {
            let ratio = img.size.width / img.size.height
            let fitW: CGFloat
            let fitH: CGFloat
            if area.width / max(1, area.height) > ratio {
                fitH = area.height
                fitW = fitH * ratio
            } else {
                fitW = area.width
                fitH = fitW / ratio
            }
            shadowWrap.frame = CGRect(
                x: area.minX + (area.width - fitW) * 0.5,
                y: area.minY + (area.height - fitH) * 0.5,
                width: fitW, height: fitH)
        } else {
            shadowWrap.frame = area
        }
        imageView.frame = shadowWrap.bounds
        shadowWrap.layer.shadowPath = UIBezierPath(
            roundedRect: shadowWrap.bounds,
            cornerRadius: imageView.layer.cornerRadius).cgPath
    }

    // MARK: - Present / Dismiss

    func presentAnimated(in host: UIView) {
        frame = host.bounds
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.addSubview(self)
        setNeedsLayout()
        layoutIfNeeded()
        // V110 (#5): Unified centered modal presentation — pure opacity fade, no scale transform.
        backdropView.alpha = 0
        panel.alpha = 0
        panel.transform = .identity
        UIView.animate(withDuration: 0.22, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
            self.backdropView.alpha = 1
            self.panel.alpha = 1
        }
    }

    func dismissAnimated(completion: (() -> Void)? = nil) {
        paperDragAutoScrollLink?.invalidate()
        paperDragAutoScrollLink = nil
        endEditing(true)
        // V154 (P6): a hosted settings bubble must not outlive its overlay.
        dismissSettingsWindow(animated: false)
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseIn]) {
            self.backdropView.alpha = 0
            self.panel.alpha = 0
        } completion: { _ in
            self.removeFromSuperview()
            completion?()
        }
    }

    // MARK: - Actions

    @objc private func backdropTappedBounce() {
        // V110 (#5): Tapping dimmed backdrop never dismisses or scales centered modals.
        endEditing(true)
        // V157 (P6): ...but it DOES close the open settings bubble.
        dismissSettingsWindow(animated: true)
    }

    @objc private func closeTapped() {
        // V158 (P6): a hosted settings window closes with its classic
        // animation before the overlay itself slides away.
        dismissSettingsWindow(animated: false)
        dismissAnimated { [weak self] in
            self?.onDismiss?()
        }
    }

    @objc private func confirmTapped() {
        // V158 (P6): a hosted settings window closes with its classic
        // animation before the overlay confirms and slides away.
        dismissSettingsWindow(animated: false)
        let desc = currentDescriptor
        PageTemplateStore.shared.recordUsed(desc)
        // V224 (#2): auch Umschläge merken („Empfohlen … auch Umschläge merken").
        if coverModeActive, let cover = selectedCoverItem, !cover.isNoCover {
            CoverTemplateStore.shared.recordUsed(cover)
        }
        dismissAnimated { [weak self] in
            self?.confirmIsCover = self?.coverModeActive ?? false
            self?.onConfirm?(desc)
            self?.onDismiss?()
        }
    }

    /// V187 (#10): When opened directly from Settings -> "Vorlagen verwalten", start
    /// straight in `.edit` mode and dismiss the entire overlay on tapping the top-left green checkmark.
    var closesOverlayOnExitEditMode: Bool = false

    func startInDirectEditMode() {
        closesOverlayOnExitEditMode = true
        transitionMode(to: .edit, animated: false)
    }

    @objc private func enterEditModeTapped() {
        dismissSettingsWindow(animated: true)
        transitionMode(to: .edit, animated: true)
    }

    @objc private func exitEditModeTapped() {
        if closesOverlayOnExitEditMode {
            dismissSettingsWindow(animated: false)
            dismissAnimated { [weak self] in
                self?.onDismiss?()
            }
            return
        }
        transitionMode(to: .browse, animated: true)
    }

    @objc private func deleteSelectedTapped() {
        let count = totalSelectedEditCount
        guard count > 0 else { return }
        let catsToDelete = selectedEditCategoryIDs
        let itemsToDelete = selectedEditItemsByCategory

        let performDeletion = { [weak self] in
            guard let self else { return }
            if self.coverModeActive {
                // V206 (#6): Umschlag-Auswahl wird am UMSCHLAG-Store gelöscht (vorher
                // landete die Auswahl im Papier-Store — „bearbeitet die Papier-Vorlagen").
                let mapped = itemsToDelete.mapValues { ids in
                    Set(ids.compactMap { UUID(uuidString: $0) })
                }
                CoverTemplateStore.shared.delete(categoryIDs: catsToDelete,
                                                 itemIDsByCategory: mapped)
                self.selectedEditCategoryIDs.removeAll()
                self.selectedEditItemsByCategory.removeAll()
                if let sel = self.selectedCoverItem,
                   !CoverTemplateStore.shared.categories.flatMap(\.items).contains(where: { $0.id == sel.id }) {
                    self.selectedCoverItem = CoverTemplateStore.shared.categories
                        .flatMap(\.items).first(where: { !$0.isNoCover })
                }
            } else {
                PageTemplateStore.shared.deleteSelected(
                    categoryIDs: catsToDelete,
                    itemsByCategory: itemsToDelete)
                self.selectedEditCategoryIDs.removeAll()
                self.selectedEditItemsByCategory.removeAll()
                let allRemaining = PageTemplateStore.shared.categories.flatMap(\.items)
                if !allRemaining.contains(where: { $0.id == self.selectedItem.id }) {
                    self.selectedItem = allRemaining.first ?? .builtIn(.blank)
                }
            }
            self.rebuildCategorySections()
            self.refreshHeroAndSettings()
            self.setNeedsLayout()
        }

        guard let presenter = resolvedPresenter else {
            performDeletion()
            return
        }
        let alert = UIAlertController(
            title: "Auswahl löschen?",
            message: count == 1
                ? "Das ausgewählte Element wird dauerhaft entfernt."
                : "\(count) ausgewählte Elemente werden dauerhaft entfernt.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Löschen", style: .destructive) { _ in
            performDeletion()
        })
        presenter.present(alert, animated: true)
    }

    @objc private func createCategoryTapped() {
        guard let presenter = resolvedPresenter else { return }
        let alert = UIAlertController(title: "Kategorie erstellen", message: nil, preferredStyle: .alert)
        alert.addTextField { tf in
            tf.placeholder = "Name der Kategorie"
            tf.autocapitalizationType = .sentences
        }
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Erstellen", style: .default) { [weak self] _ in
            let name = alert.textFields?.first?.text ?? ""
            PageTemplateStore.shared.addCategory(name: name)
            self?.rebuildCategorySections()
            self?.setNeedsLayout()
            self?.layoutIfNeeded()
        })
        presenter.present(alert, animated: true)
    }

    @objc private func resetAllTapped() {
        guard !PageTemplateStore.shared.isAtDefaultState else { return }
        let doReset = { [weak self] in
            guard let self else { return }
            PageTemplateStore.shared.resetCategoriesToDefault()
            self.selectedEditCategoryIDs.removeAll()
            self.selectedEditItemsByCategory.removeAll()
            self.selectedItem = .builtIn(.blank)
            self.rebuildCategorySections()
            self.refreshHeroAndSettings()
            self.setNeedsLayout()
        }
        guard let presenter = resolvedPresenter else {
            doReset()
            return
        }
        let alert = UIAlertController(
            title: "Kategorien und Vorlagen zurücksetzen?",
            message: "Alle eigenen Kategorien, Namen, Reihenfolgen und importierten Vorlagen werden auf den Ursprungszustand zurückgesetzt.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Zurücksetzen", style: .destructive) { _ in
            doReset()
        })
        presenter.present(alert, animated: true)
    }

    // MARK: - In-Modal "Vorlage importieren" Actions

    @objc private func importBackTapped() {
        pendingImportDraft = nil
        transitionMode(to: .edit, animated: true)
    }

    @objc private func importConfirmTapped() {
        guard let draft = pendingImportDraft else { return }
        endEditing(true)
        let physicalMM = draft.resolvedPhysicalMM
        // V109 (#7): Composite the imported image cleanly onto the chosen paper aspect & orientation
        // (filled with its extracted dominant background color if margins are needed).
        let targetAspect = max(0.2, min(4.0, physicalMM.height / max(1, physicalMM.width)))
        let naturalAspect = draft.image.size.height / max(1, draft.image.size.width)
        let finalImage: UIImage = abs(targetAspect - naturalAspect) > 0.02
            ? compositeImportedImage(for: draft, maxCanvasSide: 1400)
            : draft.image
        let item = PageTemplateStore.shared.addCustomTemplate(
            image: finalImage,
            title: draft.title,
            physicalMM: physicalMM,
            dominantColorHex: draft.dominantColorHex,
            toCategory: draft.categoryID)
        selectedItem = item
        pendingImportDraft = nil
        transitionMode(to: .edit, animated: true)
    }

    @objc private func importTitleEdited() {
        pendingImportDraft?.title = importTitleField.text ?? ""
    }

    @objc private func importCustomDimEdited() {
        func parseCM(_ text: String?) -> Double? {
            guard let t = text?.replacingOccurrences(of: ",", with: "."),
                  let v = Double(t), v >= 7.0, v <= 50.0 else { return nil }
            return v * 10.0
        }
        if let w = parseCM(importCustomWField.text) { pendingImportDraft?.customWidthMM = w }
        if let h = parseCM(importCustomHField.text) { pendingImportDraft?.customHeightMM = h }
        refreshImportPreviewUI()
        setNeedsLayout()
    }

    // MARK: - Color Picker & Custom Dimensions Delegates

    func colorPickerViewController(_ viewController: UIColorPickerViewController,
                                   didSelect color: UIColor,
                                   continuously: Bool) {
        let hex = PaperHexColor.hexString(from: color)
        // V221 (#8): Apple-Farbwähler für Umschlag-Farbe 1/2/3 (Regenbogenkreis).
        if let slot = coverColorPickerSlot {
            applyCoverColor(hex: hex, slot: slot)
            return
        }
        customColorHex = hex
        PageTemplateStore.shared.lastCustomPaperColorHex = hex
        selectedColor = .custom
        if let colorWin = activeSettingsWindow as? TemplatePaperColorWindow {
            colorWin.updateSelection(selected: .custom, customColor: color)
        }
        refreshHeroAndSettings()
        refreshAllCategoryPreviews()
    }

    @objc private func customDimensionEdited() {
        func parseCM(_ text: String?) -> Double? {
            guard let t = text?.replacingOccurrences(of: ",", with: "."),
                  let v = Double(t), v >= 7.0, v <= 50.0 else { return nil }
            return v * 10.0
        }
        var changed = false
        if let w = parseCM(customWidthField.text) { customWidthMM = w; changed = true }
        if let h = parseCM(customHeightField.text) { customHeightMM = h; changed = true }
        if changed {
            selectedOrientation = customWidthMM > customHeightMM ? .landscape : .portrait
            refreshHeroAndSettings()
            refreshAllCategoryPreviews()
        }
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    // MARK: - Rename Alerts

    private var resolvedPresenter: UIViewController? {
        if let hostViewController { return hostViewController }
        var r: UIResponder? = next
        while let curr = r {
            if let vc = curr as? UIViewController { return vc }
            r = curr.next
        }
        return window?.rootViewController
    }

    private func promptRenameCategory(catID: String, currentName: String) {
        guard let presenter = resolvedPresenter else { return }
        let alert = UIAlertController(title: "Kategorie umbenennen", message: nil, preferredStyle: .alert)
        alert.addTextField { tf in tf.text = currentName }
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Speichern", style: .default) { [weak self] _ in
            let name = alert.textFields?.first?.text ?? ""
            if self?.coverModeActive == true {
                CoverTemplateStore.shared.renameCategory(id: catID, to: name)
            } else {
                PageTemplateStore.shared.renameCategory(id: catID, to: name)
            }
            self?.rebuildCategorySections()
            self?.setNeedsLayout()
        })
        presenter.present(alert, animated: true)
    }

    private func promptRenameTemplate(itemID: String, categoryID: String, currentTitle: String) {
        guard let presenter = resolvedPresenter else { return }
        let alert = UIAlertController(title: "Vorlage umbenennen", message: nil, preferredStyle: .alert)
        alert.addTextField { tf in tf.text = currentTitle }
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Speichern", style: .default) { [weak self] _ in
            let name = alert.textFields?.first?.text ?? ""
            if self?.coverModeActive == true, let uuid = UUID(uuidString: itemID) {
                CoverTemplateStore.shared.renameItem(categoryID: categoryID, itemID: uuid, to: name)
            } else {
                PageTemplateStore.shared.renameTemplate(itemID: itemID, inCategory: categoryID, to: name)
            }
            if self?.selectedItem.id == itemID, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                self?.selectedItem.title = name.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            self?.rebuildCategorySections()
            self?.refreshHeroAndSettings()
            self?.setNeedsLayout()
        })
        presenter.present(alert, animated: true)
    }
}
