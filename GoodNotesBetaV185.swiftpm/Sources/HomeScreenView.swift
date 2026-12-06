import CoreText
import UIKit

// MARK: - V185 (#11): Home Screen ("GoodNotes Advanced")

/// Minimal start screen shown at app launch and when tapping the Editor's Home button.
/// Keeps the Editor and all open tabs untouched in memory while Home is visible.
/// No document saving or persistence is performed here by design.
final class HomeScreenView: UIView {
    var onOpenEditor: ((UIView) -> Void)?
    var onTapAddPage: (() -> Void)?
    var onTapSettings: (() -> Void)?

    /// Exposed so the host VC can zoom the Editor directly out of this button's frame.
    let openButton = UIButton(type: .custom)

    private let titleView = LiquidGlassCursiveTitleView(text: "GoodNotes Advanced")
    private let actionsPillContainer = UIView()
    private var actionsGlassView: UIVisualEffectView?
    private let actionsDivider = UIView()
    private let addPageButton = HomeSquareIconButton(assetName: "B01AddPageBlack", tintWithInk: true)
    private let settingsButton = HomeSquareIconButton(assetName: "G15SettingsGreen", tintWithInk: false)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Self.adaptiveBackgroundColor
        isMultipleTouchEnabled = true

        addSubview(titleView)

