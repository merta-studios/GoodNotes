import UIKit

enum SelectionAction: Equatable, Hashable {
    case recolor,
         textFontSize, textFontFamily, textBoxStyle, textAlignment, textLineSpacing, textFormat,
         strokeSettings, lineStartArrow, lineEndArrow,
         pointsMode, duplicate, delete, resize, menu,
         cut, front, back, copy, paste, screenshot, fold, unfold, cropImage,
         lockImages, unlockSelection, createObject,
         convertMenu, convertToText, convertToMath, convertToHandwriting, convertTableToLines
}

// Small original glyphs for the selection bar. The edit menu itself is UIKit's
// native UIEditMenuInteraction rather than a lookalike custom menu view.
enum SelectionGlyph {
    static func image(for action: SelectionAction) -> UIImage? {
        if action == .menu {
            // Reuse the approved Blattwerk gallery's More icon.
            if let image = UIImage(named: "BWMoreGreen") {
                return UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32)).image { _ in
                    image.draw(in: CGRect(x: 0, y: 0, width: 32, height: 32))
                }.withRenderingMode(.alwaysOriginal)
            }
            // Own, generously sized ellipsis glyph: native UIKit still owns
            // the actual vertical action menu and its presentation.
            return UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32)).image { image in
                let ctx = image.cgContext
                ctx.setStrokeColor(UIColor.black.cgColor)
                ctx.setFillColor(UIColor.black.cgColor)
                ctx.setLineWidth(1.8)
                ctx.strokeEllipse(in: CGRect(x: 2, y: 2, width: 28, height: 28))
                for x in [10.5, 16.0, 21.5] {
                    ctx.fillEllipse(in: CGRect(x: x - 1.25, y: 14.75, width: 2.5, height: 2.5))
                }
            }.withRenderingMode(.alwaysTemplate)
        }
        let names: [SelectionAction: String] = [
            .copy: "B01Copy", .duplicate: "B01DuplicateGreen",
            .resize: "B01Resize", .cut: "B01Cut", .paste: "B01Paste",
            .delete: "B01Delete", .front: "B02Front", .back: "B02Back",
            .screenshot: "B04Screenshot", .cropImage: "B06CropImage",
            .lockImages: "B01LockGreen",
            .unlockSelection: "B01UnlockGreen",
            .createObject: "G11CreateObjectGreen",
            .textFontFamily: "B02FontGreen",
            .textLineSpacing: "B02LineSpacingGreen",
            .textFormat: "B02TextFormatGreen",
            .lineStartArrow: "B10LineStartGreen",
            .lineEndArrow: "B10LineEndGreen",
            .convertMenu: "B02ConvertMenuGreen",
            .convertToText: "B02ConvertTextGreen",
            .convertToMath: "B02ConvertMathGreen",
            .convertToHandwriting: "G31ConvertHandwritingGreen"
        ]
        if let name = names[action], let image = UIImage(named: name, in: .module,
                                                           compatibleWith: nil) {
            return UIGraphicsImageRenderer(size: CGSize(width: 28, height: 28)).image { _ in
                image.draw(in: CGRect(x: 0, y: 0, width: 28, height: 28))
            }.withRenderingMode(.alwaysOriginal)
        }
        if action == .fold || action == .unfold {
            // V200 (#39): scaled down so the raw asset no longer fills the button and gets
            // clipped by its circle. V206 (#39): 21 pt read as "too small" next to the other
            // Lasso glyphs (27–28 pt canvases, ~24 pt optical) — 24 pt matches them while
            // staying inside the circular button (12·√2 ≈ 17 < 18 pt radius).
            guard let raw = UIImage(named: action == .fold ? "NoteFold" : "NoteUnfold",
                                    in: .module, compatibleWith: nil) else { return nil }
            let side: CGFloat = 24
            let format = UIGraphicsImageRendererFormat.default()
            format.opaque = false
            return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
                let ratio = raw.size.width / max(1, raw.size.height)
                var w = side, h = side
                if ratio > 1 { h = side / ratio } else if ratio > 0 { w = side * ratio }
                raw.draw(in: CGRect(x: (side - w) * 0.5, y: (side - h) * 0.5, width: w, height: h))
            }.withRenderingMode(.alwaysOriginal)
        }
        if action == .strokeSettings { return UIImage(named: "B05Thickness", in: .module, compatibleWith: nil) }
        if action == .pointsMode || action == .convertTableToLines {
            return UIImage(named: "B05BezierPoints", in: .module, compatibleWith: nil)
        }
        if action == .delete { return UIImage(systemName: "trash") }
        if action != .copy && action != .duplicate && action != .resize { return nil }
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 28, height: 28))
        return renderer.image { context in
            let ctx = context.cgContext
            ctx.setStrokeColor(UIColor.black.cgColor)
            ctx.setLineWidth(1.9)
            ctx.setLineJoin(.round)
            if action == .copy || action == .duplicate {
                ctx.stroke(CGRect(x: 2, y: 2, width: 17, height: 17))
                // Knock out the portion of the rear sheet hidden behind the
                // front one; just drawing two outlines shows a false X.
                ctx.setBlendMode(.clear)
                ctx.fill(CGRect(x: 7, y: 7, width: 19, height: 19))
                ctx.setBlendMode(.normal)
                ctx.stroke(CGRect(x: 8, y: 8, width: 17, height: 17))
                if action == .duplicate {
                    // White badge cuts the overlapping borders; the plus is
                    // truly visible rather than hidden by a filled template mask.
                    ctx.setBlendMode(.clear)
                    ctx.fillEllipse(in: CGRect(x: 14, y: 14, width: 13, height: 13))
                    ctx.setBlendMode(.normal)
                    ctx.setStrokeColor(UIColor.black.cgColor)
                    ctx.strokeEllipse(in: CGRect(x: 14, y: 14, width: 13, height: 13))
                    ctx.move(to: CGPoint(x: 20.5, y: 16.5))
                    ctx.addLine(to: CGPoint(x: 20.5, y: 24.5))
                    ctx.move(to: CGPoint(x: 16.5, y: 20.5))
                    ctx.addLine(to: CGPoint(x: 24.5, y: 20.5))
                    ctx.strokePath()
                }
            } else {
                // Four small outlined corner nodes joined by straight edges.
                ctx.move(to: CGPoint(x: 7, y: 5)); ctx.addLine(to: CGPoint(x: 21, y: 5))
                ctx.move(to: CGPoint(x: 23, y: 7)); ctx.addLine(to: CGPoint(x: 23, y: 21))
                ctx.move(to: CGPoint(x: 21, y: 23)); ctx.addLine(to: CGPoint(x: 7, y: 23))
                ctx.move(to: CGPoint(x: 5, y: 21)); ctx.addLine(to: CGPoint(x: 5, y: 7))
                ctx.strokePath()
                for x in [2.5, 20.5] {
                    for y in [2.5, 20.5] {
                        ctx.setBlendMode(.clear)
                        ctx.fill(CGRect(x: x, y: y, width: 5, height: 5))
                        ctx.setBlendMode(.normal)
                        ctx.stroke(CGRect(x: x, y: y, width: 5, height: 5))
                    }
                }
            }
        }.withRenderingMode(.alwaysTemplate)
    }
}

