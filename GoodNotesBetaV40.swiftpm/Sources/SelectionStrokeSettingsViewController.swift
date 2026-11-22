import UIKit

// Same AccessoryBubble and thickness slider as Bar 3, hosted above Lasso.
final class SelectionStrokeSettingsViewController: UIViewController, BubbleHostedPanel {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onEdit: ((Double, PenLinePattern) -> Void)?
    var onFinish: (() -> Void)?
    private let heading = UILabel()
    private let close = GlassCloseButton(frame: .zero)
    private let value = UILabel()
    private let slider = PenThicknessSlider(frame: .zero)
    private let patterns = UISegmentedControl(items: PenLinePattern.allCases.map(\.title))
    private let showPatterns: Bool
    private var finished = false
    private var average: Double
    private var pattern: PenLinePattern

    init(average: Double, pattern: PenLinePattern, showPatterns: Bool) {
        self.average = average
        self.pattern = pattern
        self.showPatterns = showPatterns
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 352, height: showPatterns ? 255 : 200)
    }
    required init?(coder: NSCoder) { fatalError("Use init(average:pattern:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        heading.font = AppTheme.futuraDemi(20)
        heading.text = "Stiftdicke anpassen"
        heading.textAlignment = .center
        heading.textColor = AppTheme.ink
        view.addSubview(heading)
        close.addTarget(self, action: #selector(closePanel), for: .touchUpInside)
        view.addSubview(close)
        patterns.selectedSegmentIndex = PenLinePattern.allCases.firstIndex(of: pattern) ?? 0
        patterns.isHidden = !showPatterns
        patterns.addTarget(self, action: #selector(changed), for: .valueChanged)
        patterns.accessibilityLabel = "Strichmuster"
        view.addSubview(patterns)
        value.font = AppTheme.futuraDemi(14)
        value.textColor = AppTheme.ink
        view.addSubview(value)
        slider.minimumValue = 0.10
        slider.maximumValue = 2
        slider.value = Float(average)
        slider.accessibilityLabel = "Stiftdicke"
        slider.addTarget(self, action: #selector(changed), for: .valueChanged)
        view.addSubview(slider)
        updateValue()
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        heading.frame = CGRect(x: 14, y: 16, width: w - 80, height: 33)
        close.frame = CGRect(x: w - 62, y: 8, width: 50, height: 50)
        patterns.frame = CGRect(x: 18, y: 75, width: w - 36, height: 44)
        let top: CGFloat = showPatterns ? 130 : 72
        value.frame = CGRect(x: 20, y: top, width: w - 40, height: 25)
        slider.frame = CGRect(x: 18, y: top + 30, width: w - 36, height: 102)
    }
    private func updateValue() {
        value.text = String(format: "Stärke des Stiftes: %.2f mm", average)
    }
    @objc private func changed() {
        average = Double(slider.value)
        pattern = showPatterns ? PenLinePattern.allCases[max(0, patterns.selectedSegmentIndex)] : .solid
        updateValue()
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
