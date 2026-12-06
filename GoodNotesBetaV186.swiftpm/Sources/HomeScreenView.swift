@preconcurrency import CoreText
import SwiftUI
import UIKit

// MARK: - V185 / V186 (#11): Redesigned Home Screen ("GoodNotes Advanced")

/// Filter options presented in the Home Screen filter bubble popover (UI-only in V186).
enum HomeDocumentFilter: String, CaseIterable {
    case all = "Alle"
    case favorites = "Favoriten"
    case documents = "Dokumente"
    case folders = "Ordner"
}

/// Start screen shown at app launch and when returning from the Editor.
/// Keeps the Editor and all open tabs resident in memory while Home is visible.
/// By design, no document saving or persistence is performed here.
final class HomeScreenView: UIView, UIScrollViewDelegate {
    var onOpenEditor: ((UIView) -> Void)?
    var onTapSettings: (() -> Void)?

    /// Exposed so the host VC can zoom the Editor directly out of this button's frame.
    let openButton = UIButton(type: .custom)

    private let scrollView = UIScrollView()
    private let contentView = UIView()

    /// Lighter top header band (> 1/4 of screen height) + top bounce extension.
    private let headerExtensionView = UIView()
    private let headerBandView = UIView()
    private let headerBackdropGradient = CAGradientLayer()
    private let headerLeftGlow = CAGradientLayer()
    private let headerCenterGlow = CAGradientLayer()
    private let headerRightGlow = CAGradientLayer()
    private let headerDivider = UIView()

    /// Genuine iOS 26 Liquid Glass cursive title (`.glassEffect(_:in:)` via SwiftUI hosting).
    private let titleHost = HomeLiquidGlassTitleHostView()
    private let subtitleLabel = UILabel()
    private let documentsHeadingLabel = UILabel()

    /// Elongated Filter pill (`[Filter Icon | Alle]`) on the same row as Dokumente, Neu, Einstellungen.
    private let filterPillContainer = UIView()
    private var filterGlassView: UIVisualEffectView?
    private let filterButton = HomeLabeledIconButton(assetName: "B03FilterGreen", title: HomeDocumentFilter.all.rawValue)

    /// Combined right-side Liquid Glass pill: elongated `Neu` (`[+ | Neu]`) + `Einstellungen`.
    private let actionsPillContainer = UIView()
    private var actionsGlassView: UIVisualEffectView?
    private let actionsDivider = UIView()
    private let newButton = HomeLabeledIconButton(assetName: "B03PlusGreen", title: "Neu")
    private let settingsButton = HomeSquareIconButton(assetName: "G15SettingsGreen", tintWithInk: false)

    private var selectedFilter: HomeDocumentFilter = .all
    private weak var activeFilterPopover: HomeFilterPopoverOverlay?
    private weak var activeNewPopover: HomeNewItemPopoverOverlay?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true

        scrollView.alwaysBounceVertical = true
        scrollView.showsVerticalScrollIndicator = true
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.delegate = self
        scrollView.backgroundColor = .clear
        addSubview(scrollView)

        contentView.backgroundColor = .clear
        scrollView.addSubview(contentView)

        headerExtensionView.isUserInteractionEnabled = false
        contentView.addSubview(headerExtensionView)

        headerBandView.clipsToBounds = true
        contentView.addSubview(headerBandView)

        configureHeaderAmbientLayers()
        headerBandView.addSubview(titleHost)

        subtitleLabel.text = "Alles kostenlos. Erweiterte Funktionen."
        subtitleLabel.font = AppTheme.futuraMedium(14.0)
        subtitleLabel.textAlignment = .center
        subtitleLabel.numberOfLines = 1
        subtitleLabel.adjustsFontSizeToFitWidth = true
        subtitleLabel.minimumScaleFactor = 0.80
        subtitleLabel.isUserInteractionEnabled = false
        headerBandView.addSubview(subtitleLabel)

        documentsHeadingLabel.text = "Dokumente"
        documentsHeadingLabel.font = UIFont(name: "Futura-Bold", size: 32) ?? AppTheme.futuraDemi(32)
        documentsHeadingLabel.textAlignment = .left
        documentsHeadingLabel.numberOfLines = 1
        documentsHeadingLabel.adjustsFontSizeToFitWidth = true
        documentsHeadingLabel.minimumScaleFactor = 0.72
        documentsHeadingLabel.isUserInteractionEnabled = false
        headerBandView.addSubview(documentsHeadingLabel)

        headerDivider.isUserInteractionEnabled = false
        contentView.addSubview(headerDivider)