final class SelectionActionBar: UIView, UIScrollViewDelegate {
    var onAction: ((SelectionAction) -> Void)?
    /// V102 (#13): Fires when the user scrolls the Lasso Bar horizontally in compact width so
    /// any currently open popover attached to Lasso Bar dismisses cleanly.
    var onScrollBegan: (() -> Void)?
    var menuProvider: (() -> UIMenu)?
    private(set) var buttons: [(SelectionAction, AccessoryButton)] = []
    private let scrollView = ButtonScrollView()
    private let colorDivider = UIView()
    /// V105 (#19): Single wide button ("Entsperren", 3x height width) shown exclusively when
    /// a locked Image or Text Box is tapped directly.
    private let unlockWideButton = AccessoryButton(frame: .zero)
    var lockedOnlyMode = false { didSet { setNeedsLayout() } }
    var resizing = false { didSet { setNeedsLayout() } }
    var allowsRecolor = true { didSet { setNeedsLayout() } }
    /// V89: True ONLY in `.textEdit` and `.textBoxEdit` modes — NEVER in normal Lasso
    /// selection or general Resize mode.
    var allowsTextActions = false { didSet { setNeedsLayout() } }
    var allowsStrokeSettings = false { didSet { setNeedsLayout() } }
    /// V97 (#15): Shown ONLY when exactly 1 Dynamic Curve or Dynamic Elbow Curve is selected.
    var allowsArrowheadActions = false { didSet { setNeedsLayout() } }
    var allowsPointsMode = false { didSet { setNeedsLayout() } }
    var allowsCropImage = false { didSet { setNeedsLayout() } }
    var allowsResize = true { didSet { setNeedsLayout() } }
    var allowsDuplicate = true { didSet { setNeedsLayout() } }
    var noteAction: SelectionAction? { didSet { setNeedsLayout() } }
    private var lastTextFormatting = TextFormatting()
    private var lastActiveTextAction: SelectionAction?

