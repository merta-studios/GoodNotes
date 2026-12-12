import UIKit

// V206 (#10): Weltkugel-Fenster. DESIGN APP-FREMD — bewusst KEIN GoodNotes-Look:
// leeres dunkelgraues, quadratisches/eckiges Fenster (KEIN cornerRadius), sehr leichter
// transparent-weißer Rand, ganz leichter kurzer Schatten. Kein Liquid Glass am ✕.
// Z-Index: über ALLES. Harte Ausnahme: die Lasso-Bar und die Apple-Pencil-Squeeze-Bar
// dürfen darüber liegen (sie leben in NotebookView — dokumentierte Ausnahme).
final class GlobeWindowView: UIView {

    static let defaultSize = CGSize(width: 360, height: 300)
    private static let minSize = CGSize(width: 220, height: 170)

    private let contentArea = UIView()
    private let closeButton = UIButton(type: .system)
    private let resizeGrabber = UIView()
    private let grabberGlyph = UIImageView()

    var onClose: (() -> Void)?

    private var initialFrame: CGRect = .zero
    private var panStartFrame: CGRect = .zero
    private var dragStartLocation: CGPoint = .zero
    private var resizeStartFrame: CGRect = .zero

    // MARK: - Init

    override init(frame: CGRect) {
        super.init(frame: frame)

        // Design app-fremd: dunkelgrau, eckig, dünner weißer Rand, kurzer Schatten.
        backgroundColor = UIColor(white: 0.17, alpha: 1)
        layer.cornerRadius = 0
        layer.borderWidth = 1
        layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.18
        layer.shadowRadius = 5
        layer.shadowOffset = CGSize(width: 0, height: 2)

        // Leerer Inhalt — bewusst nichts app-eigenes.
        contentArea.backgroundColor = .clear
        addSubview(contentArea)

        // ✕ oben rechts — quadratisch, weiß-transparenter Klick-Hintergrund, KEIN Glass.
        closeButton.setTitle("✕", for: .normal)
        closeButton.titleLabel?.font = UIFont.systemFont(ofSize: 15, weight: .semibold)
        closeButton.setTitleColor(UIColor.white.withAlphaComponent(0.85), for: .normal)
        closeButton.setTitleColor(UIColor.white, for: .highlighted)
        closeButton.backgroundColor = .clear
        closeButton.layer.cornerRadius = 0
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        addSubview(closeButton)

        // Greifer unten rechts — quadratisch, weiß-transparenter Klick-Hintergrund.
        resizeGrabber.backgroundColor = .clear
        resizeGrabber.layer.borderWidth = 1
        resizeGrabber.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
        addSubview(resizeGrabber)
        grabberGlyph.image = UIImage(systemName: "arrow.down.right.and.arrow.up.left")
        grabberGlyph.tintColor = UIColor.white.withAlphaComponent(0.55)
        grabberGlyph.contentMode = .scaleAspectFit
        grabberGlyph.isUserInteractionEnabled = false
        resizeGrabber.addSubview(grabberGlyph)

        let resizePan = UIPanGestureRecognizer(target: self, action: #selector(handleResizePan(_:)))
        resizeGrabber.addGestureRecognizer(resizePan)

        // Ziehen per Halten (überall neben dem Kreuz) und dann Ziehen.
        let dragLongPress = UILongPressGestureRecognizer(target: self, action: #selector(handleDragLongPress(_:)))
        dragLongPress.minimumPressDuration = 0.12
        addGestureRecognizer(dragLongPress)

        NotificationCenter.default.addObserver(
            self, selector: #selector(clampOnScreen),
            name: UIDevice.orientationDidChangeNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    // MARK: - Lifecycle

    /// Erneute Aktivierung = Ausgangszustand (Position/Größe zurückgesetzt).
    static func present(in window: UIWindow, reset: Bool) -> GlobeWindowView {
        if let existing = window.subviews.compactMap({ $0 as? GlobeWindowView }).first {
            if reset {
                existing.frame = existing.initialFrame
                existing.clampFullyOnScreen()
            }
            window.bringSubviewToFront(existing)
            return existing
        }
        let view = GlobeWindowView(frame: .zero)
        let size = defaultSize
        let origin = CGPoint(x: round((window.bounds.width - size.width) * 0.5),
                             y: round(window.bounds.height * 0.14))
        view.frame = CGRect(origin: origin, size: size)
        view.initialFrame = view.frame
        window.addSubview(view)
        return view
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let h = bounds.height
        let closeSide: CGFloat = 30
        closeButton.frame = CGRect(x: w - closeSide - 8, y: 8, width: closeSide, height: closeSide)
        contentArea.frame = CGRect(x: 0, y: 0, width: w, height: h)
        // Greifer behält seinen Abstand zum unteren/rechten Rand (wächst mit dem Fenster).
        let grabberSide: CGFloat = 26
        resizeGrabber.frame = CGRect(x: w - grabberSide - 10, y: h - grabberSide - 10,
                                     width: grabberSide, height: grabberSide)
        grabberGlyph.frame = resizeGrabber.bounds.insetBy(dx: 5, dy: 5)
    }

    // MARK: - Close

    @objc private func closeTapped() {
        onClose?()
    }

    // MARK: - Drag (Halten neben dem Kreuz, dann Ziehen — darf über die Ränder)

    @objc private func handleDragLongPress(_ g: UILongPressGestureRecognizer) {
        guard let superview else { return }
        // „Halten und Ziehen geht überall" — aber NICHT auf ✕ oder Greifer.
        let local = g.location(in: self)
        if closeButton.frame.contains(local) || resizeGrabber.frame.contains(local) { return }
        switch g.state {
        case .began:
            panStartFrame = frame
            dragStartLocation = g.location(in: superview)
        case .changed:
            // UILongPressGestureRecognizer kennt kein `translation` — Delta manuell.
            let now = g.location(in: superview)
            let t = CGPoint(x: now.x - dragStartLocation.x, y: now.y - dragStartLocation.y)
            var f = panStartFrame.offsetBy(dx: t.x, dy: t.y)
            // Darf über die Ränder hinaus — aber der Ziehbereich (Kopfzeile mit ✕,
            // mindestens 120×44) bleibt sichtbar.
            let visibleW: CGFloat = 120
            let visibleH: CGFloat = 44
            f.origin.x = max(min(f.origin.x, superview.bounds.width - visibleW),
                             visibleW - f.width)
            f.origin.y = max(min(f.origin.y, superview.bounds.height - visibleH),
                             visibleH - f.height)
            frame = f
        default:
            break
        }
    }

    // MARK: - Resize (oben bleibt fix — der Greifer behält den Abstand nach oben)

    @objc private func handleResizePan(_ g: UIPanGestureRecognizer) {
        guard let superview else { return }
        switch g.state {
        case .began:
            resizeStartFrame = frame
        case .changed:
            let t = g.translation(in: superview)
            var size = CGSize(width: resizeStartFrame.width + t.x,
                              height: resizeStartFrame.height + t.y)
            size.width = max(Self.minSize.width, size.width)
            size.height = max(Self.minSize.height, size.height)
            // Nicht über den Bildschirmrand hinauswachsen.
            size.width = min(size.width, superview.bounds.width - resizeStartFrame.origin.x)
            size.height = min(size.height, superview.bounds.height - resizeStartFrame.origin.y)
            // Oberer Rand bleibt fix (Greifer behält den Abstand nach oben).
            frame = CGRect(x: resizeStartFrame.origin.x, y: resizeStartFrame.origin.y,
                           width: size.width, height: size.height)
            setNeedsLayout()
        default:
            break
        }
    }

    // MARK: - Rotation/Resize: nie hinterm Bildschirm

    @objc private func clampOnScreen() {
        clampFullyOnScreen()
    }

    private func clampFullyOnScreen() {
        guard let superview else { return }
        var f = frame
        f.size.width = min(f.size.width, superview.bounds.width)
        f.size.height = min(f.size.height, superview.bounds.height)
        f.origin.x = max(0, min(f.origin.x, superview.bounds.width - f.size.width))
        f.origin.y = max(0, min(f.origin.y, superview.bounds.height - f.size.height))
        frame = f
        setNeedsLayout()
    }
}