        configureFilterButton()
        configureCombinedActionButtons()
        configureOpenButton()

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.applyThemeColors()
        }
        applyThemeColors()
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    private func configureHeaderAmbientLayers() {
        headerBackdropGradient.startPoint = CGPoint(x: 0.0, y: 0.0)
        headerBackdropGradient.endPoint = CGPoint(x: 1.0, y: 1.0)
        headerBandView.layer.addSublayer(headerBackdropGradient)

        for glow in [headerLeftGlow, headerCenterGlow, headerRightGlow] {
            glow.type = .radial
            glow.startPoint = CGPoint(x: 0.5, y: 0.5)
            glow.endPoint = CGPoint(x: 1.0, y: 1.0)
            headerBandView.layer.addSublayer(glow)
        }
    }

    private static func makeGlassEffect() -> UIVisualEffect {
        #if compiler(>=6.0)
        if #available(iOS 26.0, *) {
            let effect = UIGlassEffect()
            effect.isInteractive = true
            return effect
        }
        #endif
        return UIBlurEffect(style: .systemChromeMaterial)
    }

    private func configureFilterButton() {
        filterPillContainer.backgroundColor = .clear
        filterPillContainer.layer.cornerRadius = 22
        filterPillContainer.layer.cornerCurve = .continuous
        filterPillContainer.clipsToBounds = false
        filterPillContainer.layer.shadowColor = UIColor.black.cgColor
        filterPillContainer.layer.shadowRadius = 14
        filterPillContainer.layer.shadowOffset = CGSize(width: 0, height: 5)
        headerBandView.addSubview(filterPillContainer)

        let blur = UIVisualEffectView(effect: Self.makeGlassEffect())
        blur.layer.cornerRadius = 22
        blur.layer.cornerCurve = .continuous
        blur.clipsToBounds = true
        filterPillContainer.addSubview(blur)
        filterGlassView = blur

        filterButton.accessibilityLabel = "Filter: Alle"
        filterButton.addTarget(self, action: #selector(filterTapped), for: .touchUpInside)
        blur.contentView.addSubview(filterButton)
    }

    private func configureCombinedActionButtons() {
        actionsPillContainer.backgroundColor = .clear
        actionsPillContainer.layer.cornerRadius = 22
        actionsPillContainer.layer.cornerCurve = .continuous
        actionsPillContainer.clipsToBounds = false
        actionsPillContainer.layer.shadowColor = UIColor.black.cgColor
        actionsPillContainer.layer.shadowRadius = 14
        actionsPillContainer.layer.shadowOffset = CGSize(width: 0, height: 5)
        headerBandView.addSubview(actionsPillContainer)

        let blur = UIVisualEffectView(effect: Self.makeGlassEffect())
        blur.layer.cornerRadius = 22
        blur.layer.cornerCurve = .continuous
        blur.clipsToBounds = true
        actionsPillContainer.addSubview(blur)
        actionsGlassView = blur

        newButton.accessibilityLabel = "Neu"
        newButton.addTarget(self, action: #selector(newTapped), for: .touchUpInside)
        blur.contentView.addSubview(newButton)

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
        contentView.addSubview(openButton)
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
        // Distinctly lighter top header band over a deeper scrollable document background.
        let bodyBg = dark
            ? UIColor(red: 0.04, green: 0.045, blue: 0.043, alpha: 1)
            : UIColor(red: 0.935, green: 0.945, blue: 0.940, alpha: 1)
        let headerBg = dark
            ? UIColor(red: 0.125, green: 0.145, blue: 0.137, alpha: 1)
            : UIColor(red: 0.992, green: 0.996, blue: 0.994, alpha: 1)

        backgroundColor = bodyBg
        headerExtensionView.backgroundColor = headerBg
        headerBandView.backgroundColor = headerBg

        // Delicate ambient light ribbons inside the lighter header so real iOS 26
        // `.glassEffect` typography has authentic optical contrast & light to refract.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if dark {
            headerBackdropGradient.colors = [
                UIColor(red: 0.155, green: 0.185, blue: 0.172, alpha: 1).cgColor,
                UIColor(red: 0.115, green: 0.135, blue: 0.128, alpha: 1).cgColor,
                UIColor(red: 0.132, green: 0.152, blue: 0.145, alpha: 1).cgColor
            ]
            headerLeftGlow.colors = [
                UIColor(red: 0.30, green: 0.68, blue: 0.48, alpha: 0.34).cgColor,
                UIColor(red: 0.24, green: 0.56, blue: 0.42, alpha: 0.12).cgColor,
                UIColor.clear.cgColor
            ]
            headerCenterGlow.colors = [
                UIColor(red: 0.52, green: 0.78, blue: 0.86, alpha: 0.26).cgColor,
                UIColor(red: 0.38, green: 0.62, blue: 0.68, alpha: 0.09).cgColor,
                UIColor.clear.cgColor
            ]
            headerRightGlow.colors = [
                UIColor(red: 0.68, green: 0.84, blue: 0.72, alpha: 0.24).cgColor,
                UIColor(red: 0.42, green: 0.64, blue: 0.50, alpha: 0.08).cgColor,
                UIColor.clear.cgColor
            ]
        } else {
            headerBackdropGradient.colors = [
                UIColor(red: 1.00, green: 1.00, blue: 1.00, alpha: 1).cgColor,
                UIColor(red: 0.968, green: 0.984, blue: 0.976, alpha: 1).cgColor,
                UIColor(red: 0.986, green: 0.992, blue: 0.989, alpha: 1).cgColor
            ]
            headerLeftGlow.colors = [
                UIColor(red: 0.32, green: 0.70, blue: 0.48, alpha: 0.28).cgColor,
                UIColor(red: 0.45, green: 0.78, blue: 0.58, alpha: 0.10).cgColor,
                UIColor.clear.cgColor
            ]
            headerCenterGlow.colors = [
                UIColor(red: 0.36, green: 0.64, blue: 0.84, alpha: 0.24).cgColor,
                UIColor(red: 0.52, green: 0.74, blue: 0.88, alpha: 0.08).cgColor,
                UIColor.clear.cgColor
            ]
            headerRightGlow.colors = [
                UIColor(red: 0.42, green: 0.74, blue: 0.52, alpha: 0.25).cgColor,
                UIColor(red: 0.56, green: 0.80, blue: 0.64, alpha: 0.08).cgColor,
                UIColor.clear.cgColor
            ]
        }
        CATransaction.commit()

        headerDivider.backgroundColor = dark
            ? UIColor.white.withAlphaComponent(0.10)
            : UIColor.black.withAlphaComponent(0.08)

        subtitleLabel.textColor = dark
            ? UIColor.white.withAlphaComponent(0.66)
            : UIColor(white: 0.24, alpha: 0.70)
        documentsHeadingLabel.textColor = dark ? .white : UIColor(white: 0.10, alpha: 1)

        actionsDivider.backgroundColor = dark
            ? UIColor.white.withAlphaComponent(0.18)
            : UIColor.black.withAlphaComponent(0.12)

        let borderColor = (dark
            ? UIColor.white.withAlphaComponent(0.20)
            : UIColor.black.withAlphaComponent(0.09)).cgColor
        for blur in [filterGlassView, actionsGlassView].compactMap({ $0 }) {
            blur.layer.borderWidth = 0.75
            blur.layer.borderColor = borderColor
        }
        let shadowOpacity: Float = dark ? 0.34 : 0.10
        filterPillContainer.layer.shadowOpacity = shadowOpacity
        actionsPillContainer.layer.shadowOpacity = shadowOpacity

        filterButton.refreshAppearance(dark: dark)
        newButton.refreshAppearance(dark: dark)
        settingsButton.refreshAppearance(dark: dark)
        titleHost.updateTheme(isDark: dark)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let h = bounds.height
        guard w > 1, h > 1 else { return }

        scrollView.frame = bounds

        let safeTop = max(safeAreaInsets.top, 20)
        let horizontalPad = max(24, safeAreaInsets.left + 22, safeAreaInsets.right + 22)
        let innerW = max(260, w - horizontalPad * 2)
        let isCompactRow = w < 580

        // Slightly more than 1/4 of screen height (~29%), visually distinct lighter band.
        let minHeaderH: CGFloat = isCompactRow ? (safeTop + 230) : (safeTop + 206)
        let targetHeaderH = round(h * 0.295)
        let headerH = max(minHeaderH, min(round(h * 0.36), targetHeaderH))

        // Seamless extension above y = 0 when pulling down on the scroll view.
        headerExtensionView.frame = CGRect(x: 0, y: -600, width: w, height: 600)
        headerBandView.frame = CGRect(x: 0, y: 0, width: w, height: headerH)
        headerDivider.frame = CGRect(x: 0, y: headerH, width: w, height: 1.0 / max(1, traitCollection.displayScale))

        // Position ambient optical light bands strictly behind the cursive title area.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        headerBackdropGradient.frame = headerBandView.bounds
        let glowBandY = safeTop + (headerH - safeTop - (isCompactRow ? 104 : 68)) * 0.42
        let glowW = min(460, max(240, w * 0.44))
        let glowH = max(130, headerH * 0.62)
        headerLeftGlow.frame = CGRect(
            x: w * 0.5 - glowW * 0.88,
            y: glowBandY - glowH * 0.5,
            width: glowW,
            height: glowH
        )
        headerCenterGlow.frame = CGRect(
            x: w * 0.5 - glowW * 0.50,
            y: glowBandY - glowH * 0.46,
            width: glowW,
            height: glowH
        )
        headerRightGlow.frame = CGRect(
            x: w * 0.5 - glowW * 0.12,
            y: glowBandY - glowH * 0.52,
            width: glowW,
            height: glowH
        )
        CATransaction.commit()

        // Bottom control row inside the lighter header:
        // Left: big "Dokumente" | elongated Filter button ("Alle")
        // Right: elongated "Neu" button + Settings button
        let pillH: CGFloat = 44
        let bottomPad: CGFloat = 16
        let rowY = headerH - bottomPad - pillH

        let newBtnW: CGFloat = 104
        let divW: CGFloat = 1
        let settingsBtnW: CGFloat = 48
        let actionsW = newBtnW + divW + settingsBtnW
        let filterTextW = ceil((selectedFilter.rawValue as NSString).size(
            withAttributes: [.font: AppTheme.futuraDemi(14.5)]
        ).width)
        let filterW = max(118, min(168, 16 + 20 + 8 + filterTextW + 18))

        let headingSize = documentsHeadingLabel.sizeThatFits(CGSize(width: innerW, height: 48))
        let headingH: CGFloat = 42

        let subtitleBottomLimit: CGFloat
        if isCompactRow {
            let headingY = rowY - headingH - 8
            documentsHeadingLabel.frame = CGRect(x: horizontalPad, y: headingY, width: innerW, height: headingH)
            let clampedFilterW = min(filterW, max(96, innerW - actionsW - 12))
            filterPillContainer.frame = CGRect(x: horizontalPad, y: rowY, width: clampedFilterW, height: pillH)
            actionsPillContainer.frame = CGRect(x: w - horizontalPad - actionsW, y: rowY, width: actionsW, height: pillH)
            subtitleBottomLimit = headingY - 8
        } else {
            let maxHeadingW = max(120, innerW - filterW - actionsW - 36)
            let headingW = min(ceil(headingSize.width) + 2, maxHeadingW)
            documentsHeadingLabel.frame = CGRect(
                x: horizontalPad,
                y: round(rowY + (pillH - headingH) * 0.5),
                width: headingW,
                height: headingH
            )
            filterPillContainer.frame = CGRect(
                x: round(documentsHeadingLabel.frame.maxX + 18),
                y: rowY,
                width: filterW,
                height: pillH
            )
            actionsPillContainer.frame = CGRect(
                x: round(w - horizontalPad - actionsW),
                y: rowY,
                width: actionsW,
                height: pillH
            )
            subtitleBottomLimit = rowY - 12
        }

        filterGlassView?.frame = filterPillContainer.bounds
        filterButton.frame = filterPillContainer.bounds
        filterPillContainer.layer.shadowPath = UIBezierPath(
            roundedRect: filterPillContainer.bounds, cornerRadius: 22).cgPath

        actionsGlassView?.frame = actionsPillContainer.bounds
        newButton.frame = CGRect(x: 0, y: 0, width: newBtnW, height: pillH)
        actionsDivider.frame = CGRect(x: newBtnW, y: 10, width: divW, height: pillH - 20)
        settingsButton.frame = CGRect(x: newBtnW + divW, y: 0, width: settingsBtnW, height: pillH)
        actionsPillContainer.layer.shadowPath = UIBezierPath(
            roundedRect: actionsPillContainer.bounds, cornerRadius: 22).cgPath

        // Liquid Glass title + small subtitle directly beneath it, centered in upper portion of header.
        let topZoneTop = safeTop + 8
        let topZoneH = max(84, subtitleBottomLimit - topZoneTop)
        let subH: CGFloat = 20
        let gapTitleSub: CGFloat = 2
        let titleH = min(106, max(58, topZoneH - subH - gapTitleSub - 6))
        let groupH = titleH + gapTitleSub + subH
        let groupY = round(topZoneTop + max(0, (topZoneH - groupH) * 0.46))

        titleHost.frame = CGRect(x: horizontalPad, y: groupY, width: innerW, height: titleH)
        subtitleLabel.frame = CGRect(x: horizontalPad, y: titleHost.frame.maxY + gapTitleSub, width: innerW, height: subH)

        // Centered "Öffnen" button inside the scrollable body below the header band.
        let openW: CGFloat = 204
        let openH: CGFloat = 56
        let remainingVisibleH = max(200, h - headerH)
        let openX = round((w - openW) * 0.5)
        let openY = round(headerH + max(56, (remainingVisibleH - openH) * 0.42))
        openButton.frame = CGRect(x: openX, y: openY, width: openW, height: openH)
        openButton.layer.cornerRadius = openH * 0.5
        openButton.layer.shadowPath = UIBezierPath(
            roundedRect: openButton.bounds, cornerRadius: openH * 0.5).cgPath

        // Ensure the Home Screen is already cleanly scrollable vertically.
        let contentH = max(h + 180, openButton.frame.maxY + 260)
        contentView.frame = CGRect(x: 0, y: 0, width: w, height: contentH)
        scrollView.contentSize = CGSize(width: w, height: contentH)

        // Keep any open popover anchored cleanly during rotation/resize.
        if let pop = activeFilterPopover {
            pop.frame = bounds
            pop.anchorRect = filterPillContainer.convert(filterPillContainer.bounds, to: self)
            pop.setNeedsLayout()
        }
        if let pop = activeNewPopover {
            pop.frame = bounds
            pop.anchorRect = newButton.convert(newButton.bounds, to: self)
            pop.setNeedsLayout()
        }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        dismissPopovers(animated: true)
    }

    /// Replays the self-writing real Liquid Glass animation.
    func replayTitleWriteAnimation() {
        layoutIfNeeded()
        titleHost.replayWriteAnimation()
    }

    /// Resets the title before Home fades in so the animation reveals cleanly.
    func prepareForTitleWriteAnimation() {
        titleHost.prepareBlankForAnimation()
    }

    /// Dismisses any open Filter or Neu speech-bubble popover.
    func dismissPopovers(animated: Bool = false) {
        if let f = activeFilterPopover {
            activeFilterPopover = nil
            if animated { f.dismissAnimated() } else { f.removeFromSuperview() }
        }
        if let n = activeNewPopover {
            activeNewPopover = nil
            if animated { n.dismissAnimated() } else { n.removeFromSuperview() }
        }
    }

    @objc private func openTapped() {
        dismissPopovers(animated: false)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onOpenEditor?(openButton)
    }

    @objc private func filterTapped() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if let existing = activeFilterPopover {
            activeFilterPopover = nil
            existing.dismissAnimated()
            return
        }
        dismissPopovers(animated: false)
        let anchor = filterPillContainer.convert(filterPillContainer.bounds, to: self)
        let pop = HomeFilterPopoverOverlay(
            frame: bounds,
            anchorRect: anchor,
            selected: selectedFilter
        )
        pop.onSelect = { [weak self, weak pop] choice in
            guard let self else { return }
            self.selectedFilter = choice
            self.filterButton.setTitle(choice.rawValue)
            self.filterButton.accessibilityLabel = "Filter: \(choice.rawValue)"
            self.setNeedsLayout()
            UIView.animate(withDuration: 0.22, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
                self.layoutIfNeeded()
            }
            if self.activeFilterPopover === pop { self.activeFilterPopover = nil }
            pop?.dismissAnimated()
        }
        pop.onDismiss = { [weak self, weak pop] in
            if self?.activeFilterPopover === pop { self?.activeFilterPopover = nil }
            pop?.dismissAnimated()
        }
        addSubview(pop)
        activeFilterPopover = pop
        pop.presentAnimated()
    }

    @objc private func newTapped() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if let existing = activeNewPopover {
            activeNewPopover = nil
            existing.dismissAnimated()
            return
        }
        dismissPopovers(animated: false)
        let anchor = newButton.convert(newButton.bounds, to: self)
        let pop = HomeNewItemPopoverOverlay(frame: bounds, anchorRect: anchor)
        pop.onDismiss = { [weak self, weak pop] in
            if self?.activeNewPopover === pop { self?.activeNewPopover = nil }
            pop?.dismissAnimated()
        }
        addSubview(pop)
        activeNewPopover = pop
        pop.presentAnimated()
    }

    @objc private func settingsTapped() {
        dismissPopovers(animated: true)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onTapSettings?()
    }
}

