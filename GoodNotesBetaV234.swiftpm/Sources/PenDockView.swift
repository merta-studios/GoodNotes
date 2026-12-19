import UIKit

// The Bar-3 inking controls are independent of the eraser dock. The color
// scroller consumes its own pan; dragging on the surrounding bar still docks it.
final class ColorScrollView: UIScrollView {
    // UIScrollView's default does not cancel touches on UIButton. Swatches
    // are buttons, so without this a sideways swipe can never start scrolling.
    override func touchesShouldCancel(in view: UIView) -> Bool { true }
}

/// V182 (#9): „Pfeil nach unten“ in Bar 3 — öffnet die Auswahl „Stifte“
/// zwischen den entfernten (verwalteten) Stift-Werkzeugen.
private final class PenToolsOverflowChevronButton: UIButton {
    var wasPressedByPencil = false
    var restingTransform: CGAffineTransform = .identity {
        didSet { if restingTransform != oldValue { updateVisual(animated: false) } }
    }
    private var isHovering = false
    private let chevronView = UIImageView()

    init() {
        super.init(frame: .zero)
        accessibilityLabel = "Stifte öffnen"
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.5

        let cfg = UIImage.SymbolConfiguration(pointSize: 10.5, weight: .bold)
        chevronView.image = UIImage(systemName: "chevron.down", withConfiguration: cfg)
        chevronView.contentMode = .scaleAspectFit
        chevronView.isUserInteractionEnabled = false
        addSubview(chevronView)

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        addGestureRecognizer(hover)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: PenToolsOverflowChevronButton, _) in
            self.updateVisual(animated: false)
        }
        updateVisual(animated: false)
    }

    required init?(coder: NSCoder) { fatalError("Use init()") }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = min(bounds.width, bounds.height) * 0.5
        let iconSize: CGFloat = 12
        chevronView.frame = CGRect(x: (bounds.width - iconSize) * 0.5,
                                   y: (bounds.height - iconSize) * 0.5 + 0.5,
                                   width: iconSize, height: iconSize)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        wasPressedByPencil = touches.contains { $0.type == .pencil }
        super.touchesBegan(touches, with: event)
        updateVisual(animated: true)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        updateVisual(animated: true)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        updateVisual(animated: true)
    }

    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        let hovered = gesture.state == .began || gesture.state == .changed
        guard hovered != isHovering else { return }
        isHovering = hovered
        updateVisual(animated: true)
    }

    private func updateVisual(animated: Bool) {
        let dark = traitCollection.userInterfaceStyle == .dark
        let targetBg: UIColor
        let targetBorder: UIColor
        let targetTint: UIColor
        if dark {
            // V184 (#6): Inverted contrast in iPad Dark Mode (light circular fill + dark chevron).
            targetBg = isHighlighted
                ? UIColor.white.withAlphaComponent(0.92)
                : (isHovering ? UIColor.white.withAlphaComponent(0.84) : UIColor.white.withAlphaComponent(0.76))
            targetBorder = UIColor.black.withAlphaComponent(0.18)
            targetTint = UIColor.black.withAlphaComponent(0.92)
        } else {
            targetBg = isHighlighted
                ? UIColor.black.withAlphaComponent(0.45)
                : (isHovering ? UIColor.black.withAlphaComponent(0.38) : UIColor.black.withAlphaComponent(0.30))
            targetBorder = UIColor.white.withAlphaComponent(0.18)
            targetTint = .white
        }
        let targetScale: CGFloat = isHighlighted ? 0.94 : (isHovering ? 1.06 : 1.0)
        let targetTransform = restingTransform.scaledBy(x: targetScale, y: targetScale)
        let apply = {
            self.backgroundColor = targetBg
            self.layer.borderColor = targetBorder.cgColor
            self.chevronView.tintColor = targetTint
            self.transform = targetTransform
        }
        if animated {
            UIView.animate(withDuration: 0.16, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: apply)
        } else {
            apply()
        }
    }
}

