import UIKit
#if canImport(Vision)
import Vision
#endif
#if canImport(FoundationModels)
import FoundationModels
#endif

/// V103 (#15): Modal window for converting selected freehand Main Pen strokes into editable
/// text via Apple Vision (`VNRecognizeTextRequest`) plus optional Apple Intelligence variants
/// (`FoundationModels` on iOS 26+ when available).
final class HandwritingConvertOverlayView: UIView {
    struct ConversionInput {
        let handwritingImage: UIImage
        /// V186 (#8): Optional uniform-width ballpoint rendering used exclusively for
        /// Vision recognition (fountain pen & brush variable strokes remain intact in `handwritingImage`).
        let recognitionImage: UIImage?
        /// V187 (#6): When the majority of input strokes are light/bright or pure white,
        /// show the preview card against a dark background (OCR keeps black-on-white).
        let usesDarkPreviewBackground: Bool
        let strokeIDs: [UUID]
        let normalizedBounds: CGRect
        let dominantColorHex: String
        let estimatedLineCount: Int

        init(handwritingImage: UIImage,
             recognitionImage: UIImage? = nil,
             usesDarkPreviewBackground: Bool = false,
             strokeIDs: [UUID],
             normalizedBounds: CGRect,
             dominantColorHex: String,
             estimatedLineCount: Int) {
            self.handwritingImage = handwritingImage
            self.recognitionImage = recognitionImage
            self.usesDarkPreviewBackground = usesDarkPreviewBackground
            self.strokeIDs = strokeIDs
            self.normalizedBounds = normalizedBounds
            self.dominantColorHex = dominantColorHex
            self.estimatedLineCount = estimatedLineCount
        }
    }