// MARK: - Elongated Icon + Text Button (Filter & Neu)

private final class HomeLabeledIconButton: UIControl {
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let highlightLayer = CALayer()
    private let assetName: String
    private var isHovered = false

    init(assetName: String, title: String) {
        self.assetName = assetName
        super.init(frame: .zero)
        isExclusiveTouch = true

        highlightLayer.opacity = 0
        layer.addSublayer(highlightLayer)

        iconView.image = UIImage(named: assetName, in: .module, compatibleWith: nil)?
            .withRenderingMode(.alwaysOriginal)
        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        addSubview(iconView)

        titleLabel.text = title
        titleLabel.font = AppTheme.futuraDemi(14.5)
        titleLabel.textAlignment = .left
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.isUserInteractionEnabled = false
        addSubview(titleLabel)

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        addGestureRecognizer(hover)
    }

    required init?(coder: NSCoder) { fatalError("Use init(assetName:title:)") }

    func setTitle(_ text: String) {
        titleLabel.text = text
        setNeedsLayout()
    }

    func refreshAppearance(dark: Bool) {
        titleLabel.textColor = dark ? .white : UIColor(white: 0.12, alpha: 1)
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
        let targetScale: CGFloat = isHighlighted ? 0.94 : 1.0
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.14)
        highlightLayer.opacity = targetOpacity
        CATransaction.commit()
        let apply = {
            let t = CGAffineTransform(scaleX: targetScale, y: targetScale)
            self.iconView.transform = t
            self.titleLabel.transform = t
        }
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
        let iconSide: CGFloat = 20
        let gap: CGFloat = 8
        let textFit = ceil(titleLabel.sizeThatFits(CGSize(width: max(20, bounds.width - 42), height: bounds.height)).width)
        let contentW = min(bounds.width - 20, iconSide + gap + textFit)
        let startX = round(max(12, (bounds.width - contentW) * 0.5))
        iconView.bounds = CGRect(x: 0, y: 0, width: iconSide, height: iconSide)
        iconView.center = CGPoint(x: startX + iconSide * 0.5, y: bounds.midY)
        let labelX = startX + iconSide + gap
        let labelW = max(12, bounds.width - labelX - 10)
        titleLabel.bounds = CGRect(x: 0, y: 0, width: labelW, height: 22)
        titleLabel.center = CGPoint(x: labelX + labelW * 0.5, y: bounds.midY)
    }
}