final class PenDockView: UIView {
    let colorsScroll = ColorScrollView()
    var onFamily: ((PenFamily, Bool, AccessoryButton) -> Void)?
    /// V182 (#9): Bar 3 „Stifte“ overflow (Pfeil nach unten) — shown only when
    /// pen tools were removed in „Stiftwerkzeuge“ settings.
    var onOverflow: ((Bool) -> Void)?
    private let overflowButton = PenToolsOverflowChevronButton()
    /// V182 (#9): Anchor for the „Stifte“ overflow window (popover anchoring).
    var overflowButtonForSettings: UIView { overflowButton }
    /// Effective order of family buttons (store order ∪ the currently selected
    /// family, so the selection never has to change when a tool is removed).
    private var familyOrder: [PenFamily] = PenFamily.allCases
    var onSize: ((Int, Bool, AccessoryButton) -> Void)?
    var onColor: ((Int, Bool, AccessoryButton) -> Void)?
    var onAddColor: ((AccessoryButton) -> Void)?
    var onReorder: ((Int, Int, AccessoryButton) -> Void)?
    var onReorderEnd: (() -> Void)?
    private var familyButtons: [(PenFamily, FittedIconButton)] = []
    private var sizes: [AccessoryButton] = []
    private var swatches: [AccessoryButton] = []
    private let divider = UIView()
    private let selectionPill = UIView()
    private let familyHoverPill = UIView()
    private var outgoingRight: UIView?
    var mainKind = "ballpoint"
    /// V234 (#7a): Im Handschrift-Tabs gesperrte Stift-Familien (Tape/Draw Shape):
    /// transluzent (alpha 0,4) und nicht interaktiv — auch kein Press-Feedback.
    var restrictedFamilies: Set<PenFamily> = [] {
        didSet { applyFamilyRestrictions() }
    }

