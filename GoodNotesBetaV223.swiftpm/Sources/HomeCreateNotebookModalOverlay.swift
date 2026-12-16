import UIKit
import PhotosUI
import UniformTypeIdentifiers
import PDFKit

// MARK: - V191 (#19): Redesigned 3-Element "Notizbuch erstellen" Modal
// Contains ONLY 3 items:
//   1. Top: Notebook Name field (plus Liquid Glass ✕ and green ✓ confirm)
//   2. Bottom-left: "Umschlag" card -> pushes editable CoverTemplatesOverlayView INSIDE the modal
//   3. Bottom-right: "Papier" card -> pushes the EXACT original editable MoreTemplatesOverlayView INSIDE the modal

final class HomeCreateNotebookModalOverlay: UIView, UITextFieldDelegate,
                                            PHPickerViewControllerDelegate,
                                            UIDocumentPickerDelegate {
    var onCreateNotebook: ((_ name: String, _ template: PageTemplateDescriptor, _ coverImage: UIImage?) -> Void)?
    var onDismiss: (() -> Void)?
    weak var hostViewController: UIViewController?

    private var selectedPaperTemplate: PageTemplateDescriptor
    private var selectedCover: CoverTemplateDescriptor

    private let backdropView = UIView()
    private let panelShadow = UIView()
    private let panelClip = UIView()

    // Root 3-element summary view
    private let summaryContainer = UIView()
    private let headerBar = UIView()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let confirmButton = GlassCloseButton(frame: .zero)
    private let titleLabel = UILabel()
    private let headerDivider = UIView()

    // Element 1: Name
    private let nameCard = UIView()
    private let nameCaption = UILabel()
    private let nameField = UITextField()

    // Element 2 & 3: Umschlag & Papier side by side
    private let coverChoiceCard = NotebookChoiceCard(title: "Umschlag")
    private let paperChoiceCard = NotebookChoiceCard(title: "Papier")

    // Active pushed sub-picker (inside `panelClip`!)
    private var activePaperOverlay: MoreTemplatesOverlayView?
    // V223 (#4f): der Umschlag-Picker ist jetzt dieselbe „neue Version" (`MoreTemplatesOverlayView`)
    // wie der Papier-Picker — nicht mehr die alte `CoverTemplatesOverlayView`.
    private var activeCoverOverlay: MoreTemplatesOverlayView?
    private var pendingPaperImportCategoryID: String?

    init() {
        // V191 (#19) Paper defaults: Leer (.blank), Hochformat (.portrait), thickness 1.0,
        // ohne Rand (borderless = true), color = last chosen template color, size = last chosen size!
        let lastTpl = DocumentLibraryStore.shared.lastUsedNotebookTemplate
        let presetSize = lastTpl.paperSize
        let portraitDims: (width: Double, height: Double)
        if presetSize == .custom {
            let lo = min(lastTpl.widthMillimeters, lastTpl.heightMillimeters)
            let hi = max(lastTpl.widthMillimeters, lastTpl.heightMillimeters)
            portraitDims = (max(20, lo), max(20, hi))
        } else {
            portraitDims = presetSize.dimensions(for: .portrait)
        }
        self.selectedPaperTemplate = PageTemplateDescriptor(
            paperSize: presetSize,
            widthMillimeters: portraitDims.width,
            heightMillimeters: portraitDims.height,
            orientation: .portrait,
            pattern: .blank,
            paperColor: lastTpl.paperColor,
            importedImageID: nil,
            customColorHex: lastTpl.customColorHex,
            customTitle: nil,
            borderless: true,
            lineWidthMultiplier: 1.0
        )
        // V203 (#8): the cover is MANDATORY ("Umschlag-Auswahl ist Pflicht, ohne geht nicht")
        // and the default is a green, app-matching cover.
        let lastCover = CoverTemplateStore.shared.lastUsedCover
        self.selectedCover = lastCover.isNoCover
            ? CoverTemplateDescriptor(title: "Grün", kind: .editorialMinimal,
                                      colorHex1: "2E7D32", colorHex2: "66BB6A", colorHex3: "F2F5EE")
            : lastCover
        super.init(frame: .zero)
        buildUI()
        refreshCardPreviews()
    }

    required init?(coder: NSCoder) { fatalError("Use init()") }

    private func buildUI() {
        backgroundColor = .clear

        backdropView.backgroundColor = UIColor.black.withAlphaComponent(0.36)
        addSubview(backdropView)

        panelShadow.backgroundColor = .clear
        panelShadow.layer.shadowColor = UIColor.black.cgColor
        panelShadow.layer.shadowOpacity = 0.24
        panelShadow.layer.shadowRadius = 26
        panelShadow.layer.shadowOffset = CGSize(width: 0, height: 12)
        addSubview(panelShadow)

        panelClip.backgroundColor = AppTheme.surface
        panelClip.layer.cornerRadius = 28
        panelClip.layer.cornerCurve = .continuous
        panelClip.clipsToBounds = true
        panelShadow.addSubview(panelClip)

        summaryContainer.backgroundColor = AppTheme.surface
        panelClip.addSubview(summaryContainer)

        headerBar.backgroundColor = AppTheme.surface
        summaryContainer.addSubview(headerBar)

        closeButton.setSymbol(name: "xmark", pointSize: 13.5, weight: .semibold)
        closeButton.accessibilityLabel = "Schließen"
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        headerBar.addSubview(closeButton)

        confirmButton.setSymbol(name: "checkmark", pointSize: 13.5, weight: .bold)
        confirmButton.applyTintedGlass(background: AppTheme.penSelection, foreground: .white)
        confirmButton.accessibilityLabel = "Notizbuch erstellen"
        confirmButton.addTarget(self, action: #selector(confirmTapped), for: .touchUpInside)
        headerBar.addSubview(confirmButton)

        titleLabel.text = "Notizbuch erstellen"
        titleLabel.font = AppTheme.futuraDemi(18)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        headerBar.addSubview(titleLabel)

        headerDivider.backgroundColor = AppTheme.border
        headerBar.addSubview(headerDivider)

        // Item 1: Name — V204 (#7g): DÜNNERE Textbox, EXAKT wie im „Ordner erstellen"-Dialog
        // (zentriert, corner 13, Rahmen 1.0, kein Caption-Kasten drumherum).
        nameCard.backgroundColor = .clear
        nameCard.layer.borderWidth = 0
        summaryContainer.addSubview(nameCard)

        nameCaption.isHidden = true

        nameField.delegate = self
        nameField.font = AppTheme.futuraDemi(16)
        nameField.backgroundColor = AppTheme.modeRest
        nameField.layer.cornerRadius = 13
        nameField.layer.cornerCurve = .continuous
        nameField.layer.borderWidth = 1.0
        nameField.layer.borderColor = AppTheme.border.cgColor
        nameField.textColor = AppTheme.ink
        nameField.tintColor = AppTheme.penSelection
        nameField.textAlignment = .center
        nameField.returnKeyType = .done
        nameField.clearButtonMode = .whileEditing
        nameField.attributedPlaceholder = NSAttributedString(
            string: "Unbenanntes Notizbuch",
            attributes: [.foregroundColor: UIColor.tertiaryLabel, .font: AppTheme.futuraDemi(15.5)]
        )
        nameCard.addSubview(nameField)

        // Item 2: Umschlag
        coverChoiceCard.addTarget(self, action: #selector(openCoverPicker), for: .touchUpInside)
        summaryContainer.addSubview(coverChoiceCard)

        // Item 3: Papier
        // V207 (#6b): Schatten NUR am Umschlag — die Papier-Kachel bleibt schattenlos.
        // V210 (#7): BEIDE Karten mit grauem Schatten (Vorlagen-Fenster-Werte);
        // die Papier-Karte rundet links OBEN/UNTEN ab (alle Ecken).
        paperChoiceCard.roundsAllCorners = true
        paperChoiceCard.addTarget(self, action: #selector(openPaperPicker), for: .touchUpInside)
        summaryContainer.addSubview(paperChoiceCard)
    }

    private func refreshCardPreviews() {
        let scale = max(2.0, traitCollection.displayScale)
        let coverImg = CoverTemplateRenderer.previewImage(
            for: selectedCover,
            boundingBox: CGSize(width: 170, height: 220),
            scale: scale
        )
        // V203 (#8b): just the chosen name under the card ("unter Papier steht Leer").
        // V207 (#6c): kein „Ohne Umschlag" mehr — nur noch der Titel.
        let coverSub = selectedCover.title
        coverChoiceCard.update(image: coverImg, subtitle: coverSub)

        let paperImg = PageTemplateRenderer.previewImage(
            for: selectedPaperTemplate,
            boundingBox: CGSize(width: 170, height: 220),
            scale: scale
        )
        let paperName = selectedPaperTemplate.customTitle ?? selectedPaperTemplate.pattern.title
        paperChoiceCard.update(image: paperImg, subtitle: paperName)
    }

    // MARK: - Embedded Pickers (Slide inside `panelClip`!)

    @objc private func openPaperPicker() {
        endEditing(true)
        HomePencilHaptics.tap(in: paperChoiceCard)
        guard activePaperOverlay == nil, activeCoverOverlay == nil else { return }

        let picker = MoreTemplatesOverlayView(initialTemplate: selectedPaperTemplate)
        picker.hostViewController = hostViewController
        picker.isEmbeddedInModal = true
        picker.onEmbeddedBack = { [weak self, weak picker] chosen in
            guard let self, let picker else { return }
            self.selectedPaperTemplate = chosen
            DocumentLibraryStore.shared.lastUsedNotebookTemplate = chosen
            self.refreshCardPreviews()
            self.popSubOverlay(picker) {
                if self.activePaperOverlay === picker { self.activePaperOverlay = nil }
            }
        }
        picker.onEmbeddedClose = { [weak self] in
            self?.closeTapped()
        }
        picker.onRequestImportTemplate = { [weak self] source, categoryID in
            self?.pendingPaperImportCategoryID = categoryID
            switch source {
            case .photoLibrary, .takePhoto, .scanDocuments:
                self?.openPaperPhotoPicker()
            case .importFile:
                self?.openPaperDocumentPicker()
            case .pasteboard:
                if let img = UIPasteboard.general.image {
                    self?.activePaperOverlay?.beginImportPreview(
                        image: img, suggestedTitle: "Eigene Vorlage", suggestedSizeMM: nil, categoryID: categoryID)
                }
            }
        }
        activePaperOverlay = picker
        pushSubOverlay(picker)
    }

    @objc private func openCoverPicker() {
        endEditing(true)
        HomePencilHaptics.tap(in: coverChoiceCard)
        guard activeCoverOverlay == nil, activePaperOverlay == nil else { return }

        // V223 (#4f): „da ist das Fenster noch die richtig alte, hässliche Version.
        // Nimm da auch die neue Version, also kopiere exakt die neue Version, statt da
        // irgendwas manuell zu ändern" — EXAKT der Papier-Picker (`MoreTemplatesOverlayView`,
        // eingebettet), nur im Umschlag-Modus gestartet.
        let picker = MoreTemplatesOverlayView(initialTemplate: selectedPaperTemplate)
        picker.hostViewController = hostViewController
        picker.isEmbeddedInModal = true
        picker.startInCoverMode(initialCover: selectedCover)
        picker.onEmbeddedCoverBack = { [weak self, weak picker] chosen in
            guard let self, let picker else { return }
            // V203 (#8): a cover is Pflicht — "Kein Umschlag" can never be chosen.
            self.selectedCover = chosen.isNoCover ? self.selectedCover : chosen
            self.refreshCardPreviews()
            self.popSubOverlay(picker) {
                if self.activeCoverOverlay === picker { self.activeCoverOverlay = nil }
            }
        }
        picker.onEmbeddedClose = { [weak self] in
            self?.closeTapped()
        }
        activeCoverOverlay = picker
        pushSubOverlay(picker)
    }

    private func pushSubOverlay(_ overlay: UIView) {
        let b = panelClip.bounds
        // V204 (#7b): ECHTE Rechts-nach-links-Rutsch-Animation — alles rutscht nach links
        // hinaus, von rechts kommt der neue Inhalt hinterher (kein Fade/24%-Versatz).
        summaryContainer.layer.removeAllAnimations()
        overlay.frame = b.offsetBy(dx: b.width, dy: 0)
        panelClip.addSubview(overlay)
        overlay.layoutIfNeeded()
        UIView.animate(withDuration: 0.32, delay: 0,
                       options: [.curveEaseInOut, .beginFromCurrentState, .allowUserInteraction]) {
            overlay.frame = b
            self.summaryContainer.transform = CGAffineTransform(translationX: -b.width, y: 0)
        }
    }

    private func popSubOverlay(_ overlay: UIView, completion: @escaping () -> Void) {
        let b = panelClip.bounds
        // V204 (#7b): Rückwärts derselbe Rutsch — Picker fährt nach rechts hinaus, die
        // Übersicht kommt von links zurück.
        UIView.animate(withDuration: 0.30, delay: 0,
                       options: [.curveEaseInOut, .beginFromCurrentState, .allowUserInteraction]) {
            overlay.frame = b.offsetBy(dx: b.width, dy: 0)
            self.summaryContainer.transform = .identity
            self.summaryContainer.alpha = 1.0
        } completion: { _ in
            overlay.removeFromSuperview()
            completion()
        }
    }

    // MARK: - Paper Template Import Delegation

    private func openPaperPhotoPicker() {
        guard let host = topPresenter() else { return }
        var cfg = PHPickerConfiguration()
        cfg.filter = .images
        cfg.selectionLimit = 1
        let picker = PHPickerViewController(configuration: cfg)
        picker.delegate = self
        host.present(picker, animated: true)
    }

    private func openPaperDocumentPicker() {
        guard let host = topPresenter() else { return }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.image, .pdf], asCopy: true)
        picker.delegate = self
        host.present(picker, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let item = results.first?.itemProvider, item.canLoadObject(ofClass: UIImage.self) else { return }
        let catID = pendingPaperImportCategoryID ?? "custom"
        item.loadObject(ofClass: UIImage.self) { [weak self] obj, _ in
            guard let img = obj as? UIImage else { return }
            DispatchQueue.main.async {
                self?.activePaperOverlay?.beginImportPreview(
                    image: img, suggestedTitle: "Eigene Vorlage", suggestedSizeMM: nil, categoryID: catID)
            }
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        let catID = pendingPaperImportCategoryID ?? "custom"
        let title = url.deletingPathExtension().lastPathComponent
        if url.pathExtension.lowercased() == "pdf",
           let doc = PDFDocument(url: url),
           let page = doc.page(at: 0) {
            let box = page.bounds(for: .mediaBox)
            // V197 (#4): ORIGINAL quality (was a fixed 1800 px raster — visibly soft).
            let scale: CGFloat = min(12.0, 6144.0 / max(1, max(box.width, box.height)))
            let size = CGSize(width: max(80, round(box.width * scale)),
                              height: max(80, round(box.height * scale)))
            let img = UIGraphicsImageRenderer(size: size).image { r in
                UIColor.white.setFill()
                r.fill(CGRect(origin: .zero, size: size))
                let ctx = r.cgContext
                ctx.translateBy(x: 0, y: size.height)
                ctx.scaleBy(x: scale, y: -scale)
                ctx.translateBy(x: -box.minX, y: -box.minY)
                page.draw(with: .mediaBox, to: ctx)
            }
            let mmSize = CGSize(width: box.width * 25.4 / 72.0, height: box.height * 25.4 / 72.0)
            activePaperOverlay?.beginImportPreview(
                image: img, suggestedTitle: title, suggestedSizeMM: mmSize, categoryID: catID)
        } else if let img = UIImage(contentsOfFile: url.path) {
            activePaperOverlay?.beginImportPreview(
                image: img, suggestedTitle: title, suggestedSizeMM: nil, categoryID: catID)
        }
    }

    private func topPresenter() -> UIViewController? {
        guard var top = hostViewController ?? window?.rootViewController else { return nil }
        while let presented = top.presentedViewController { top = presented }
        return top
    }

    // MARK: - Present / Dismiss / Confirm

    /// V203 (#8d): THE unified centered window animation — pure opacity fade, no scale
    /// ("Öffnen/Schließen animiert falsch → wie alle anderen Fenster").
    func presentAnimated() {
        layoutIfNeeded()
        backdropView.alpha = 0
        panelShadow.alpha = 0
        panelShadow.transform = .identity
        UIView.animate(withDuration: 0.22, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
            self.backdropView.alpha = 1
            self.panelShadow.alpha = 1
        }
    }

    func dismissAnimated(completion: @escaping () -> Void) {
        endEditing(true)
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseIn]) {
            self.backdropView.alpha = 0
            self.panelShadow.alpha = 0
        } completion: { _ in
            self.removeFromSuperview()
            completion()
        }
    }

    @objc private func closeTapped() {
        HomePencilHaptics.tap(in: closeButton)
        dismissAnimated { [weak self] in self?.onDismiss?() }
    }

    @objc private func confirmTapped() {
        // V205 (#7e): der Umschlag MUSS als Seite 1 entstehen („Mir reicht's: Umschlag =
        // Seite 1. Dann Schreibblatt."). Kein stiller Abbruch und KEIN nil-Cover mehr —
        // im Zweigefall greift der Default „Grün", damit createNotebook IMMER
        // Umschlag + Papier (2 Seiten) anlegt.
        HomePencilHaptics.confirmImpact(in: confirmButton)
        let rawName = (nameField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = rawName.isEmpty ? "Unbenanntes Notizbuch" : rawName
        let tpl = selectedPaperTemplate
        var coverDesc = selectedCover
        if coverDesc.isNoCover {
            coverDesc = CoverTemplateDescriptor(title: "Grün", kind: .editorialMinimal,
                                                colorHex1: "2E7D32", colorHex2: "66BB6A",
                                                colorHex3: "F2F5EE")
        }
        DocumentLibraryStore.shared.lastUsedNotebookTemplate = tpl
        PageTemplateStore.shared.recordUsed(tpl)
        CoverTemplateStore.shared.recordUsed(coverDesc)
        let coverImage = CoverTemplateRenderer.renderNotebookCoverImage(for: coverDesc)
            ?? CoverTemplateRenderer.previewImage(for: coverDesc,
                                                  boundingBox: CGSize(width: 1400, height: 1980),
                                                  scale: 1.0)
        dismissAnimated { [weak self] in
            self?.onCreateNotebook?(finalName, tpl, coverImage)
            self?.onDismiss?()
        }
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    // MARK: - Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        backdropView.frame = bounds

        let hasSub = (activePaperOverlay != nil || activeCoverOverlay != nil)
        let targetW: CGFloat = hasSub ? min(bounds.width - 36, 760) : min(bounds.width - 36, 620)
        let targetH: CGFloat = hasSub ? min(bounds.height - 40, 740) : min(bounds.height - 44, 520)
        // Always size panel generously so pushing `MoreTemplatesOverlayView` fits without layout jump!
        let panelW = min(bounds.width - 36, max(targetW, 700))
        let panelH = min(bounds.height - 40, max(targetH, 620))
        panelShadow.frame = CGRect(
            x: round((bounds.width - panelW) * 0.5),
            y: round((bounds.height - panelH) * 0.5),
            width: panelW, height: panelH
        )
        panelShadow.layer.shadowPath = UIBezierPath(roundedRect: panelShadow.bounds, cornerRadius: 28).cgPath
        panelClip.frame = panelShadow.bounds

        summaryContainer.bounds = panelClip.bounds
        summaryContainer.center = CGPoint(x: panelClip.bounds.midX, y: panelClip.bounds.midY)

        let headerH: CGFloat = 58
        headerBar.frame = CGRect(x: 0, y: 0, width: panelW, height: headerH)
        let btnSide: CGFloat = 38
        let btnY = (headerH - btnSide) * 0.5
        closeButton.frame = CGRect(x: 14, y: btnY, width: btnSide, height: btnSide)
        confirmButton.frame = CGRect(x: panelW - 14 - btnSide, y: btnY, width: btnSide, height: btnSide)
        titleLabel.frame = CGRect(x: 64, y: 0, width: max(80, panelW - 128), height: headerH)
        headerDivider.frame = CGRect(x: 0, y: headerH - 0.6, width: panelW, height: 0.6)

        let pad: CGFloat = min(28, max(16, panelW * 0.045))
        let innerW = panelW - pad * 2
        // V206 (#7): der Umschlag war DOPPELT (oben Vorschau + unten Kachel) — die obere
        // Vorschau ist WEG, der Name rutscht oben in die freie Stelle (Höhe 44 wie „Ordner
        // erstellen").
        let compactLayout = panelH < 490
        let nameH: CGFloat = 44
        // V207 (#6a): der innere Block des ERSTEN SCHRITTS (Name + Kacheln) ist VERTIKAL
        // mittig in der Fläche („das innere im ersten Schritt soll alles mittig sein").
        let cardsGapY: CGFloat = 42
        let cardBlockH: CGFloat = 216
        let contentH = nameH + cardsGapY + cardBlockH
        let nameY = headerH + max(compactLayout ? 14 : 24,
                                  round((panelH - headerH - contentH) * 0.5))
        let fieldW = min(innerW, 380)
        nameCard.frame = CGRect(x: pad, y: nameY, width: innerW, height: nameH)
        nameField.frame = CGRect(x: round((innerW - fieldW) * 0.5), y: 0, width: fieldW, height: nameH)

        // V205 (#7a): die Papier-/Umschlag-Kacheln „etwas tiefer" — sie folgen dem tieferen
        // Namen, weiter exakt mittig.
        let cardsTop = nameCard.frame.maxY + cardsGapY
        let cardW: CGFloat = 160
        let cardH: CGFloat = cardBlockH
        let gap: CGFloat = 28
        let cardsTotalW = cardW * 2 + gap
        let cardsX = round((panelW - cardsTotalW) * 0.5)
        coverChoiceCard.frame = CGRect(x: cardsX, y: cardsTop, width: cardW, height: cardH)
        paperChoiceCard.frame = CGRect(x: cardsX + cardW + gap, y: cardsTop, width: cardW, height: cardH)

        if let p = activePaperOverlay, p.superview === panelClip {
            p.frame = panelClip.bounds
        }
        if let c = activeCoverOverlay, c.superview === panelClip {
            c.frame = panelClip.bounds
        }
    }
}

private final class NotebookChoiceCard: UIControl {
    private let bgCard = UIView()
    private let previewShadow = UIView()
    private let previewImage = UIImageView()
    // V207 (#6b): previewDepth (Innen-Schatten-Gradient rechts) ENTFERNEN — sah aus wie
    // „ein Frame dahinter gebacken". Schatten NUR am Umschlag, exakt Home-Werte.
    var showsShadow: Bool = true {
        didSet {
            previewShadow.layer.shadowOpacity = showsShadow ? 0.16 : 0
            setNeedsLayout()
        }
    }
    /// V210 (#7): „Runde das Papier links ab" — die Papier-Karte rundet ALLE Ecken,
    /// die Umschlag-Karte bleibt rechts-rund (Home-Kachel-Look).
    var roundsAllCorners: Bool = false {
        didSet {
            previewImage.layer.maskedCorners = roundsAllCorners
                ? [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
                : [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        }
    }
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let chevronView = UIImageView()

    init(title: String) {
        super.init(frame: .zero)
        // V203 (#8b): NO button chrome — just a transparent hit area, exactly like the
        // paper window's template cards ("nicht als Button-Design").
        bgCard.backgroundColor = .clear
        bgCard.isUserInteractionEnabled = false
        addSubview(bgCard)

        previewShadow.isUserInteractionEnabled = false
        // V210 (#7): „grauen Rand und grauen Schatten genau wie im Papier-Vorlagen-Fenster"
        // — EXAKT die Werte des `heroPreviewShadowWrap` (black 0.16, radius 11, offset 0/4).
        previewShadow.layer.shadowColor = UIColor.black.cgColor
        previewShadow.layer.shadowOpacity = 0.16
        previewShadow.layer.shadowRadius = 11
        previewShadow.layer.shadowOffset = CGSize(width: 0, height: 4)
        addSubview(previewShadow)

        previewImage.contentMode = .scaleToFill
        // V205 (#8): die Umschlag-/Papier-Previews sind LINKS ECKIG, rechts abgerundet —
        // genau wie die Home-Bildschirm-Kacheln (kehrt V204-maskedCorners-all4 um).
        // V206 (#7): Rundung EXAKT wie die Home-Kacheln (8.5/0.65, nur rechts rund).
        previewImage.layer.cornerRadius = 8.5
        previewImage.layer.cornerCurve = .continuous
        previewImage.layer.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        previewImage.clipsToBounds = true
        previewImage.layer.borderWidth = 0.6
        previewImage.layer.borderColor = UIColor.black.withAlphaComponent(0.10).cgColor
        previewShadow.addSubview(previewImage)

        titleLabel.text = title
        titleLabel.font = AppTheme.futuraDemi(11.5)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        titleLabel.isUserInteractionEnabled = false
        addSubview(titleLabel)

        subtitleLabel.font = AppTheme.futuraMedium(10.5)
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.textAlignment = .center
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.isUserInteractionEnabled = false
        addSubview(subtitleLabel)

        // V203 (#8b): no chevron — the paper window's cards have none.
        chevronView.isHidden = true

        // V206 (#7): Hover/Klick EXAKT wie die Home-Bildschirm-Kacheln — grauer,
        // abgerundeter Vollflächen-Overlay (Ecken 14 wie `cellPressOverlay`), KEINE
        // Größenänderung („no size change anywhere on click").
        bgCard.layer.cornerRadius = 14
        bgCard.layer.cornerCurve = .continuous
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:))))
    }

    private var isHovered = false
    @objc private func handleHover(_ g: UIHoverGestureRecognizer) {
        let now = (g.state == .began || g.state == .changed)
        if now && !isHovered { HomePencilHaptics.hoverEntered(in: self) }
        isHovered = now
        refreshCardAppearance(animated: true)
    }

    required init?(coder: NSCoder) { fatalError("Use init(title:)") }

    override var isHighlighted: Bool {
        didSet { refreshCardAppearance(animated: true) }
    }

    /// V206 (#7): Home-Werte — Press grauer (0.20 hell / 0.26 dunkel), Hover dezenter
    /// (0.06 / 0.10); Press-Ausblend 0.16 s wie `refreshUnifiedAppearance` auf Home.
    private func refreshCardAppearance(animated: Bool) {
        let dark = traitCollection.userInterfaceStyle == .dark
        let bg: UIColor
        if isHighlighted {
            bg = (dark ? UIColor.white : UIColor.black).withAlphaComponent(dark ? 0.26 : 0.20)
        } else if isHovered {
            bg = (dark ? UIColor.white : UIColor.black).withAlphaComponent(dark ? 0.10 : 0.06)
        } else {
            bg = .clear
        }
        let apply = { self.bgCard.backgroundColor = bg }
        if animated {
            UIView.animate(withDuration: isHighlighted ? 0.14 : 0.16, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction], animations: apply)
        } else {
            apply()
        }
    }

    func update(image: UIImage, subtitle: String) {
        previewImage.image = image
        subtitleLabel.text = subtitle
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        bgCard.frame = bounds
        let w = bounds.width
        let h = bounds.height
        // V203 (#8b): paper-window card layout — label ABOVE, preview with soft shadow,
        // chosen name BELOW ("über Papier steht Papier und unter Papier steht Leer").
        titleLabel.frame = CGRect(x: 4, y: 0, width: max(20, w - 8), height: 18)
        let previewTop: CGFloat = 24
        let subH: CGFloat = 17
        // V218 (#14): „der Umschlag ist viel zu riesig und das Papier ist viel zu
        // tief" — die Vorschau wird auf eine gemeinsame Maximalhöhe GEDECKELT und in
        // der Fläche höhenmittig gelegt (Umschlag dominiert nicht mehr, Papier
        // versinkt nicht mehr unten).
        let rawArea = CGRect(x: 6, y: previewTop, width: max(24, w - 12),
                             height: max(30, h - previewTop - subH - 8))
        // V220 (#10): „Umschlag und Papier JETZT ZU KLEIN" — 116 war eine Over-
        // Correction. Jetzt 136 (zwischen „zu riesig" und „zu klein").
        let capH = min(rawArea.height, 136)
        let area = CGRect(x: rawArea.minX, y: round(rawArea.midY - capH * 0.5),
                          width: rawArea.width, height: capH)
        if let sz = previewImage.image?.size, sz.width > 0, sz.height > 0 {
            let ratio = sz.width / sz.height
            var fw = area.width
            var fh = fw / ratio
            if fh > area.height {
                fh = area.height
                fw = fh * ratio
            }
            previewShadow.frame = CGRect(
                x: round(area.minX + (area.width - fw) * 0.5),
                y: round(area.minY + (area.height - fh) * 0.5),
                width: round(fw), height: round(fh)
            )
        } else {
            previewShadow.frame = area
        }
        previewImage.frame = previewShadow.bounds
        // V205 (#8): Schatten folgt der Form links eckig/rechts gerundet + Blatttiefe rechts.
        let shapeRect = previewShadow.bounds
        let shape = UIBezierPath()
        shape.move(to: CGPoint(x: 0, y: 0))
        shape.addLine(to: CGPoint(x: shapeRect.width - 8.5, y: 0))
        shape.addArc(withCenter: CGPoint(x: shapeRect.width - 8.5, y: 8.5), radius: 8.5,
                     startAngle: -.pi / 2, endAngle: 0, clockwise: true)
        shape.addLine(to: CGPoint(x: shapeRect.width, y: shapeRect.height - 8.5))
        shape.addArc(withCenter: CGPoint(x: shapeRect.width - 8.5, y: shapeRect.height - 8.5), radius: 8.5,
                     startAngle: 0, endAngle: .pi / 2, clockwise: true)
        shape.addLine(to: CGPoint(x: 0, y: shapeRect.height))
        shape.close()
        previewShadow.layer.shadowPath = shape.cgPath
        subtitleLabel.frame = CGRect(x: 4, y: h - subH - 1, width: max(20, w - 8), height: subH)
    }
}