// MARK: - Square Icon Button (Custom xcassets artwork)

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
        let iconSide: CGFloat = 23
        imageView.bounds = CGRect(x: 0, y: 0, width: iconSide, height: iconSide)
        imageView.center = CGPoint(x: bounds.midX, y: bounds.midY)
    }
}

// MARK: - V186 (#11): Speech-Bubble Filter Popover ("Alle", "Favoriten", "Dokumente", "Ordner")

private final class HomeFilterPopoverOverlay: UIView {
    var onSelect: ((HomeDocumentFilter) -> Void)?
    var onDismiss: (() -> Void)?
    var anchorRect: CGRect

    private let backdrop = UIView()
    private let bubble = AccessoryBubble(frame: .zero)
    private var rowButtons: [HomeFilterRowButton] = []

    init(frame: CGRect, anchorRect: CGRect, selected: HomeDocumentFilter) {
        self.anchorRect = anchorRect
        super.init(frame: frame)
        backgroundColor = .clear

        backdrop.backgroundColor = .clear
        let tap = UITapGestureRecognizer(target: self, action: #selector(backdropTapped))
        backdrop.addGestureRecognizer(tap)
        addSubview(backdrop)

        bubble.clipsContentToBody = true
        bubble.prefersExactPointerPosition = true
        bubble.pointerEdge = .top
        bubble.contentView.isScrollEnabled = false
        addSubview(bubble)

        for (idx, option) in HomeDocumentFilter.allCases.enumerated() {
            let row = HomeFilterRowButton(title: option.rawValue, selected: option == selected)
            row.tag = idx
            row.addTarget(self, action: #selector(rowTapped(_:)), for: .touchUpInside)
            bubble.contentView.addSubview(row)
            rowButtons.append(row)
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:anchorRect:selected:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdrop.frame = bounds
        let rowH: CGFloat = 42
        let padV: CGFloat = 8
        let popW: CGFloat = 196
        let bodyH = padV * 2 + rowH * CGFloat(rowButtons.count)
        let popH = bodyH + 12

        let x = max(14, min(bounds.width - popW - 14, round(anchorRect.midX - popW * 0.5)))
        let y = min(bounds.height - popH - 16, round(anchorRect.maxY + 8))
        bubble.pointerX = anchorRect.midX - x
        bubble.setAnchorSafeFrame(CGRect(x: x, y: y, width: popW, height: popH))
        bubble.layoutIfNeeded()
        bubble.contentView.contentSize = CGSize(width: popW, height: bodyH)

        var ry = padV
        for row in rowButtons {
            row.frame = CGRect(x: 8, y: ry, width: popW - 16, height: rowH)
            ry += rowH
        }
    }

    func presentAnimated() {
        layoutIfNeeded()
        bubble.alpha = 0
        bubble.transform = CGAffineTransform(translationX: 0, y: -6).scaledBy(x: 0.94, y: 0.94)
        UIView.animate(withDuration: 0.24, delay: 0,
                       usingSpringWithDamping: 0.88, initialSpringVelocity: 0.2,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.bubble.alpha = 1
            self.bubble.transform = .identity
        }
    }

    func dismissAnimated() {
        UIView.animate(withDuration: 0.15, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseIn]) {
            self.bubble.alpha = 0
            self.bubble.transform = CGAffineTransform(translationX: 0, y: -4).scaledBy(x: 0.96, y: 0.96)
        } completion: { _ in
            self.removeFromSuperview()
        }
    }

    @objc private func backdropTapped() {
        onDismiss?()
    }

    @objc private func rowTapped(_ sender: HomeFilterRowButton) {
        let all = HomeDocumentFilter.allCases
        guard all.indices.contains(sender.tag) else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onSelect?(all[sender.tag])
    }
}

private final class HomeFilterRowButton: UIControl {
    private let checkView = UIImageView()
    private let titleLabel = UILabel()
    private let highlightView = UIView()
    private var isHovered = false
    private let isChecked: Bool

    init(title: String, selected: Bool) {
        self.isChecked = selected
        super.init(frame: .zero)

        highlightView.layer.cornerRadius = 10
        highlightView.layer.cornerCurve = .continuous
        highlightView.isUserInteractionEnabled = false
        highlightView.alpha = 0
        addSubview(highlightView)

        let cfg = UIImage.SymbolConfiguration(pointSize: 13.5, weight: .bold)
        checkView.image = UIImage(systemName: "checkmark", withConfiguration: cfg)
        checkView.tintColor = AppTheme.penSelection
        checkView.contentMode = .scaleAspectFit
        checkView.isHidden = !selected
        checkView.isUserInteractionEnabled = false
        addSubview(checkView)

        titleLabel.text = title
        titleLabel.font = selected ? AppTheme.futuraDemi(15.0) : AppTheme.futuraMedium(15.0)
        titleLabel.isUserInteractionEnabled = false
        addSubview(titleLabel)

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        addGestureRecognizer(hover)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.refreshColors()
        }
        refreshColors()
    }

    required init?(coder: NSCoder) { fatalError("Use init(title:selected:)") }

    private func refreshColors() {
        let dark = traitCollection.userInterfaceStyle == .dark
        titleLabel.textColor = isChecked ? AppTheme.penSelection : AppTheme.ink
        highlightView.backgroundColor = dark
            ? UIColor.white.withAlphaComponent(0.11)
            : UIColor.black.withAlphaComponent(0.06)
    }

    override var isHighlighted: Bool {
        didSet { updateHighlight() }
    }

    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        switch gesture.state {
        case .began, .changed:
            if !isHovered { isHovered = true; updateHighlight() }
        default:
            if isHovered { isHovered = false; updateHighlight() }
        }
    }