    private static let textActionSet: Set<SelectionAction> = [
        .textFontSize, .textFontFamily, .textBoxStyle, .textAlignment, .textLineSpacing, .textFormat
    ]

    var preferredWidth: CGFloat {
        if lockedOnlyMode { return 138 }
        return CGFloat(visibleButtons.count) * 43 + 7
    }
    private var visibleButtons: [(SelectionAction, AccessoryButton)] {
        buttons.filter { pair in
            if pair.0 == .recolor && !allowsRecolor { return false }
            if Self.textActionSet.contains(pair.0) && !allowsTextActions { return false }
            if pair.0 == .resize && (resizing || !allowsResize) { return false }
            if pair.0 == .duplicate && !allowsDuplicate { return false }
            if pair.0 == .fold || pair.0 == .unfold {
                return pair.0 == noteAction
            }
            if pair.0 == .strokeSettings && !allowsStrokeSettings { return false }
            if (pair.0 == .lineStartArrow || pair.0 == .lineEndArrow) && !allowsArrowheadActions {
                return false
            }
            if pair.0 == .pointsMode && !allowsPointsMode { return false }
            if pair.0 == .cropImage && !allowsCropImage { return false }
            return true
        }
    }
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = AppTheme.surface
        layer.borderWidth = 1
        layer.borderColor = AppTheme.border.cgColor
        layer.cornerRadius = 20
        clipsToBounds = true
        scrollView.backgroundColor = .clear
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceHorizontal = false
        scrollView.bounces = true
        scrollView.delaysContentTouches = false
        scrollView.clipsToBounds = true
        scrollView.delegate = self
        addSubview(scrollView)
        colorDivider.backgroundColor = AppTheme.border
        scrollView.addSubview(colorDivider)
        // V89/V97/V187 (#14): ALL object-specific actions sit BEFORE the divider
        // (color, text formatting, stroke settings, arrowheads, dynamic curve points,
        // image crop, sticky note fold/unfold); general actions follow after the divider.
        for action in [SelectionAction.recolor,
                       .textFontSize, .textFontFamily, .textBoxStyle,
                       .textAlignment, .textLineSpacing, .textFormat,
                       .strokeSettings, .lineStartArrow, .lineEndArrow,
                       .pointsMode, .cropImage, .fold, .unfold,
                       .copy, .duplicate, .resize, .delete, .menu] {
            let button: AccessoryButton = action == .menu ? TransientMenuButton(frame: .zero) :
                AccessoryButton(frame: .zero)
            let glyph = SelectionGlyph.image(for: action)
            if action == .strokeSettings, let glyph {
                let small = UIGraphicsImageRenderer(size: CGSize(width: 28, height: 28)).image { _ in
                    glyph.draw(in: CGRect(x: 3, y: 3, width: 22, height: 22))
                }
                button.setImage(small.withRenderingMode(.alwaysOriginal), for: .normal)
            } else if action == .textFontFamily || action == .textLineSpacing || action == .textFormat ||
                      action == .lineStartArrow || action == .lineEndArrow,
                      let glyph {
                let fitted = UIGraphicsImageRenderer(size: CGSize(width: 27, height: 27)).image { _ in
                    glyph.draw(in: CGRect(x: 0, y: 0, width: 27, height: 27))
                }
                button.setImage(fitted.withRenderingMode(.alwaysOriginal), for: .normal)
            } else { button.setImage(glyph, for: .normal) }
            button.tintColor = AppTheme.ink
            button.accessibilityLabel = [SelectionAction.recolor: "Farbe ändern",
                                         .textFontSize: "Schriftgröße",
                                         .textFontFamily: "Schriftart",
                                         .textBoxStyle: "Textfeld-Stil",
                                         .textAlignment: "Ausrichtung",
                                         .textLineSpacing: "Zeilenabstand",
                                         .textFormat: "Format",
                                         .strokeSettings: "Stricheinstellungen",
                                         .lineStartArrow: "Linienanfang",
                                         .lineEndArrow: "Linienende",
                                         .pointsMode: "Punkte verschieben",
                                         .cropImage: "Bild zuschneiden",
                                         .copy: "Kopieren",
                                         .duplicate: "Duplizieren",
                                         .resize: "Größe anpassen",
                                         .delete: "Löschen",
                                         .menu: "Weitere Aktionen",
                                         .fold: "Einklappen", .unfold: "Ausklappen"][action]
            button.layer.cornerRadius = 18 // A round gray hover, never a rectangle.
            button.addTarget(self, action: #selector(pressed(_:)), for: .touchUpInside)
            buttons.append((action, button))
            scrollView.addSubview(button)
        }
        configureUnlockWideButton()
        updateTextActionVisuals(formatting: lastTextFormatting, activeAction: nil)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
            (bar: Self, _: UITraitCollection) in
            bar.updateTextActionVisuals(formatting: bar.lastTextFormatting,
                                        activeAction: bar.lastActiveTextAction)
            bar.refreshUnlockWideButtonTheme()
        }
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    private func configureUnlockWideButton() {
        var cfg = UIButton.Configuration.plain()
        cfg.title = "Entsperren"
        cfg.imagePadding = 6
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 14)
        cfg.baseForegroundColor = AppTheme.ink
        // V107 (#6): Full capsule configuration + clear background in EVERY state (normal/hovered/highlighted)
        // so clicking "Entsperren" ALWAYS stays 100% pill-rounded and NEVER flashes square corners!
        cfg.cornerStyle = .capsule
        cfg.background.backgroundColor = .clear
        cfg.background.cornerRadius = 18
        if let raw = UIImage(named: "B01UnlockGreen", in: .module, compatibleWith: nil) {
            cfg.image = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { _ in
                raw.draw(in: CGRect(x: 0, y: 0, width: 20, height: 20))
            }.withRenderingMode(.alwaysOriginal)
        } else {
            cfg.image = UIImage(systemName: "lock.open",
                                withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold))
        }
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = AppTheme.futuraDemi(13.5)
            return out
        }
        unlockWideButton.configuration = cfg
        unlockWideButton.configurationUpdateHandler = { button in
            var updated = button.configuration
            updated?.cornerStyle = .capsule
            updated?.background.backgroundColor = .clear
            updated?.background.cornerRadius = max(12, button.bounds.height * 0.5)
            button.configuration = updated
            button.layer.cornerRadius = button.bounds.height * 0.5
            button.layer.cornerCurve = .continuous
        }
        unlockWideButton.restingColor = .clear
        unlockWideButton.hoverSurfaceColor = AppTheme.hover
        unlockWideButton.pressedSurfaceColor = AppTheme.pressed
        unlockWideButton.usesCapsuleCorners = true
        unlockWideButton.clipsToBounds = true
        unlockWideButton.animatePressScale = true
        unlockWideButton.accessibilityLabel = "Entsperren"
        unlockWideButton.isHidden = true
        unlockWideButton.addTarget(self, action: #selector(pressedUnlockWide), for: .touchUpInside)
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleUnlockHover(_:)))
        unlockWideButton.addGestureRecognizer(hover)
        addSubview(unlockWideButton)
    }

    @objc private func handleUnlockHover(_ recognizer: UIHoverGestureRecognizer) {
        unlockWideButton.isPencilHovered =
            recognizer.state == .began || recognizer.state == .changed
    }

    private func refreshUnlockWideButtonTheme() {
        var cfg = unlockWideButton.configuration
        cfg?.baseForegroundColor = AppTheme.ink
        unlockWideButton.configuration = cfg
    }

    @objc private func pressedUnlockWide() {
        onAction?(.unlockSelection)
    }

    /// Updates dynamic visuals for the 6 Text Selection Bar options (size badge,
    /// live box style swatch, Light/Dark alignment artwork, active highlight).
    func updateTextActionVisuals(formatting: TextFormatting, activeAction: SelectionAction? = nil) {
        lastTextFormatting = formatting
        lastActiveTextAction = activeAction

        if let sizeBtn = buttons.first(where: { $0.0 == .textFontSize })?.1 {
            let sizeImg = UIGraphicsImageRenderer(size: CGSize(width: 30, height: 24)).image { _ in
                let rect = CGRect(x: 0.5, y: 1.5, width: 29, height: 21)
                let path = UIBezierPath(roundedRect: rect, cornerRadius: 7)
                AppTheme.modeRest.resolvedColor(with: traitCollection).setFill()
                path.fill()
                let textColor = (activeAction == .textFontSize)
                    ? AppTheme.selected.resolvedColor(with: traitCollection)
                    : AppTheme.ink.resolvedColor(with: traitCollection)
                let str = NSAttributedString(
                    string: "\(formatting.fontSize)",
                    attributes: [
                        .font: AppTheme.futuraDemi(12.5),
                        .foregroundColor: textColor
                    ]
                )
                let sz = str.size()
                str.draw(at: CGPoint(x: (30 - sz.width) * 0.5, y: (24 - sz.height) * 0.5))
            }.withRenderingMode(.alwaysOriginal)
            sizeBtn.setImage(sizeImg, for: .normal)
        }

        if let styleBtn = buttons.first(where: { $0.0 == .textBoxStyle })?.1 {
            let swatchImg = UIGraphicsImageRenderer(size: CGSize(width: 26, height: 26)).image { renderer in
                TextBoxGeometry.drawStyleSwatch(formatting.boxStyle, in: renderer.cgContext,
                                                rect: CGRect(x: 0, y: 0, width: 26, height: 26),
                                                scaleFactor: 1.0)
            }.withRenderingMode(.alwaysOriginal)
            styleBtn.setImage(swatchImg, for: .normal)
        }

        if let alignBtn = buttons.first(where: { $0.0 == .textAlignment })?.1 {
            if let raw = formatting.alignment.iconImage(selected: false,
                                                        traits: traitCollection) {
                let fitted = UIGraphicsImageRenderer(size: CGSize(width: 27, height: 27)).image { _ in
                    raw.draw(in: CGRect(x: 0, y: 0, width: 27, height: 27))
                }.withRenderingMode(.alwaysOriginal)
                alignBtn.setImage(fitted, for: .normal)
            }
        }

        for (action, button) in buttons where Self.textActionSet.contains(action) {
            button.selectedSurfaceColor = .systemGray4
            button.isSelectedMode = (activeAction == action)
            button.restingColor = .clear
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {}

    private var displayedColors: [String] = []
    func setColors(_ hexes: [String]) {
        let unique = Array(Set(hexes)).sorted()
        guard unique != displayedColors else { return }
        displayedColors = unique
        guard let button = buttons.first(where: { $0.0 == .recolor })?.1 else { return }
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 28, height: 28))
        let image = renderer.image { renderer in
            let ctx = renderer.cgContext
            // The bar shows the real selected color, not the Beta action icon.
            if unique.count <= 1 {
                ctx.setFillColor(PenPalette.color(unique.first ?? "1D1B1C").cgColor)
                ctx.fillEllipse(in: CGRect(x: 1, y: 1, width: 26, height: 26))
            } else {
                for step in 0..<72 {
                    let a = CGFloat(step) * .pi / 36
                    let b = CGFloat(step + 1) * .pi / 36
                    ctx.setFillColor(UIColor(hue: CGFloat(step) / 72,
                        saturation: 0.88, brightness: 0.95, alpha: 1).cgColor)
                    ctx.move(to: CGPoint(x: 14, y: 14))
                    ctx.addArc(center: CGPoint(x: 14, y: 14), radius: 13,
                               startAngle: a, endAngle: b + 0.01, clockwise: false)
                    ctx.fillPath()
                }
            }
            ctx.setStrokeColor(UIColor.systemGray.cgColor)
            ctx.setLineWidth(1.2)
            ctx.strokeEllipse(in: CGRect(x: 1, y: 1, width: 26, height: 26))
            let arrowColor: UIColor
            if unique.count == 1 {
                var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, opacity: CGFloat = 0
                PenPalette.color(unique[0]).getRed(&red, green: &green,
                    blue: &blue, alpha: &opacity)
                arrowColor = (0.2126 * red + 0.7152 * green + 0.0722 * blue) > 0.65 ?
                    .black : .white
            } else { arrowColor = .white }
            let arrow = UIImage(systemName: "chevron.down", withConfiguration:
                UIImage.SymbolConfiguration(pointSize: 10, weight: .bold))?
                .withTintColor(arrowColor, renderingMode: .alwaysOriginal)
            arrow?.draw(in: CGRect(x: 8, y: 10, width: 12, height: 9))
        }
        button.setImage(image.withRenderingMode(.alwaysOriginal), for: .normal)
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        if lockedOnlyMode {
            scrollView.isHidden = true
            colorDivider.isHidden = true
            unlockWideButton.isHidden = false
            // V106 (#10): Generous clean inset margins & exact full-capsule corner radius!
            let pillFrame = bounds.insetBy(dx: 4, dy: 3)
            unlockWideButton.setRestingFrame(pillFrame)
            unlockWideButton.layer.cornerRadius = pillFrame.height * 0.5
            return
        }
        scrollView.isHidden = false
        unlockWideButton.isHidden = true
        scrollView.frame = bounds
        let shown = visibleButtons
        for (_, button) in buttons { button.isHidden = true }
        for (index, pair) in shown.enumerated() {
            pair.1.isHidden = false
            pair.1.frame = CGRect(x: 7 + CGFloat(index) * 43, y: 2,
                                  width: 36, height: 36)
        }
        let leadingStyleCount = (allowsRecolor ? 1 : 0) +
            (allowsTextActions ? 6 : 0) +
            (allowsStrokeSettings ? 1 : 0) +
            (allowsArrowheadActions ? 2 : 0) +
            (allowsPointsMode ? 1 : 0) +
            (allowsCropImage ? 1 : 0) +
            (noteAction != nil ? 1 : 0)
        colorDivider.isHidden = leadingStyleCount == 0 || leadingStyleCount >= shown.count
        colorDivider.frame = CGRect(x: 4 + CGFloat(leadingStyleCount) * 43,
                                    y: 9, width: 1, height: 22)
        let contentWidth = CGFloat(shown.count) * 43 + 7
        scrollView.contentSize = CGSize(width: contentWidth, height: bounds.height)
        scrollView.isScrollEnabled = contentWidth > bounds.width + 0.5
        if !scrollView.isScrollEnabled && scrollView.contentOffset.x != 0 {
            scrollView.contentOffset = .zero
        }
    }
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        onScrollBegan?()
    }
    @objc private func pressed(_ sender: AccessoryButton) {
        guard let action = buttons.first(where: { $0.1 === sender })?.0 else { return }
        onAction?(action)
    }
}

