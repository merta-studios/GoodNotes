import UIKit

// Same AccessoryBubble and thickness slider as Bar 3, hosted above Lasso.
final class SelectionStrokeSettingsViewController: UIViewController, BubbleHostedPanel {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onEdit: ((Double, PenLinePattern) -> Void)?
    /// V96 (#10): Fires live (0.0...1.0) when Lasso selection includes at least one
    /// `.rectangle` or `.polyline` and the user adjusts the bottom "Abrundung" slider.
    var onCornerRoundingEdit: ((Double) -> Void)?
    /// V242 (#3b): Fires when the "Ohne" type is entered (`true`) or left (`false`)
    /// for closed geometric shapes in Lasso Stroke Settings (replaces the old
    /// "Kein Strich" / "Strich aktivieren" toggle).
    var onToggleHideOutline: ((Bool) -> Void)?
    var onFinish: (() -> Void)?
    private let heading = UILabel()
    private let close = GlassCloseButton(frame: .zero)
    private let value = UILabel()
    private let slider = PenThicknessSlider(frame: .zero)
    private let patternRow = UIStackView()
    private var patternCards: [AccessoryButton] = []
    private let roundingDivider = UIView()
    private let roundingLabel = UILabel()
    private let roundingSlider = CornerRoundingSlider(frame: .zero)
    private let showPatterns: Bool
    private let showRounding: Bool
    private let canToggleNoOutline: Bool
    /// V242 (#3b): "Ohne"-Zustand (ersetzt den alten "Kein Strich"-Toggle).
    private var noOutline = false
    /// Zuletzt eingestellte Stärke (> 0) — wird beim Verlassen von "Ohne" wiederhergestellt.
    private var lastStrength: Double = 0.30
    private var patternCardValues: [PenLinePattern?] = []
    private var finished = false
    private var average: Double
    private var pattern: PenLinePattern
    private var cornerRounding: Double
    private var lastRoundingStep: Int = -1

    init(average: Double, pattern: PenLinePattern, showPatterns: Bool,
         initialCornerRounding: Double? = nil,
         canToggleNoOutline: Bool = false,
         initialHideOutline: Bool = false) {
        self.average = average
        self.pattern = pattern
        self.showPatterns = showPatterns
        self.showRounding = initialCornerRounding != nil
        self.canToggleNoOutline = canToggleNoOutline
        // V242 (#3b): "Ohne" statt "Kein Strich". Die gespeicherte Breite bleibt
        // die letzte Stärke (wird nie auf 0 geschrieben) — das Panel zeigt
        // lediglich 0,00 mm an, solange "Ohne" gewählt ist.
        self.noOutline = canToggleNoOutline && initialHideOutline
        let seedStrength = average > 0.001 ? average : 0.30
        self.lastStrength = seedStrength
        self.average = self.noOutline ? 0 : seedStrength
        let initialStep = max(0, min(10, Int(((initialCornerRounding ?? 0) * 10).rounded())))
        self.cornerRounding = Double(initialStep) / 10.0
        self.lastRoundingStep = initialStep
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = computePreferredSize()
    }
    required init?(coder: NSCoder) { fatalError("Use init(average:pattern:showPatterns:)") }