    private func updateHighlight() {
        UIView.animate(withDuration: 0.12, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.highlightView.alpha = self.isHighlighted ? 1.0 : (self.isHovered ? 0.72 : 0)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        highlightView.frame = bounds
        checkView.frame = CGRect(x: 10, y: round((bounds.height - 16) * 0.5), width: 16, height: 16)
        titleLabel.frame = CGRect(x: 34, y: 0, width: max(20, bounds.width - 44), height: bounds.height)
    }
}

// MARK: - V186 (#11): Speech-Bubble "Neu" Grid Popover (No Title, Liquid Glass ×, 7 Colored Items)

private final class HomeNewItemPopoverOverlay: UIView {
    var onDismiss: (() -> Void)?
    var anchorRect: CGRect

    private struct GridEntry {
        let title: String
        let assetName: String
    }

    private static let entries: [GridEntry] = [
        GridEntry(title: "Notizbuch",  assetName: "B01NotizbuchColor"),
        GridEntry(title: "Whiteboard", assetName: "B03WhiteboardColor"),
        GridEntry(title: "Quicknote",  assetName: "B01QuicknoteColor"),
        GridEntry(title: "Ordner",     assetName: "B02OrdnerColor"),
        GridEntry(title: "Import",     assetName: "B02ImportColor"),
        GridEntry(title: "Chat",       assetName: "B04ChatColor"),
        GridEntry(title: "Kalender",   assetName: "B04KalenderColor"),
    ]

    private let backdrop = UIView()
    private let bubble = AccessoryBubble(frame: .zero)
    private let closeButton = GlassCloseButton(frame: .zero)
    private var tileButtons: [HomeNewGridTileButton] = []

