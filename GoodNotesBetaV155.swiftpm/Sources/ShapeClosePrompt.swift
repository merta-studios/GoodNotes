import UIKit

// MARK: - V155 (P7 Draw Shape): "Form schließen?" confirmation
//
// When a freehand Draw-Shape contour returns to its start point, the app used
// to close it AUTOMATICALLY on pen lift — without ever asking. The user
// explicitly wants a question at that moment ("ob der Nutzer sie geschlossen
// haben möchte"), while the system keeps recognising other shapes as usual
// (the prompt is strictly per-stroke and never blocks the live preview).
//
// The panel is hosted in the app's shared arrow bubble (same AccessoryBubble
// chrome as the pen & eraser panels) via `showPenPanel(_:from:anchorPointInSelf:)`.

final class ShapeClosePromptViewController: UIViewController, BubbleHostedPanel {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?

    /// `true` = close the contour, `false` = keep it open.
    var onAnswer: ((Bool) -> Void)?

    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let closeButton = RoundedActionButton(frame: .zero)
    private let keepOpenButton = RoundedActionButton(frame: .zero)

    private static let panelSize = CGSize(width: 320, height: 150)

    init() {
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("Use init()") }

    override func loadView() {
        let root = UIView(frame: CGRect(origin: .zero, size: Self.panelSize))
        root.backgroundColor = .clear
        view = root

        titleLabel.text = "Geschlossene Form?"
        titleLabel.font = AppTheme.futuraDemi(15.5)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        titleLabel.isUserInteractionEnabled = false
        titleLabel.frame = CGRect(x: 16, y: 14, width: Self.panelSize.width - 32, height: 22)
        root.addSubview(titleLabel)

        subtitleLabel.text = "Die Linie kehrt zum Startpunkt zurück. " +
            "Soll sie geschlossen werden?"
        subtitleLabel.font = AppTheme.futuraMedium(12)
        subtitleLabel.textColor = AppTheme.muted
        subtitleLabel.textAlignment = .center
        subtitleLabel.numberOfLines = 2
        subtitleLabel.isUserInteractionEnabled = false
        subtitleLabel.frame = CGRect(x: 20, y: 38, width: Self.panelSize.width - 40, height: 34)
        root.addSubview(subtitleLabel)

        let buttonW = (Self.panelSize.width - 16 * 2 - 12) / 2
        closeButton.setLabel("Schließen")
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        closeButton.frame = CGRect(x: 16, y: 86, width: buttonW, height: 46)
        root.addSubview(closeButton)

        keepOpenButton.setLabel("Offen lassen")
        keepOpenButton.addTarget(self, action: #selector(keepOpenTapped), for: .touchUpInside)
        keepOpenButton.frame = CGRect(x: 16 + buttonW + 12, y: 86, width: buttonW, height: 46)
        root.addSubview(keepOpenButton)
    }

    @objc private func closeTapped() {
        onAnswer?(true)
    }

    @objc private func keepOpenTapped() {
        onAnswer?(false)
    }

    override var preferredContentSize: CGSize {
        get { Self.panelSize }
        set { }
    }
}