        configureCombinedActionButtons()
        configureOpenButton()

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.applyThemeColors()
        }
        applyThemeColors()
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    private static var adaptiveBackgroundColor: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark ? .black : .white
        }
    }

    private func configureCombinedActionButtons() {
        actionsPillContainer.backgroundColor = .clear
        actionsPillContainer.layer.cornerRadius = 16
        actionsPillContainer.layer.cornerCurve = .continuous
        actionsPillContainer.clipsToBounds = false
        actionsPillContainer.layer.shadowColor = UIColor.black.cgColor
        actionsPillContainer.layer.shadowOpacity = 0.12
        actionsPillContainer.layer.shadowRadius = 14
        actionsPillContainer.layer.shadowOffset = CGSize(width: 0, height: 6)
        addSubview(actionsPillContainer)

        let glassEffect: UIVisualEffect
        #if compiler(>=6.0)
        if #available(iOS 26.0, *) {
            glassEffect = UIGlassEffect()
        } else {
            glassEffect = UIBlurEffect(style: .systemChromeMaterial)
        }
        #else
        glassEffect = UIBlurEffect(style: .systemChromeMaterial)
        #endif

        let blur = UIVisualEffectView(effect: glassEffect)
        blur.layer.cornerRadius = 16
        blur.layer.cornerCurve = .continuous
        blur.clipsToBounds = true
        actionsPillContainer.addSubview(blur)
        actionsGlassView = blur

        addPageButton.accessibilityLabel = "Seite hinzufügen"
        addPageButton.addTarget(self, action: #selector(addPageTapped), for: .touchUpInside)
        blur.contentView.addSubview(addPageButton)

        actionsDivider.isUserInteractionEnabled = false
        blur.contentView.addSubview(actionsDivider)

        settingsButton.accessibilityLabel = "Einstellungen"
        settingsButton.addTarget(self, action: #selector(settingsTapped), for: .touchUpInside)
        blur.contentView.addSubview(settingsButton)
    }

    private func configureOpenButton() {
        #if compiler(>=6.0)
        if #available(iOS 26.0, *) {
            var cfg = UIButton.Configuration.prominentGlass()
            cfg.title = "Öffnen"
            cfg.cornerStyle = .capsule
            cfg.baseBackgroundColor = AppTheme.penSelection
            cfg.baseForegroundColor = .white
            cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = AppTheme.futuraDemi(18.5)
                return out
            }
            openButton.configuration = cfg
        } else {
            configureLegacyOpenButton()
        }
        #else
        configureLegacyOpenButton()
        #endif
        openButton.layer.cornerCurve = .continuous
        openButton.layer.shadowColor = UIColor.black.cgColor
        openButton.layer.shadowOpacity = 0.16
        openButton.layer.shadowRadius = 18
        openButton.layer.shadowOffset = CGSize(width: 0, height: 8)
        openButton.accessibilityLabel = "Betadokument öffnen"
        openButton.isPointerInteractionEnabled = true
        openButton.addTarget(self, action: #selector(openTapped), for: .touchUpInside)
        addSubview(openButton)
    }

    private func configureLegacyOpenButton() {
        var cfg = UIButton.Configuration.filled()
        cfg.title = "Öffnen"
        cfg.cornerStyle = .capsule
        cfg.baseBackgroundColor = AppTheme.penSelection
        cfg.baseForegroundColor = .white
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = AppTheme.futuraDemi(18.5)
            return out
        }
        openButton.configuration = cfg
    }

    private func applyThemeColors() {
        let dark = traitCollection.userInterfaceStyle == .dark
        backgroundColor = dark ? .black : .white
        actionsDivider.backgroundColor = dark
            ? UIColor.white.withAlphaComponent(0.18)
            : UIColor.black.withAlphaComponent(0.12)
        if let blur = actionsGlassView {
            blur.layer.borderWidth = 0.75
            blur.layer.borderColor = (dark
                ? UIColor.white.withAlphaComponent(0.22)
                : UIColor.black.withAlphaComponent(0.10)).cgColor
        }
        actionsPillContainer.layer.shadowOpacity = dark ? 0.36 : 0.11
        addPageButton.refreshAppearance(dark: dark)
        settingsButton.refreshAppearance(dark: dark)
        titleView.refreshAppearance()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let safeTop = max(safeAreaInsets.top, 20)
        let horizontalPad = max(24, safeAreaInsets.left + 20, safeAreaInsets.right + 20)
        let titleW = max(240, bounds.width - horizontalPad * 2)
        let titleH: CGFloat = min(132, max(82, round(bounds.height * 0.135)))
        let titleY = safeTop + max(18, round(bounds.height * 0.032))
        titleView.frame = CGRect(x: round((bounds.width - titleW) * 0.5),
                                 y: titleY,
                                 width: titleW,
                                 height: titleH)

        // Two combined side-by-side square icon buttons top-right beneath the Liquid Glass title.
        let btnSide: CGFloat = 46
        let divW: CGFloat = 1
        let pillW = btnSide * 2 + divW
        let pillH = btnSide
        let pillX = bounds.width - horizontalPad - pillW
        let pillY = titleView.frame.maxY + 12
        actionsPillContainer.frame = CGRect(x: round(pillX), y: round(pillY), width: pillW, height: pillH)
        actionsPillContainer.layer.shadowPath = UIBezierPath(
            roundedRect: actionsPillContainer.bounds, cornerRadius: 16).cgPath
        actionsGlassView?.frame = actionsPillContainer.bounds
        addPageButton.frame = CGRect(x: 0, y: 0, width: btnSide, height: pillH)
        actionsDivider.frame = CGRect(x: btnSide, y: 9, width: divW, height: pillH - 18)
        settingsButton.frame = CGRect(x: btnSide + divW, y: 0, width: btnSide, height: pillH)

        // Centered simple improvised "Öffnen" button beneath the heading.
        let openW: CGFloat = 200
        let openH: CGFloat = 56
        let openX = round((bounds.width - openW) * 0.5)
        let openY = round(max(actionsPillContainer.frame.maxY + 56, bounds.midY - openH * 0.5 + 16))
        openButton.frame = CGRect(x: openX, y: openY, width: openW, height: openH)
        openButton.layer.cornerRadius = openH * 0.5
        openButton.layer.shadowPath = UIBezierPath(
            roundedRect: openButton.bounds, cornerRadius: openH * 0.5).cgPath
    }

    /// Replays the iOS-"Hello"-style self-writing cursive Liquid Glass animation.
    func replayTitleWriteAnimation() {
        layoutIfNeeded()
        titleView.replayWriteAnimation()
    }

    /// Resets the title before Home fades in so the handwriting reveals cleanly.
    func prepareForTitleWriteAnimation() {
        titleView.prepareBlankForAnimation()
    }

    @objc private func openTapped() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onOpenEditor?(openButton)
    }

    @objc private func addPageTapped() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onTapAddPage?()
    }

    @objc private func settingsTapped() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onTapSettings?()
    }
}