    init(frame: CGRect, anchorRect: CGRect) {
        self.anchorRect = anchorRect
        super.init(frame: frame)
        backgroundColor = .clear

        backdrop.backgroundColor = .clear
        let tap = UITapGestureRecognizer(target: self, action: #selector(dismissTapped))
        backdrop.addGestureRecognizer(tap)
        addSubview(backdrop)

        bubble.clipsContentToBody = true
        bubble.prefersExactPointerPosition = true
        bubble.pointerEdge = .top
        bubble.contentView.isScrollEnabled = false
        addSubview(bubble)

        closeButton.setSymbol(name: "xmark", pointSize: 12.5, weight: .semibold)
        closeButton.accessibilityLabel = "Schließen"
        closeButton.addTarget(self, action: #selector(dismissTapped), for: .touchUpInside)
        bubble.contentView.addSubview(closeButton)

        for entry in Self.entries {
            let tile = HomeNewGridTileButton(title: entry.title, assetName: entry.assetName)
            tile.accessibilityLabel = entry.title
            tile.addTarget(self, action: #selector(itemTapped), for: .touchUpInside)
            bubble.contentView.addSubview(tile)
            tileButtons.append(tile)
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:anchorRect:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdrop.frame = bounds

        let cols = bounds.width < 430 ? 3 : 4
        let rows = Int(ceil(Double(tileButtons.count) / Double(cols)))
        let padH: CGFloat = 14
        let colGap: CGFloat = 8
        let rowGap: CGFloat = 8
        let tileW: CGFloat = cols == 4 ? 82 : 84
        let tileH: CGFloat = 84
        let closeSide: CGFloat = 34
        let topPad: CGFloat = 10
        let gridTop: CGFloat = topPad + closeSide + 6
        let bottomPad: CGFloat = 14

        let popW = padH * 2 + tileW * CGFloat(cols) + colGap * CGFloat(cols - 1)
        let bodyH = gridTop + tileH * CGFloat(rows) + rowGap * CGFloat(max(0, rows - 1)) + bottomPad
        let popH = bodyH + 12

        let x = max(14, min(bounds.width - popW - 14, round(anchorRect.midX - popW * 0.5)))
        let y = min(bounds.height - popH - 16, round(anchorRect.maxY + 8))
        bubble.pointerX = anchorRect.midX - x
        bubble.setAnchorSafeFrame(CGRect(x: x, y: y, width: popW, height: popH))
        bubble.layoutIfNeeded()
        bubble.contentView.contentSize = CGSize(width: popW, height: bodyH)

        closeButton.frame = CGRect(x: popW - padH - closeSide, y: topPad, width: closeSide, height: closeSide)

        for (index, tile) in tileButtons.enumerated() {
            let r = index / cols
            let c = index % cols
            let tx = padH + CGFloat(c) * (tileW + colGap)
            let ty = gridTop + CGFloat(r) * (tileH + rowGap)
            tile.frame = CGRect(x: tx, y: ty, width: tileW, height: tileH)
        }
    }

    func presentAnimated() {
        layoutIfNeeded()
        bubble.alpha = 0
        bubble.transform = CGAffineTransform(translationX: 0, y: -6).scaledBy(x: 0.93, y: 0.93)
        UIView.animate(withDuration: 0.25, delay: 0,
                       usingSpringWithDamping: 0.87, initialSpringVelocity: 0.2,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.bubble.alpha = 1
            self.bubble.transform = .identity
        }
    }

    func dismissAnimated() {
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseIn]) {
            self.bubble.alpha = 0
            self.bubble.transform = CGAffineTransform(translationX: 0, y: -4).scaledBy(x: 0.95, y: 0.95)
        } completion: { _ in
            self.removeFromSuperview()
        }
    }

    @objc private func itemTapped() {
        // V186 (#11): Selecting any grid option only closes the popover for now.
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onDismiss?()
    }

    @objc private func dismissTapped() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onDismiss?()
    }
}

private final class HomeNewGridTileButton: UIControl {
    private let bgView = UIView()
    private let iconView = UIImageView()
    private let label = UILabel()
    private var isHovered = false

    init(title: String, assetName: String) {
        super.init(frame: .zero)

        bgView.layer.cornerRadius = 15
        bgView.layer.cornerCurve = .continuous
        bgView.isUserInteractionEnabled = false
        bgView.alpha = 0
        addSubview(bgView)

        iconView.image = UIImage(named: assetName, in: .module, compatibleWith: nil)?
            .withRenderingMode(.alwaysOriginal)
        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        addSubview(iconView)

        label.text = title
        label.font = AppTheme.futuraDemi(11.5)
        label.textAlignment = .center
        label.numberOfLines = 1
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.78
        label.isUserInteractionEnabled = false
        addSubview(label)

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        addGestureRecognizer(hover)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.refreshColors()
        }
        refreshColors()
    }

    required init?(coder: NSCoder) { fatalError("Use init(title:assetName:)") }

    private func refreshColors() {
        let dark = traitCollection.userInterfaceStyle == .dark
        label.textColor = AppTheme.ink
        bgView.backgroundColor = dark
            ? UIColor.white.withAlphaComponent(0.11)
            : UIColor.black.withAlphaComponent(0.06)
    }

    override var isHighlighted: Bool {
        didSet { updateState() }
    }

    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        switch gesture.state {
        case .began, .changed:
            if !isHovered { isHovered = true; updateState() }
        default:
            if isHovered { isHovered = false; updateState() }
        }
    }

    private func updateState() {
        let scale: CGFloat = isHighlighted ? 0.92 : (isHovered ? 1.03 : 1.0)
        UIView.animate(withDuration: 0.14, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.bgView.alpha = self.isHighlighted ? 1.0 : (self.isHovered ? 0.78 : 0)
            self.iconView.transform = CGAffineTransform(scaleX: scale, y: scale)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        bgView.frame = bounds
        let iconSide: CGFloat = 44
        iconView.bounds = CGRect(x: 0, y: 0, width: iconSide, height: iconSide)
        iconView.center = CGPoint(x: bounds.midX, y: 10 + iconSide * 0.5)
        label.frame = CGRect(x: 3, y: 10 + iconSide + 5, width: max(12, bounds.width - 6), height: 18)
    }
}

// MARK: - V186 (#11): Genuine iOS 26 Liquid Glass Cursive Title (SwiftUI `.glassEffect(_:in:)`)

/// CoreText cursive glyph geometry helper (Sendable value outputs, non-zero winding).
private enum HomeLiquidGlassGlyphBuilder {
    static let fullText = "GoodNotes Advanced"
    static let preferredFontNames = [
        "SnellRoundhand-Black",
        "SnellRoundhand-Bold",
        "SignPainter-HouseScript",
        "AppleChancery",
        "SnellRoundhand",
        "Georgia-BoldItalic"
    ]

    static func resolveFontName() -> String {
        for name in preferredFontNames where UIFont(name: name, size: 48) != nil {
            return name
        }
        return UIFont.italicSystemFont(ofSize: 48).fontName
    }

