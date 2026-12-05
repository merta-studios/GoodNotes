import UIKit

// Selection palette only: the ten stored note colors never change. Darken
// swatches just for contrast in this popup, not the note or the Bar-3 palette.
private final class NotePaletteSwatch: UIButton {
    var isActiveColor = false { didSet { updateOutline(animated: false) } }
    private var isHovering = false
    private let checkmark = UIImageView(image: UIImage(systemName: "checkmark",
        withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .bold)))

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = 10
        layer.borderColor = AppTheme.ink.cgColor
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOffset = .zero
        checkmark.tintColor = AppTheme.ink
        checkmark.isUserInteractionEnabled = false
        addSubview(checkmark)
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(trackHover(_:))))
        updateOutline(animated: false)
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
    override func layoutSubviews() {
        super.layoutSubviews()
        checkmark.frame = bounds.insetBy(dx: 11, dy: 11)
    }
    @objc private func trackHover(_ recognizer: UIHoverGestureRecognizer) {
        let active = recognizer.state == .began || recognizer.state == .changed
        guard active != isHovering else { return }
        isHovering = active
        updateOutline(animated: true)
    }
    private func updateOutline(animated: Bool) {
        checkmark.isHidden = !isActiveColor
        let changes = {
            self.layer.borderWidth = self.isActiveColor ? 3.5 : self.isHovering ? 2.5 : 1
            self.layer.shadowOpacity = self.isActiveColor ? 0.28 : self.isHovering ? 0.22 : 0.10
            self.layer.shadowRadius = self.isActiveColor || self.isHovering ? 5 : 2
            self.transform = self.isHovering ? CGAffineTransform(scaleX: 1.13, y: 1.13) : .identity
        }
        if animated { UIView.animate(withDuration: 0.15, delay: 0,
            options: [.beginFromCurrentState, .allowUserInteraction], animations: changes) }
        else { changes() }
    }
}

public final class StickyNoteColorPanel: UIViewController, BubbleHostedPanel {
    public var onBubbleDismiss: (() -> Void)?
    public var onBubbleSizeChange: (() -> Void)?
    public var onColor: ((String) -> Void)?
    public var activeColors: Set<String> = [] { didSet { updateSelection() } }
    private let heading = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)
    private var colors: [NotePaletteSwatch] = []

    public override init(nibName nibNameOrNil: String?, bundle nibBundleOrNil: Bundle?) {
        super.init(nibName: nibNameOrNil, bundle: nibBundleOrNil)
        preferredContentSize = CGSize(width: 340, height: 197)
    }
    public required init?(coder: NSCoder) { fatalError("Use init(nibName:bundle:)") }

    public override func viewDidLoad() {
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
            let button = NotePaletteSwatch(frame: .zero)
            button.tag = index
            let base = PenPalette.color(hex)
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            base.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
            button.backgroundColor = UIColor(red: red * 0.94, green: green * 0.94,
                                             blue: blue * 0.94, alpha: 1)
            button.accessibilityLabel = "Notizzettel-Farbe \(index + 1)"
            button.addTarget(self, action: #selector(chosen(_:)), for: .touchUpInside)
            colors.append(button)
            view.addSubview(button)
        }
        updateSelection()
    }

    private func updateSelection() {
        for button in colors {
            button.isActiveColor = activeColors.contains(NoteColorDock.colors[button.tag])
        }
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        heading.frame = CGRect(x: 18, y: 12, width: view.bounds.width - 98, height: 39)
        closeButton.frame = CGRect(x: view.bounds.width - 69, y: 4, width: 54, height: 54)
        let side: CGFloat = 39
        let spacing: CGFloat = 20
        let left = (view.bounds.width - (5 * side + 4 * spacing)) / 2
        for (index, button) in colors.enumerated() {
            button.frame = CGRect(x: left + CGFloat(index % 5) * (side + spacing),
                y: 62 + CGFloat(index / 5) * 58, width: side, height: side)
        }
    }

    @objc private func close() { onBubbleDismiss?() }
    @objc private func chosen(_ sender: NotePaletteSwatch) {
        let chosen = NoteColorDock.colors[sender.tag]
        activeColors = [chosen]
        onColor?(chosen)
    }
}
