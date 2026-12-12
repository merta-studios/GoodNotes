import UIKit

// V206 (#10): Weltkugel-Fenster. DESIGN APP-FREMD — bewusst KEIN GoodNotes-Look:
// leeres dunkelgraues, quadratisches/eckiges Fenster (KEIN cornerRadius), sehr leichter
// transparent-weißer Rand, ganz leichter kurzer Schatten. Kein Liquid Glass am ✕.
// Z-Index: über ALLES. Harte Ausnahme: die Lasso-Bar und die Apple-Pencil-Squeeze-Bar
// dürfen darüber liegen (sie leben in NotebookView — dokumentierte Ausnahme).
final class GlobeWindowView: UIView, UIGestureRecognizerDelegate {

    static let defaultSize = CGSize(width: 360, height: 300)
    private static let minSize = CGSize(width: 220, height: 170)

    private let contentArea = UIView()
    /// V210 (#5): Raster-Auswahl im Fenster — quadratische Buttons ohne Icon, Titel
    /// UNTEN am Button, grau, KEINE Abrundung, heller beim Hovern, noch heller beim
    /// Klick. Bei zu kleinem Fenster: Liste mit Scrollen.
    private let gridScroll = UIScrollView()
    private var gridButtons: [GlobeGridButton] = []
    /// V211 (#5): Feld-Tap → überblendete, erstmal LEERE Detail-Seite mit Rück-Button
    /// oben links (Design wie der ✕-Button, KEIN Liquid Glass).
    private let detailView = UIView()
    private let backButton = UIButton(type: .system)
    private var detailVisible = false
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