// MARK: - Combined Square Icon Button (Custom xcassets artwork, no SF Symbols)

private final class HomeSquareIconButton: UIControl {
    private let imageView = UIImageView()
    private let highlightLayer = CALayer()
    private let assetName: String
    private let tintWithInk: Bool
    private var isHovered = false

    init(assetName: String, tintWithInk: Bool) {
        self.assetName = assetName
        self.tintWithInk = tintWithInk
        super.init(frame: .zero)
        isExclusiveTouch = true

        highlightLayer.opacity = 0
        layer.addSublayer(highlightLayer)

        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = false
        addSubview(imageView)

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        addGestureRecognizer(hover)
    }

    required init?(coder: NSCoder) { fatalError("Use init(assetName:tintWithInk:)") }

    func refreshAppearance(dark: Bool) {
        let base = UIImage(named: assetName, in: .module, compatibleWith: nil)
        if tintWithInk {
            imageView.image = base?.withRenderingMode(.alwaysTemplate)
            imageView.tintColor = dark ? .white : UIColor(white: 0.12, alpha: 1)
        } else {
            imageView.image = base?.withRenderingMode(.alwaysOriginal)
        }
        highlightLayer.backgroundColor = (dark ? UIColor.white : UIColor.black).cgColor
        updateHighlight(animated: false)
    }

    override var isHighlighted: Bool {
        didSet { updateHighlight(animated: true) }
    }

    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        switch gesture.state {
        case .began, .changed:
            if !isHovered { isHovered = true; updateHighlight(animated: true) }
        default:
            if isHovered { isHovered = false; updateHighlight(animated: true) }
        }
    }

    private func updateHighlight(animated: Bool) {
        let targetOpacity: Float = isHighlighted ? 0.16 : (isHovered ? 0.08 : 0)
        let targetScale: CGFloat = isHighlighted ? 0.90 : 1.0
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.14)
        highlightLayer.opacity = targetOpacity
        CATransaction.commit()
        let apply = { self.imageView.transform = CGAffineTransform(scaleX: targetScale, y: targetScale) }
        if animated {
            UIView.animate(withDuration: 0.14, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: apply)
        } else {
            apply()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        highlightLayer.frame = bounds
        let iconSide: CGFloat = 24
        imageView.bounds = CGRect(x: 0, y: 0, width: iconSide, height: iconSide)
        imageView.center = CGPoint(x: bounds.midX, y: bounds.midY)
    }
}

// MARK: - Self-Writing Cursive Liquid Glass Title ("Hello"-Style Animation)

/// Renders a cursive script string as individual CoreText glyph paths layered with a
/// Liquid Glass surface, luminous specular contour, soft drop shadow, and a sequential
/// left-to-right self-writing reveal animation triggered each time the Home Screen opens.
private final class LiquidGlassCursiveTitleView: UIView {
    private let text: String
    private let shadowLayer = CAShapeLayer()
    private let glassBackdropContainer = UIView()
    private var glassEffectView: UIVisualEffectView?
    private let glassTintGradient = CAGradientLayer()
    private let glassRevealMask = CALayer()
    private let glassGlyphMask = CAShapeLayer()
    private let sheenGradient = CAGradientLayer()
    private let sheenGlyphMask = CAShapeLayer()
    private let contourContainer = CALayer()
    private var glyphStrokeLayers: [CAShapeLayer] = []
    private var glyphFillLayers: [CAShapeLayer] = []
    private var glyphBoundsList: [CGRect] = []
    private var combinedBounds: CGRect = .zero
    private var builtSize: CGSize = .zero
    private var builtFontSize: CGFloat = 0
    private var animationPending = false

