import UIKit

// Edits only eligible ballpoint and Draw Shape strokes. The preview updates
// immediately; the caller records the whole interaction as one undo entry.
final class SelectionStrokeSettingsViewController: UIViewController,
                                                    UIPopoverPresentationControllerDelegate {
    var onEdit: ((Double, PenLinePattern) -> Void)?
    var onFinish: (() -> Void)?
    private let heading = UILabel()
    private let close = GlassCloseButton(frame: .zero)
    private let value = UILabel()
    private let slider = UISlider()
    private let patterns = UISegmentedControl(items: PenLinePattern.allCases.map(\.title))
    private var finished = false
    private var average: Double
    private var pattern: PenLinePattern

    init(average: Double, pattern: PenLinePattern) {
        self.average = average
        self.pattern = pattern
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 352, height: 222)
        modalPresentationStyle = .popover
    }
    required init?(coder: NSCoder) { fatalError("Use init(average:pattern:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppTheme.surface
        heading.font = AppTheme.futuraDemi(20)
        heading.text = "Stiftdicke anpassen"
        heading.textAlignment = .center
        heading.textColor = AppTheme.ink
        view.addSubview(heading)
        close.addTarget(self, action: #selector(closePanel), for: .touchUpInside)
        view.addSubview(close)
        patterns.selectedSegmentIndex = PenLinePattern.allCases.firstIndex(of: pattern) ?? 0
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
        patterns.frame = CGRect(x: 18, y: 79, width: w - 36, height: 39)
        value.frame = CGRect(x: 20, y: 131, width: w - 40, height: 25)
        slider.frame = CGRect(x: 20, y: 161, width: w - 40, height: 38)
    }
    private func updateValue() {
        value.text = String(format: "Stärke des Stiftes: %.2f mm", average)
    }
    @objc private func changed() {
        average = Double(slider.value)
        pattern = PenLinePattern.allCases[max(0, patterns.selectedSegmentIndex)]
        updateValue()
        onEdit?(average, pattern)
    }
    private func finish() {
        guard !finished else { return }
        finished = true
        onFinish?()
    }
    @objc private func closePanel() {
        finish()
        dismiss(animated: true)
    }
    func popoverPresentationControllerDidDismissPopover(
        _ popoverPresentationController: UIPopoverPresentationController) {
        finish()
    }
}