    private func computePreferredSize() -> CGSize {
        // V242 (#3b): Wider window — up to 4 pattern cards (incl. "Ohne") and
        // the thickness + rounding sliders SIDE BY SIDE (never stacked).
        let width: CGFloat = (canToggleNoOutline || showRounding) ? 452 : 352
        let patternBlock: CGFloat = showPatterns ? 92 : 0
        let sliderBlock: CGFloat = showRounding ? 110 : 94
        return CGSize(width: width, height: 66 + patternBlock + sliderBlock)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        heading.font = AppTheme.futuraDemi(20)
        heading.text = "Stricheinstellungen"
        // V102 (#4): Left-aligned title vertically centered with the close button.
        heading.textAlignment = .left
        heading.textColor = AppTheme.ink
        view.addSubview(heading)
        close.addTarget(self, action: #selector(closePanel), for: .touchUpInside)
        view.addSubview(close)
        if showPatterns {
            patternRow.axis = .horizontal
            patternRow.spacing = 8
            patternRow.distribution = .fillEqually
            view.addSubview(patternRow)
            // V242 (#3b): Vierter Typ ganz links — "Ohne" (Stopp-Schild),
            // nur im "Kein Strich"-Kontext (geschlossene geometrische Formen).
            var cardOptions: [PenLinePattern?] = []
            if canToggleNoOutline { cardOptions.append(nil) }
            cardOptions.append(contentsOf: PenLinePattern.allCases.map { $0 as PenLinePattern? })
            for option in cardOptions {
                let card = AccessoryButton(frame: .zero)
                card.restingColor = AppTheme.modeRest
                card.selectedSurfaceColor = AppTheme.penSelection
                let selected = option.map { !noOutline && $0 == pattern } ?? noOutline
                card.isSelectedMode = selected
                card.accessibilityLabel = option?.title ?? "Ohne"
                let icon = UIImageView(image: option.map { patternImage($0, selected: selected) } ?? noOutlineImage(selected: selected))
                icon.contentMode = .scaleAspectFit
                icon.translatesAutoresizingMaskIntoConstraints = false
                card.addSubview(icon)
                let label = UILabel()
                label.text = option?.title ?? "Ohne"
                label.font = AppTheme.futuraDemi(10)
                label.textAlignment = .center
                label.adjustsFontSizeToFitWidth = true
                label.textColor = selected ? .white : UIColor {
                    $0.userInterfaceStyle == .dark ? .white : .black
                }
                label.translatesAutoresizingMaskIntoConstraints = false
                card.addSubview(label)
                NSLayoutConstraint.activate([
                    icon.topAnchor.constraint(equalTo: card.topAnchor, constant: 10),
                    icon.centerXAnchor.constraint(equalTo: card.centerXAnchor),
                    icon.widthAnchor.constraint(equalToConstant: 60),
                    icon.heightAnchor.constraint(equalToConstant: 28),
                    label.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 3),
                    label.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -3),
                    label.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12)
                ])
                let choice = option
                card.addAction(UIAction { [weak self] _ in self?.choose(choice) }, for: .touchUpInside)
                patternCards.append(card)
                patternCardValues.append(option)
                patternRow.addArrangedSubview(card)
            }
        }
        value.font = AppTheme.futuraDemi(14)
        value.textColor = AppTheme.ink
        view.addSubview(value)
        // V242 (#3b): Im "Ohne"-Kontext darf die Stärke auf 0,00 mm; sonst
        // bleibt die bisherige 0,10-mm-Untergrenze.
        slider.minimumValue = canToggleNoOutline ? 0 : 0.10
        slider.maximumValue = 2
        slider.value = Float(average)
        slider.accessibilityLabel = "Stiftdicke"
        slider.addTarget(self, action: #selector(changed), for: .valueChanged)
        slider.onDraggingChanged = { [weak self] _ in self?.updateValue() }
        view.addSubview(slider)

        if showRounding {
            roundingDivider.backgroundColor = AppTheme.border
            view.addSubview(roundingDivider)
            roundingLabel.font = AppTheme.futuraDemi(14)
            roundingLabel.textColor = AppTheme.ink
            view.addSubview(roundingLabel)
            roundingSlider.setStep(lastRoundingStep, animated: false)
            roundingSlider.accessibilityLabel = "Abrundung in 10-Prozent-Schritten"
            roundingSlider.addTarget(self, action: #selector(roundingChanged), for: .valueChanged)
            roundingSlider.onDraggingChanged = { [weak self] _ in self?.updateRoundingLabel() }
            view.addSubview(roundingSlider)
            updateRoundingLabel()
        }
        updateValue()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        close.frame = CGRect(x: w - 62, y: 8, width: 50, height: 50)
        // V102 (#4): Left-aligned and vertically centered with the close button (midY = 33).
        heading.frame = CGRect(x: 20, y: 16, width: w - 84, height: 34)

        var nextTop: CGFloat = 66
        if showPatterns {
            patternRow.frame = CGRect(x: 10, y: 66, width: w - 20, height: 84)
            nextTop = 158
        }

        if showRounding {
            // V242 (#3b): Stärke und Abrundung NEBENEINANDER statt untereinander.
            roundingDivider.frame = CGRect(x: 16, y: nextTop + 2, width: w - 32, height: 1)
            let colGap: CGFloat = 16
            let colW = (w - 40 - colGap) / 2
            let labelY = nextTop + 12
            value.frame = CGRect(x: 20, y: labelY, width: colW, height: 24)
            slider.frame = CGRect(x: 18, y: labelY + 26, width: colW + 4, height: 56)
            roundingLabel.frame = CGRect(x: 20 + colW + colGap + 2, y: labelY, width: colW, height: 24)
            roundingSlider.frame = CGRect(x: 18 + colW + colGap + 2, y: labelY + 26, width: colW + 4, height: 60)
        } else {
            value.frame = CGRect(x: 20, y: nextTop, width: w - 40, height: 24)
            slider.frame = CGRect(x: 18, y: nextTop + 26, width: w - 36, height: 56)
        }
    }

    private func updateValue() {
        value.text = slider.isDraggingThumb
            ? "Stärke des Stiftes"
            : String(format: "Stärke des Stiftes  %.2f mm", average)
    }
    private func updateRoundingLabel() {
        let pct = max(0, min(100, lastRoundingStep * 10))
        roundingLabel.text = roundingSlider.isDraggingThumb ? "Abrundung" : "Abrundung  \(pct)%"
    }
    @objc private func changed() {
        let newValue = Double(slider.value)
        if canToggleNoOutline {
            if newValue <= 0.001 {
                // V242 (#3b): Auf 0,00 mm gezogen ⇒ Typ "Ohne".
                guard !noOutline else { return }
                if average > 0.001 { lastStrength = average }
                noOutline = true
                average = 0
                slider.value = 0
                updateValue()
                refreshPatternSelection()
                onToggleHideOutline?(true)
                return
            }
            if noOutline {
                // V242 (#3b): Von "Ohne" größer gezogen ⇒ "Durchgezogen" mit
                // dem neu eingestellten Wert.
                noOutline = false
                pattern = .solid
                average = newValue
                lastStrength = newValue
                updateValue()
                refreshPatternSelection()
                onToggleHideOutline?(false)
                onEdit?(average, pattern)
                return
            }
            lastStrength = newValue
        }
        average = newValue
        updateValue()
        onEdit?(average, pattern)
    }
    @objc private func roundingChanged() {
        let step = max(0, min(10, roundingSlider.step))
        guard step != lastRoundingStep else { return }
        lastRoundingStep = step
        cornerRounding = Double(step) / 10.0
        updateRoundingLabel()
        onCornerRoundingEdit?(cornerRounding)
    }
    private func patternImage(_ option: PenLinePattern, selected: Bool) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 60, height: 28)).image { image in
            let ctx = image.cgContext
            let foreground: UIColor = selected ? .white : UIColor {
                $0.userInterfaceStyle == .dark ? .white : .black
            }
            ctx.setStrokeColor(foreground.resolvedColor(with: traitCollection).cgColor)
            ctx.setLineWidth(3.2)
            ctx.setLineCap(.round)
            if option == .dashed { ctx.setLineDash(phase: 0, lengths: [11, 7]) }
            if option == .dotted { ctx.setLineDash(phase: 0, lengths: [0.1, 8]) }
            ctx.move(to: CGPoint(x: 5, y: 14))
            ctx.addLine(to: CGPoint(x: 55, y: 14))
            ctx.strokePath()
        }
    }
    private func choose(_ option: PenLinePattern?) {
        if let option {
            if noOutline {
                // V242 (#3b): Von "Ohne" auf einen Strich-Typ ⇒ die letzte
                // Stärke wird wiederhergestellt (gespeicherte Breite war nie 0).
                noOutline = false
                pattern = option
                average = lastStrength
                slider.value = Float(average)
                updateValue()
                refreshPatternSelection()
                onToggleHideOutline?(false)
                onEdit?(average, pattern)
                return
            }
            guard pattern != option else { return }
            pattern = option
            refreshPatternSelection()
            onEdit?(average, pattern)
        } else {
            // V242 (#3b): Typ "Ohne" — Stärke zeigt 0,00 mm, die Kontur
            // verschwindet; die gespeicherte Breite bleibt die letzte Stärke.
            guard canToggleNoOutline, !noOutline else { return }
            if average > 0.001 { lastStrength = average }
            noOutline = true
            average = 0
            slider.value = 0
            updateValue()
            refreshPatternSelection()
            onToggleHideOutline?(true)
        }
    }

    private func refreshPatternSelection() {
        for (index, card) in patternCards.enumerated() {
            let option = patternCardValues[index]
            let selected = option.map { !noOutline && $0 == pattern } ?? noOutline
            card.isSelectedMode = selected
            (card.subviews.first { $0 is UILabel } as? UILabel)?.textColor = selected ? .white : UIColor {
                $0.userInterfaceStyle == .dark ? .white : .black
            }
            (card.subviews.first { $0 is UIImageView } as? UIImageView)?.image =
                option.map { patternImage($0, selected: selected) } ?? noOutlineImage(selected: selected)
        }
    }

    /// V242 (#3b): Stopp-Schild-Vorschau für den "Ohne"-Typ — rotes Achteck
    /// mit weißem Querbalken (ausgewählt: invertiert wie die anderen Icons).
    private func noOutlineImage(selected: Bool) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 60, height: 28)).image { _ in
            let center = CGPoint(x: 30, y: 14)
            let radius: CGFloat = 11
            let path = UIBezierPath()
            for i in 0..<8 {
                let angle = CGFloat(i) * .pi / 4 + .pi / 8
                let point = CGPoint(x: center.x + cos(angle) * radius,
                                    y: center.y + sin(angle) * radius)
                if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            path.close()
            (selected ? UIColor.white : UIColor.systemRed).setFill()
            path.fill()
            if selected {
                path.lineWidth = 1.6
                UIColor.systemRed.setStroke()
                path.stroke()
            }
            let bar = UIBezierPath(rect: CGRect(x: center.x - 6.5, y: center.y - 1.8, width: 13, height: 3.6))
            (selected ? UIColor.systemRed : UIColor.white).setFill()
            bar.fill()
        }
    }

    func finishChanges() {
        guard !finished else { return }
        finished = true
        onFinish?()
    }
    @objc private func closePanel() {
        onBubbleDismiss?()
    }
}