    init(text: String) {
        self.text = text
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        clipsToBounds = false

        // Soft floating glass shadow underneath the cursive glyphs.
        shadowLayer.fillColor = UIColor.clear.cgColor
        shadowLayer.strokeColor = UIColor.clear.cgColor
        shadowLayer.shadowOffset = CGSize(width: 0, height: 6)
        shadowLayer.shadowRadius = 14
        layer.addSublayer(shadowLayer)

        // Liquid Glass interior clipped strictly to the cursive glyph curves + animated write mask.
        glassBackdropContainer.backgroundColor = .clear
        glassBackdropContainer.isUserInteractionEnabled = false
        glassBackdropContainer.layer.mask = glassRevealMask
        addSubview(glassBackdropContainer)

        glassRevealMask.backgroundColor = UIColor.white.cgColor

        #if compiler(>=6.0)
        if #available(iOS 26.0, *) {
            let effect = UIVisualEffectView(effect: UIGlassEffect())
            effect.isUserInteractionEnabled = false
            glassBackdropContainer.addSubview(effect)
            glassEffectView = effect
        }
        #endif

        glassTintGradient.startPoint = CGPoint(x: 0.0, y: 0.0)
        glassTintGradient.endPoint = CGPoint(x: 1.0, y: 1.0)
        glassTintGradient.mask = glassGlyphMask
        glassBackdropContainer.layer.addSublayer(glassTintGradient)

        // Moving specular highlight band across the finished Liquid Glass letters.
        sheenGradient.startPoint = CGPoint(x: 0.0, y: 0.15)
        sheenGradient.endPoint = CGPoint(x: 1.0, y: 0.85)
        sheenGradient.locations = [0.0, 0.42, 0.50, 0.58, 1.0]
        sheenGradient.mask = sheenGlyphMask
        sheenGradient.opacity = 0
        layer.addSublayer(sheenGradient)

        // Per-glyph calligraphic contour & crystalline fill layers animated sequentially.
        layer.addSublayer(contourContainer)

