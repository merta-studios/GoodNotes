import UIKit

// Note-only selection palette: intentionally no pen settings, HSV picker, fill,
// eyedropper or destructive color editing. These are the immutable Bar-3 colors.
final class StickyNoteColorPanel: UIViewController, BubbleHostedPanel {
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onColor: ((String) -> Void)?
    private let heading = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)
    private var colors: [AccessoryButton] = []

    override init(nibName nibNameOrNil: String?, bundle nibBundleOrNil: Bundle?) {
        super.init(nibName: nibNameOrNil, bundle: nibBundleOrNil)
        preferredContentSize = CGSize(width: 340, height: 197)
    }
    required init?(coder: NSCoder) { fatalError("Use init(nibName:bundle:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        heading.text = "Farbe ändern"
        heading.font = AppTheme.futuraDemi(21)
        heading.textColor = AppTheme.ink
        view.addSubview(heading)
        closeButton.accessibilityLabel = "Schließen"
        closeButton.addTarget(self, action: #selector(close), for: .touchUpInside)
        view.addSubview(closeButton)
        for (index, hex) in NoteColorDock.colors.enumerated() {
            let button = AccessoryButton(frame: .zero)
            button.tag = index
            button.restingColor = PenPalette.color(hex)
            button.layer.cornerRadius = 9
            button.layer.borderColor = AppTheme.border.cgColor
            button.layer.borderWidth = 1
            button.accessibilityLabel = "Notizzettel-Farbe \(index + 1)"
            button.addTarget(self, action: #selector(chosen(_:)), for: .touchUpInside)
            colors.append(button)
            view.addSubview(button)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        heading.frame = CGRect(x: 18, y: 12, width: view.bounds.width - 86, height: 39)
        closeButton.frame = CGRect(x: view.bounds.width - 53, y: 12, width: 36, height: 36)
        let side: CGFloat = 39
        let spacing: CGFloat = 20
        let left = (view.bounds.width - (5 * side + 4 * spacing)) / 2
        for (index, button) in colors.enumerated() {
            button.frame = CGRect(x: left + CGFloat(index % 5) * (side + spacing),
                y: 62 + CGFloat(index / 5) * 58, width: side, height: side)
        }
    }

    @objc private func close() { onBubbleDismiss?() }
    @objc private func chosen(_ sender: AccessoryButton) {
        onColor?(NoteColorDock.colors[sender.tag])
    }
}
