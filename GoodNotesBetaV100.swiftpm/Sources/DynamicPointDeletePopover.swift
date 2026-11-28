import UIKit

/// V100 (#8): App-style speech-bubble popover hosted inside `AccessoryBubble` directly
/// above a tapped Dynamic Curve / Dynamic Elbow control point, replacing the centered
/// `UIAlertController`. Shows "Möchtest du diesen Punkt entfernen?" with side-by-side
/// whole-button animated "Ja" and "Nein" options.
final class DynamicPointDeletePopoverViewController: UIViewController, BubbleHostedPanel {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onConfirmDelete: (() -> Void)?
    var onCancelDelete: (() -> Void)?
    var onFeedback: ((UIView, Bool) -> Void)?

    private let messageLabel = UILabel()
    private let yesButton = AccessoryButton(frame: .zero)
    private let noButton = AccessoryButton(frame: .zero)
    private var resolved = false

    init() {
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 266, height: 112)
    }

    required init?(coder: NSCoder) { fatalError("Use init()") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        messageLabel.text = "Möchtest du diesen Punkt entfernen?"
        messageLabel.font = AppTheme.futuraDemi(14.5)
        messageLabel.textColor = AppTheme.ink
        messageLabel.textAlignment = .center
        messageLabel.numberOfLines = 2
        view.addSubview(messageLabel)

        configureChoice(yesButton, title: "Ja", destructive: true, action: #selector(tappedYes))
        configureChoice(noButton, title: "Nein", destructive: false, action: #selector(tappedNo))
        view.addSubview(yesButton)
        view.addSubview(noButton)
    }

    private func configureChoice(_ button: AccessoryButton,
                                 title: String,
                                 destructive: Bool,
                                 action: Selector) {
        button.animatePressScale = true
        if destructive {
            button.restingColor = UIColor.systemRed.withAlphaComponent(0.14)
            button.hoverSurfaceColor = UIColor.systemRed.withAlphaComponent(0.22)
            button.pressedSurfaceColor = UIColor.systemRed.withAlphaComponent(0.32)
            button.setTitleColor(.systemRed, for: .normal)
        } else {
            button.restingColor = AppTheme.modeRest
            button.hoverSurfaceColor = AppTheme.pressed.withAlphaComponent(0.75)
            button.pressedSurfaceColor = AppTheme.pressed
            button.setTitleColor(AppTheme.ink, for: .normal)
        }
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = AppTheme.futuraDemi(15)
        button.layer.cornerRadius = 12
        button.layer.cornerCurve = .continuous
        button.addTarget(self, action: action, for: .touchUpInside)
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleChoiceHover(_:)))
        button.addGestureRecognizer(hover)
    }

    @objc private func handleChoiceHover(_ recognizer: UIHoverGestureRecognizer) {
        guard let btn = recognizer.view as? AccessoryButton else { return }
        btn.isPencilHovered = recognizer.state == .began || recognizer.state == .changed
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        let pad: CGFloat = 14
        let gap: CGFloat = 10
        messageLabel.frame = CGRect(x: pad, y: 12, width: w - pad * 2, height: 38)
        let btnW = (w - pad * 2 - gap) * 0.5
        let btnY: CGFloat = 58
        let btnH: CGFloat = 40
        yesButton.setRestingFrame(CGRect(x: pad, y: btnY, width: btnW, height: btnH))
        noButton.setRestingFrame(CGRect(x: pad + btnW + gap, y: btnY, width: btnW, height: btnH))
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if !resolved {
            resolved = true
            onCancelDelete?()
        }
    }

    @objc private func tappedYes() {
        guard !resolved else { return }
        resolved = true
        onFeedback?(yesButton, yesButton.wasPressedByPencil)
        onConfirmDelete?()
        onBubbleDismiss?()
    }

    @objc private func tappedNo() {
        guard !resolved else { return }
        resolved = true
        onFeedback?(noButton, noButton.wasPressedByPencil)
        onCancelDelete?()
        onBubbleDismiss?()
    }
}
