import UIKit

// Same AccessoryBubble and thickness slider as Bar 3, hosted above Lasso.
final class SelectionStrokeSettingsViewController: UIViewController, BubbleHostedPanel {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onEdit: ((Double, PenLinePattern) -> Void)?
    /// V96 (#10): Fires live (0.0...1.0) when Lasso selection includes at least one
    /// `.rectangle` or `.polyline` and the user adjusts the bottom "Abrundung" slider.
    var onCornerRoundingEdit: ((Double) -> Void)?
    var onFinish: (() -> Void)?
    private let heading = UILabel()
    private let close = GlassCloseButton(frame: .zero)
    private let value = UILabel()
    private let slider = PenThicknessSlider(frame: .zero)
    private let patternRow = UIStackView()
    private var patternCards: [AccessoryButton] = []
    private let roundingDivider = UIView()
    private let roundingLabel = UILabel()
    private let roundingSlider = UISlider()
    private let roundingFeedback = UISelectionFeedbackGenerator()
    private let showPatterns: Bool
    private let showRounding: Bool
    private var finished = false
    private var average: Double
    private var pattern: PenLinePattern
    private var cornerRounding: Double
    private var lastRoundingPercent: Int = -1

    init(average: Double, pattern: PenLinePattern, showPatterns: Bool,
         initialCornerRounding: Double? = nil) {
        self.average = average
        self.pattern = pattern
        self.showPatterns = showPatterns
        self.showRounding = initialCornerRounding != nil
        self.cornerRounding = max(0, min(1, initialCornerRounding ?? 0))
        self.lastRoundingPercent = Int((self.cornerRounding * 100).rounded())
        super.init(nibName: nil, bundle: nil)
        let baseHeight: CGFloat = showPatterns ? 318 : 218
        preferredContentSize = CGSize(width: 352, height: baseHeight + (showRounding ? 74 : 0))
    }
    required init?(coder: NSCoder) { fatalError("Use init(average:pattern:showPatterns:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        heading.font = AppTheme.futuraDemi(20)
        heading.text = "Stricheinstellungen"
        heading.textAlignment = .center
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

        if showRounding {
            roundingDivider.backgroundColor = AppTheme.border
            view.addSubview(roundingDivider)
            roundingLabel.font = AppTheme.futuraDemi(14)
            roundingLabel.textColor = AppTheme.ink
            view.addSubview(roundingLabel)
            roundingSlider.minimumValue = 0
            roundingSlider.maximumValue = 100
            roundingSlider.isContinuous = true
            roundingSlider.value = Float((cornerRounding * 100).rounded())
            roundingSlider.accessibilityLabel = "Abrundung in Prozent"
            roundingSlider.addTarget(self, action: #selector(roundingChanged), for: .valueChanged)
            view.addSubview(roundingSlider)
            updateRoundingLabel()
        }
        updateValue()
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        heading.frame = CGRect(x: 14, y: 16, width: w - 80, height: 33)
        close.frame = CGRect(x: w - 62, y: 8, width: 50, height: 50)
        patternRow.frame = CGRect(x: 10, y: 69, width: w - 20, height: 84)
        let top: CGFloat = showPatterns ? 161 : 72
        value.frame = CGRect(x: 20, y: top, width: w - 40, height: 25)
        slider.frame = CGRect(x: 18, y: top + 30, width: w - 36, height: 102)
        if showRounding {
            let roundTop = top + 140
            roundingDivider.frame = CGRect(x: 16, y: roundTop, width: w - 32, height: 1)
            roundingLabel.frame = CGRect(x: 20, y: roundTop + 10, width: w - 40, height: 24)
            roundingSlider.frame = CGRect(x: 18, y: roundTop + 35, width: w - 36, height: 30)
        }
    }
    private func updateValue() {
        value.text = String(format: "Stärke des Stiftes: %.2f mm", average)
    }
    private func updateRoundingLabel() {
        let pct = Int((cornerRounding * 100).rounded())
        roundingLabel.text = "Abrundung: \(pct)%"
    }
    @objc private func changed() {
        average = Double(slider.value)
        updateValue()
        onEdit?(average, pattern)
    }
    @objc private func roundingChanged() {
        let pct = max(0, min(100, Int(roundingSlider.value.rounded())))
        if pct != lastRoundingPercent {
            if pct == 0 || pct == 100 || pct % 10 == 0 {
                roundingFeedback.selectionChanged()
                roundingFeedback.prepare()
            }
            lastRoundingPercent = pct
        }
        cornerRounding = Double(pct) / 100.0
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