    var onDismiss: (() -> Void)?
    var onCopied: (() -> Void)?
    /// Called with `(chosenText, input)` when the user taps "In Text umwandeln" in any box.
    var onInsertAsText: ((String, ConversionInput) -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?

    private let input: ConversionInput
    private let backdrop = UIView()
    private let card = UIView()
    private let titleIconView = UIImageView()
    private let titleLabel = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let headerDivider = UIView()

    // Phase 1: Centered loading or error state
    private let statusContainer = UIView()
    private let visionSpinner = UIActivityIndicatorView(style: .large)
    private let statusLabel = UILabel()
    private let okayButton = RoundedActionButton(frame: .zero)

    // Phase 2: Scrollable result container (image + recognized box + AI section)
    private let scrollView = ButtonScrollView()
    private let contentStack = UIView()
    private let imageCard = UIView()
    private let handwritingImageView = UIImageView()
    private var recognizedBox: TextSuggestionCardView?

    // Apple Intelligence bottom section
    private let aiStatusContainer = UIView()
    private let aiSpinner = UIActivityIndicatorView(style: .medium)
    private let aiStatusLabel = UILabel()
    private var aiSuggestionBoxes: [TextSuggestionCardView] = []

    private var isDismissed = false
    private var visionProgressTimer: Timer?
    private var displayedVisionProgress: Int = 0
    private var aiProgressTimer: Timer?
    private var displayedAIProgress: Int = 0
    private var activeAITask: Task<Void, Never>?

    init(input: ConversionInput) {
        self.input = input
        super.init(frame: .zero)
        setupUI()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: Self, _) in
            view.refreshAppearance()
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(input:)") }

    deinit {
        visionProgressTimer?.invalidate()
        aiProgressTimer?.invalidate()
        activeAITask?.cancel()
    }

    private func setupUI() {
        backgroundColor = .clear
        backdrop.backgroundColor = UIColor.black.withAlphaComponent(0.42)
        backdrop.alpha = 0
        addSubview(backdrop)

        card.backgroundColor = AppTheme.surface
        card.layer.cornerRadius = 24
        card.layer.borderWidth = 0.8
        card.layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
        card.layer.shadowColor = UIColor.black.cgColor
        card.layer.shadowOpacity = 0.24
        card.layer.shadowRadius = 22
        card.layer.shadowOffset = CGSize(width: 0, height: 10)
        card.clipsToBounds = true
        addSubview(card)

        titleIconView.image = UIImage(named: "B02ConvertTextGreen", in: .module, compatibleWith: nil)?
            .withRenderingMode(.alwaysOriginal)
        titleIconView.contentMode = .scaleAspectFit
        card.addSubview(titleIconView)

        titleLabel.text = "In Text umwandeln"
        titleLabel.font = AppTheme.futuraDemi(20)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .left
        card.addSubview(titleLabel)

        closeButton.accessibilityLabel = "Schließen"
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        card.addSubview(closeButton)

        headerDivider.backgroundColor = AppTheme.border
        card.addSubview(headerDivider)

        // Centered status/loading phase
        statusContainer.backgroundColor = .clear
        card.addSubview(statusContainer)

        visionSpinner.color = AppTheme.ink
        visionSpinner.hidesWhenStopped = true
        statusContainer.addSubview(visionSpinner)

        statusLabel.font = AppTheme.futuraDemi(15)
        statusLabel.textColor = AppTheme.ink
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 0
        statusLabel.text = "Wird in Text umgewandelt… (0%)"
        statusContainer.addSubview(statusLabel)

        okayButton.setLabel("Okay", destructive: false)
        okayButton.isHidden = true
        okayButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        statusContainer.addSubview(okayButton)

        // Result scroll view (hidden until text is recognized)
        scrollView.isHidden = true
        scrollView.backgroundColor = .clear
        scrollView.showsVerticalScrollIndicator = true
        scrollView.alwaysBounceVertical = true
        scrollView.keyboardDismissMode = .interactive
        scrollView.delaysContentTouches = false
        scrollView.canCancelContentTouches = true
        card.addSubview(scrollView)
        scrollView.addSubview(contentStack)

        // V105 (#6): Tapping anywhere outside an active suggestion text view ends editing cleanly!
        let endEditTap = UITapGestureRecognizer(target: self, action: #selector(handleTapOutsideTextEditing(_:)))
        endEditTap.cancelsTouchesInView = false
        card.addGestureRecognizer(endEditTap)
        let backdropEndEditTap = UITapGestureRecognizer(target: self, action: #selector(handleTapOutsideTextEditing(_:)))
        backdropEndEditTap.cancelsTouchesInView = false
        backdrop.addGestureRecognizer(backdropEndEditTap)

        let previewBG: UIColor = input.usesDarkPreviewBackground
            ? UIColor(red: 0.12, green: 0.13, blue: 0.15, alpha: 1.0)
            : .white
        imageCard.backgroundColor = previewBG
        imageCard.layer.cornerRadius = 14
        imageCard.layer.borderWidth = 1
        imageCard.layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
        imageCard.clipsToBounds = true
        contentStack.addSubview(imageCard)

        handwritingImageView.image = input.handwritingImage
        handwritingImageView.contentMode = .scaleAspectFit
        handwritingImageView.backgroundColor = previewBG
        imageCard.addSubview(handwritingImageView)

        aiStatusContainer.backgroundColor = .clear
        contentStack.addSubview(aiStatusContainer)

        aiSpinner.color = AppTheme.ink
        aiSpinner.hidesWhenStopped = true
        aiStatusContainer.addSubview(aiSpinner)

        aiStatusLabel.font = AppTheme.futuraDemi(13.5)
        aiStatusLabel.textColor = AppTheme.muted
        aiStatusLabel.textAlignment = .center
        aiStatusLabel.numberOfLines = 0
        aiStatusLabel.text = "Generiere weitere Varianten mit Apple-Intelligence… (0%)"
        aiStatusContainer.addSubview(aiStatusLabel)
    }

    private func refreshAppearance() {
        card.backgroundColor = AppTheme.surface
        card.layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
        titleLabel.textColor = AppTheme.ink
        headerDivider.backgroundColor = AppTheme.border
        visionSpinner.color = AppTheme.ink
        statusLabel.textColor = AppTheme.ink
        imageCard.layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
        aiSpinner.color = AppTheme.ink
        aiStatusLabel.textColor = AppTheme.muted
        recognizedBox?.refreshAppearance()
        aiSuggestionBoxes.forEach { $0.refreshAppearance() }
    }

    func presentAnimated() {
        setNeedsLayout()
        layoutIfNeeded()
        // V110 (#5): Unified centered modal presentation — pure opacity fade, no scale transform.
        backdrop.alpha = 0
        card.alpha = 0
        card.transform = .identity
        UIView.animate(withDuration: 0.22, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
            self.backdrop.alpha = 1
            self.card.alpha = 1
        }
        startVisionPipeline()
    }

    func dismissAnimated(completion: (() -> Void)? = nil) {
        guard !isDismissed else { return }
        isDismissed = true
        visionProgressTimer?.invalidate()
        visionProgressTimer = nil
        aiProgressTimer?.invalidate()
        aiProgressTimer = nil
        activeAITask?.cancel()
        activeAITask = nil
        endEditing(true)
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.curveEaseIn, .beginFromCurrentState]) {
            self.backdrop.alpha = 0
            self.card.alpha = 0
        } completion: { _ in
            self.removeFromSuperview()
            completion?()
            self.onDismiss?()
        }
    }

    @objc private func closeTapped() {
        onInteraction?(closeButton, closeButton.wasPressedByPencil)
        dismissAnimated()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdrop.frame = bounds
        let safeTop = safeAreaInsets.top + 16
        let safeBottom = safeAreaInsets.bottom + 16
        let availW = max(280, bounds.width - 32)
        let availH = max(280, bounds.height - safeTop - safeBottom)
        let side = min(560, availW, availH)
        card.bounds = CGRect(origin: .zero, size: CGSize(width: side, height: side))
        card.center = CGPoint(x: bounds.midX, y: safeTop + availH * 0.5)

        let cw = card.bounds.width
        let ch = card.bounds.height
        closeButton.frame = CGRect(x: cw - 60, y: 8, width: 50, height: 50)
        titleIconView.frame = CGRect(x: 20, y: 20, width: 26, height: 26)
        titleLabel.frame = CGRect(x: 54, y: 16, width: max(60, closeButton.frame.minX - 62), height: 34)
        headerDivider.frame = CGRect(x: 0, y: 64, width: cw, height: 0.5)

        let bodyRect = CGRect(x: 0, y: 65, width: cw, height: max(40, ch - 65))
        statusContainer.frame = bodyRect
        layoutStatusPhase()

        scrollView.frame = bodyRect
        layoutResultPhase()
    }

    private func layoutStatusPhase() {
        let w = statusContainer.bounds.width
        let h = statusContainer.bounds.height
        let pad: CGFloat = 28
        let labelW = max(120, w - pad * 2)
        let labelH = ceil(statusLabel.sizeThatFits(CGSize(width: labelW, height: h * 0.6)).height)
        if okayButton.isHidden {
            let spinnerSize: CGFloat = 38
            let totalH = spinnerSize + 16 + labelH
            let topY = (h - totalH) * 0.5
            visionSpinner.frame = CGRect(x: (w - spinnerSize) * 0.5, y: topY,
                                         width: spinnerSize, height: spinnerSize)
            statusLabel.frame = CGRect(x: pad, y: topY + spinnerSize + 16,
                                       width: labelW, height: labelH)
        } else {
            let btnW: CGFloat = min(180, labelW)
            let btnH: CGFloat = 44
            let totalH = labelH + 22 + btnH
            let topY = (h - totalH) * 0.5
            statusLabel.frame = CGRect(x: pad, y: topY, width: labelW, height: labelH)
            okayButton.setRestingFrame(CGRect(x: (w - btnW) * 0.5, y: topY + labelH + 22,
                                              width: btnW, height: btnH))
        }
    }

    private func layoutResultPhase() {
        let w = scrollView.bounds.width
        guard w > 1 else { return }
        let pad: CGFloat = 18
        let innerW = max(160, w - pad * 2)
        var y: CGFloat = 16

        // Handwriting preview card at top
        let imgSize = input.handwritingImage.size
        let aspect = imgSize.height > 1 ? (imgSize.width / imgSize.height) : 2.0
        let idealH = innerW / max(0.5, aspect)
        let previewH = min(150, max(68, idealH))
        imageCard.frame = CGRect(x: pad, y: y, width: innerW, height: previewH)
        handwritingImageView.frame = imageCard.bounds.insetBy(dx: 10, dy: 8)
        y += previewH + 16

        if let box = recognizedBox {
            let boxH = box.preferredHeight(forWidth: innerW)
            box.frame = CGRect(x: pad, y: y, width: innerW, height: boxH)
            y += boxH + 16
        }

        if !aiSuggestionBoxes.isEmpty {
            aiStatusContainer.isHidden = true
            for box in aiSuggestionBoxes {
                let boxH = box.preferredHeight(forWidth: innerW)
                box.frame = CGRect(x: pad, y: y, width: innerW, height: boxH)
                y += boxH + 14
            }
        } else {
            aiStatusContainer.isHidden = false
            let labelH = ceil(aiStatusLabel.sizeThatFits(CGSize(width: innerW - 16, height: 120)).height)
            let hasSpinner = aiSpinner.isAnimating
            let statusH = (hasSpinner ? 28 + 8 : 0) + labelH + 12
            aiStatusContainer.frame = CGRect(x: pad, y: y, width: innerW, height: statusH)
            if hasSpinner {
                aiSpinner.frame = CGRect(x: (innerW - 24) * 0.5, y: 4, width: 24, height: 24)
                aiStatusLabel.frame = CGRect(x: 8, y: 34, width: innerW - 16, height: labelH)
            } else {
                aiStatusLabel.frame = CGRect(x: 8, y: 6, width: innerW - 16, height: labelH)
            }
            y += statusH + 16
        }

        contentStack.frame = CGRect(x: 0, y: 0, width: w, height: y)
        scrollView.contentSize = CGSize(width: w, height: max(y, scrollView.bounds.height + 1))
    }

    // MARK: - Vision Text Recognition Pipeline

    private func updateVisionProgress(_ pct: Int) {
        displayedVisionProgress = max(displayedVisionProgress, min(100, pct))
        statusLabel.text = "Wird in Text umgewandelt… (\(displayedVisionProgress)%)"
        layoutStatusPhase()
    }

    private func showTerminalStatus(_ message: String) {
        visionProgressTimer?.invalidate()
        visionProgressTimer = nil
        visionSpinner.stopAnimating()
        statusLabel.text = message
        okayButton.isHidden = false
        statusContainer.isHidden = false
        scrollView.isHidden = true
        setNeedsLayout()
        layoutIfNeeded()
    }

    private func startVisionPipeline() {
        displayedVisionProgress = 0
        visionSpinner.startAnimating()
        okayButton.isHidden = true
        statusContainer.isHidden = false
        scrollView.isHidden = true
        updateVisionProgress(0)

        // Smooth visual progress up to 88% while Vision runs on background queue.
        visionProgressTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            guard let self, !self.isDismissed else { return }
            if self.displayedVisionProgress < 88 {
                self.updateVisionProgress(self.displayedVisionProgress + 6)
            }
        }

        #if canImport(Vision)
        guard let cgImage = (input.recognitionImage ?? input.handwritingImage).cgImage else {
            showTerminalStatus("Es konnte kein lesbarer Text erkannt werden!")
            return
        }
        // Check Vision text recognition availability on this device / OS.
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let supportedLanguages = (try? request.supportedRecognitionLanguages()) ?? []
        guard !supportedLanguages.isEmpty else {
            showTerminalStatus("Die Texterkennung ist auf diesem Gerät leider nicht verfügbar. Möglicherweise ist dein Gerät oder deine Software-Version veraltet.")
            return
        }
        var preferred: [String] = []
        for lang in ["de-DE", "en-US"] where supportedLanguages.contains(lang) {
            preferred.append(lang)
        }
        if !preferred.isEmpty {
            request.recognitionLanguages = preferred
        }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            do {
                try handler.perform([request])
                let observations = request.results ?? []
                // Sort top-to-bottom (Vision Y is bottom-up, so larger maxY comes first)
                // then left-to-right within the same visual text line.
                let sorted = observations.sorted { a, b in
                    let dy = a.boundingBox.midY - b.boundingBox.midY
                    let lineTol = max(a.boundingBox.height, b.boundingBox.height) * 0.45
                    if abs(dy) > lineTol { return a.boundingBox.midY > b.boundingBox.midY }
                    return a.boundingBox.minX < b.boundingBox.minX
                }
                var lines: [String] = []
                var currentLine: [String] = []
                var lastMidY: CGFloat?
                var lastHeight: CGFloat = 0
                for obs in sorted {
                    guard let top = obs.topCandidates(1).first else { continue }
                    let piece = top.string.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !piece.isEmpty else { continue }
                    if let prevY = lastMidY {
                        let lineTol = max(lastHeight, obs.boundingBox.height) * 0.52
                        if abs(obs.boundingBox.midY - prevY) <= lineTol {
                            currentLine.append(piece)
                        } else {
                            if !currentLine.isEmpty { lines.append(currentLine.joined(separator: " ")) }
                            currentLine = [piece]
                            lastMidY = obs.boundingBox.midY
                            lastHeight = obs.boundingBox.height
                        }
                    } else {
                        currentLine = [piece]
                        lastMidY = obs.boundingBox.midY
                        lastHeight = obs.boundingBox.height
                    }
                }
                if !currentLine.isEmpty { lines.append(currentLine.joined(separator: " ")) }
                let finalText = lines.joined(separator: "\n")
                    .trimmingCharacters(in: .whitespacesAndNewlines)

                DispatchQueue.main.async { [weak self] in
                    guard let self, !self.isDismissed else { return }
                    self.visionProgressTimer?.invalidate()
                    self.visionProgressTimer = nil
                    self.updateVisionProgress(100)
                    if finalText.isEmpty {
                        self.showTerminalStatus("Es konnte kein lesbarer Text erkannt werden!")
                    } else {
                        self.presentRecognizedText(finalText)
                    }
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    guard let self, !self.isDismissed else { return }
                    self.showTerminalStatus("Die Texterkennung ist auf diesem Gerät leider nicht verfügbar. Möglicherweise ist dein Gerät oder deine Software-Version veraltet.")
                }
            }
        }
        #else
        showTerminalStatus("Die Texterkennung ist auf diesem Gerät leider nicht verfügbar. Möglicherweise ist dein Gerät oder deine Software-Version veraltet.")
        #endif
    }

    private func presentRecognizedText(_ text: String) {
        visionSpinner.stopAnimating()
        statusContainer.isHidden = true
        scrollView.isHidden = false

        let box = makeSuggestionCard(title: "Erkannter Text", text: text)
        recognizedBox = box
        contentStack.addSubview(box)

        setNeedsLayout()
        layoutIfNeeded()
        startAppleIntelligenceVariants(for: text)
    }

    private func makeSuggestionCard(title: String, text: String) -> TextSuggestionCardView {
        let box = TextSuggestionCardView(title: title, text: text)
        box.onCopy = { [weak self] currentText, btn in
            guard let self else { return }
            self.onInteraction?(btn, btn.wasPressedByPencil)
            UIPasteboard.general.string = currentText
            self.onCopied?()
        }
        box.onConvertToText = { [weak self] currentText, btn in
            guard let self else { return }
            self.onInteraction?(btn, btn.wasPressedByPencil)
            let cleaned = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { return }
            let inputCopy = self.input
            self.dismissAnimated {
                self.onInsertAsText?(cleaned, inputCopy)
            }
        }
        box.onHeightChanged = { [weak self] in
            self?.layoutResultPhase()
        }
        return box
    }

    // MARK: - Apple Intelligence Variants Pipeline

    private func updateAIProgress(_ pct: Int) {
        displayedAIProgress = max(displayedAIProgress, min(100, pct))
        aiStatusLabel.text = "Generiere weitere Varianten mit Apple-Intelligence… (\(displayedAIProgress)%)"
        layoutResultPhase()
    }

    private func showAIUnavailable() {
        aiProgressTimer?.invalidate()
        aiProgressTimer = nil
        aiSpinner.stopAnimating()
        aiStatusLabel.text = "Apple Intelligence ist auf diesem Gerät nicht verfügbar, um weitere Varianten zu generieren."
        layoutResultPhase()
    }

    @objc private func handleTapOutsideTextEditing(_ gesture: UITapGestureRecognizer) {
        let loc = gesture.location(in: self)
        for box in ([recognizedBox].compactMap { $0 } + aiSuggestionBoxes) {
            if box.isPointInsideActiveTextView(loc, in: self) {
                return
            }
        }
        endEditing(true)
    }

    private func startAppleIntelligenceVariants(for baseText: String) {
        displayedAIProgress = 0
        aiSpinner.startAnimating()
        updateAIProgress(0)

        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                aiProgressTimer = Timer.scheduledTimer(withTimeInterval: 0.14, repeats: true) { [weak self] _ in
                    guard let self, !self.isDismissed else { return }
                    if self.displayedAIProgress < 92 {
                        self.updateAIProgress(self.displayedAIProgress + 3)
                    }
                }
                activeAITask = Task { [weak self] in
                    guard let self else { return }
                    // V105 (#6): Clean, unambiguous instructions that ask for ONLY the corrected
                    // plain text without ANY meta labels, prefixes, or copied descriptions!
                    let hadMultipleLines = baseText.contains("\n")
                    let normalizedLines = baseText
                        .replacingOccurrences(of: "\r\n", with: "\n")
                        .replacingOccurrences(of: "\r", with: "\n")
                        .components(separatedBy: "\n")
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty }
                    let singleLineWithMarker = normalizedLines.joined(separator: " / ")
                    let singleLinePlain = normalizedLines.joined(separator: " ")

                    func runPrompt(_ inputLine: String, preserveSlashBreaks: Bool) async throws -> String {
                        let session = LanguageModelSession(
                            instructions: "Du korrigierst Handschrifterkennung. Gib ausschließlich den korrigierten Text zurück. Schreibe niemals Erklärungen, Überschriften, Beschreibungen, Doppelpunkte oder Wörter wie Variante, Vorschlag oder Version."
                        )
                        let breakHint = preserveSlashBreaks
                            ? " Behalte ' / ' an denselben Stellen als Zeilentrenner bei."
                            : ""
                        let prompt = """
                        Korrigiere mögliche OCR- und Rechtschreibfehler in diesem Text. Erstelle drei verschiedene, kurze, natürliche Fassungen in derselben Sprache.
                        Ausgabeformat: Schreibe nur die drei fertigen Texte getrennt durch === ohne Nummerierung, ohne Titel und ohne Erläuterungen.\(breakHint)
                        Beispiel:
                        Eingabe: HalIo Wekt
                        Ausgabe: Hallo Welt === Hallo, Welt === Hallo Welt!

                        Eingabe: \(inputLine)
                        Ausgabe:
                        """
                        let response = try await session.respond(to: prompt)
                        return response.content.trimmingCharacters(in: .whitespacesAndNewlines)
                    }

                    var rawOutput: String?
                    var usedSlashMarker = false
                    do {
                        if hadMultipleLines {
                            usedSlashMarker = true
                            rawOutput = try await runPrompt(singleLineWithMarker, preserveSlashBreaks: true)
                        } else {
                            rawOutput = try await runPrompt(singleLinePlain, preserveSlashBreaks: false)
                        }
                    } catch {
                        usedSlashMarker = false
                        rawOutput = try? await runPrompt(singleLinePlain, preserveSlashBreaks: false)
                    }

                    guard let raw = rawOutput, !raw.isEmpty else {
                        await MainActor.run { [weak self] in
                            guard let self, !self.isDismissed else { return }
                            self.showAIGenerationFailed()
                        }
                        return
                    }

                    var parsed = Self.parseVariants(from: raw)
                    if usedSlashMarker {
                        parsed = parsed.map { variant in
                            variant
                                .components(separatedBy: " / ")
                                .map { $0.trimmingCharacters(in: .whitespaces) }
                                .joined(separator: "\n")
                        }
                    }
                    // V104 (#11) / V105 (#6): Filter out prompt echoes, meta-labels, and duplicates!
                    let filtered = Self.deduplicatedVariants(parsed, excludingBase: baseText)
                    await MainActor.run { [weak self] in
                        guard let self, !self.isDismissed else { return }
                        self.aiProgressTimer?.invalidate()
                        self.aiProgressTimer = nil
                        self.updateAIProgress(100)
                        self.presentAISuggestions(filtered)
                    }
                }
            default:
                showAIUnavailable()
            }
            return
        }
        #endif
        showAIUnavailable()
    }

    private func showAIGenerationFailed() {
        aiProgressTimer?.invalidate()
        aiProgressTimer = nil
        aiSpinner.stopAnimating()
        aiStatusLabel.text = "Apple Intelligence konnte für diesen Text keine weiteren Varianten generieren."
        layoutResultPhase()
    }

    private static func parseVariants(from raw: String) -> [String] {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = cleaned.range(of: #"^(?:Ausgabe|Antwort|Ergebnis)\s*:\s*"#,
                                     options: [.regularExpression, .caseInsensitive]) {
            cleaned = String(cleaned[range.upperBound...])
        }
        for delimiter in ["===", " || ", "||", " | ", "---VARIANTE---", "\n\n", "\n"] {
            let parts = cleaned.components(separatedBy: delimiter)
                .map { Self.stripLeadingNumbering($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !Self.isPromptEcho($0) && !$0.isEmpty }
            if parts.count >= 2 {
                return Array(parts.prefix(3))
            }
        }
        let single = Self.stripLeadingNumbering(cleaned).trimmingCharacters(in: .whitespacesAndNewlines)
        return (!single.isEmpty && !Self.isPromptEcho(single)) ? [single] : []
    }

    private static func stripLeadingNumbering(_ s: String) -> String {
        var trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip surrounding quotes if the model wrapped a variant in quotation marks
        if trimmed.count >= 2 &&
           ((trimmed.hasPrefix("\"") && trimmed.hasSuffix("\"")) ||
            (trimmed.hasPrefix("„") && trimmed.hasSuffix("“"))) {
            trimmed = String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // Repeatedly strip common AI meta prefixes ("Korrigierte Version:", "Variante 1:", "Vorschlag 2:", "1.", etc.)
        let prefixPattern = #"^(?:(?:korrigierte\s+version|korrigierter\s+text|korrektur|ausgabe|fassung|variante|vorschlag|option|version|behutsam|klare\s+rechtschreibkorrektur|flüssig\s+geglättet)\s*\d*\s*[:\-–]\s*|\d+[\.\)\:]\s*|[-•]\s*)"#
        for _ in 0..<3 {
            if let range = trimmed.range(of: prefixPattern,
                                         options: [.regularExpression, .caseInsensitive]) {
                trimmed = String(trimmed[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                break
            }
        }
        return trimmed
    }

    private static func isPromptEcho(_ s: String) -> Bool {
        let lower = s.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if lower.isEmpty { return true }
        let blockedExact: Set<String> = [
            "behutsam",
            "klare rechtschreibkorrektur",
            "flüssig geglättet",
            "korrigierte version",
            "variante 1", "variante 2", "variante 3",
            "vorschlag 1", "vorschlag 2", "vorschlag 3"
        ]
        if blockedExact.contains(lower) { return true }
        if lower.contains("klare rechtschreibkorrektur") ||
           lower.contains("flüssig geglättet") ||
           lower.contains("trenn") && lower.contains("variante") {
            return true
        }
        return false
    }

    /// V104 (#11): Filters out any AI variant matching the already-recognized Vision text
    /// or duplicating an earlier suggestion.
    private static func deduplicatedVariants(_ variants: [String], excludingBase baseText: String) -> [String] {
        func canonical(_ s: String) -> String {
            s.replacingOccurrences(of: "\r\n", with: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .components(separatedBy: .whitespaces)
                .filter { !$0.isEmpty }
                .joined(separator: " ")
        }
        var seen: Set<String> = [canonical(baseText)]
        var unique: [String] = []
        for v in variants {
            let trimmed = v.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = canonical(trimmed)
            if seen.insert(key).inserted {
                unique.append(trimmed)
            }
        }
        return Array(unique.prefix(3))
    }

    private func presentAISuggestions(_ variants: [String]) {
        aiSpinner.stopAnimating()
        aiSuggestionBoxes.forEach { $0.removeFromSuperview() }
        aiSuggestionBoxes.removeAll()
        if variants.isEmpty {
            // All AI suggestions matched the already-recognized text — hide redundant boxes cleanly.
            aiStatusContainer.isHidden = false
            aiStatusLabel.text = "Apple Intelligence hat keine abweichenden Varianten vorgeschlagen."
        } else {
            aiStatusContainer.isHidden = true
            for (idx, variant) in variants.prefix(3).enumerated() {
                let box = makeSuggestionCard(
                    title: "Apple Intelligence Vorschlag \(idx + 1)",
                    text: variant)
                aiSuggestionBoxes.append(box)
                contentStack.addSubview(box)
            }
        }
        UIView.animate(withDuration: 0.24, delay: 0,
                       usingSpringWithDamping: 0.9, initialSpringVelocity: 0.1,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.layoutResultPhase()
        }
    }

    // Absorb background touches so nothing behind the dimmed modal can ever fire.
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {}
}

// MARK: - Editable Text Card with Copy & Convert-to-Text Actions (Scribble-Safe Scrolling)

/// V104 (#12): Prevents Apple Pencil drags over suggestion cards from accidentally triggering
/// iPadOS Scribble while scrolling! A deliberate tap on the card (or "Bearbeiten") unlocks
/// full keyboard/Scribble editing with a crisp green focus border; ending editing restores
/// 100% smooth Apple Pencil scrolling.
private final class TextSuggestionCardView: UIView, UITextViewDelegate, UIScribbleInteractionDelegate {
    var onCopy: ((String, AccessoryButton) -> Void)?
    var onConvertToText: ((String, AccessoryButton) -> Void)?
    var onHeightChanged: (() -> Void)?

    private let headingLabel = UILabel()
    private let editHintLabel = UILabel()
    private let textContainer = UIView()
    private let textView = UITextView()
    private let tapOverlay = UIView()
    private let copyButton = AccessoryButton(frame: .zero)
    private let convertButton = AccessoryButton(frame: .zero)
    private var isEditingText = false

    init(title: String, text: String) {
        super.init(frame: .zero)
        backgroundColor = AppTheme.hover.withAlphaComponent(0.32)
        layer.cornerRadius = 16
        layer.borderWidth = 0.8
        layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor

        headingLabel.text = title
        headingLabel.font = AppTheme.futuraDemi(14)
        headingLabel.textColor = AppTheme.ink
        addSubview(headingLabel)

        editHintLabel.text = "Tippen zum Bearbeiten"
        editHintLabel.font = AppTheme.futuraDemi(11)
        editHintLabel.textColor = AppTheme.muted
        editHintLabel.textAlignment = .right
        addSubview(editHintLabel)

        textContainer.backgroundColor = AppTheme.surface
        textContainer.layer.cornerRadius = 12
        textContainer.layer.borderWidth = 0.8
        textContainer.layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
        addSubview(textContainer)

        textView.text = text
        textView.font = AppTheme.futuraDemi(15)
        textView.textColor = AppTheme.ink
        textView.backgroundColor = .clear
        textView.isScrollEnabled = false
        textView.isEditable = false
        textView.isSelectable = false
        textView.isUserInteractionEnabled = false
        textView.textContainerInset = UIEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        textView.delegate = self
        let scribble = UIScribbleInteraction(delegate: self)
        textView.addInteraction(scribble)
        textContainer.addSubview(textView)

        // Transparent tap shield over unfocused textView: drags pass straight through to the
        // enclosing UIScrollView (ZERO accidental Scribble!), while an intentional tap unlocks editing.
        tapOverlay.backgroundColor = .clear
        let tap = UITapGestureRecognizer(target: self, action: #selector(beginEditingTapped))
        tap.cancelsTouchesInView = false
        tapOverlay.addGestureRecognizer(tap)
        textContainer.addSubview(tapOverlay)

        copyButton.setTitle("Kopieren", for: .normal)
        copyButton.setTitleColor(AppTheme.ink, for: .normal)
        copyButton.titleLabel?.font = AppTheme.futuraDemi(13)
        copyButton.restingColor = AppTheme.surface
        copyButton.hoverSurfaceColor = AppTheme.hover
        copyButton.pressedSurfaceColor = AppTheme.pressed
        copyButton.layer.cornerRadius = 10
        copyButton.layer.borderWidth = 0.8
        copyButton.layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
        copyButton.animatePressScale = true
        copyButton.addTarget(self, action: #selector(copyTapped), for: .touchUpInside)
        addSubview(copyButton)

        var convertConfig = UIButton.Configuration.plain()
        convertConfig.title = "In Text umwandeln"
        convertConfig.baseForegroundColor = .white
        convertConfig.imagePadding = 6
        convertConfig.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10)
        if let rawIcon = UIImage(named: "B02ConvertTextWhite", in: .module, compatibleWith: nil) {
            convertConfig.image = UIGraphicsImageRenderer(size: CGSize(width: 17, height: 17)).image { _ in
                rawIcon.draw(in: CGRect(x: 0, y: 0, width: 17, height: 17))
            }.withRenderingMode(.alwaysOriginal)
        }
        convertConfig.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = AppTheme.futuraDemi(13)
            return out
        }
        convertButton.configuration = convertConfig
        convertButton.restingColor = AppTheme.penSelection
        convertButton.hoverSurfaceColor = AppTheme.penSelection.withAlphaComponent(0.88)
        convertButton.pressedSurfaceColor = AppTheme.penSelection.withAlphaComponent(0.74)
        convertButton.layer.cornerRadius = 10
        convertButton.animatePressScale = true
        convertButton.addTarget(self, action: #selector(convertTapped), for: .touchUpInside)
        addSubview(convertButton)
    }

    required init?(coder: NSCoder) { fatalError("Use init(title:text:)") }

    @objc private func beginEditingTapped() {
        isEditingText = true
        tapOverlay.isHidden = true
        textView.isUserInteractionEnabled = true
        textView.isSelectable = true
        textView.isEditable = true
        textView.becomeFirstResponder()
        updateEditVisuals()
    }

    func isPointInsideActiveTextView(_ point: CGPoint, in container: UIView) -> Bool {
        guard isEditingText else { return false }
        let local = textContainer.convert(point, from: container)
        return textContainer.bounds.contains(local)
    }

    private func updateEditVisuals() {
        // V105 (#6): Hide hint text completely while editing is active (no "Bearbeitung aktiv" label).
        editHintLabel.isHidden = isEditingText
        editHintLabel.text = "Tippen zum Bearbeiten"
        editHintLabel.textColor = AppTheme.muted
        textContainer.layer.borderWidth = isEditingText ? 1.6 : 0.8
        textContainer.layer.borderColor = (isEditingText ? AppTheme.penSelection : AppTheme.border)
            .resolvedColor(with: traitCollection).cgColor
    }

    func scribbleInteraction(_ interaction: UIScribbleInteraction, shouldBeginAt location: CGPoint) -> Bool {
        // Never allow Apple Pencil Scribble unless the user deliberately tapped to edit this card!
        return isEditingText && textView.isFirstResponder
    }

    func refreshAppearance() {
        backgroundColor = AppTheme.hover.withAlphaComponent(0.32)
        layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
        headingLabel.textColor = AppTheme.ink
        textContainer.backgroundColor = AppTheme.surface
        updateEditVisuals()
        textView.textColor = AppTheme.ink
        copyButton.setTitleColor(AppTheme.ink, for: .normal)
        copyButton.restingColor = AppTheme.surface
        copyButton.layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
    }

    func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        let innerW = max(120, width - 24)
        let textH = max(84, ceil(textView.sizeThatFits(CGSize(width: innerW, height: 1200)).height))
        return 12 + 22 + 8 + textH + 10 + 36 + 12
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let innerW = max(120, w - 24)
        let hintW: CGFloat = 136
        headingLabel.frame = CGRect(x: 14, y: 12, width: max(80, innerW - hintW - 6), height: 22)
        editHintLabel.frame = CGRect(x: w - 14 - hintW, y: 12, width: hintW, height: 22)
        let textH = max(84, ceil(textView.sizeThatFits(CGSize(width: innerW, height: 1200)).height))
        textContainer.frame = CGRect(x: 12, y: 42, width: innerW, height: textH)
        textView.frame = textContainer.bounds
        tapOverlay.frame = textContainer.bounds

        let btnY = textContainer.frame.maxY + 10
        let btnH: CGFloat = 36
        let btnFont = AppTheme.futuraDemi(13)
        let convertTextW = ceil(("In Text umwandeln" as NSString).size(withAttributes: [.font: btnFont]).width)
        let copyTextW = ceil(("Kopieren" as NSString).size(withAttributes: [.font: btnFont]).width)
        let convertW = min(innerW * 0.68, max(164, convertTextW + 46))
        let copyW = min(innerW - convertW - 8, max(82, copyTextW + 22))
        convertButton.setRestingFrame(CGRect(x: w - 12 - convertW, y: btnY, width: convertW, height: btnH))
        copyButton.setRestingFrame(CGRect(x: convertButton.frame.minX - 8 - copyW, y: btnY, width: copyW, height: btnH))
    }

    func textViewDidChange(_ textView: UITextView) {
        setNeedsLayout()
        onHeightChanged?()
    }

    func textViewDidEndEditing(_ textView: UITextView) {
        isEditingText = false
        textView.isEditable = false
        textView.isSelectable = false
        textView.isUserInteractionEnabled = false
        tapOverlay.isHidden = false
        updateEditVisuals()
    }

    @objc private func copyTapped() {
        onCopy?(textView.text ?? "", copyButton)
    }

    @objc private func convertTapped() {
        onConvertToText?(textView.text ?? "", convertButton)
    }
}