/// V97 (#15) / V98 (#11): Compact floating arrowhead picker bar matching the exact
/// `SelectionActionBar` pill design with 3 square buttons and shorter sample lines.
final class ArrowheadBarPopoverView: UIView {
    var onSelect: ((FormsArrowheadStyle) -> Void)?
    private(set) var isEnd: Bool = false
    private(set) var currentStyle: FormsArrowheadStyle = .none
    private var styleButtons: [(FormsArrowheadStyle, AccessoryButton)] = []

    /// Exact `SelectionActionBar` pill height (40 pt) with three 36×36 square buttons.
    static let barSize = CGSize(width: 136, height: 40)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = AppTheme.surface
        layer.borderWidth = 1
        layer.borderColor = AppTheme.border.cgColor
        layer.cornerRadius = 20
        clipsToBounds = true

        for style in FormsArrowheadStyle.allCases {
            let btn = AccessoryButton(frame: .zero)
            btn.restingColor = .clear
            btn.selectedSurfaceColor = AppTheme.penSelection
            // V99 (#4): Maximally round circular buttons inside the 40 pt stadium pill bar.
            btn.layer.cornerRadius = 18
            btn.addTarget(self, action: #selector(tapped(_:)), for: .touchUpInside)
            styleButtons.append((style, btn))
            addSubview(btn)
        }

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
            (view: Self, _: UITraitCollection) in
            view.refreshAppearance()
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func configure(isEnd: Bool, currentStyle: FormsArrowheadStyle) {
        self.isEnd = isEnd
        self.currentStyle = currentStyle
        refreshAppearance()
    }

    private func refreshAppearance() {
        backgroundColor = AppTheme.surface
        layer.borderColor = AppTheme.border.cgColor
        for (style, btn) in styleButtons {
            let selected = (style == currentStyle)
            btn.isSelectedMode = selected
            btn.setImage(Self.glyph(style: style, isEnd: isEnd, selected: selected,
                                    traits: traitCollection), for: .normal)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height * 0.5
        // Identical 36×36 circular buttons and 7 pt margins/gaps as SelectionActionBar.
        for (idx, (_, btn)) in styleButtons.enumerated() {
            btn.frame = CGRect(x: 7 + CGFloat(idx) * 43, y: 2, width: 36, height: 36)
            btn.layer.cornerRadius = btn.bounds.height * 0.5
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {}

    @objc private func tapped(_ sender: AccessoryButton) {
        guard let style = styleButtons.first(where: { $0.1 === sender })?.0 else { return }
        currentStyle = style
        refreshAppearance()
        onSelect?(style)
    }

    private static func glyph(style: FormsArrowheadStyle, isEnd: Bool,
                              selected: Bool, traits: UITraitCollection) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 24, height: 22)).image { image in
            let ctx = image.cgContext
            let fg: UIColor = selected ? .white : UIColor {
                $0.userInterfaceStyle == .dark ? .white : .black
            }
            let cgColor = fg.resolvedColor(with: traits).cgColor
            ctx.setStrokeColor(cgColor)
            ctx.setFillColor(cgColor)
            ctx.setLineWidth(2.1)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            let y: CGFloat = 11
            let leftX: CGFloat = 3.5
            let rightX: CGFloat = 20.5
            let headLen: CGFloat = 6.5
            let headHalfH: CGFloat = 4.4

            switch style {
            case .none:
                ctx.move(to: CGPoint(x: leftX, y: y))
                ctx.addLine(to: CGPoint(x: rightX, y: y))
                ctx.strokePath()
            case .open:
                if !isEnd {
                    ctx.move(to: CGPoint(x: leftX + 1.5, y: y))
                    ctx.addLine(to: CGPoint(x: rightX, y: y))
                    ctx.strokePath()
                    ctx.move(to: CGPoint(x: leftX + headLen, y: y - headHalfH))
                    ctx.addLine(to: CGPoint(x: leftX, y: y))
                    ctx.addLine(to: CGPoint(x: leftX + headLen, y: y + headHalfH))
                    ctx.strokePath()
                } else {
                    ctx.move(to: CGPoint(x: leftX, y: y))
                    ctx.addLine(to: CGPoint(x: rightX - 1.5, y: y))
                    ctx.strokePath()
                    ctx.move(to: CGPoint(x: rightX - headLen, y: y - headHalfH))
                    ctx.addLine(to: CGPoint(x: rightX, y: y))
                    ctx.addLine(to: CGPoint(x: rightX - headLen, y: y + headHalfH))
                    ctx.strokePath()
                }
            case .filled:
                if !isEnd {
                    ctx.move(to: CGPoint(x: leftX + headLen - 1, y: y))
                    ctx.addLine(to: CGPoint(x: rightX, y: y))
                    ctx.strokePath()
                    ctx.move(to: CGPoint(x: leftX, y: y))
                    ctx.addLine(to: CGPoint(x: leftX + headLen + 0.5, y: y - headHalfH))
                    ctx.addLine(to: CGPoint(x: leftX + headLen + 0.5, y: y + headHalfH))
                    ctx.closePath()
                    ctx.fillPath()
                } else {
                    ctx.move(to: CGPoint(x: leftX, y: y))
                    ctx.addLine(to: CGPoint(x: rightX - headLen + 1, y: y))
                    ctx.strokePath()
                    ctx.move(to: CGPoint(x: rightX, y: y))
                    ctx.addLine(to: CGPoint(x: rightX - headLen - 0.5, y: y - headHalfH))
                    ctx.addLine(to: CGPoint(x: rightX - headLen - 0.5, y: y + headHalfH))
                    ctx.closePath()
                    ctx.fillPath()
                }
            }
        }.withRenderingMode(.alwaysOriginal)
    }
}