        refreshAppearance()
    }

    required init?(coder: NSCoder) { fatalError("Use init(text:)") }

    private func resolveCursiveFont(size: CGFloat) -> UIFont {
        for name in ["SnellRoundhand-Bold", "SnellRoundhand", "Zapfino", "SavoyeLetPlain"] {
            if let f = UIFont(name: name, size: size) {
                return f
            }
        }
        let desc = UIFontDescriptor.preferredFontDescriptor(withTextStyle: .largeTitle)
            .withDesign(.serif)?
            .withSymbolicTraits([.traitItalic, .traitBold])
        if let desc {
            return UIFont(descriptor: desc, size: size)
        }
        return UIFont.italicSystemFont(ofSize: size)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 16, bounds.height > 16 else { return }
        if abs(bounds.width - builtSize.width) > 0.5 || abs(bounds.height - builtSize.height) > 0.5 {
            rebuildGlyphPaths()
            if animationPending {
                animationPending = false
                replayWriteAnimation()
            }
        }
    }

    private func rebuildGlyphPaths() {
        builtSize = bounds.size
        glyphStrokeLayers.forEach { $0.removeFromSuperlayer() }
        glyphFillLayers.forEach { $0.removeFromSuperlayer() }
        glyphStrokeLayers.removeAll(keepingCapacity: true)
        glyphFillLayers.removeAll(keepingCapacity: true)
        glyphBoundsList.removeAll(keepingCapacity: true)

        // Fit the cursive title comfortably inside `bounds` with generous padding for swashes.
        let probeSize: CGFloat = 76
        let probeFont = resolveCursiveFont(size: probeSize)
        let probeAttr = NSAttributedString(string: text, attributes: [.font: probeFont])
        let probeLine = CTLineCreateWithAttributedString(probeAttr)
        let probeBounds = CTLineGetBoundsWithOptions(probeLine, .useGlyphPathBounds)
        let availW = max(120, bounds.width - 28)
        let availH = max(36, bounds.height - 20)
        let scaleW = probeBounds.width > 1 ? availW / probeBounds.width : 1
        let scaleH = probeBounds.height > 1 ? availH / probeBounds.height : 1
        let fittedSize = max(26, min(86, probeSize * min(scaleW, scaleH)))
        builtFontSize = fittedSize

        let font = resolveCursiveFont(size: fittedSize)
        let attr = NSAttributedString(string: text, attributes: [.font: font])
        let line = CTLineCreateWithAttributedString(attr)

        var rawGlyphPaths: [CGPath] = []
        let combinedRaw = CGMutablePath()

        let runs = CTLineGetGlyphRuns(line) as NSArray
        for case let run as CTRun in runs {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            let attrs = CTRunGetAttributes(run) as NSDictionary
            let runFont: CTFont = (attrs[NSAttributedString.Key.font] as? UIFont).map { $0 as CTFont } ?? (font as CTFont)

            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)

            for i in 0..<count {
                guard let gPath = CTFontCreatePathForGlyph(runFont, glyphs[i], nil) else { continue }
                let box = gPath.boundingBoxOfPath
                guard !box.isNull, box.width > 0.1 || box.height > 0.1 else { continue }
                // CoreText glyphs are Y-up; flip to UIKit Y-down at their baseline offset.
                var xform = CGAffineTransform(translationX: positions[i].x, y: -positions[i].y)
                    .scaledBy(x: 1, y: -1)
                if let placed = gPath.copy(using: &xform) {
                    rawGlyphPaths.append(placed)
                    combinedRaw.addPath(placed)
                }
            }
        }

        let rawBox = combinedRaw.boundingBoxOfPath
        guard !rawBox.isNull, rawBox.width > 1, rawBox.height > 1 else { return }

        let dx = (bounds.width - rawBox.width) * 0.5 - rawBox.minX
        let dy = (bounds.height - rawBox.height) * 0.5 - rawBox.minY
        var centerTransform = CGAffineTransform(translationX: dx, y: dy)

        let centeredCombined = combinedRaw.copy(using: &centerTransform) ?? combinedRaw
        combinedBounds = centeredCombined.boundingBoxOfPath

        shadowLayer.frame = bounds
        shadowLayer.path = centeredCombined
        shadowLayer.shadowPath = centeredCombined

        glassBackdropContainer.frame = bounds
        glassEffectView?.frame = bounds
        if let gView = glassEffectView {
            let mask = CAShapeLayer()
            mask.frame = bounds
            mask.path = centeredCombined
            gView.layer.mask = mask
        }

        glassTintGradient.frame = bounds
        glassGlyphMask.frame = bounds
        glassGlyphMask.path = centeredCombined
        glassRevealMask.frame = bounds

        sheenGradient.frame = bounds
        sheenGlyphMask.frame = bounds
        sheenGlyphMask.path = centeredCombined

        contourContainer.frame = bounds
        let strokeW = max(1.15, min(2.15, fittedSize * 0.025))

        for raw in rawGlyphPaths {
            let positioned = raw.copy(using: &centerTransform) ?? raw
            glyphBoundsList.append(positioned.boundingBoxOfPath)

            let fillLayer = CAShapeLayer()
            fillLayer.frame = bounds
            fillLayer.path = positioned
            fillLayer.strokeColor = UIColor.clear.cgColor
            fillLayer.opacity = 1
            contourContainer.addSublayer(fillLayer)
            glyphFillLayers.append(fillLayer)

            let strokeLayer = CAShapeLayer()
            strokeLayer.frame = bounds
            strokeLayer.path = positioned
            strokeLayer.fillColor = UIColor.clear.cgColor
            strokeLayer.lineWidth = strokeW
            strokeLayer.lineCap = .round
            strokeLayer.lineJoin = .round
            strokeLayer.strokeStart = 0
            strokeLayer.strokeEnd = 1
            contourContainer.addSublayer(strokeLayer)
            glyphStrokeLayers.append(strokeLayer)
        }

        refreshAppearance()
    }

    func refreshAppearance() {
        let dark = traitCollection.userInterfaceStyle == .dark

        // Crystalline tinted Liquid Glass gradient across the cursive body.
        if dark {
            glassTintGradient.colors = [
                UIColor(white: 1.0, alpha: 0.72).cgColor,
                UIColor(red: 0.80, green: 0.91, blue: 1.0, alpha: 0.56).cgColor,
                UIColor(red: 0.78, green: 0.97, blue: 0.88, alpha: 0.58).cgColor,
                UIColor(white: 1.0, alpha: 0.78).cgColor
            ]
            shadowLayer.shadowColor = UIColor(red: 0.65, green: 0.88, blue: 1.0, alpha: 0.32).cgColor
            shadowLayer.shadowOpacity = 0.55
            sheenGradient.colors = [
                UIColor.clear.cgColor,
                UIColor.white.withAlphaComponent(0.0).cgColor,
                UIColor.white.withAlphaComponent(0.75).cgColor,
                UIColor.white.withAlphaComponent(0.0).cgColor,
                UIColor.clear.cgColor
            ]
        } else {
            glassTintGradient.colors = [
                UIColor(red: 0.10, green: 0.14, blue: 0.20, alpha: 0.74).cgColor,
                UIColor(red: 0.14, green: 0.30, blue: 0.26, alpha: 0.64).cgColor,
                UIColor(red: 0.16, green: 0.26, blue: 0.38, alpha: 0.66).cgColor,
                UIColor(red: 0.10, green: 0.14, blue: 0.20, alpha: 0.76).cgColor
            ]
            shadowLayer.shadowColor = UIColor.black.cgColor
            shadowLayer.shadowOpacity = 0.18
            sheenGradient.colors = [
                UIColor.clear.cgColor,
                UIColor.white.withAlphaComponent(0.0).cgColor,
                UIColor.white.withAlphaComponent(0.92).cgColor,
                UIColor.white.withAlphaComponent(0.0).cgColor,
                UIColor.clear.cgColor
            ]
        }

        // Translucent frosted glass edge rim + inner refractive highlight.
        let rimColor = dark
            ? UIColor.white.withAlphaComponent(0.86).cgColor
            : UIColor.white.withAlphaComponent(0.72).cgColor
        let bodyFillColor = dark
            ? UIColor.white.withAlphaComponent(0.14).cgColor
            : UIColor(white: 0.08, alpha: 0.08).cgColor

        for fill in glyphFillLayers {
            fill.fillColor = bodyFillColor
        }
        for stroke in glyphStrokeLayers {
            stroke.strokeColor = rimColor
        }
    }

    func prepareBlankForAnimation() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shadowLayer.removeAllAnimations()
        shadowLayer.opacity = 0
        glassRevealMask.removeAllAnimations()
        glassRevealMask.frame = CGRect(x: 0, y: 0, width: 0, height: bounds.height)
        sheenGradient.removeAllAnimations()
        sheenGradient.opacity = 0
        for s in glyphStrokeLayers {
            s.removeAllAnimations()
            s.strokeEnd = 0
        }
        for f in glyphFillLayers {
            f.removeAllAnimations()
            f.opacity = 0
        }
        CATransaction.commit()
    }

    /// Writes `"GoodNotes Advanced"` glyph-by-glyph left-to-right like Apple's setup "Hello" animation,
    /// then sweeps a soft Liquid Glass specular reflection across the completed lettering.
    func replayWriteAnimation() {
        guard bounds.width > 16, bounds.height > 16 else {
            animationPending = true
            return
        }
        if glyphStrokeLayers.isEmpty {
            rebuildGlyphPaths()
        }
        guard !glyphStrokeLayers.isEmpty else { return }

        prepareBlankForAnimation()

        let now = CACurrentMediaTime() + 0.06
        let count = glyphStrokeLayers.count
        let totalWriteDuration: CFTimeInterval = 1.95
        let perGlyphStrokeDur: CFTimeInterval = 0.28
        let strideStep = max(0.045, (totalWriteDuration - perGlyphStrokeDur) / Double(max(1, count - 1)))

        for i in 0..<count {
            let start = now + Double(i) * strideStep

            let strokeLayer = glyphStrokeLayers[i]
            let drawAnim = CABasicAnimation(keyPath: "strokeEnd")
            drawAnim.fromValue = 0.0
            drawAnim.toValue = 1.0
            drawAnim.beginTime = start
            drawAnim.duration = perGlyphStrokeDur
            drawAnim.timingFunction = CAMediaTimingFunction(controlPoints: 0.28, 0.0, 0.22, 1.0)
            drawAnim.fillMode = .backwards
            strokeLayer.strokeEnd = 1.0
            strokeLayer.add(drawAnim, forKey: "helloStroke")

            let fillLayer = glyphFillLayers[i]
            let fillAnim = CABasicAnimation(keyPath: "opacity")
            fillAnim.fromValue = 0.0
            fillAnim.toValue = 1.0
            fillAnim.beginTime = start + perGlyphStrokeDur * 0.35
            fillAnim.duration = 0.24
            fillAnim.timingFunction = CAMediaTimingFunction(name: .easeOut)
            fillAnim.fillMode = .backwards
            fillLayer.opacity = 1.0
            fillLayer.add(fillAnim, forKey: "helloFill")
        }

        // Sweep the Liquid Glass body reveal right behind the moving cursive pen tip.
        let revealStartX = max(0, combinedBounds.minX - 6)
        let revealEndW = bounds.width
        let fromBounds = CGRect(x: 0, y: 0, width: revealStartX, height: bounds.height)
        let toBounds = CGRect(x: 0, y: 0, width: revealEndW, height: bounds.height)
        let maskAnim = CABasicAnimation(keyPath: "bounds")
        maskAnim.fromValue = NSValue(cgRect: fromBounds)
        maskAnim.toValue = NSValue(cgRect: toBounds)
        maskAnim.beginTime = now + 0.08
        maskAnim.duration = totalWriteDuration + 0.06
        maskAnim.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.05, 0.25, 1.0)
        maskAnim.fillMode = .backwards

        let posAnim = CABasicAnimation(keyPath: "position.x")
        posAnim.fromValue = fromBounds.width * 0.5
        posAnim.toValue = toBounds.width * 0.5
        posAnim.beginTime = maskAnim.beginTime
        posAnim.duration = maskAnim.duration
        posAnim.timingFunction = maskAnim.timingFunction
        posAnim.fillMode = .backwards

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glassRevealMask.frame = toBounds
        CATransaction.commit()
        glassRevealMask.add(maskAnim, forKey: "helloGlassBounds")
        glassRevealMask.add(posAnim, forKey: "helloGlassPos")

        // Soft floating shadow fades in smoothly as the letters materialize.
        let shadowFade = CABasicAnimation(keyPath: "opacity")
        shadowFade.fromValue = 0.0
        shadowFade.toValue = 1.0
        shadowFade.beginTime = now + 0.12
        shadowFade.duration = totalWriteDuration
        shadowFade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        shadowFade.fillMode = .backwards
        shadowLayer.opacity = 1.0
        shadowLayer.add(shadowFade, forKey: "helloShadow")

        // Subtle Liquid Glass specular sheen passes once across the completed heading.
        let sheenStart = now + totalWriteDuration - 0.12
        let sheenLoc = CABasicAnimation(keyPath: "locations")
        sheenLoc.fromValue = [-0.6, -0.25, -0.15, -0.05, 0.3]
        sheenLoc.toValue = [0.7, 1.05, 1.15, 1.25, 1.6]
        sheenLoc.beginTime = sheenStart
        sheenLoc.duration = 0.72
        sheenLoc.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)

        let sheenAlpha = CAKeyframeAnimation(keyPath: "opacity")
        sheenAlpha.values = [0.0, 0.9, 0.9, 0.0]
        sheenAlpha.keyTimes = [0.0, 0.2, 0.8, 1.0]
        sheenAlpha.beginTime = sheenStart
        sheenAlpha.duration = 0.72

        sheenGradient.opacity = 0
        sheenGradient.add(sheenLoc, forKey: "helloSheenLoc")
        sheenGradient.add(sheenAlpha, forKey: "helloSheenAlpha")
    }
}

