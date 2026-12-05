import UIKit
import GoodNotesEngine

// Same AccessoryBubble and thickness slider as Bar 3, hosted above Lasso.
final class SelectionStrokeSettingsViewController: UIViewController, BubbleHostedPanel {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onEdit: ((Double, PenLinePattern) -> Void)?
    /// V96 (#10): Fires live (0.0...1.0) when Lasso selection includes at least one
    /// `.rectangle` or `.polyline` and the user adjusts the bottom "Abrundung" slider.
    var onCornerRoundingEdit: ((Double) -> Void)?
    /// V99 (#11): Fires when user taps "Kein Strich" (`true`) or "Strich aktivieren" (`false`)
    /// for closed geometric shapes in Lasso Stroke Settings.
    var onToggleHideOutline: ((Bool) -> Void)?
    var onFinish: (() -> Void)?
    private let heading = UILabel()
    private let close = GlassCloseButton(frame: .zero)
    private let value = UILabel()
    private let slider = PenThicknessSlider(frame: .zero)
    private let patternRow = UIStackView()
    private var patternCards: [AccessoryButton] = []
    private let noOutlineDivider = UIView()
    private let noOutlineButton = RoundedActionButton(frame: .zero)
    private let roundingDivider = UIView()
    private let roundingLabel = UILabel()
    private let roundingSlider = UISlider()
    private var roundingTicks: [UIView] = []
    private let roundingFeedback = UISelectionFeedbackGenerator()
    private let showPatterns: Bool
    private let showRounding: Bool
    private let canToggleNoOutline: Bool
    private var hideOutline: Bool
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
        self.hideOutline = canToggleNoOutline && initialHideOutline
        let initialStep = max(0, min(10, Int(((initialCornerRounding ?? 0) * 10).rounded())))
        self.cornerRounding = Double(initialStep) / 10.0
        self.lastRoundingStep = initialStep
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = computePreferredSize()
    }
    required init?(coder: NSCoder) { fatalError("Use init(average:pattern:showPatterns:)") }

    private func computePreferredSize() -> CGSize {
        // V102 (#4): Compact, balanced bottom height without wasted vertical space.
        if canToggleNoOutline && hideOutline {
            return CGSize(width: 352, height: showRounding ? 203 : 124)
        }
        let baseHeight: CGFloat = showPatterns ? 256 : 164
        let noOutlineExtra: CGFloat = canToggleNoOutline ? 64 : 0
        let roundingExtra: CGFloat = showRounding ? 80 : 0
        return CGSize(width: 352, height: baseHeight + noOutlineExtra + roundingExtra)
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
            for option in PenLinePattern.allCases {
                let card = AccessoryButton(frame: .zero)
                card.restingColor = AppTheme.modeRest
                card.selectedSurfaceColor = AppTheme.penSelection
                card.isSelectedMode = option == pattern
                card.accessibilityLabel = option.title
                let icon = UIImageView(image: patternImage(option, selected: option == pattern))
                icon.contentMode = .scaleAspectFit
                icon.translatesAutoresizingMaskIntoConstraints = false
                card.addSubview(icon)
                let label = UILabel()
                label.text = option.title
                label.font = AppTheme.futuraDemi(10)
                label.textAlignment = .center
                label.adjustsFontSizeToFitWidth = true
                label.textColor = option == pattern ? .white : UIColor {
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
                patternRow.addArrangedSubview(card)
            }
        }
        value.font = AppTheme.futuraDemi(14)
        value.textColor = AppTheme.ink
        view.addSubview(value)
        slider.minimumValue = 0.10
        slider.maximumValue = 2
        slider.value = Float(average)
        slider.accessibilityLabel = "Stiftdicke"
        slider.addTarget(self, action: #selector(changed), for: .valueChanged)
        view.addSubview(slider)

        if canToggleNoOutline {
            noOutlineDivider.backgroundColor = AppTheme.border
            view.addSubview(noOutlineDivider)
            noOutlineButton.addTarget(self, action: #selector(toggleNoOutlineTapped), for: .touchUpInside)
            view.addSubview(noOutlineButton)
        }

        if showRounding {
            roundingDivider.backgroundColor = AppTheme.border
            view.addSubview(roundingDivider)
            roundingLabel.font = AppTheme.futuraDemi(14)
            roundingLabel.textColor = AppTheme.ink
            view.addSubview(roundingLabel)
            roundingSlider.minimumValue = 0
            roundingSlider.maximumValue = 10
            roundingSlider.isContinuous = true
            roundingSlider.value = Float(lastRoundingStep)
            roundingSlider.accessibilityLabel = "Abrundung in 10-Prozent-Schritten"
            roundingSlider.addTarget(self, action: #selector(roundingChanged), for: .valueChanged)
            roundingSlider.addTarget(self, action: #selector(roundingReleased),
                                     for: [.touchUpInside, .touchUpOutside, .touchCancel])
            view.addSubview(roundingSlider)
            updateRoundingLabel()
        }
        updateValue()
        applyOutlineVisibilityState()
    }

    private func applyOutlineVisibilityState(animated: Bool = false) {
        let outlineHidden = canToggleNoOutline && hideOutline
        if canToggleNoOutline {
            noOutlineButton.setLabel(outlineHidden ? "Strich aktivieren" : "Kein Strich",
                                     destructive: false)
        }
        let showStrokeControls = !outlineHidden
        let showPatternControls = showPatterns && !outlineHidden
        let showRoundingDiv = showRounding && !outlineHidden
        let showNoOutlineDiv = canToggleNoOutline && (!outlineHidden || showRounding)

        if !animated {
            patternRow.isHidden = !showPatternControls
            patternRow.alpha = showPatternControls ? 1 : 0
            value.isHidden = !showStrokeControls
            value.alpha = showStrokeControls ? 1 : 0
            slider.isHidden = !showStrokeControls
            slider.alpha = showStrokeControls ? 1 : 0
            roundingDivider.isHidden = !showRoundingDiv
            roundingDivider.alpha = showRoundingDiv ? 1 : 0
            roundingLabel.isHidden = !showRounding
            roundingSlider.isHidden = !showRounding
            for tick in roundingTicks { tick.isHidden = !showRounding }
            noOutlineDivider.isHidden = !showNoOutlineDiv
            noOutlineDivider.alpha = showNoOutlineDiv ? 1 : 0
            noOutlineButton.isHidden = !canToggleNoOutline
            return
        }

        // Unhide any controls that are fading IN before animating their alpha smoothly.
        if showPatternControls { patternRow.isHidden = false }
        if showStrokeControls { value.isHidden = false; slider.isHidden = false }
        if showRoundingDiv { roundingDivider.isHidden = false }
        if showNoOutlineDiv { noOutlineDivider.isHidden = false }
        roundingLabel.isHidden = !showRounding
        roundingSlider.isHidden = !showRounding
        for tick in roundingTicks { tick.isHidden = !showRounding }
        noOutlineButton.isHidden = !canToggleNoOutline

        UIView.animate(withDuration: 0.24, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseInOut, .allowUserInteraction]) {
            self.patternRow.alpha = showPatternControls ? 1 : 0
            self.value.alpha = showStrokeControls ? 1 : 0
            self.slider.alpha = showStrokeControls ? 1 : 0
            self.roundingDivider.alpha = showRoundingDiv ? 1 : 0
            self.noOutlineDivider.alpha = showNoOutlineDiv ? 1 : 0
        } completion: { _ in
            let currentHidden = self.canToggleNoOutline && self.hideOutline
            self.patternRow.isHidden = !self.showPatterns || currentHidden
            self.value.isHidden = currentHidden
            self.slider.isHidden = currentHidden
            self.roundingDivider.isHidden = !self.showRounding || currentHidden
            self.noOutlineDivider.isHidden = !self.canToggleNoOutline || (currentHidden && !self.showRounding)
        }
    }

    @objc private func toggleNoOutlineTapped() {
        guard canToggleNoOutline else { return }
        hideOutline.toggle()
        preferredContentSize = computePreferredSize()
        applyOutlineVisibilityState(animated: true)
        view.setNeedsLayout()
        onToggleHideOutline?(hideOutline)
        onBubbleSizeChange?()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        close.frame = CGRect(x: w - 62, y: 8, width: 50, height: 50)
        // V102 (#4): Left-aligned and vertically centered with the close button (midY = 33).
        heading.frame = CGRect(x: 20, y: 16, width: w - 84, height: 34)
        roundingTicks.forEach { $0.removeFromSuperview() }
        roundingTicks.removeAll()

        let outlineHidden = canToggleNoOutline && hideOutline
        var nextTop: CGFloat
        if outlineHidden {
            nextTop = 64
        } else {
            patternRow.frame = CGRect(x: 10, y: 66, width: w - 20, height: 84)
            let top: CGFloat = showPatterns ? 158 : 66
            value.frame = CGRect(x: 20, y: top, width: w - 40, height: 24)
            slider.frame = CGRect(x: 18, y: top + 26, width: w - 36, height: 56)
            nextTop = slider.frame.maxY + 8
        }

        // V100 (#11): "Abrundung" ALWAYS precedes "Kein Strich" and remains editable when outline is off.
        if showRounding {
            let roundTop = nextTop
            if !outlineHidden {
                roundingDivider.frame = CGRect(x: 16, y: roundTop, width: w - 32, height: 1)
            }
            let labelTop = outlineHidden ? roundTop : roundTop + 10
            roundingLabel.frame = CGRect(x: 20, y: labelTop, width: w - 40, height: 24)
            roundingSlider.frame = CGRect(x: 18, y: labelTop + 25, width: w - 36, height: 30)
            // V97 (#6): 10%–90% tick marks matching the "Ausfüllen" slider.
            let trackInset: CGFloat = 15
            let trackStartX = roundingSlider.frame.minX + trackInset
            let trackSpan = max(1, roundingSlider.frame.width - trackInset * 2)
            let tickY = roundingSlider.frame.maxY - 1
            for step in 1...9 {
                let tickX = trackStartX + CGFloat(step) * trackSpan / 10 - 0.75
                let tick = UIView(frame: CGRect(x: tickX, y: tickY, width: 1.5, height: 9))
                tick.backgroundColor = .systemGray2
                tick.layer.cornerRadius = 0.75
                view.addSubview(tick)
                roundingTicks.append(tick)
            }
            nextTop = roundingSlider.frame.maxY + 14
        }

        if canToggleNoOutline {
            if !outlineHidden || showRounding {
                noOutlineDivider.frame = CGRect(x: 16, y: nextTop, width: w - 32, height: 1)
                // V100 (#11): Transform-safe placement so the ENTIRE button animates smoothly!
                noOutlineButton.setRestingFrame(CGRect(x: 16, y: nextTop + 10, width: w - 32, height: 46))
            } else {
                noOutlineButton.setRestingFrame(CGRect(x: 16, y: 64, width: w - 32, height: 46))
            }
        }
    }
    private func updateValue() {
        value.text = String(format: "Stärke des Stiftes: %.2f mm", average)
    }
    private func updateRoundingLabel() {
        let pct = max(0, min(100, lastRoundingStep * 10))
        roundingLabel.text = "Abrundung: \(pct)%"
    }
    @objc private func changed() {
        average = Double(slider.value)
        updateValue()
        onEdit?(average, pattern)
    }
    @objc private func roundingChanged() {
        let step = max(0, min(10, Int(roundingSlider.value.rounded())))
        guard step != lastRoundingStep else { return }
        lastRoundingStep = step
        roundingFeedback.selectionChanged()
        roundingFeedback.prepare()
        cornerRounding = Double(step) / 10.0
        updateRoundingLabel()
        onCornerRoundingEdit?(cornerRounding)
    }
    @objc private func roundingReleased() {
        let step = max(0, min(10, Int(roundingSlider.value.rounded())))
        roundingSlider.setValue(Float(step), animated: true)
        if step != lastRoundingStep {
            lastRoundingStep = step
            cornerRounding = Double(step) / 10.0
            updateRoundingLabel()
            onCornerRoundingEdit?(cornerRounding)
        }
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
    private func choose(_ option: PenLinePattern) {
        guard pattern != option else { return }
        pattern = option
        for (index, card) in patternCards.enumerated() {
            let selected = PenLinePattern.allCases[index] == option
            card.isSelectedMode = selected
            (card.subviews.first { $0 is UILabel } as? UILabel)?.textColor = selected ? .white : UIColor {
                $0.userInterfaceStyle == .dark ? .white : .black
            }
            (card.subviews.first { $0 is UIImageView } as? UIImageView)?.image =
                patternImage(PenLinePattern.allCases[index], selected: selected)
        }
        onEdit?(average, pattern)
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