    static func fittedFontSize(for rect: CGRect, fontName: String, text: String) -> CGFloat {
        guard rect.width > 20, rect.height > 16 else { return 48 }
        let refSize: CGFloat = 64
        let refFont = UIFont(name: fontName, size: refSize) ?? UIFont.italicSystemFont(ofSize: refSize)
        let refPath = rawCombinedPath(text: text, ctFont: refFont as CTFont, maxVisibleGlyphs: nil)
        let refBounds = refPath.boundingBoxOfPath
        guard refBounds.width > 1, refBounds.height > 1 else { return 48 }
        let scaleW = (rect.width * 0.94) / refBounds.width
        let scaleH = (rect.height * 0.84) / refBounds.height
        return max(24, min(78, refSize * min(scaleW, scaleH)))
    }

    static func totalVisibleGlyphCount(text: String, fontName: String) -> Int {
        let font = UIFont(name: fontName, size: 48) ?? UIFont.italicSystemFont(ofSize: 48)
        let ctFont = font as CTFont
        let attr = NSAttributedString(string: text, attributes: [.font: font])
        let line = CTLineCreateWithAttributedString(attr)
        guard let runs = CTLineGetGlyphRuns(line) as? [CTRun] else { return text.count }
        var total = 0
        for run in runs {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            var glyphs = [CGGlyph](repeating: 0, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
            for g in glyphs where CTFontCreatePathForGlyph(ctFont, g, nil) != nil {
                total += 1
            }
        }
        return max(1, total)
    }

    static func rawCombinedPath(text: String, ctFont: CTFont, maxVisibleGlyphs: Int?) -> CGPath {
        let attr = NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): ctFont
        ])
        let line = CTLineCreateWithAttributedString(attr)
        let combined = CGMutablePath()
        guard let runs = CTLineGetGlyphRuns(line) as? [CTRun] else { return combined }
        var emitted = 0
        for run in runs {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            let range = CFRange(location: 0, length: count)
            CTRunGetGlyphs(run, range, &glyphs)
            CTRunGetPositions(run, range, &positions)
            for i in 0..<count {
                guard let glyphPath = CTFontCreatePathForGlyph(ctFont, glyphs[i], nil) else { continue }
                if let limit = maxVisibleGlyphs, emitted >= limit {
                    return combined
                }
                let t = CGAffineTransform(translationX: positions[i].x, y: positions[i].y)
                combined.addPath(glyphPath, transform: t)
                emitted += 1
            }
        }
        return combined
    }

    /// Produces a SwiftUI `Path` flipped into top-left coordinates and anchored to the FULL
    /// phrase bounds so previously revealed letters stay completely stationary as new glyphs appear.
    static func swiftUIPath(in rect: CGRect,
                            text: String,
                            fontName: String,
                            visibleGlyphs: Int?) -> Path {
        guard rect.width > 10, rect.height > 10 else { return Path() }
        if let limit = visibleGlyphs, limit <= 0 { return Path() }
        let size = fittedFontSize(for: rect, fontName: fontName, text: text)
        let uiFont = UIFont(name: fontName, size: size) ?? UIFont.italicSystemFont(ofSize: size)
        let ctFont = uiFont as CTFont
        let fullCG = rawCombinedPath(text: text, ctFont: ctFont, maxVisibleGlyphs: nil)
        let fullFlipped = Path(fullCG).applying(CGAffineTransform(scaleX: 1, y: -1))
        let fullBounds = fullFlipped.boundingRect
        guard fullBounds.width > 1, fullBounds.height > 1 else { return Path() }
        let dx = rect.midX - fullBounds.midX
        let dy = rect.midY - fullBounds.midY

        let targetCG: CGPath
        if let visibleGlyphs {
            targetCG = rawCombinedPath(text: text, ctFont: ctFont, maxVisibleGlyphs: visibleGlyphs)
        } else {
            targetCG = fullCG
        }
        return Path(targetCG)
            .applying(CGAffineTransform(scaleX: 1, y: -1))
            .applying(CGAffineTransform(translationX: dx, y: dy))
    }
}

private struct HomeGlassTextShape: Shape {
    let text: String
    let fontName: String
    let visibleGlyphs: Int?

    func path(in rect: CGRect) -> Path {
        HomeLiquidGlassGlyphBuilder.swiftUIPath(
            in: rect,
            text: text,
            fontName: fontName,
            visibleGlyphs: visibleGlyphs
        )
    }
}

@MainActor
private final class HomeLiquidGlassTitleState: ObservableObject {
    @Published var isDark: Bool = false
    @Published var revealedGlyphs: Int = 0
    @Published var ambientPhase: Bool = false
    @Published var titleOpacity: Double = 1.0
    @Published var titleScale: CGFloat = 1.0

    let fontName: String
    let totalGlyphs: Int
    nonisolated(unsafe) private var revealTimer: Timer?

    init() {
        let name = HomeLiquidGlassGlyphBuilder.resolveFontName()
        self.fontName = name
        self.totalGlyphs = HomeLiquidGlassGlyphBuilder.totalVisibleGlyphCount(
            text: HomeLiquidGlassGlyphBuilder.fullText,
            fontName: name
        )
        self.revealedGlyphs = self.totalGlyphs
    }

    func prepareBlank() {
        revealTimer?.invalidate()
        revealTimer = nil
        revealedGlyphs = 0
        titleOpacity = 0.0
        titleScale = 0.97
    }

    func replayAnimation() {
        revealTimer?.invalidate()
        revealTimer = nil

        if UIAccessibility.isReduceMotionEnabled {
            revealedGlyphs = totalGlyphs
            titleOpacity = 1.0
            titleScale = 1.0
            return
        }

        revealedGlyphs = 0
        titleOpacity = 1.0
        titleScale = 0.985
        withAnimation(.easeOut(duration: 0.72)) {
            titleScale = 1.0
        }

        let stepInterval: TimeInterval = 0.056
        let total = totalGlyphs
        revealTimer = Timer.scheduledTimer(withTimeInterval: stepInterval, repeats: true) { [weak self] timer in
            Task { @MainActor [weak self] in
                guard let self else { timer.invalidate(); return }
                if self.revealedGlyphs < total {
                    withAnimation(.easeOut(duration: 0.16)) {
                        self.revealedGlyphs += 1
                    }
                } else {
                    timer.invalidate()
                    self.revealTimer = nil
                }
            }
        }
    }

    deinit {
        revealTimer?.invalidate()
    }
}