    private func applyFamilyRestrictions() {
        for (kind, button) in familyButtons {
            let restricted = restrictedFamilies.contains(kind)
            button.alpha = restricted ? 0.4 : 1.0
            button.isUserInteractionEnabled = !restricted
        }
    }
    private var orientation: CGFloat = 0
    var colorCount: Int { state.colors.count }
    private var family: PenFamily = .main
    private var state = PenFamilyOptions.defaults(.main)
    private var hoveringSelectedFamily = false
    private var isReordering = false
    var isReorderingColors: Bool { isReordering }
    private var reorderIndex = 0
    private weak var draggingSwatch: AccessoryButton?
    private var dragGhost: UIView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        selectionPill.backgroundColor = AppTheme.penSelection
        selectionPill.layer.cornerRadius = 10
        selectionPill.isUserInteractionEnabled = false
        addSubview(selectionPill)
        familyHoverPill.backgroundColor = AppTheme.toolHover
        familyHoverPill.layer.cornerRadius = 10
        familyHoverPill.alpha = 0
        familyHoverPill.isUserInteractionEnabled = false
        insertSubview(familyHoverPill, belowSubview: selectionPill)
        for kind in PenFamily.allCases {
            let button = FittedIconButton(frame: .zero)
            button.accessibilityLabel = kind.title
            button.layer.cornerRadius = 10
            button.selectedSurfaceColor = .clear // Green pill is behind the selected icon.
            button.hoverSurfaceColor = .clear // One gray hover layer, not a second shade.
            button.pressedSurfaceColor = kind == family ? .clear : AppTheme.pressed
            button.addTarget(self, action: #selector(pressFamily(_:)), for: .touchDown)
            button.addTarget(self, action: #selector(releaseFamily(_:)),
                for: [.touchUpInside, .touchUpOutside, .touchCancel])
            button.addTarget(self, action: #selector(pressedFamily(_:)), for: .touchUpInside)
            familyButtons.append((kind, button))
            addSubview(button)
        }
        divider.backgroundColor = AppTheme.border
        addSubview(divider)
        overflowButton.isHidden = true
        overflowButton.addTarget(self, action: #selector(overflowTapped(_:)), for: .touchUpInside)
        addSubview(overflowButton)
        for index in 0..<3 {
            let button = AccessoryButton(frame: .zero)
            button.tag = index
            button.layer.cornerRadius = 10
            button.selectedSurfaceColor = .systemGray4
            button.pressedSurfaceColor = .systemGray5
            button.addTarget(self, action: #selector(pressedSize(_:)), for: .touchUpInside)
            sizes.append(button)
            addSubview(button)
        }
        colorsScroll.showsHorizontalScrollIndicator = false
        colorsScroll.alwaysBounceHorizontal = false
        colorsScroll.delaysContentTouches = false
        colorsScroll.canCancelContentTouches = true
        colorsScroll.panGestureRecognizer.allowedTouchTypes = [
            NSNumber(value: UITouch.TouchType.direct.rawValue),
            NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        addSubview(colorsScroll)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
            (dock: Self, _: UITraitCollection) in
            dock.updateArtwork()
            // CAShapeLayer stores a resolved CGColor, not a dynamic UIColor.
            // Recreate the plus ring after a live appearance change.
            dock.rebuildColors()
            for (index, button) in dock.sizes.enumerated() {
                button.setImage(dock.sizeGlyph(index: index), for: .normal)
                button.isSelectedMode = dock.state.activeSize == index
            }
        }
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func display(_ newFamily: PenFamily, options: PenFamilyOptions) {
        let familyChanged = family != newFamily
        let changingFamily = familyChanged && window != nil && bounds.width > 0
        if changingFamily { layoutIfNeeded() }
        let previousPill = selectionPill.layer.presentation()?.frame ?? selectionPill.frame
        let oldSlots = Dictionary(uniqueKeysWithValues: familyButtons.map { ($0.0, ($0.1.bounds, $0.1.center, $0.1.isHidden)) })
        let addedColor = !familyChanged && options.colors.count == state.colors.count + 1
        outgoingRight?.removeFromSuperview()
        outgoingRight = nil
        if changingFamily {
            let right = UIView(frame: CGRect(x: divider.frame.maxX, y: 0,
                width: max(0, bounds.width - divider.frame.maxX), height: bounds.height))
            right.clipsToBounds = true
            if let snapshot = snapshotView(afterScreenUpdates: false) {
                snapshot.frame = CGRect(x: -right.frame.minX, y: 0,
                                        width: bounds.width, height: bounds.height)
                right.addSubview(snapshot)
                addSubview(right)
                outgoingRight = right
            }
            sizes.forEach { $0.alpha = 0 }
            colorsScroll.alpha = 0
        }
        // Initial main-family display must still create the swatches: family
        // and count already match the defaults before the first layout.
        let needsRebuild = swatches.isEmpty || familyChanged || state.colors.count != options.colors.count
        let refreshSizes = familyChanged || state.sizes != options.sizes ||
            state.patterns != options.patterns || state.activeKind != options.activeKind ||
            state.activeSize != options.activeSize || sizes.first?.image(for: .normal) == nil
        family = newFamily
        state = options
        if familyChanged {
            // V184 (#6): Keep persisted visiblePenTools untouched while temporarily
            // showing an active removed pen family (matching Bar 2 Werkzeuge/Zubehör).
            let store = AppSettingsStore.shared
            var order = store.visiblePenTools
            if !order.contains(newFamily) { order.append(newFamily) }
            familyOrder = order
            overflowButton.isHidden = store.removedPenTools.isEmpty
            for (kind, button) in familyButtons {
                button.isHidden = !order.contains(kind)
            }
        }
        for (kind, button) in familyButtons {
            let isActive = kind == newFamily
            button.iconSize = 30
            button.iconTrailingSpace = isActive ? 16 : 0
            button.isSelectedMode = isActive
            button.pressedSurfaceColor = isActive ? .clear : AppTheme.pressed
            button.accessibilityLabel = kind.title + (isActive ? ", ausgewählt" : "")
        }
        applyFamilyRestrictions()
        updateArtwork()
        if refreshSizes {
            for (index, button) in sizes.enumerated() {
                button.isSelectedMode = state.activeSize == index
                button.setImage(sizeGlyph(index: index), for: .normal)
                button.accessibilityLabel = "Stiftstärke \(index + 1): \(state.sizes[index]) Millimeter"
            }
        }
        if addedColor, let add = swatches.last, add.tag == -1 {
            add.removeFromSuperview()
            swatches.removeLast()
            appendColor(at: options.colors.count - 1)
            if state.colors.count < 13 { appendAddButton() }
            updateColorDots()
        } else if needsRebuild { rebuildColors() } else { updateColorDots() }
        setNeedsLayout()
        layoutIfNeeded()
        if addedColor, options.colors.indices.contains(options.colors.count - 1) {
            let incoming = swatches[options.colors.count - 1]
            incoming.alpha = 0
            incoming.transform = CGAffineTransform(rotationAngle: orientation)
                .scaledBy(x: 0.35, y: 0.35)
            UIView.animate(withDuration: 0.28, delay: 0,
                           usingSpringWithDamping: 0.76, initialSpringVelocity: 0,
                           options: [.allowUserInteraction]) {
                incoming.alpha = 1
                incoming.transform = CGAffineTransform(rotationAngle: self.orientation)
            }
        }
        if changingFamily {
            let targetPill = selectionPill.frame
            let targetSlots = Dictionary(uniqueKeysWithValues: familyButtons.map { ($0.0, ($0.1.bounds, $0.1.center)) })
            var newlyShownButtons: [FittedIconButton] = []
            selectionPill.frame = previousPill
            for (kind, button) in familyButtons {
                if let original = oldSlots[kind], !original.2, !button.isHidden {
                    button.bounds = original.0
                    button.center = original.1
                } else if !button.isHidden, let slot = targetSlots[kind] {
                    // Newly shown temporary pen tool fades/grows cleanly in place without sliding.
                    button.bounds = slot.0
                    button.center = slot.1
                    button.alpha = 0
                    button.transform = button.restingTransform.scaledBy(x: 0.65, y: 0.65)
                    newlyShownButtons.append(button)
                }
            }
            UIView.animate(withDuration: 0.26, delay: 0,
                           options: [.beginFromCurrentState, .curveEaseInOut, .allowUserInteraction]) {
                self.selectionPill.frame = targetPill
                for (kind, button) in self.familyButtons {
                    if let slot = targetSlots[kind], !button.isHidden {
                        button.bounds = slot.0; button.center = slot.1
                        button.layoutIfNeeded()
                    }
                }
                for button in newlyShownButtons {
                    button.alpha = 1
                    button.transform = button.restingTransform
                }
                self.outgoingRight?.alpha = 0
            } completion: { _ in
                self.outgoingRight?.removeFromSuperview()
                self.outgoingRight = nil
            }
            UIView.animate(withDuration: 0.15, delay: 0.12,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.sizes.forEach { $0.alpha = 1 }
                self.colorsScroll.alpha = 1
            }
        }
    }

    @objc private func overflowTapped(_ sender: PenToolsOverflowChevronButton) {
        onOverflow?(sender.wasPressedByPencil)
    }

    /// V182 (#9): „Hinzugefügte Stiftwerkzeuge“ — the dock shows the persisted
    /// order, hides removed tools, and still shows the ACTIVE tool while it is
    /// (temporarily) removed so the selection can never change implicitly.
    func syncPenToolLayout() {
        let store = AppSettingsStore.shared
        var order = store.visiblePenTools
        if !order.contains(family) { order.append(family) }
        familyOrder = order
        overflowButton.isHidden = store.removedPenTools.isEmpty
        for (kind, button) in familyButtons {
            button.isHidden = !order.contains(kind)
        }
        setNeedsLayout()
        layoutIfNeeded()
    }

    private func updateArtwork() {
        for (kind, button) in familyButtons {
            let icon: String
            switch kind {
            case .main:
                icon = mainKind == "fountain" ? "BWFountain" :
                    mainKind == "brush" ? "BWBrush" : "BWBallpoint"
            case .marker: icon = "BWHighlighter"
            case .pencil: icon = "BWPencil"
            case .tape: icon = "BWTape"
            case .shape: icon = "BWDrawShape"
            }
            button.setArtwork(BlattwerkArtwork.image(icon,
                selected: kind == family, traits: traitCollection))
        }
    }

    // Grow with the palette until 7.5 swatches; only then scroll.
    static func preferredWidth(colorCount: Int) -> CGFloat {
        let count = min(7.5, CGFloat(colorCount + (colorCount < 13 ? 1 : 0)))
        return 387 + count * 37
    }
    func preferredWidth() -> CGFloat { Self.preferredWidth(colorCount: state.colors.count) }

    private func position(_ button: UIView, in slot: CGRect) {
        // The whole dock rotates at the side edges and each control rotates
        // back. Setting frame on a transformed UIView uses its rotated bounding
        // box and distorts both its hit target and its artwork.
        button.bounds = CGRect(origin: .zero, size: slot.size)
        button.center = CGPoint(x: slot.midX, y: slot.midY)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let side = abs(abs(orientation) - .pi / 2) < 0.01
        var x: CGFloat = 7
        let visibleFamilies: [(PenFamily, FittedIconButton)] = familyOrder.compactMap { wanted in
            familyButtons.first(where: { $0.0 == wanted })
        }
        for (kind, button) in visibleFamilies {
            let width: CGFloat = kind == family ? (side ? 44 : 53) : 38
            // V105 (#5): Larger crisp sub-tool icons when Pen Bar 3 is side-docked vertically.
            button.iconSize = side ? 28 : 30
            button.iconTrailingSpace = kind == family ? (side ? 11 : 16) : 0
            let height: CGFloat = side && kind == family ? 41 : 38
            let slot = CGRect(x: x, y: (bounds.height - height) / 2,
                              width: width, height: height)
            position(button, in: slot)
            x += width + 5
            if kind == family {
                // The pill stays in dock coordinates. A rotated side-dock
                // button's .frame is its transformed bounding box instead.
                selectionPill.frame = slot
                // The chevron lives in the button image's spare right slot.
                let existing = button.viewWithTag(501) as? UIImageView
                let arrow = existing ?? UIImageView(image: UIImage(systemName: "chevron.down",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .bold)))
                arrow.tag = 501
                arrow.tintColor = .white
                arrow.contentMode = .scaleAspectFit
                arrow.isUserInteractionEnabled = false
                arrow.frame = CGRect(x: width - (side ? 11.5 : 18), y: 16,
                                     width: side ? 8.5 : 12, height: 7)
                if existing == nil { button.addSubview(arrow); arrow.alpha = 0
                    arrow.transform = CGAffineTransform(scaleX: 0.35, y: 0.35) }
                if existing == nil || arrow.alpha < 0.99 {
                    UIView.animate(withDuration: 0.22, delay: 0,
                                   options: [.beginFromCurrentState, .allowUserInteraction]) {
                        arrow.alpha = 1
                        arrow.transform = .identity
                    }
                }
            } else if let arrow = button.viewWithTag(501) {
                UIView.animate(withDuration: 0.22, delay: 0,
                               options: [.beginFromCurrentState, .allowUserInteraction]) {
                    arrow.alpha = 0
                    arrow.transform = CGAffineTransform(scaleX: 0.35, y: 0.35)
                } completion: { _ in
                    if kind != self.family { arrow.removeFromSuperview() }
                }
            }
        }
        if !overflowButton.isHidden {
            // V184 (#6): Generous symmetrical horizontal spacing on left and right of chevron.
            let sideLen: CGFloat = 24
            let leftExtra: CGFloat = 6   // +5 after previous pen button = 11 pt left margin
            let rightGap: CGFloat = 12   // +1 before divider = 13 pt right margin
            x += leftExtra
            overflowButton.bounds = CGRect(x: 0, y: 0, width: sideLen, height: sideLen)
            overflowButton.center = CGPoint(x: x + sideLen / 2, y: bounds.height * 0.5)
            x += sideLen + rightGap
        }
        divider.frame = CGRect(x: x + 1, y: 7, width: 1, height: bounds.height - 14)
        x += 11
        for button in sizes {
            position(button, in: CGRect(x: x, y: (bounds.height - 36) / 2,
                                        width: 36, height: 36))
            x += 41
        }
        colorsScroll.frame = CGRect(x: x + 5, y: 3,
                                    width: max(1, bounds.width - x - 11), height: bounds.height - 6)
        for (index, button) in swatches.enumerated() {
            position(button, in: CGRect(x: CGFloat(index) * 37,
                                        y: (colorsScroll.bounds.height - 34) / 2,
                                        width: 34, height: 34))
        }
        colorsScroll.contentSize = CGSize(width: CGFloat(swatches.count) * 37, height: 40)
        colorsScroll.isScrollEnabled = CGFloat(swatches.count) > 7.5 &&
            colorsScroll.contentSize.width > colorsScroll.bounds.width + 1
    }

    private var interactiveButtons: [AccessoryButton] {
        var buttons: [AccessoryButton] = familyButtons.map { $0.1 as AccessoryButton }
        buttons.append(contentsOf: sizes)
        buttons.append(contentsOf: swatches)
        return buttons
    }

    func setOrientation(_ angle: CGFloat) {
        orientation = angle
        let transform = CGAffineTransform(rotationAngle: angle)
        for button in interactiveButtons { button.restingTransform = transform }
        overflowButton.restingTransform = transform
    }

    func hover(at point: CGPoint, active: Bool) {
        for button in interactiveButtons {
            let p = button.convert(point, from: self)
            button.isPencilHovered = active && !button.isHidden && button.bounds.contains(p)
        }
        let hovered = familyButtons.first { $0.0 != family && $0.1.isPencilHovered }?.1
        let hovering = active && hovered != nil
        guard hovering != hoveringSelectedFamily ||
            (hovering && hovered.map({ familyHoverPill.frame.midX != $0.center.x }) == true) else { return }
        hoveringSelectedFamily = hovering
        if let hovered {
            // Unlike the selected slot, the hover of an idle nib is square.
            let side: CGFloat = 38
            familyHoverPill.frame = CGRect(x: hovered.center.x - side / 2,
                y: hovered.center.y - side / 2, width: side, height: side)
        }
        UIView.animate(withDuration: 0.17, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.familyHoverPill.alpha = hovering ? 1 : 0
        }
    }

    func moveSwatch(from: Int, to: Int) {
        guard from != to, state.colors.indices.contains(from),
              state.colors.indices.contains(to) else { return }
        state.colors.swapAt(from, to)
        if state.activeColor == from { state.activeColor = to }
        else if state.activeColor == to { state.activeColor = from }
        swatches.swapAt(from, to)
        for (index, button) in swatches.enumerated() where button.tag >= 0 {
            button.tag = index
            let target = CGPoint(x: CGFloat(index) * 37 + 17, y: 19)
            if button !== draggingSwatch {
                UIView.animate(withDuration: 0.20, delay: 0,
                               options: [.beginFromCurrentState, .curveEaseInOut]) {
                    button.center = target
                }
            } else { button.center = target }
        }
    }

    func animateRemoval(at index: Int, completion: @escaping () -> Void) {
        guard swatches.indices.contains(index) else { completion(); return }
        let button = swatches[index]
        UIView.animate(withDuration: 0.21, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            button.alpha = 0
            button.transform = button.restingTransform.scaledBy(x: 0.12, y: 0.12)
        } completion: { _ in completion() }
    }

    private func updateColorDots() {
        for (index, button) in swatches.enumerated() where state.colors.indices.contains(index) {
            guard let swatch = button as? PenSwatchButton, let dot = swatch.dot else { continue }
            dot.backgroundColor = PenPalette.color(state.colors[index])
            let selected = index == state.activeColor
            swatch.isActiveSwatch = selected
            if selected {
                let arrow = dot.viewWithTag(502) as? UIImageView ??
                    UIImageView(image: UIImage(systemName: "chevron.down"))
                if arrow.superview == nil {
                    arrow.tag = 502
                    arrow.frame = CGRect(x: 6, y: 7, width: 8, height: 6)
                    arrow.isUserInteractionEnabled = false
                    dot.addSubview(arrow)
                }
                let hex = state.colors[index]
                arrow.tintColor = hex == "FFFFFF" || hex == "E3E2DD" || family.usesPastels ?
                    .black : .white
            } else { dot.viewWithTag(502)?.removeFromSuperview() }
        }
    }

    private func appendColor(at index: Int) {
        let hex = state.colors[index]
    let button = PenSwatchButton(frame: .zero)
        button.tag = index
        button.restingColor = .clear
        button.highlightsSurface = false
        button.layer.cornerRadius = 10
        button.clipsToBounds = false
        button.accessibilityLabel = "Farbe \(index + 1)"
        let dot = UIView(frame: CGRect(x: 7, y: 7, width: 20, height: 20))
        dot.isUserInteractionEnabled = false
        dot.backgroundColor = PenPalette.color(hex)
        dot.layer.cornerRadius = family == .tape ? 4 : 10
        dot.layer.borderWidth = 0.7
        dot.layer.borderColor = UIColor.black.withAlphaComponent(0.2).cgColor
        dot.layer.shadowColor = UIColor.black.cgColor
        dot.layer.shadowOffset = CGSize(width: 0, height: -1)
        dot.layer.shadowOpacity = 0.13
        dot.layer.shadowRadius = 1.5
        button.addSubview(dot)
        button.dot = dot
        button.isActiveSwatch = index == state.activeColor
        if index == state.activeColor {
            let arrow = UIImageView(image: UIImage(systemName: "chevron.down"))
            let isLight = hex == "FFFFFF" || hex == "E3E2DD" || family.usesPastels
            arrow.tintColor = isLight ? .black : .white
            arrow.frame = CGRect(x: 6, y: 7, width: 8, height: 6)
            arrow.isUserInteractionEnabled = false
            arrow.tag = 502
            dot.addSubview(arrow)
        }
        button.addTarget(self, action: #selector(pressedColor(_:)), for: .touchUpInside)
        let reorder = UILongPressGestureRecognizer(target: self, action: #selector(moveColor(_:)))
        reorder.minimumPressDuration = 0.45
        button.addGestureRecognizer(reorder)
        button.restingTransform = CGAffineTransform(rotationAngle: orientation)
        swatches.append(button)
        colorsScroll.addSubview(button)
    }

    private func appendAddButton() {
            let add = PenSwatchButton(frame: .zero)
            add.hoverSurfaceColor = AppTheme.hover.withAlphaComponent(0.10)
            add.pressedSurfaceColor = AppTheme.pressed.withAlphaComponent(0.12)
            add.tag = -1
            add.layer.cornerRadius = 10
            let plusCircle = UIView(frame: CGRect(x: 7, y: 7, width: 20, height: 20))
            plusCircle.isUserInteractionEnabled = false
            plusCircle.layer.cornerRadius = family == .tape ? 4 : 10
            let dashed = CAShapeLayer()
            dashed.path = UIBezierPath(roundedRect: plusCircle.bounds,
                cornerRadius: plusCircle.layer.cornerRadius).cgPath
            dashed.strokeColor = UIColor { $0.userInterfaceStyle == .dark ? .white : .systemGray3 }
                .resolvedColor(with: traitCollection).cgColor
            dashed.fillColor = UIColor.clear.cgColor
            dashed.lineWidth = 1.5
            dashed.lineDashPattern = [3, 2]
            plusCircle.layer.addSublayer(dashed)
            let plus = UIImageView(image: UIImage(systemName: "plus", withConfiguration:
                UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)))
            plus.frame = CGRect(x: 5, y: 5, width: 10, height: 10)
            plus.tintColor = UIColor { $0.userInterfaceStyle == .dark ? .white : .systemGray3 }
            plusCircle.addSubview(plus)
            add.addSubview(plusCircle)
            add.accessibilityLabel = "Farbe hinzufügen"
            add.addTarget(self, action: #selector(pressedColor(_:)), for: .touchUpInside)
            swatches.append(add)
            colorsScroll.addSubview(add)
    }

    private func rebuildColors() {
        swatches.forEach { $0.removeFromSuperview() }
        swatches.removeAll()
        for index in state.colors.indices { appendColor(at: index) }
        if state.colors.count < 13 { appendAddButton() }
        setNeedsLayout()
    }

    private func sizeGlyph(index: Int) -> UIImage {
        Self.sizeGlyph(family: family, options: state, index: index, traits: traitCollection)
    }

    static func sizeGlyph(family: PenFamily, options state: PenFamilyOptions,
                          index: Int, traits traitCollection: UITraitCollection) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 28, height: 28))
        return renderer.image { _ in
            let ctx = UIGraphicsGetCurrentContext()!
            // Thickness has its own neutral ink; changing the swatch must not
            // recolor the thickness controls.
            ctx.setFillColor(UIColor { traits in
                traits.userInterfaceStyle == .dark ? .white : .black
            }.resolvedColor(with: traitCollection).cgColor)
            let mm = state.sizes[index]
            let fraction = CGFloat(mm / family.sizeRange.upperBound)
            let thickness = family == .marker ?
                max(CGFloat(4), min(CGFloat(26), fraction * 26)) :
                max(CGFloat(2), min(CGFloat(15), fraction * 14))
            let rect = CGRect(x: 3, y: 14 - thickness / 2, width: 22, height: thickness)
            if family == .pencil {
                // The control previews the actual graphite grain, not a
                // smooth solid line. Width only changes the footprint.
                let diameter = 2.5 + CGFloat(mm / 2) * 9
                for step in 0..<12 {
                    let t = CGFloat(step) / 11
                    let jitter = sin(CGFloat(step) * 7.3) * 0.55
                    PencilGrain.draw(in: ctx,
                        at: CGPoint(x: 3 + t * 22, y: 14 + jitter),
                        diameter: diameter, altitude: .pi / 2, azimuth: 0,
                        force: 0.68 + 0.12 * sin(t * 12),
                        seed: UInt64(step + 1) &* 0x9e3779b97f4a7c15,
                        previewQuality: true)
                }
            } else if (family == .main || family == .shape) && state.patterns[index] != .solid {
                ctx.setStrokeColor(UIColor { traits in
                    traits.userInterfaceStyle == .dark ? .white : .black
                }.resolvedColor(with: traitCollection).cgColor)
                ctx.setLineWidth(thickness)
                ctx.setLineCap(.round)
                let step = state.patterns[index] == .dotted ? CGFloat(0.1) : max(3, thickness * 1.5)
                ctx.setLineDash(phase: 0, lengths: [step, max(3, thickness)])
                ctx.move(to: CGPoint(x: 4, y: 14))
                ctx.addLine(to: CGPoint(x: 24, y: 14))
                ctx.strokePath()
            } else if (family == .marker && state.activeKind == "rounded") || family == .tape {
                // Use the very same swept nib as actual ink. One constant
                // scale across all three sizes preserves their proportions;
                // a short ribbon rather than an oval previews Tape.
                let previewWidth = CGFloat(mm) * 3.2
                let centerY: CGFloat = family == .marker ? 12.7 : 14
                let start = CGPoint(x: 6, y: centerY)
                let end = CGPoint(x: 22, y: centerY)
                ctx.saveGState()
                ctx.translateBy(x: 14, y: 14)
                let scale: CGFloat = family == .tape ? 1 :
                    index == 0 ? 0.52 : index == 2 ? 0.64 : 0.58
                ctx.scaleBy(x: scale, y: scale)
                ctx.translateBy(x: -14, y: -14)
                if family == .tape {
                    // Up to 8 mm the tape preview grows naturally; from 8 mm
                    // upward it scales downward in height while growing wider
                    // proportionally so thick tapes never look shrunken.
                    let millimeters = CGFloat(mm)
                    let scale = millimeters <= 8 ? CGFloat(1) : max(0.58, 8 / millimeters)
                    let widthAtEight = 11.0 + min(8, millimeters) * 1.25
                    let heightAtEight = 1.6 + min(8, millimeters) * 0.25
                    let growth = millimeters <= 8 ? CGFloat(0) : min(1, (millimeters - 8) / 7.4)
                    let ovalWidth = min(27.0, widthAtEight + growth * 6.0)
                    let ovalHeight = max(1.8, heightAtEight * scale)
                    ctx.addEllipse(in: CGRect(x: 14 - ovalWidth / 2, y: 14 - ovalHeight / 2,
                                                width: ovalWidth, height: ovalHeight))
                } else {
                    ctx.addPath(MarkerNib.sweptPath(points: [start, end],
                        inkWidth: previewWidth, rolls: [0, 0]))
                }
                ctx.fillPath()
                ctx.restoreGState()
            } else if family == .marker {
                let circle = CGRect(x: 14 - thickness / 2,
                                    y: 14 - thickness / 2,
                                    width: thickness, height: thickness)
                ctx.fillEllipse(in: circle)
            }
            else {
                let path = UIBezierPath(roundedRect: rect, cornerRadius: thickness / 2)
                ctx.addPath(path.cgPath)
                ctx.fillPath()
            }
        }.withRenderingMode(.alwaysOriginal)
    }

    @objc private func pressFamily(_ button: AccessoryButton) {
        guard familyButtons.contains(where: { $0.0 == family && $0.1 === button }) else { return }
        UIView.animate(withDuration: 0.13, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.selectionPill.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
        }
    }
    @objc private func releaseFamily(_ button: AccessoryButton) {
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.selectionPill.transform = .identity
        }
    }

    @objc private func pressedFamily(_ button: AccessoryButton) {
        guard let family = familyButtons.first(where: { $0.1 === button })?.0 else { return }
        onFamily?(family, family == self.family, button)
    }
    @objc private func pressedSize(_ button: AccessoryButton) {
        onSize?(button.tag, button.tag == state.activeSize, button)
    }
    @objc private func pressedColor(_ button: AccessoryButton) {
        if button.tag < 0 { onAddColor?(button) }
        else { onColor?(button.tag, button.tag == state.activeColor, button) }
    }
    @objc private func moveColor(_ gesture: UILongPressGestureRecognizer) {
        guard let source = gesture.view as? AccessoryButton else { return }
        switch gesture.state {
        case .began:
            guard let host = window, state.colors.indices.contains(source.tag) else { return }
            isReordering = true
            reorderIndex = source.tag
            draggingSwatch = source
            let ghost = UIView(frame: CGRect(x: 0, y: 0, width: 26, height: 26))
            ghost.backgroundColor = state.colors.indices.contains(source.tag) ?
                PenPalette.color(state.colors[source.tag]) : .clear
            ghost.layer.cornerRadius = family == .tape ? 5 : 13
            ghost.layer.borderWidth = 2
            ghost.layer.borderColor = UIColor.systemGray2.cgColor
            ghost.layer.shadowColor = UIColor.black.cgColor
            ghost.layer.shadowRadius = 6
            ghost.layer.shadowOpacity = 0.26
            ghost.layer.shadowOffset = CGSize(width: 0, height: 3)
            ghost.center = gesture.location(in: host)
            host.addSubview(ghost)
            dragGhost = ghost
            source.alpha = 0 // the empty slot travels with the reordered source
        case .changed where isReordering:
            if let host = window { dragGhost?.center = gesture.location(in: host) }
            let x = gesture.location(in: colorsScroll).x
            let target = min(state.colors.count - 1, max(0, Int(x / 37)))
            // Traverse every newly vacated slot, even when Pencil coalesces
            // several cells into one move. One selection haptic per cell.
            while target != reorderIndex {
                let next = reorderIndex + (target > reorderIndex ? 1 : -1)
                onReorder?(reorderIndex, next, source)
                reorderIndex = next
            }
        case .ended, .cancelled, .failed:
            let ghost = dragGhost
            let swatch = draggingSwatch
            if let host = window, let ghost, let swatch {
                let target = swatch.convert(CGPoint(x: swatch.bounds.midX,
                                                     y: swatch.bounds.midY), to: host)
                UIView.animate(withDuration: 0.20, delay: 0,
                               options: [.curveEaseInOut]) {
                    ghost.center = target
                    ghost.transform = CGAffineTransform(scaleX: 0.78, y: 0.78)
                } completion: { _ in
                    ghost.removeFromSuperview()
                    swatch.alpha = 1
                }
            } else {
                ghost?.removeFromSuperview()
                swatch?.alpha = 1
            }
            dragGhost = nil
            draggingSwatch = nil
            if isReordering { onReorderEnd?() }
            isReordering = false
        default: break
        }
    }
}

// A swatch is a transparent 34pt hit target with a smaller colored center.
// Only its rim reacts to hover; pressing enlarges the color, not the tile.
final class PenSwatchButton: AccessoryButton {
    weak var dot: UIView?
    let selectionRing = CAShapeLayer()
    var isActiveSwatch = false { didSet { refreshDot() } }
    override var isPencilHovered: Bool { didSet { refreshDot() } }
    override var isHighlighted: Bool { didSet { refreshDot() } }
    private func refreshDot() {
        guard let dot else { return }
        if selectionRing.superlayer == nil {
            selectionRing.path = UIBezierPath(roundedRect: dot.frame.insetBy(dx: -3, dy: -3),
                cornerRadius: dot.layer.cornerRadius + 3).cgPath
            selectionRing.strokeColor = UIColor.systemGray2.cgColor
            selectionRing.fillColor = UIColor.clear.cgColor
            selectionRing.lineWidth = 2
            layer.addSublayer(selectionRing)
        }
        selectionRing.isHidden = !isActiveSwatch
        dot.layer.borderWidth = 0.7
        dot.layer.borderColor = UIColor.black.withAlphaComponent(0.2).cgColor
        if isPencilHovered {
            selectionRing.isHidden = false
            selectionRing.strokeColor = UIColor.systemGray2.cgColor
        } else {
            selectionRing.strokeColor = UIColor.systemGray2.cgColor
        }
        UIView.animate(withDuration: 0.15, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            dot.transform = self.isHighlighted ? CGAffineTransform(scaleX: 1.25, y: 1.25) : .identity
        }
    }
}