// MARK: - Completely Empty Add-Page Window (Only Liquid Glass Close Button)

/// V185 (#11): Intentionally completely empty overlay window opened by the Home Screen's
/// Add Page button — contains ONLY a Liquid Glass `×` close button and zero functionality.
final class HomeEmptyAddPageOverlayView: UIView {
    var onDismiss: (() -> Void)?

    private let backdropView = UIView()
    private let panel = UIView()
    private let panelClip = UIView()
    private let closeButton = GlassCloseButton(frame: .zero)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isMultipleTouchEnabled = true

        backdropView.backgroundColor = UIColor.black.withAlphaComponent(0.38)
        let tap = UITapGestureRecognizer(target: self, action: #selector(closeTapped))
        backdropView.addGestureRecognizer(tap)
        addSubview(backdropView)

        panel.backgroundColor = .clear
        panel.layer.shadowColor = UIColor.black.cgColor
        panel.layer.shadowOpacity = 0.24
        panel.layer.shadowRadius = 28
        panel.layer.shadowOffset = CGSize(width: 0, height: 14)
        addSubview(panel)

        panelClip.backgroundColor = AppTheme.surface
        panelClip.layer.cornerRadius = 24
        panelClip.layer.cornerCurve = .continuous
        panelClip.layer.borderWidth = 0.8
        panelClip.layer.borderColor = AppTheme.border.cgColor
        panelClip.clipsToBounds = true
        panel.addSubview(panelClip)

        closeButton.setSymbol(name: "xmark", pointSize: 13.5, weight: .semibold)
        closeButton.accessibilityLabel = "Schließen"
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        panelClip.addSubview(closeButton)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.panelClip.backgroundColor = AppTheme.surface
            self.panelClip.layer.borderColor = AppTheme.border.cgColor
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdropView.frame = bounds
        let side = max(280, round(min(min(bounds.width - 56, bounds.height - 72), 620)))
        panel.frame = CGRect(
            x: round((bounds.width - side) * 0.5),
            y: round((bounds.height - side) * 0.5),
            width: side,
            height: side
        )
        panelClip.frame = panel.bounds
        panel.layer.shadowPath = UIBezierPath(roundedRect: panel.bounds, cornerRadius: 24).cgPath
        let btnSide: CGFloat = 38
        closeButton.frame = CGRect(x: 14, y: 14, width: btnSide, height: btnSide)
    }

    func presentAnimated() {
        layoutIfNeeded()
        backdropView.alpha = 0
        panel.alpha = 0
        panel.transform = CGAffineTransform(translationX: 0, y: 24).scaledBy(x: 0.96, y: 0.96)
        UIView.animate(withDuration: 0.28, delay: 0,
                       usingSpringWithDamping: 0.88, initialSpringVelocity: 0.2,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.backdropView.alpha = 1
            self.panel.alpha = 1
            self.panel.transform = .identity
        }
    }

    func dismissAnimated(completion: @escaping () -> Void) {
        UIView.animate(withDuration: 0.20, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseIn]) {
            self.backdropView.alpha = 0
            self.panel.alpha = 0
            self.panel.transform = CGAffineTransform(translationX: 0, y: 16).scaledBy(x: 0.96, y: 0.96)
        } completion: { _ in
            self.removeFromSuperview()
            completion()
        }
    }

    @objc private func closeTapped() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onDismiss?()
    }
}