private struct HomeLiquidGlassTitleSwiftUIView: View {
    @ObservedObject var state: HomeLiquidGlassTitleState
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = HomeGlassTextShape(
            text: HomeLiquidGlassGlyphBuilder.fullText,
            fontName: state.fontName,
            visibleGlyphs: state.revealedGlyphs >= state.totalGlyphs ? nil : state.revealedGlyphs
        )
        ZStack {
            if reduceTransparency {
                shape
                    .fill(state.isDark ? Color.white.opacity(0.92) : Color(white: 0.12).opacity(0.92))
            } else {
                glassGlyphBody(shape: shape)
            }
        }
        .opacity(state.titleOpacity)
        .scaleEffect(state.titleScale)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.clear)
        .accessibilityLabel(HomeLiquidGlassGlyphBuilder.fullText)
    }

    @ViewBuilder
    private func glassGlyphBody(shape: HomeGlassTextShape) -> some View {
        #if compiler(>=6.0)
        if #available(iOS 26.0, *) {
            // Genuine iOS 26 Apple Liquid Glass material fitted directly to the CoreText
            // glyph contours — real optical edge lensing, backdrop refraction, dynamic
            // hardware specular highlights, and interactive touch shimmer.
            let tintColor = state.isDark
                ? Color(red: 0.80, green: 0.96, blue: 0.88).opacity(0.14)
                : Color(red: 0.12, green: 0.36, blue: 0.22).opacity(0.11)
            ZStack {
                // Soft detached optical drop shadow so clear refractive glass lifts off the header.
                shape
                    .fill(state.isDark ? Color.black.opacity(0.32) : Color.black.opacity(0.11))
                    .blur(radius: state.isDark ? 9 : 7)
                    .offset(y: 4)
                    .allowsHitTesting(false)

                Color.clear
                    .glassEffect(.clear.tint(tintColor).interactive(), in: shape)
            }
        } else {
            legacyMaterialGlyphBody(shape: shape)
        }
        #else
        legacyMaterialGlyphBody(shape: shape)
        #endif
    }

    @ViewBuilder
    private func legacyMaterialGlyphBody(shape: HomeGlassTextShape) -> some View {
        ZStack {
            shape
                .fill(.ultraThinMaterial)
                .shadow(color: Color.black.opacity(state.isDark ? 0.40 : 0.16), radius: 8, y: 4)
            shape
                .stroke(
                    LinearGradient(
                        colors: state.isDark
                            ? [Color.white.opacity(0.65), Color.white.opacity(0.18)]
                            : [Color.white.opacity(0.95), Color.black.opacity(0.18)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.0
                )
        }
    }
}

/// UIKit container hosting `HomeLiquidGlassTitleSwiftUIView` cleanly with transparent background.
private final class HomeLiquidGlassTitleHostView: UIView {
    private let state = HomeLiquidGlassTitleState()
    private let hostingController: UIHostingController<HomeLiquidGlassTitleSwiftUIView>

    override init(frame: CGRect) {
        let root = HomeLiquidGlassTitleSwiftUIView(state: state)
        self.hostingController = UIHostingController(rootView: root)
        super.init(frame: frame)
        backgroundColor = .clear
        clipsToBounds = false

        hostingController.view.backgroundColor = .clear
        hostingController.view.isOpaque = false
        hostingController.view.clipsToBounds = false
        addSubview(hostingController.view)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        hostingController.view.frame = bounds
    }

    func updateTheme(isDark: Bool) {
        state.isDark = isDark
    }

    func prepareBlankForAnimation() {
        state.prepareBlank()
    }

    func replayWriteAnimation() {
        state.replayAnimation()
    }
}

// MARK: - V186 (#13): Empty Share-Sheet "Importieren" Modal (Closable ONLY via Liquid Glass ×)

/// Presented automatically when the user shares/opens an item into GoodNotes from the iOS Share Sheet.
/// Roughly sized like the Settings modal, dimmed backdrop, empty body, closable strictly via `×`.
final class ImportModalOverlayView: UIView {
    var onDismiss: (() -> Void)?

    private let backdropView = UIView()
    private let panel = UIView()
    private let panelClip = UIView()
    private let titleLabel = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let headerDivider = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isMultipleTouchEnabled = true

        // Dimmed backdrop intentionally blocks touches and does NOT dismiss on tap outside.
        backdropView.backgroundColor = UIColor.black.withAlphaComponent(0.42)
        backdropView.isUserInteractionEnabled = true
        addSubview(backdropView)

        panel.backgroundColor = .clear
        panel.layer.shadowColor = UIColor.black.cgColor
        panel.layer.shadowOpacity = 0.26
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

        titleLabel.text = "Importieren"
        titleLabel.font = AppTheme.futuraDemi(19.0)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        titleLabel.isUserInteractionEnabled = false
        panelClip.addSubview(titleLabel)

        closeButton.setSymbol(name: "xmark", pointSize: 13.5, weight: .semibold)
        closeButton.accessibilityLabel = "Schließen"
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        panelClip.addSubview(closeButton)

        headerDivider.backgroundColor = AppTheme.border
        headerDivider.isUserInteractionEnabled = false
        panelClip.addSubview(headerDivider)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.panelClip.backgroundColor = AppTheme.surface
            self.panelClip.layer.borderColor = AppTheme.border.cgColor
            self.titleLabel.textColor = AppTheme.ink
            self.headerDivider.backgroundColor = AppTheme.border
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdropView.frame = bounds
        // Match SettingsModalOverlayView card proportions.
        let side = max(280, round(min(min(bounds.width - 56, bounds.height - 72), 620)))
        panel.frame = CGRect(
            x: round((bounds.width - side) * 0.5),
            y: round((bounds.height - side) * 0.5),
            width: side,
            height: side
        )
        panelClip.frame = panel.bounds
        panel.layer.shadowPath = UIBezierPath(roundedRect: panel.bounds, cornerRadius: 24).cgPath

        let headerH: CGFloat = 62
        let btnSide: CGFloat = 38
        closeButton.frame = CGRect(x: side - 14 - btnSide, y: round((headerH - btnSide) * 0.5),
                                   width: btnSide, height: btnSide)
        titleLabel.frame = CGRect(x: 60, y: 0, width: max(40, side - 120), height: headerH)
        headerDivider.frame = CGRect(x: 0, y: headerH, width: side,
                                     height: 1.0 / max(1, traitCollection.displayScale))
    }

    func presentAnimated() {
        layoutIfNeeded()
        backdropView.alpha = 0
        panel.alpha = 0
        panel.transform = CGAffineTransform(translationX: 0, y: 24).scaledBy(x: 0.95, y: 0.95)
        UIView.animate(withDuration: 0.30, delay: 0,
                       usingSpringWithDamping: 0.88, initialSpringVelocity: 0.18,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.backdropView.alpha = 1
            self.panel.alpha = 1
            self.panel.transform = .identity
        }
    }

    func dismissAnimated(completion: @escaping () -> Void) {
        UIView.animate(withDuration: 0.22, delay: 0,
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