        // V210 (#5): Inhalt = Raster-Auswahl (KI-Assistent, YouTube, Web, Ansicht).
        contentArea.backgroundColor = .clear
        addSubview(contentArea)
        gridScroll.backgroundColor = .clear
        gridScroll.alwaysBounceVertical = false
        gridScroll.showsVerticalScrollIndicator = true
        contentArea.addSubview(gridScroll)
        for title in ["KI-Assistent", "YouTube", "Web", "Ansicht"] {
            let btn = GlobeGridButton(title: title)
            btn.onTap = { [weak self, weak btn] in
                guard let self, let btn else { return }
                self.showDetail(title: btn.titleText)
            }
            gridScroll.addSubview(btn)
            gridButtons.append(btn)
        }
        // V211 (#5): Detail-Seite (leer) + Rück-Button oben links (wie der ✕-Button).
        detailView.backgroundColor = .clear
        detailView.alpha = 0
        detailView.isHidden = true
        contentArea.addSubview(detailView)
        backButton.setTitle("‹", for: .normal)
        backButton.titleLabel?.font = UIFont.systemFont(ofSize: 22, weight: .semibold)
        backButton.setTitleColor(UIColor.white.withAlphaComponent(0.85), for: .normal)
        backButton.setTitleColor(.white, for: .highlighted)
        backButton.backgroundColor = .clear
        backButton.layer.cornerRadius = 0
        backButton.layer.borderWidth = 1
        backButton.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
        backButton.addTarget(self, action: #selector(backTapped), for: .touchUpInside)
        detailView.addSubview(backButton)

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

        // V207 (#10d): ECHTER Pan statt Halten+Ziehen — sofort zuverlässig, kein langes
        // Pressen nötig („es soll einfacher und zuverlässiger funktionieren").
        // V208 (#9b): Ziehen NUR über den Teil OBEN LINKS neben dem ✕ („das Fenster kann
        // man überall ziehen, darf man nicht") — nicht mehr über die ganze Fläche.
        let dragPan = UIPanGestureRecognizer(target: self, action: #selector(handleDragPan(_:)))
        dragPan.maximumNumberOfTouches = 1
        dragPan.delegate = self
        addGestureRecognizer(dragPan)

        NotificationCenter.default.addObserver(
            self, selector: #selector(clampOnScreen),
            name: UIDevice.orientationDidChangeNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    /// V208 (#9b): Ziehen NICHT überall (Inhalt/Karte/Greifer bleiben frei).
    /// V211 (#5): „man kann es nicht zuverlässig verschieben" — die Zone ist jetzt das
    /// GESAMTE Kopfband links neben dem ✕ (64 pt hoch) PLUS die Randstreifen (16 pt)
    /// links/rechts/unten um den Inhalt herum: großzügig greifbar, ohne dass Karten
    /// oder der Greifer mitziehen.
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer is UIPanGestureRecognizer, gestureRecognizer.view === self {
            // V212 (#5): „man kann es nicht zuverlässig verschieben" — große Ziehzonen:
            // Kopfband links neben dem ✕ (72 pt) + 24-pt-Randstreifen + generell alles,
            // was KEIN bedienbares Element ist (Buttons/Greifer/Raster bleiben frei).
            let pt = gestureRecognizer.location(in: self)
            let closeSide: CGFloat = 30
            let closeMinX = bounds.width - closeSide - 8
            let topBand = CGRect(x: 0, y: 0, width: max(0, closeMinX - 4), height: 72)
            let edge: CGFloat = 24
            let leftStrip = CGRect(x: 0, y: 0, width: edge, height: bounds.height)
            let rightStrip = CGRect(x: bounds.width - edge, y: 0, width: edge, height: bounds.height)
            let bottomStrip = CGRect(x: 0, y: bounds.height - edge, width: bounds.width, height: edge)
            if topBand.contains(pt) || leftStrip.contains(pt) || rightStrip.contains(pt)
                || bottomStrip.contains(pt) {
                return !resizeGrabber.frame.contains(pt)
            }
            // Außerhalb des Rasters: Ziehen überall dort, wo nichts Klickbares liegt.
            if gridScroll.frame.contains(pt) && !detailVisible { return false }
            var v: UIView? = hitTest(pt, with: nil)
            while let cur = v, cur !== self {
                if cur is UIControl { return false }
                if cur === resizeGrabber { return false }
                v = cur.superview
            }
            return true
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    // MARK: - Lifecycle

    /// Erneute Aktivierung = Ausgangszustand (Position/Größe zurückgesetzt).
    /// V209 (#8c): Das Fenster wird im übergebenen HOST eingehängt (NotebookView), damit
    /// Lasso-Bar, Bar 3 und Squeeze-Bar darüber liegen können — nicht mehr auf UIWindow-Ebene.
    static func present(in host: UIView, reset: Bool) -> GlobeWindowView {
        if let existing = host.subviews.compactMap({ $0 as? GlobeWindowView }).first {
            if reset {
                existing.frame = existing.initialFrame
                existing.clampFullyOnScreen()
            }
            host.bringSubviewToFront(existing)
            return existing
        }
        let view = GlobeWindowView(frame: .zero)
        let size = defaultSize
        let origin = CGPoint(x: round((host.bounds.width - size.width) * 0.5),
                             y: round(host.bounds.height * 0.14))
        view.frame = CGRect(origin: origin, size: size)
        view.initialFrame = view.frame
        host.addSubview(view)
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

        // V211 (#5): Raster IMMER 3 Spalten („die Felder sollen 3 Spalten sein, nicht
        // zwei"), Text im Feld, Titel passend skaliert; zu schmal → einspaltige Liste
        // mit Scrollen („Wenn das Fenster zu Klein wird zu einer Liste mit Scrollen").
        gridScroll.frame = CGRect(x: 16, y: 58, width: max(40, w - 32), height: max(40, h - 76))
        let gw = gridScroll.bounds.width
        let listMode = gw < 240
        let cols: CGFloat = listMode ? 1 : 3
        let spacing: CGFloat = 10
        let cellW = floor((gw - spacing * (cols - 1)) / cols)
        let cellH = listMode ? 56 : cellW
        for (i, btn) in gridButtons.enumerated() {
            let col = CGFloat(i % Int(cols))
            let row = CGFloat(i / Int(cols))
            btn.frame = CGRect(x: col * (cellW + spacing), y: row * (cellH + spacing),
                               width: cellW, height: cellH)
        }
        let contentH = ceil(CGFloat(gridButtons.count) / cols) * (cellH + spacing) + spacing
        gridScroll.contentSize = CGSize(width: gw, height: contentH)

        // Detail-Seite füllt den Inhalt; Rück-Button oben links wie der ✕-Button.
        detailView.frame = CGRect(x: 0, y: 0, width: w, height: h)
        let backSide: CGFloat = 30
        backButton.frame = CGRect(x: 8, y: 8, width: backSide, height: backSide)
    }

    // MARK: - Detail-Seite (V211 #5): Überblenden + Zurück

    private func showDetail(title: String) {
        guard !detailVisible else { return }
        detailVisible = true
        detailView.isHidden = false
        detailView.accessibilityLabel = title
        UIView.animate(withDuration: 0.22, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseInOut]) {
            self.gridScroll.alpha = 0
            self.detailView.alpha = 1
        } completion: { _ in
            self.gridScroll.isHidden = true
        }
    }

    @objc private func backTapped() {
        guard detailVisible else { return }
        detailVisible = false
        gridScroll.isHidden = false
        UIView.animate(withDuration: 0.22, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseInOut]) {
            self.gridScroll.alpha = 1
            self.detailView.alpha = 0
        } completion: { _ in
            self.detailView.isHidden = true
        }
    }

    // MARK: - Close

    @objc private func closeTapped() {
        onClose?()
    }

    // MARK: - Drag (überall neben dem Kreuz — darf über die Ränder)

    @objc private func handleDragPan(_ g: UIPanGestureRecognizer) {
        guard let superview else { return }
        // „Ziehen geht überall" — aber NICHT auf ✕ oder Greifer.
        if g.state == .began {
            let local = g.location(in: self)
            if closeButton.frame.contains(local) || resizeGrabber.frame.contains(local) {
                g.state = .cancelled
                return
            }
            panStartFrame = frame
        }
        guard g.state == .changed else { return }
        let t = g.translation(in: superview)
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


// MARK: - V210 (#5): Raster-Button (quadratisch, Titel UNTEN, kein Icon)

final class GlobeGridButton: UIControl {
    private let box = UIView()
    private let titleLabel = UILabel()
    private var isHovering = false
    /// V211 (#5): Titel des Felds (für die Detail-Seite).
    let titleText: String
    var onTap: (() -> Void)?

    init(title: String) {
        titleText = title
        super.init(frame: .zero)
        box.backgroundColor = UIColor(white: 0.30, alpha: 1)
        box.layer.cornerRadius = 0
        box.isUserInteractionEnabled = false
        addSubview(box)
        // V211 (#5): „der Text soll im Feld sein und der Titel auch passend skaliert"
        // — Label mittig INNEN, skaliert auf die Feldbreite.
        titleLabel.text = title
        titleLabel.font = UIFont.systemFont(ofSize: 13.5, weight: .semibold)
        titleLabel.textColor = UIColor.white.withAlphaComponent(0.90)
        titleLabel.textAlignment = .center
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.55
        titleLabel.isUserInteractionEnabled = false
        addSubview(titleLabel)
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        addGestureRecognizer(hover)
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
    }

    required init?(coder: NSCoder) { return nil }

    @objc private func tapped() {
        onTap?()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        box.frame = bounds
        titleLabel.frame = bounds.insetBy(dx: 8, dy: 8)
    }

    override var isHighlighted: Bool {
        didSet { refreshShade() }
    }

    @objc private func handleHover(_ g: UIHoverGestureRecognizer) {
        switch g.state {
        case .began, .changed: isHovering = true
        default: isHovering = false
        }
        refreshShade()
    }

    private func refreshShade() {
        // grau → heller beim Hovern → noch heller beim Klick.
        let white: CGFloat = isHighlighted ? 0.48 : (isHovering ? 0.40 : 0.30)
        UIView.animate(withDuration: 0.12) {
            self.box.backgroundColor = UIColor(white: white, alpha: 1)
        }
    }
}
