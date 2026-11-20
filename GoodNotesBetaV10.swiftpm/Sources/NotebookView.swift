import UIKit

// UIKit owns touch routing. Finger touches navigate; Pencil touches make ink.
// No PencilKit; only the requested close/chevron controls use SF Symbols.
final class NotebookView: UIView {
    private let upperBar = UIView()
    private let lowerBar = UIView()
    private let barContainer = BarContainerView()
    private let floatingBar = UIView()
    private let modeButton = EraserModeButton(frame: .zero)
    private let controlsButton = AccessoryButton(frame: .zero)
    private let sizeButtons = [EraserSizeButton(index: 0, diameter: 28),
                               EraserSizeButton(index: 1, diameter: 50),
                               EraserSizeButton(index: 2, diameter: 80)]
    private let popover = AccessoryBubble(frame: .zero)
    private let popoverTitle = UILabel()
    private let popoverClose = GlassCloseButton(frame: .zero)
    private let filterHeading = UILabel()
    private let filterLabel = UILabel()
    private let filterSwitch = PencilSwitch()
    private let filterHint = UILabel()
    private let settingsDivider = UIView()
    private let clearPageButton = AccessoryButton(frame: .zero)
    private let autoLabel = UILabel()
    private let autoSwitch = PencilSwitch()
    private let resetEraserButton = AccessoryButton(frame: .zero)
    private let squeezeRing = EmptyRadialBar(frame: .zero)
    private var squeezeTimer: Timer?
    private let undoTimeline = UndoTimelineView(frame: .zero)
    private var scrubStart: CGPoint = .zero
    private var scrubCount = 0
    private var scrubOriginal: [InkStroke]?
    private var scrubIsPencil = false
    private var scrubDidMove = false
    private let modeChoices = EraserMode.allCases.map { EraserModeChoice(mode: $0) }
    private enum PopoverKind: Equatable { case modes, controls }
    private var settingsItems: [UIView] {
        [filterHeading, filterLabel, filterSwitch, filterHint, settingsDivider,
         clearPageButton, autoLabel, autoSwitch, resetEraserButton]
    }
    private var openPopover: PopoverKind?
    private let historyBar = UIView()
    private let undoButton = HistoryButton(type: .custom)
    private let redoButton = HistoryButton(type: .custom)
    private let upperShape = CAShapeLayer()
    private let lowerShape = CAShapeLayer()
    private let selectedTile = UIView()
    private let penHoverFrame = UIView()
    private let eraserHoverFrame = UIView()
    private let penButton = ToolButton(type: .custom)
    private let eraserButton = ToolButton(type: .custom)
    private let hoverOverlay = PencilHoverOverlay(frame: .zero)
    private let previewOverlay = ToolPreviewOverlay(frame: .zero)
    private let legacyFeedback = UISelectionFeedbackGenerator()
    // Stored properties cannot be conditionally available. Keep the cached
    // generators in types available on our iOS 17 deployment target, and
    // expose their iOS 17.5 APIs only through guarded computed properties.
    private var canvasFeedbackStorage: UIFeedbackGenerator?
    private var selectionFeedbackStorage: UISelectionFeedbackGenerator?

    @available(iOS 17.5, *)
    private var canvasFeedback: UICanvasFeedbackGenerator {
        if let generator = canvasFeedbackStorage as? UICanvasFeedbackGenerator { return generator }
        let generator = UICanvasFeedbackGenerator(view: self)
        canvasFeedbackStorage = generator
        return generator
    }

    @available(iOS 17.5, *)
    private var selectionFeedback: UISelectionFeedbackGenerator {
        if let generator = selectionFeedbackStorage { return generator }
        let generator = UISelectionFeedbackGenerator(view: self)
        selectionFeedbackStorage = generator
        return generator
    }

    private var page = NotebookPage()
    private struct HistoryEntry {
        let before: [InkStroke]
        let after: [InkStroke]
    }
    private var undoStack: [HistoryEntry] = []
    private var redoStack: [HistoryEntry] = []
    private var pendingHistoryBefore: [InkStroke]?
    private enum PreferenceKey {
        static let tool = "goodnotes.selectedTool"
        static let eraserMode = "goodnotes.eraserMode"
        static let eraserSize = "goodnotes.eraserSize"
        static let dock = "goodnotes.dockEdge"
        static let protectPen = "goodnotes.protectFineliner"
        static let autoDeselect = "goodnotes.autoDeselectEraser"
    }
    private var tool: DrawingTool = DrawingTool(rawValue:
        UserDefaults.standard.string(forKey: PreferenceKey.tool) ?? "") ?? .fineliner
    private var eraserMode: EraserMode = EraserMode(rawValue:
        UserDefaults.standard.string(forKey: PreferenceKey.eraserMode) ?? "") ?? .standard
    private var eraserSizeIndex: Int = {
        let saved = UserDefaults.standard.object(forKey: PreferenceKey.eraserSize) as? Int ?? 1
        return (0...2).contains(saved) ? saved : 1
    }()
    private var protectFineliner = UserDefaults.standard.bool(forKey: PreferenceKey.protectPen)
    private var autoDeselectEraser = UserDefaults.standard.bool(forKey: PreferenceKey.autoDeselect)
    private var floatingHidden = false // Transient: intentionally NEVER persisted.
    // Painted ring diameters are 26/48/78. Ink follows the EXACT same ratios;
    // even the middle size is 40% larger on the paper than before.
    private let eraserSizeFactors: [CGFloat] = [1.4 * 26 / 48, 1.4, 1.4 * 78 / 48]
    // Keep the last drawing tool separately so later tools can join the toolbar.
    private var lastNonEraserTool: DrawingTool = .fineliner
    private var queuedTool: (tool: DrawingTool, pencil: Bool)?
    private var pageSize: CGSize = .zero
    private var canvasRect: CGRect = .zero
    private var zoom: CGFloat = 1
    private var gestureZoom: CGFloat = 1
    private let maximumZoom: CGFloat = 6
    private var pan: CGPoint = .zero
    // Unrestricted finger translation is kept separately from the rubber-banded display.
    // Never feed the softened position back into the active gesture.
    private var gesturePan: CGPoint = .zero
    private var fingers: [UITouch: CGPoint] = [:]
    private var lastPinchCenter: CGPoint?
    private var lastPinchDistance: CGFloat?
    private var activePencil: UITouch?
    private var strokeStart: TimeInterval = 0
    private var lastEraserPoint: CGPoint?
    private var spring: CADisplayLink?
    private var hoverActive = false
    private var hasSeenPencilHover = false
    private var observedPencilRoll = false
    private var previewTargetVisible = false
    private var shadowTargetVisible = false
    private var hoverExpiry: Timer?
    private var shadowContact = false
    private var pencilOnAccessory = false
    private var holdTimer: Timer?
    private var holdPoint: CGPoint = .zero
    private var heldShape: InkShape?
    private var strokeStartSnap: CGPoint?
    private var lastSnapAnchor: CGPoint?
    private var angleSnapDirection: Int?
    private let shapeFeedback = UIImpactFeedbackGenerator(style: .medium)
    private var floatingDock: DockEdge = DockEdge(rawValue:
        UserDefaults.standard.string(forKey: PreferenceKey.dock) ?? "") ?? .top
    private var lastPreviewDock: DockEdge = .top
    private var canvasLayoutSize: CGSize = .zero
    private var canvasLayoutStatusInset: CGFloat = -1
    private var canvasLayoutBottomInset: CGFloat = -1
    private var draggingFloating = false
    private var outgoingBar: UIView?
    private let floatingIcon = UIImageView()

    private enum DockEdge: String { case top, left, right, bottom }
    private var barHeight: CGFloat { 46 } // Same height as the second green bar.
    private var upperGreenBaseHeight: CGFloat { 38.4 } // Keep bar 1 unchanged.
    private var secondBarHeight: CGFloat { 46 } // Larger toolbar and tool targets.
    // Compact eraser dock: contiguous size rings instead of three huge cells.
    private var dockSize: CGSize {
        tool == .eraser ? CGSize(width: min(bounds.width - 20, 366), height: barHeight) :
            CGSize(width: bounds.width * 0.30, height: barHeight)
    }
    private var eraserRadiusInPage: CGFloat {
        InkGeometry.eraserRadius * eraserSizeFactors[eraserSizeIndex] * eraserMode.radiusFactor
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        contentMode = .redraw

        barContainer.isUserInteractionEnabled = true
        upperBar.isUserInteractionEnabled = false // Rounded seam must never block tool taps.
        upperShape.fillColor = UIColor(red: 0.14, green: 0.35, blue: 0.24, alpha: 1).cgColor
        lowerShape.fillColor = UIColor(red: 0.62, green: 0.79, blue: 0.65, alpha: 1).cgColor
        upperBar.layer.addSublayer(upperShape)
        lowerBar.layer.addSublayer(lowerShape)
        addSubview(barContainer)
        floatingBar.backgroundColor = AppTheme.surface
        floatingBar.layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
        floatingBar.layer.borderWidth = 1
        // Intentionally flat: no shadow on the small white bar.
        floatingBar.isUserInteractionEnabled = true
        floatingBar.accessibilityLabel = "Werkzeugleiste ziehen und andocken"
        floatingBar.layer.masksToBounds = true
        modeButton.addTarget(self, action: #selector(openModes), for: .touchUpInside)
        modeButton.display(eraserMode)
        floatingBar.addSubview(modeButton)
        let controlImage = UIImage(named: "EraserControls", in: .module, compatibleWith: nil)?
            .withRenderingMode(.alwaysOriginal)
        controlsButton.setImage(controlImage, for: .normal)
        controlsButton.imageView?.contentMode = .scaleAspectFit
        controlsButton.accessibilityLabel = "Erweiterte Einstellungen"
        controlsButton.addTarget(self, action: #selector(openControls), for: .touchUpInside)
        floatingBar.addSubview(controlsButton)
        for sizeButton in sizeButtons {
            sizeButton.isSelectedSize = sizeButton.index == eraserSizeIndex
            sizeButton.addTarget(self, action: #selector(selectEraserSize(_:)), for: .touchUpInside)
            floatingBar.addSubview(sizeButton)
        }
        floatingIcon.contentMode = .scaleAspectFit
        floatingIcon.isUserInteractionEnabled = false
        floatingIcon.isHidden = true
        floatingBar.addSubview(floatingIcon)
        let dockPan = UIPanGestureRecognizer(target: self, action: #selector(dragFloating(_:)))
        dockPan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue),
                                     NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        floatingBar.addGestureRecognizer(dockPan)
        // The green bars cover the dock as it exits/enters the top edge.
        insertSubview(floatingBar, belowSubview: barContainer)
        historyBar.backgroundColor = AppTheme.surface
        historyBar.layer.borderColor = floatingBar.layer.borderColor
        historyBar.layer.borderWidth = 1
        historyBar.layer.cornerRadius = 12
        historyBar.isAccessibilityElement = false
        addSubview(historyBar)
        configureHistoryButton(undoButton, image: "Undo", label: "Rückgängig",
                               action: #selector(undoAction))
        configureHistoryButton(redoButton, image: "Redo", label: "Wiederholen",
                               action: #selector(redoAction))
        historyBar.addSubview(undoButton)
        historyBar.addSubview(redoButton)
        updateHistoryButtons()
        let scrub = HistoryScrubRecognizer(target: self, action: #selector(scrubUndo(_:)))
        scrub.minimumPressDuration = 0
        scrub.allowableMovement = .greatestFiniteMagnitude
        undoButton.addGestureRecognizer(scrub)
        undoTimeline.isUserInteractionEnabled = false
        undoTimeline.isHidden = true
        addSubview(undoTimeline)
        configurePopover()
        let dismiss = OutsidePopoverTouch(target: nil, action: nil)
        dismiss.cancelsTouchesInView = false
        dismiss.outsideTouch = { [weak self] point in
            guard let self, let kind = self.openPopover else { return }
            let source = kind == .modes ? self.modeButton : self.controlsButton
            // Tapping the SAME opener must reach its action, so it can toggle.
            if source.convert(source.bounds, to: self).contains(point) { return }
            if !self.popover.frame.contains(point) { self.closePopover() }
        }
        addGestureRecognizer(dismiss)
        // The upper bar's real circular corners reveal the light green bar underneath.
        barContainer.addSubview(lowerBar)
        barContainer.addSubview(upperBar)
        configure(penButton, image: "Fineliner", label: "Fineliner", action: #selector(selectPen))
        configure(eraserButton, image: "Eraser", label: "Radiergummi", action: #selector(selectEraser))
        selectedTile.backgroundColor = AppTheme.surface
        selectedTile.layer.cornerRadius = 10
        selectedTile.isUserInteractionEnabled = false
        for plate in [penHoverFrame, eraserHoverFrame] {
            plate.backgroundColor = UIColor { traits in
                traits.userInterfaceStyle == .dark ? UIColor(white: 0.92, alpha: 0.25) :
                    UIColor(white: 0.05, alpha: 0.27)
            }
            plate.layer.cornerRadius = 13
            plate.alpha = 0
            plate.isUserInteractionEnabled = false
            lowerBar.addSubview(plate) // Dark translucent frame stays BEHIND the white tile.
        }
        penButton.hoverFrame = penHoverFrame
        eraserButton.hoverFrame = eraserHoverFrame
        penButton.onPressedChange = { [weak self] in self?.updateSelectedTilePress() }
        eraserButton.onPressedChange = { [weak self] in self?.updateSelectedTilePress() }
        lowerBar.addSubview(selectedTile)
        lowerBar.addSubview(penButton)
        lowerBar.addSubview(eraserButton)
        barContainer.penButton = penButton
        barContainer.eraserButton = eraserButton
        refreshSelection()

        previewOverlay.isUserInteractionEnabled = false
        previewOverlay.backgroundColor = .clear
        previewOverlay.alpha = 0
        addSubview(previewOverlay)
        hoverOverlay.isUserInteractionEnabled = false
        hoverOverlay.backgroundColor = .clear
        hoverOverlay.alpha = 0
        addSubview(hoverOverlay) // Above both bars, including their outward corners.
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        hover.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        addGestureRecognizer(hover)
        // Ancestor recognizer also sees Pencil contact on child buttons/bars.
        // It never cancels their touches or tool selection.
        let pose = PencilPoseRecognizer()
        pose.cancelsTouchesInView = false
        pose.delaysTouchesBegan = false
        pose.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        pose.onPose = { [weak self] touch, contacting in
            guard let self else { return }
            self.shadowContact = contacting
            let location = touch.location(in: self)
            if contacting && !self.pencilOnAccessory &&
                self.floatingBar.frame.contains(location) {
                self.pencilOnAccessory = true
                self.hoverActive = false
                self.hoverExpiry?.invalidate()
            }
            if !contacting { self.pencilOnAccessory = false }
            self.trackPencilPose(touch)
            self.updateHoverCursor()
        }
        addGestureRecognizer(pose)
        if #available(iOS 17.5, *) {
            addInteraction(UIPencilInteraction(delegate: self))
        } else {
            let pencilInteraction = UIPencilInteraction()
            pencilInteraction.delegate = self
            addInteraction(pencilInteraction)
        }
        legacyFeedback.prepare()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
            (view: Self, _: UITraitCollection) in
            view.applyTheme()
            view.setNeedsDisplay()
        }
        applyTheme()
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // Always rasterize the vector page at the actual Retina screen scale.
        contentScaleFactor = window?.screen.scale ?? UIScreen.main.scale
        previewOverlay.contentScaleFactor = contentScaleFactor
        hoverOverlay.contentScaleFactor = contentScaleFactor
        setNeedsDisplay()
    }

    deinit {
        spring?.invalidate()
        hoverExpiry?.invalidate()
        squeezeTimer?.invalidate()
        holdTimer?.invalidate()
    }

    private func applyTheme() {
        floatingBar.layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
        historyBar.layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
        undoButton.updateAppearance()
        redoButton.updateAppearance()
        // Keep the original colored pen/eraser/control artwork in BOTH modes.
        // Only monochrome history glyphs are tinted for contrast.
        sizeButtons.forEach { $0.setNeedsDisplay() }
        squeezeRing.setNeedsDisplay()
        undoTimeline.setNeedsDisplay()
    }

    // UIKit chooses whether a Pencil Pro actually produces tactile feedback.
    // Request it only for successfully activated buttons, never passive hover.
    private func buttonFeedback(_ button: UIView, wasPencil: Bool) {
        guard wasPencil else { return }
        let location = button.convert(CGPoint(x: button.bounds.midX,
                                              y: button.bounds.midY), to: self)
        if #available(iOS 17.5, *) {
            canvasFeedback.alignmentOccurred(at: location)
            canvasFeedback.prepare()
        } else {
            shapeFeedback.impactOccurred()
            shapeFeedback.prepare()
        }
    }

    private func configure(_ button: ToolButton, image: String, label: String, action: Selector) {
        button.setImage(UIImage(named: image, in: .module, compatibleWith: nil)?
            .withRenderingMode(.alwaysOriginal), for: .normal)
        button.imageView?.contentMode = .scaleAspectFit
        button.adjustsImageWhenHighlighted = false
        button.adjustsImageWhenDisabled = false
        // The icon asset uses alwaysOriginal; ToolButton animates its own
        // background for highlight and hover without deprecated UIButton APIs.
        button.layer.cornerRadius = 10
        button.accessibilityLabel = label
        button.accessibilityHint = "Zeichenwerkzeug auswählen"
        // Commit only on successful release inside the button; dragging away
        // or cancelling must leave the white selection on its previous tool.
        button.addTarget(self, action: action, for: .touchUpInside)
    }

    @objc private func selectPen(_ sender: ToolButton) { select(.fineliner, from: sender) }
    @objc private func selectEraser(_ sender: ToolButton) { select(.eraser, from: sender) }

    private func select(_ newTool: DrawingTool, from button: ToolButton? = nil,
                        pencilGesture: Bool = false) {
        guard scrubOriginal == nil else { return }
        let fromPencil = pencilGesture || button?.wasPressedByPencil == true
        if activePencil != nil {
            // Don't merge a pen stroke with erasing if a double tap arrives mid-stroke.
            // A second double tap can cancel the pending change before lift.
            queuedTool = newTool == tool ? nil : (newTool, fromPencil)
            return
        }
        if tool == newTool {
            if let button {
                buttonFeedback(button, wasPencil: fromPencil)
                setFloatingHidden(!floatingHidden)
            }
            return
        }
        if newTool != .eraser { lastNonEraserTool = newTool }
        // A new tool always restores the dock, but its visibility is NOT saved.
        if floatingHidden { floatingHidden = false; floatingBar.isHidden = false }
        closePopover()
        // If the user switches again mid-flight, start from the actually
        // visible presentation position; never accumulate stale snapshots.
        let visibleCenter = floatingBar.layer.presentation()?.position ?? floatingBar.center
        let previous = floatingBar.snapshotView(afterScreenUpdates: false)
        floatingBar.layer.removeAllAnimations()
        outgoingBar?.layer.removeAllAnimations()
        outgoingBar?.removeFromSuperview()
        outgoingBar = nil
        if let previous, !draggingFloating {
            previous.bounds = floatingBar.bounds
            previous.center = visibleCenter
            previous.transform = floatingBar.transform
            previous.isUserInteractionEnabled = false
            outgoingBar = previous
            insertSubview(previous, belowSubview: barContainer)
            UIView.animate(withDuration: 0.26, delay: 0,
                           options: [.curveEaseInOut, .allowUserInteraction]) {
                previous.center = self.offscreenCenter(for: self.floatingDock)
            } completion: { _ in
                previous.removeFromSuperview()
                if self.outgoingBar === previous { self.outgoingBar = nil }
            }
        }
        tool = newTool
        UserDefaults.standard.set(newTool.rawValue, forKey: PreferenceKey.tool)
        configureFloating(square: false, edge: floatingDock)
        refreshSelection()
        refreshFloatingIcon()
        if !draggingFloating {
            floatingBar.center = offscreenCenter(for: floatingDock)
            UIView.animate(withDuration: 0.26, delay: 0,
                           options: [.curveEaseInOut, .allowUserInteraction]) {
                self.floatingBar.center = self.dockCenter(self.floatingDock)
            }
        }
        let target = newTool == .eraser ? eraserButton : penButton
        UIView.animate(withDuration: 0.22, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.selectedTile.frame = target.frame
        }
        updateSelectedTilePress()
        updateHoverCursor()
        let location = target.convert(CGPoint(x: target.bounds.midX, y: target.bounds.midY), to: self)
        if #available(iOS 17.5, *) {
            if fromPencil {
                // The selected tool snaps into its slot visually; canvas alignment
                // feedback at that exact slot is routed to Pencil Pro when supported.
                canvasFeedback.prepare()
                canvasFeedback.alignmentOccurred(at: location)
            } else {
                selectionFeedback.prepare()
                selectionFeedback.selectionChanged(at: location)
            }
        } else {
            legacyFeedback.selectionChanged()
            legacyFeedback.prepare()
        }
    }

    private func configurePopover() {
        popover.isHidden = true
        popoverTitle.font = AppTheme.futuraDemi(20)
        popoverTitle.textColor = AppTheme.ink
        popoverTitle.textAlignment = .center
        popover.addSubview(popoverTitle)
        popoverClose.addTarget(self, action: #selector(closePopoverButton), for: .touchUpInside)
        popover.addSubview(popoverClose)
        for choice in modeChoices {
            choice.addTarget(self, action: #selector(selectEraserMode(_:)), for: .touchUpInside)
            popover.addSubview(choice)
        }
        addSubview(popover)
        configureSettings()
        squeezeRing.isHidden = true
        addSubview(squeezeRing)
    }

    private func configureSettings() {
        func label(_ label: UILabel, text: String, size: CGFloat, muted: Bool = false) {
            label.text = text
            label.font = AppTheme.futuraDemi(size)
            label.textColor = muted ? AppTheme.muted : AppTheme.ink
            popover.addSubview(label)
        }
        label(filterHeading, text: "Filter", size: 17)
        label(filterLabel, text: "Stift", size: 15)
        label(filterHint, text: "Weitere Filter kommen bald.", size: 12, muted: true)
        label(autoLabel, text: "Automatisch abwählen", size: 15)
        settingsDivider.backgroundColor = AppTheme.border
        popover.addSubview(settingsDivider)
        for toggle in [filterSwitch, autoSwitch] {
            toggle.onTintColor = .systemGreen
            popover.addSubview(toggle)
        }
        filterSwitch.isOn = protectFineliner
        autoSwitch.isOn = autoDeselectEraser
        filterSwitch.accessibilityLabel = "Stift vor Radierer schützen"
        autoSwitch.accessibilityLabel = "Radierer nach dem Radieren abwählen"
        filterSwitch.addTarget(self, action: #selector(changePenFilter(_:)), for: .valueChanged)
        autoSwitch.addTarget(self, action: #selector(changeAutoDeselect(_:)), for: .valueChanged)
        for (button, title, action) in [
            (clearPageButton, "Seite leeren", #selector(confirmClearPage(_:))),
            (resetEraserButton, "Radierereinstellungen zurücksetzen", #selector(confirmResetEraser(_:)))
        ] {
            button.setTitle(title, for: .normal)
            button.titleLabel?.font = AppTheme.futuraDemi(14)
            button.setTitleColor(.systemRed, for: .normal)
            button.contentHorizontalAlignment = .left
            button.accessibilityLabel = title
            button.addTarget(self, action: action, for: .touchUpInside)
            popover.addSubview(button)
        }
    }

    @objc private func changePenFilter(_ sender: PencilSwitch) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        protectFineliner = sender.isOn
        UserDefaults.standard.set(protectFineliner, forKey: PreferenceKey.protectPen)
    }

    @objc private func changeAutoDeselect(_ sender: PencilSwitch) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        autoDeselectEraser = sender.isOn
        UserDefaults.standard.set(autoDeselectEraser, forKey: PreferenceKey.autoDeselect)
    }

    private func confirm(_ title: String, detail: String, action: @escaping () -> Void) {
        guard let presenter = window?.rootViewController else { return }
        let alert = UIAlertController(title: title, message: detail, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: title, style: .destructive) { _ in action() })
        presenter.present(alert, animated: true)
    }

    @objc private func confirmClearPage(_ sender: AccessoryButton) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        guard activePencil == nil else { return }
        confirm("Seite leeren", detail: "Alle Striche dieser Seite entfernen? Dies kann rückgängig gemacht werden.") { [weak self] in
            guard let self, !self.page.strokes.isEmpty else { return }
            let before = self.page.strokes
            self.page.strokes.removeAll()
            self.undoStack.append(HistoryEntry(before: before, after: []))
            if self.undoStack.count > 30 { self.undoStack.removeFirst() }
            self.redoStack.removeAll()
            self.updateHistoryButtons()
            self.setNeedsDisplay()
            self.updateHoverCursor()
            self.closePopover()
        }
    }

    @objc private func confirmResetEraser(_ sender: AccessoryButton) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        guard activePencil == nil else { return }
        confirm("Radierereinstellungen zurücksetzen", detail:
            "Radierertyp, Größe, Filter, automatisches Abwählen und Dockposition zurücksetzen? Striche bleiben erhalten.") { [weak self] in
            guard let self else { return }
            self.eraserMode = .standard
            self.eraserSizeIndex = 1
            self.protectFineliner = false
            self.autoDeselectEraser = false
            self.floatingDock = .top
            self.lastPreviewDock = .top
            for key in [PreferenceKey.eraserMode, PreferenceKey.eraserSize,
                        PreferenceKey.protectPen, PreferenceKey.autoDeselect, PreferenceKey.dock] {
                UserDefaults.standard.removeObject(forKey: key)
            }
            self.modeButton.display(.standard)
            self.modeChoices.forEach { $0.setSelected($0.mode == .standard) }
            self.sizeButtons.forEach { $0.isSelectedSize = $0.index == 1 }
            self.filterSwitch.isOn = false
            self.autoSwitch.isOn = false
            self.configureFloating(square: false, edge: .top)
            self.floatingBar.center = self.floatingHidden ? self.offscreenCenter(for: .top) : self.dockCenter(.top)
            self.updateHoverCursor()
            self.closePopover()
        }
    }

    @objc private func openModes(_ sender: EraserModeButton) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        showPopover(.modes)
    }
    @objc private func openControls(_ sender: AccessoryButton) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        showPopover(.controls)
    }
    @objc private func closePopoverButton(_ sender: GlassCloseButton) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        closePopover()
    }

    private func showPopover(_ kind: PopoverKind) {
        guard activePencil == nil else { return }
        if openPopover == kind {
            closePopover()
            return
        }
        if openPopover != nil { closePopover(animated: false) }
        openPopover = kind
        popover.isHidden = false
        popoverTitle.text = kind == .modes ? "Radierertyp" : "Erweiterte Einstellungen"
        popoverTitle.font = AppTheme.futuraDemi(kind == .modes ? 20 : 16)
        for item in settingsItems { item.isHidden = kind != .controls }
        for choice in modeChoices {
            choice.isHidden = kind != .modes
            choice.setSelected(choice.mode == eraserMode)
        }
        positionPopover(animated: false)
        // Grow from the bubble's pointed corner toward the content.
        popover.layer.removeAllAnimations()
        popover.alpha = 0
        popover.transform = CGAffineTransform(scaleX: 0.82, y: 0.82)
        UIView.animate(withDuration: 0.28, delay: 0,
                       usingSpringWithDamping: 0.79, initialSpringVelocity: 0,
                       options: [.allowUserInteraction]) {
            self.popover.alpha = 1
            self.popover.transform = .identity
        }
        updateHoverCursor()
    }

    private func positionPopover(animated: Bool) {
        guard let kind = openPopover else { return }
        let source = kind == .modes ? modeButton : controlsButton
        let anchor = source.convert(source.bounds, to: self)
        let width: CGFloat = kind == .modes ? 410 : 358
        let height: CGFloat = kind == .modes ? 218 : 353
        // Center the WINDOW directly under its own opener; clamp only when
        // the viewport cannot physically fit a centered window (side docks).
        let left = min(max(12, anchor.midX - width / 2), bounds.maxX - width - 12)
        let below = anchor.maxY + height + 10 < bounds.maxY - safeAreaInsets.bottom
        let y = below ? anchor.maxY + 8 : anchor.minY - height - 8
        let target = CGRect(x: left, y: max(12, y), width: width, height: height)
        popover.pointsUp = below
        popover.pointerX = anchor.midX - target.minX
        let contentTop: CGFloat = below ? 12 : 0
        popoverTitle.frame = CGRect(x: 35, y: contentTop + 16,
                                     width: width - 70, height: 31)
        popoverClose.frame = CGRect(x: width - 65, y: contentTop + 9,
                                    width: 52, height: 52)
        if kind == .modes {
            let margin: CGFloat = 16
            let gap: CGFloat = 10
            let cardWidth = (width - 2 * margin - 2 * gap) / 3
            for (index, choice) in modeChoices.enumerated() {
                choice.frame = CGRect(x: margin + CGFloat(index) * (cardWidth + gap),
                                      y: contentTop + 70, width: cardWidth, height: 112)
            }
        } else {
            let left: CGFloat = 24
            let right: CGFloat = width - 75
            filterHeading.frame = CGRect(x: left, y: contentTop + 68, width: 180, height: 25)
            filterLabel.frame = CGRect(x: left, y: contentTop + 103, width: 220, height: 31)
            filterSwitch.frame = CGRect(x: right, y: contentTop + 101, width: 51, height: 31)
            filterHint.frame = CGRect(x: left, y: contentTop + 148, width: width - 48, height: 23)
            settingsDivider.frame = CGRect(x: left, y: contentTop + 194,
                                           width: width - 48, height: 1)
            clearPageButton.frame = CGRect(x: left, y: contentTop + 207,
                                           width: width - 48, height: 30)
            autoLabel.frame = CGRect(x: left, y: contentTop + 250, width: 245, height: 29)
            autoSwitch.frame = CGRect(x: right, y: contentTop + 246, width: 51, height: 31)
            resetEraserButton.frame = CGRect(x: left, y: contentTop + 296,
                                             width: width - 48, height: 30)
        }
        if animated {
            UIView.animate(withDuration: 0.20, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.popover.frame = target
                self.popover.pinAnimationToPointer()
            }
        } else {
            popover.frame = target
            popover.pinAnimationToPointer()
        }
    }

    private func closePopover(animated: Bool = true) {
        guard openPopover != nil else { return }
        openPopover = nil
        popover.layer.removeAllAnimations()
        if !animated {
            popover.isHidden = true
            popover.alpha = 1
            popover.transform = .identity
            return
        }
        UIView.animate(withDuration: 0.17, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.popover.alpha = 0
            self.popover.transform = CGAffineTransform(scaleX: 0.9, y: 0.9)
        } completion: { _ in
            if self.openPopover == nil {
                self.popover.isHidden = true
                self.popover.transform = .identity
            }
        }
    }

    @objc private func selectEraserMode(_ choice: EraserModeChoice) {
        buttonFeedback(choice, wasPencil: choice.wasPressedByPencil)
        eraserMode = choice.mode
        UserDefaults.standard.set(eraserMode.rawValue, forKey: PreferenceKey.eraserMode)
        modeButton.display(eraserMode)
        modeChoices.forEach { $0.setSelected($0.mode == eraserMode) }
        // Keep the type window open so modes can be compared immediately.
        updateHoverCursor()
    }

    @objc private func selectEraserSize(_ button: EraserSizeButton) {
        buttonFeedback(button, wasPencil: button.wasPressedByPencil)
        eraserSizeIndex = button.index
        UserDefaults.standard.set(eraserSizeIndex, forKey: PreferenceKey.eraserSize)
        sizeButtons.forEach { $0.isSelectedSize = $0.index == eraserSizeIndex }
        updateHoverCursor()
    }

    private func configureHistoryButton(_ button: HistoryButton, image: String,
                                        label: String, action: Selector) {
        button.setImage(UIImage(named: image, in: .module, compatibleWith: nil)?
            .withRenderingMode(.alwaysTemplate), for: .normal)
        button.tintColor = AppTheme.ink
        button.imageView?.contentMode = .scaleAspectFit
        button.contentEdgeInsets = UIEdgeInsets(top: 5, left: 5, bottom: 5, right: 5)
        button.adjustsImageWhenHighlighted = false
        button.adjustsImageWhenDisabled = false
        button.accessibilityLabel = label
        button.addTarget(self, action: action, for: .touchUpInside)
    }

    private func updateHistoryButtons() {
        let idle = activePencil == nil
        // During writing these controls keep their normal appearance but
        // never accept input; no distracting grey/disabled transition.
        if !idle {
            undoButton.isPencilHovered = false
            redoButton.isPencilHovered = false
        }
        // Freeze the visual state while a Pencil stroke is in progress:
        // disable interaction, but do not fade or newly light either button.
        if idle {
            undoButton.showsUnavailable = undoStack.isEmpty
            redoButton.showsUnavailable = redoStack.isEmpty
        }
        undoButton.isEnabled = !undoStack.isEmpty && idle
        redoButton.isEnabled = !redoStack.isEmpty && idle
    }

    private func recordCompletedGesture() {
        guard let before = pendingHistoryBefore else { return }
        pendingHistoryBefore = nil
        guard before != page.strokes else { return }
        undoStack.append(HistoryEntry(before: before, after: page.strokes))
        if undoStack.count > 30 { undoStack.removeFirst() }
        redoStack.removeAll() // A new stroke invalidates the redo branch.
        updateHistoryButtons()
    }

    private var availableScrubSteps: Int {
        let top = historyBar.frame.maxY + 5
        let room = max(0, bounds.height - safeAreaInsets.bottom - top - 32)
        return min(undoStack.count, Int(room / 24))
    }

    private func layoutUndoTimeline() {
        let top = historyBar.frame.maxY + 5
        let count = min(availableScrubSteps, max(1, scrubCount))
        undoTimeline.frame = CGRect(x: max(4, historyBar.frame.minX + undoButton.center.x - 35),
                                    y: top, width: 70, height: 20 + CGFloat(count) * 24)
        undoTimeline.steps = count
        undoTimeline.selectedSteps = scrubCount
    }

    @objc private func scrubUndo(_ gesture: HistoryScrubRecognizer) {
        switch gesture.state {
        case .began:
            guard activePencil == nil, !undoStack.isEmpty else { return }
            closePopover()
            scrubStart = gesture.location(in: self)
            scrubOriginal = page.strokes
            scrubIsPencil = gesture.wasPressedByPencil
            scrubDidMove = false
            scrubCount = 0
            undoTimeline.isHidden = false
            layoutUndoTimeline()
            if scrubIsPencil, #available(iOS 17.5, *) { canvasFeedback.prepare() }
        case .changed:
            guard let original = scrubOriginal else { return }
            let position = gesture.location(in: self)
            if hypot(position.x - scrubStart.x, position.y - scrubStart.y) > 7 {
                scrubDidMove = true
            }
            let count = min(availableScrubSteps,
                            max(0, Int(((position.y - scrubStart.y) / 24).rounded())))
            guard count != scrubCount else { return }
            let previousCount = scrubCount
            scrubCount = count
            // Live, reversible PREVIEW: history stacks are only mutated on lift.
            page.strokes = count == 0 ? original : undoStack[undoStack.count - count].before
            setNeedsDisplay()
            layoutUndoTimeline()
            if scrubIsPencil, #available(iOS 17.5, *) {
                let direction = count > previousCount ? 1 : -1
                for step in stride(from: previousCount + direction, through: count, by: direction)
                    where step > 0 {
                    canvasFeedback.alignmentOccurred(at: CGPoint(x: undoTimeline.frame.midX,
                        y: undoTimeline.frame.minY + CGFloat(step) * 24))
                    canvasFeedback.prepare()
                }
            }
        case .ended, .cancelled, .failed:
            guard let original = scrubOriginal else { return }
            let steps = gesture.state == .ended ?
                (scrubDidMove ? scrubCount : 1) : 0
            page.strokes = original
            scrubOriginal = nil
            undoTimeline.isHidden = true
            scrubCount = 0
            if steps > 0 { performUndo(steps: steps) }
            else { setNeedsDisplay() }
        default: break
        }
    }

    private func performUndo(steps: Int) {
        guard activePencil == nil else { return }
        for _ in 0..<min(steps, undoStack.count) {
            let entry = undoStack.removeLast()
            page.strokes = entry.before
            redoStack.append(entry)
            if redoStack.count > 30 { redoStack.removeFirst() }
        }
        updateHistoryButtons()
        setNeedsDisplay()
        updateHoverCursor()
    }

    @objc private func undoAction(_ sender: HistoryButton) {
        guard activePencil == nil, !undoStack.isEmpty else { return }
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        performUndo(steps: 1)
    }

    @objc private func redoAction(_ sender: HistoryButton) {
        guard activePencil == nil, let entry = redoStack.popLast() else { return }
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        page.strokes = entry.after
        undoStack.append(entry)
        if undoStack.count > 30 { undoStack.removeFirst() }
        updateHistoryButtons()
        setNeedsDisplay()
        updateHoverCursor()
    }

    private func togglePencilTool() {
        // The system-wide "Off" choice must remain off. The two supported
        // switch actions have identical behavior with one drawing tool. No
        // color palette exists yet, so tool toggling is a safe fallback there.
        guard UIPencilInteraction.preferredTapAction != .ignore else { return }
        let currentlySelected = queuedTool?.tool ?? tool
        select(currentlySelected == .eraser ? lastNonEraserTool : .eraser,
               pencilGesture: true)
    }

    private func updateSelectedTilePress() {
        let selectedButton = tool == .eraser ? eraserButton : penButton
        let transform = selectedButton.isHighlighted
            ? CGAffineTransform(scaleX: 0.94, y: 0.94) : .identity
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.selectedTile.transform = transform
        }
    }

    private func refreshSelection() {
        for (button, isSelected) in [(penButton, tool == .fineliner),
                                     (eraserButton, tool == .eraser)] {
            button.isSelectedTool = isSelected
            button.accessibilityTraits = isSelected ? [.button, .selected] : .button
        }
    }

    // The user's sketch: the flat bottom ends at x=r. A genuine circular
    // QUARTER ARC then descends to the screen edge at y=height+r. No arbitrary
    // Bézier control points, S-bends, or radius-dependent pointed tails.
    private func outwardBarPath(width: CGFloat, height: CGFloat, radius: CGFloat) -> UIBezierPath {
        let r: CGFloat = min(radius, min(height, width / 2))
        let path = UIBezierPath()
        path.move(to: .zero)
        path.addLine(to: CGPoint(x: width, y: 0))
        path.addLine(to: CGPoint(x: width, y: height + r))
        path.addArc(withCenter: CGPoint(x: width - r, y: height + r), radius: r,
                    startAngle: 0, endAngle: -.pi / 2, clockwise: false)
        path.addLine(to: CGPoint(x: r, y: height))
        path.addArc(withCenter: CGPoint(x: r, y: height + r), radius: r,
                    startAngle: -.pi / 2, endAngle: -.pi, clockwise: false)
        path.close()
        return path
    }

    private func dockCenter(_ edge: DockEdge) -> CGPoint {
        let top = upperGreenBaseHeight + secondBarHeight + max(38, max(safeAreaInsets.top,
                                                window?.safeAreaInsets.top ?? 0) + 6)
        switch edge {
        case .top: return CGPoint(x: bounds.midX, y: top + 8 + barHeight / 2)
        case .bottom: return CGPoint(x: bounds.midX,
                                     y: bounds.maxY - safeAreaInsets.bottom - barHeight / 2 - 12)
        case .left: return CGPoint(x: barHeight / 2 + 12, y: bounds.midY)
        case .right: return CGPoint(x: bounds.maxX - barHeight / 2 - 12, y: bounds.midY)
        }
    }

    private func setFloatingHidden(_ hidden: Bool) {
        guard floatingHidden != hidden else { return }
        floatingHidden = hidden
        if hidden { closePopover() } else { floatingBar.isHidden = false }
        floatingBar.layer.removeAllAnimations()
        UIView.animate(withDuration: 0.24, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.floatingBar.center = hidden ? self.offscreenCenter(for: self.floatingDock) :
                self.dockCenter(self.floatingDock)
        } completion: { _ in
            if self.floatingHidden { self.floatingBar.isHidden = true }
        }
    }

    private func dockAngle(_ edge: DockEdge) -> CGFloat {
        switch edge {
        case .top: return 0
        case .left: return -.pi / 2
        case .right: return .pi / 2
        case .bottom: return .pi
        }
    }

    private func configureFloating(square: Bool, edge: DockEdge) {
        // No implicit/UIView animation for shape, rotation or icon visibility.
        floatingBar.transform = .identity
        let side = barHeight * 1.1
        floatingBar.bounds = CGRect(origin: .zero, size: square
                                    ? CGSize(width: side, height: side) : dockSize)
        floatingBar.layer.cornerRadius = 12
        let showEraserControls = tool == .eraser && !square
        floatingIcon.isHidden = !square
        modeButton.isHidden = !showEraserControls
        controlsButton.isHidden = !showEraserControls
        sizeButtons.forEach { $0.isHidden = !showEraserControls }
        floatingIcon.frame = floatingBar.bounds.insetBy(dx: 7, dy: 7)
        if showEraserControls {
            let h = floatingBar.bounds.height
            let side = edge == .left || edge == .right
            let angle = dockAngle(edge)
            let slot = h - 10 // 5pt clear above/below the gray mode surface.
            modeButton.compact = side
            let startX: CGFloat = side ?
                (floatingBar.bounds.width - (2 * slot + 28 + 50 + 80 + 16 + 8)) / 2 : 6
            modeButton.frame = CGRect(x: startX, y: 5, width: side ? slot : 3 * slot, height: slot)
            controlsButton.frame = CGRect(x: modeButton.frame.maxX + 8, y: 5,
                                          width: slot, height: slot)
            var x = controlsButton.frame.maxX + 8
            for button in sizeButtons {
                button.frame = CGRect(x: x, y: (h - button.diameter) / 2,
                                      width: button.diameter, height: button.diameter)
                x += button.diameter + 4
            }
            // Rotate the BAR into the dock, never its controls or lettering.
            // Square controls remain upright and follow one another vertically.
            modeButton.transform = CGAffineTransform(rotationAngle: -angle)
            controlsButton.transform = CGAffineTransform(rotationAngle: -angle)
            sizeButtons.forEach { $0.transform = CGAffineTransform(rotationAngle: -angle) }
        }
        floatingIcon.transform = CGAffineTransform(rotationAngle: square ? 0 : -dockAngle(edge))
        floatingBar.transform = CGAffineTransform(rotationAngle: square ? 0 : dockAngle(edge))
    }

    private func offscreenCenter(for edge: DockEdge) -> CGPoint {
        let center = dockCenter(edge)
        switch edge {
        case .top: return CGPoint(x: center.x, y: -barHeight - 12)
        case .bottom: return CGPoint(x: center.x, y: bounds.maxY + barHeight + 12)
        case .left: return CGPoint(x: -barHeight - 12, y: center.y)
        case .right: return CGPoint(x: bounds.maxX + barHeight + 12, y: center.y)
        }
    }

    private func refreshFloatingIcon() {
        let name = tool == .eraser ? "Eraser" : "Fineliner"
        floatingIcon.image = UIImage(named: name, in: .module, compatibleWith: nil)?
            .withRenderingMode(.alwaysOriginal)
    }

    private func dockingRegion(at point: CGPoint) -> DockEdge? {
        let top = dockCenter(.top)
        let sideHalfSpan = dockSize.width / 2 + 40
        let horizontalHalfSpan = dockSize.width / 2 + 70
        // All four dock zones have BOTH a proximity and a transverse limit.
        // A taller top zone makes deliberate upward docking easier.
        if point.y <= top.y + 105 && abs(point.x - top.x) <= horizontalHalfSpan { return .top }
        if point.x <= 72 && abs(point.y - bounds.midY) <= sideHalfSpan { return .left }
        if point.x >= bounds.maxX - 72 && abs(point.y - bounds.midY) <= sideHalfSpan { return .right }
        let bottom = dockCenter(.bottom)
        if point.y >= bounds.maxY - safeAreaInsets.bottom - 72 &&
           abs(point.x - bottom.x) <= horizontalHalfSpan { return .bottom }
        return nil
    }

    @objc private func dragFloating(_ panGesture: UIPanGestureRecognizer) {
        let point = panGesture.location(in: self)
        switch panGesture.state {
        case .began:
            draggingFloating = true
            lastPreviewDock = floatingDock
            UIView.animate(withDuration: 0.18, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.floatingBar.center = point
            }
        case .changed:
            guard draggingFloating else { return }
            let target = point
            let region = dockingRegion(at: point)
            if let region { lastPreviewDock = region }
            configureFloating(square: region == nil, edge: region ?? lastPreviewDock)
            // Only following the finger glides; size and orientation snap instantly.
            UIView.animate(withDuration: 0.10, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.floatingBar.center = target
            }
        case .ended, .cancelled, .failed:
            guard draggingFloating else { return }
            draggingFloating = false
            floatingDock = panGesture.state == .ended
                ? (dockingRegion(at: point) ?? lastPreviewDock) : lastPreviewDock
            let destination = dockCenter(floatingDock)
            UserDefaults.standard.set(floatingDock.rawValue, forKey: PreferenceKey.dock)
            configureFloating(square: false, edge: floatingDock)
            UIView.animate(withDuration: 0.32, delay: 0,
                           usingSpringWithDamping: 0.83, initialSpringVelocity: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.floatingBar.center = destination
            }
        default: break
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let radius: CGFloat = 23 // Softer outward quarter-arcs, still tangent to the flat edge.
        let statusInset = max(38, max(safeAreaInsets.top, window?.safeAreaInsets.top ?? 0) + 6)
        let upperHeight = upperGreenBaseHeight + statusInset
        let toolbarHeight = upperHeight + secondBarHeight
        barContainer.frame = CGRect(x: 0, y: 0, width: bounds.width,
                                    height: toolbarHeight + radius)
        upperBar.frame = CGRect(x: 0, y: 0, width: bounds.width,
                                height: upperHeight + radius)
        lowerBar.frame = CGRect(x: 0, y: upperHeight,
                                width: bounds.width, height: secondBarHeight + radius)
        upperShape.frame = upperBar.bounds
        lowerShape.frame = lowerBar.bounds
        upperShape.path = outwardBarPath(width: bounds.width, height: upperHeight,
                                         radius: radius).cgPath
        lowerShape.path = outwardBarPath(width: bounds.width, height: secondBarHeight,
                                         radius: radius).cgPath
        let buttonSize: CGFloat = 36
        let gap: CGFloat = 12
        let start = (bounds.width - (2 * buttonSize + gap)) / 2
        penButton.frame = CGRect(x: start, y: (secondBarHeight - buttonSize) / 2,
                                 width: buttonSize, height: buttonSize)
        eraserButton.frame = CGRect(x: start + buttonSize + gap,
                                    y: (secondBarHeight - buttonSize) / 2,
                                    width: buttonSize, height: buttonSize)
        penHoverFrame.frame = penButton.frame.insetBy(dx: -3, dy: -3)
        eraserHoverFrame.frame = eraserButton.frame.insetBy(dx: -3, dy: -3)
        selectedTile.frame = tool == .fineliner ? penButton.frame : eraserButton.frame
        // Fixed 2:1 sibling of the movable bar; never receives the dock pan.
        let historyWidth = 2 * barHeight
        historyBar.frame = CGRect(x: 12, y: dockCenter(.top).y - barHeight / 2,
                                  width: historyWidth, height: barHeight)
        let historyButtonSize: CGFloat = 34 // Larger surface; 24pt icon stays centered.
        let historyGap: CGFloat = 8
        let historyStart = (historyWidth - 2 * historyButtonSize - historyGap) / 2
        undoButton.frame = CGRect(x: historyStart, y: (barHeight - historyButtonSize) / 2,
                                  width: historyButtonSize, height: historyButtonSize)
        redoButton.frame = CGRect(x: historyStart + historyButtonSize + historyGap,
                                  y: (barHeight - historyButtonSize) / 2,
                                  width: historyButtonSize, height: historyButtonSize)
        if !draggingFloating {
            configureFloating(square: false, edge: floatingDock)
            floatingBar.center = floatingHidden ? offscreenCenter(for: floatingDock) : dockCenter(floatingDock)
        }
        if openPopover != nil { positionPopover(animated: false) }
        refreshFloatingIcon()
        hoverOverlay.frame = bounds
        previewOverlay.frame = bounds
        if !undoTimeline.isHidden { layoutUndoTimeline() }
        // Never recompute/recenter the page because the accessory has moved.
        // Only a real viewport/safe-area change may alter the paper geometry.
        if canvasLayoutSize != bounds.size || canvasLayoutStatusInset != statusInset ||
           canvasLayoutBottomInset != safeAreaInsets.bottom {
            canvasLayoutSize = bounds.size
            canvasLayoutStatusInset = statusInset
            canvasLayoutBottomInset = safeAreaInsets.bottom
            let paperTop = dockCenter(.top).y + barHeight / 2 + 18
            canvasRect = CGRect(x: 0, y: paperTop, width: bounds.width,
                                height: max(0, bounds.height - paperTop - safeAreaInsets.bottom))
            let availableWidth = max(1, canvasRect.width - 64)
            let availableHeight = max(1, canvasRect.height - 58)
            let width = min(availableWidth, availableHeight * 148 / 210)
            pageSize = CGSize(width: width, height: width * 210 / 148)
            if fingers.isEmpty { pan = constrained(pan); gesturePan = pan }
            setNeedsDisplay()
            updateHoverCursor()
        }
    }

    private var inkWidth: CGFloat { max(0.7, 1.8 * zoom) }
    private var eraserRadius: CGFloat { eraserRadiusInPage * pageFrame.width }

    private var pageFrame: CGRect {
        CGRect(x: canvasRect.midX + pan.x - pageSize.width * zoom / 2,
               y: canvasRect.midY + pan.y - pageSize.height * zoom / 2,
               width: pageSize.width * zoom, height: pageSize.height * zoom)
    }

    private func smoothStroke(_ points: [CGPoint]) -> [CGPoint] {
        guard points.count >= 4 else { return points }
        var result = points
        // Two gentle Gaussian passes eliminate high-frequency pencil jitter.
        // Keep both endpoints fixed; cap displacement so deliberate corners
        // and small handwriting details are not rounded out of existence.
        for _ in 0..<2 {
            var next = result
            for i in 1..<(points.count - 1) {
                let a = result[max(0, i - 2)]
                let b = result[i - 1]
                let c = result[i]
                let d = result[i + 1]
                let e = result[min(result.count - 1, i + 2)]
                let average = CGPoint(x: (a.x + 4*b.x + 6*c.x + 4*d.x + e.x) / 16,
                                      y: (a.y + 4*b.y + 6*c.y + 4*d.y + e.y) / 16)
                let dx = average.x - c.x, dy = average.y - c.y
                let distance = hypot(dx, dy)
                let weight = min(1, (1.8 * zoom) / max(0.0001, distance))
                next[i] = CGPoint(x: c.x + dx * weight, y: c.y + dy * weight)
            }
            result = next
        }
        return result
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let dark = traitCollection.userInterfaceStyle == .dark
        (dark ? UIColor(red: 0.065, green: 0.077, blue: 0.071, alpha: 1)
              : UIColor(red: 0.92, green: 0.93, blue: 0.92, alpha: 1)).setFill()
        ctx.fill(bounds)
        guard pageSize.width > 0 else { return }
        let frame = pageFrame
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 9), blur: 22,
                      color: UIColor.black.withAlphaComponent(dark ? 0.55 : 0.21).cgColor)
        UIColor.white.setFill() // The sheet remains white even in Dark Mode.
        ctx.fill(frame)
        ctx.restoreGState()

        ctx.saveGState()
        // Preserve off-page samples for later erasing/snapping, but paint ink
        // only inside the paper (the shadow was drawn before this clip).
        ctx.clip(to: frame)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        // Interpolation quality applies to sampled images, not these vector paths.
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setStrokeColor(UIColor(red: 0.13, green: 0.17, blue: 0.15, alpha: 1).cgColor)
        ctx.setFillColor(UIColor(red: 0.13, green: 0.17, blue: 0.15, alpha: 1).cgColor)
        ctx.setLineWidth(inkWidth)
        for stroke in page.strokes {
            let rawPoints = stroke.samples.map { sample in
                CGPoint(x: frame.minX + CGFloat(sample.x) * frame.width,
                        y: frame.minY + CGFloat(sample.y) * frame.height)
            }
            let points = stroke.shape == nil && !stroke.wasPrecisionClipped ?
                smoothStroke(rawPoints) : rawPoints
            guard let first = points.first else { continue }
            if points.count == 1 {
                let radius = inkWidth / 2
                ctx.fillEllipse(in: CGRect(x: first.x - radius, y: first.y - radius,
                                           width: radius * 2, height: radius * 2))
            } else if stroke.shape != nil || stroke.wasPrecisionClipped {
                // A precision-cut segment must not curve back inside its
                // analytically clipped circular boundary during rendering.
                ctx.beginPath()
                ctx.move(to: first)
                for point in points.dropFirst() { ctx.addLine(to: point) }
                ctx.strokePath()
            } else {
                // Catmull-Rom to cubic Bézier: smooth continuous tangents without
                // flattening to a bitmap when the user zooms into a stroke.
                ctx.beginPath()
                ctx.move(to: first)
                for i in 0..<(points.count - 1) {
                    let a = points[max(0, i - 1)]
                    let b = points[i]
                    let c = points[i + 1]
                    let d = points[min(points.count - 1, i + 2)]
                    let c1 = CGPoint(x: b.x + (c.x - a.x) / 6,
                                     y: b.y + (c.y - a.y) / 6)
                    let c2 = CGPoint(x: c.x - (d.x - b.x) / 6,
                                     y: c.y - (d.y - b.y) / 6)
                    ctx.addCurve(to: c, control1: c1, control2: c2)
                }
                ctx.strokePath()
            }
        }
        ctx.restoreGState()
    }

    private func normalized(_ point: CGPoint) -> CGPoint {
        let frame = pageFrame
        return CGPoint(x: (point.x - frame.minX) / max(1, frame.width),
                       y: (point.y - frame.minY) / max(1, frame.height))
    }

    private func containsPage(_ point: CGPoint) -> Bool {
        canvasRect.contains(point) && pageFrame.contains(point)
    }

    private func sample(_ touch: UITouch) -> StrokeSample {
        let p = normalized(touch.location(in: self))
        return StrokeSample(x: Double(p.x), y: Double(p.y),
                            time: max(0, touch.timestamp - strokeStart),
                            force: touch.maximumPossibleForce > 0
                                ? Double(min(1, max(0, touch.force / touch.maximumPossibleForce))) : 0,
                            altitude: Double(touch.altitudeAngle),
                            azimuth: Double(touch.azimuthAngle(in: self)))
    }

    private func trackPencilPose(_ touch: UITouch) {
        hoverOverlay.location = touch.location(in: self)
        hoverOverlay.azimuth = touch.azimuthAngle(in: self)
        hoverOverlay.altitude = touch.altitudeAngle
        if #available(iOS 17.5, *) {
            if abs(touch.rollAngle) > 0.001 { observedPencilRoll = true }
        }
    }

    private func nearestShapeAnchor(to position: CGPoint, excludingCurrent: Bool) -> CGPoint? {
        let reach = 14 / max(1, pageFrame.width) // 14 screen points at any zoom.
        let count = max(0, page.strokes.count - (excludingCurrent ? 1 : 0))
        var closest: CGPoint?
        var bestDistance = reach
        for index in 0..<count {
            guard let shape = page.strokes[index].shape else { continue }
            for anchor in shape.anchors() {
                let dx = anchor.x - position.x
                let dy = (anchor.y - position.y) * InkGeometry.pageAspect
                let distance = hypot(dx, dy)
                if distance < bestDistance { closest = anchor; bestDistance = distance }
            }
        }
        return closest
    }

    private func reportSnap(_ anchor: CGPoint?) {
        guard anchor != lastSnapAnchor else { return }
        lastSnapAnchor = anchor
        guard let anchor else { return }
        let frame = pageFrame
        let location = CGPoint(x: frame.minX + anchor.x * frame.width,
                               y: frame.minY + anchor.y * frame.height)
        if #available(iOS 17.5, *) {
            canvasFeedback.alignmentOccurred(at: location)
            canvasFeedback.prepare()
        } else {
            shapeFeedback.impactOccurred()
            shapeFeedback.prepare()
        }
    }

    // Rectangle axes are screen axes. The opposite corner stays fixed while
    // the Pencil can cross either axis, including into the reverse quadrant.
    private func resizedRectangle(_ template: InkShape, to target: CGPoint) -> InkShape {
        var shape = template
        let handle = template.draggedCorner
        guard template.corners.count == 4, (0..<4).contains(handle) else {
            shape.end = target
            return shape
        }
        let opposite = template.corners[(handle + 2) % 4]
        let left = min(opposite.x, target.x), right = max(opposite.x, target.x)
        let top = min(opposite.y, target.y), bottom = max(opposite.y, target.y)
        let corners = [CGPoint(x: left, y: top), CGPoint(x: right, y: top),
                       CGPoint(x: right, y: bottom), CGPoint(x: left, y: bottom)]
        shape.corners = corners
        let targetHandle = (target.x >= opposite.x ? 1 : 0) +
                           (target.y >= opposite.y ? 2 : 0)
        // Clockwise corner indices: top-left 0, top-right 1,
        // bottom-right 2, bottom-left 3.
        shape.draggedCorner = [0, 1, 3, 2][targetHandle]
        shape.start = opposite
        shape.end = corners[shape.draggedCorner]
        return shape
    }

    private func snappedLineEnd(from start: CGPoint, toward target: CGPoint) -> CGPoint {
        let dx = target.x - start.x
        let dy = (target.y - start.y) * InkGeometry.pageAspect
        let length = hypot(dx, dy)
        guard length * pageFrame.width > 18 else {
            angleSnapDirection = nil
            return target
        }
        let angle = atan2(dy, dx)
        let eighthTurn = CGFloat.pi / 4
        let direction = Int((angle / eighthTurn).rounded())
        let snappedAngle = CGFloat(direction) * eighthTurn
        let angularDistance = abs(atan2(sin(angle - snappedAngle), cos(angle - snappedAngle)))
        guard angularDistance < .pi / 30 else {
            angleSnapDirection = nil
            return target
        }
        if angleSnapDirection != direction {
            angleSnapDirection = direction
            let location = CGPoint(x: pageFrame.minX + target.x * pageFrame.width,
                                   y: pageFrame.minY + target.y * pageFrame.height)
            if #available(iOS 17.5, *) {
                canvasFeedback.alignmentOccurred(at: location)
                canvasFeedback.prepare()
            } else {
                shapeFeedback.impactOccurred()
                shapeFeedback.prepare()
            }
        }
        return CGPoint(x: start.x + length * cos(snappedAngle),
                       y: start.y + length * sin(snappedAngle) / InkGeometry.pageAspect)
    }

    private func eraseAt(_ point: CGPoint) {
        page.strokes = page.strokes.flatMap { stroke -> [InkStroke] in
            // A checked filter PROTECTS its tool, regardless of eraser mode.
            if protectFineliner && stroke.tool == .fineliner { return [stroke] }
            switch eraserMode {
            case .stroke:
                return InkGeometry.eraseWholeStrokes([stroke], at: point, radius: eraserRadiusInPage)
            case .precision:
                // Include half the painted line width, so no ink pixels spill
                // into the exact circular eraser footprint at the new edge.
                let paintedRadius = eraserRadiusInPage + inkWidth / (2 * max(1, pageFrame.width))
                return InkGeometry.erasePrecision([stroke], at: point, radius: paintedRadius)
            case .standard:
                return InkGeometry.erase([stroke], at: point, radius: eraserRadiusInPage)
            }
        }
    }

    private func drawPencil(_ touch: UITouch, event: UIEvent?) {
        // Hover gestures pause on contact; UITouch supplies the Pencil pose
        // while writing or erasing, including when the tip leaves the page.
        trackPencilPose(touch)
        let updates = event?.coalescedTouches(for: touch) ?? [touch]
        for update in updates {
            let point = normalized(update.location(in: self))
            if tool == .fineliner {
                if page.strokes.isEmpty { page.strokes.append(InkStroke(samples: [])) }
                if let template = heldShape {
                    let anchor = nearestShapeAnchor(to: point, excludingCurrent: true)
                    reportSnap(anchor)
                    let target = anchor ?? point
                    let delta = CGPoint(x: target.x - holdPoint.x,
                                        y: target.y - holdPoint.y)
                    var shape = template
                    switch template.kind {
                    case .line:
                        let candidate = CGPoint(x: template.end.x + delta.x,
                                                y: template.end.y + delta.y)
                        if anchor != nil { angleSnapDirection = nil }
                        shape.end = anchor ?? snappedLineEnd(from: template.start, toward: candidate)
                    case .curve:
                        shape.end = anchor ?? CGPoint(x: template.end.x + delta.x,
                                                      y: template.end.y + delta.y)
                        shape.middle = CGPoint(x: template.middle.x + (shape.end.x - template.end.x) / 2,
                                               y: template.middle.y + (shape.end.y - template.end.y) / 2)
                    case .rectangle:
                        let corner = anchor ?? CGPoint(x: template.end.x + delta.x,
                                                       y: template.end.y + delta.y)
                        shape = resizedRectangle(template, to: corner)
                    case .circle:
                        let aspect = InkGeometry.pageAspect
                        let startRadius = hypot(template.end.x - template.start.x,
                            (template.end.y - template.start.y) * aspect)
                        let now = hypot(target.x - template.start.x,
                                        (target.y - template.start.y) * aspect)
                        let held = hypot(holdPoint.x - template.start.x,
                                         (holdPoint.y - template.start.y) * aspect)
                        let radius = max(0.002, anchor == nil ? startRadius + now - held : now)
                        shape.end = CGPoint(x: template.start.x + radius, y: template.start.y)
                    case .polyline:
                        if !shape.vertices.isEmpty {
                            let last = shape.vertices.count - 1
                            shape.vertices[last] = anchor ?? CGPoint(x: template.vertices[last].x + delta.x,
                                                                      y: template.vertices[last].y + delta.y)
                            shape.end = shape.vertices[last]
                        }
                    }
                    page.strokes[page.strokes.count - 1].setShape(shape)
                    continue
                }
                var next = sample(update)
                if page.strokes[page.strokes.count - 1].samples.isEmpty,
                   let anchor = strokeStartSnap {
                    next.x = Double(anchor.x)
                    next.y = Double(anchor.y)
                    strokeStartSnap = nil
                }
                if let last = page.strokes[page.strokes.count - 1].samples.last {
                    let dx = next.x - last.x, dy = next.y - last.y
                    let movement = hypot(dx * Double(pageSize.width), dy * Double(pageSize.height))
                    // Adaptive low-pass: damp slow hand tremor, follow fast
                    // intentional strokes without a long delayed tail.
                    let follow = min(0.85, max(0.28, movement / (movement + 1.4)))
                    next.x = last.x + dx * follow
                    next.y = last.y + dy * follow
                    if hypot(last.x - next.x, last.y - next.y) < 0.00012 { continue }
                }
                page.strokes[page.strokes.count - 1].samples.append(next)
                scheduleShapeHold(at: update.location(in: self))
            } else {
                // Page-width units yield a physically round eraser at every zoom.
                if let last = lastEraserPoint {
                    let distance = hypot(point.x - last.x, (point.y - last.y) * InkGeometry.pageAspect)
                    let count = min(240, max(1, Int(ceil(distance / (eraserRadiusInPage / 2)))))
                    for step in 1...count {
                        let t = CGFloat(step) / CGFloat(count)
                        eraseAt(CGPoint(x: last.x + (point.x - last.x) * t,
                                       y: last.y + (point.y - last.y) * t))
                    }
                } else {
                    eraseAt(point)
                }
                lastEraserPoint = point
                previewOverlay.location = update.location(in: self)
            }
        }
        setNeedsDisplay()
        updateHoverCursor() // The topmost Pencil shadow follows contact, too.
    }

    private func scheduleShapeHold(at point: CGPoint) {
        holdTimer?.invalidate()
        guard heldShape == nil else { return }
        holdPoint = normalized(point)
        holdTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in
            guard let self, self.activePencil != nil, self.tool == .fineliner,
                  let index = self.page.strokes.indices.last,
                  let shape = ShapeRecognition.recognize(self.page.strokes[index].samples,
                                                        pageWidth: self.pageFrame.width) else { return }
            self.heldShape = shape
            self.page.strokes[index].setShape(shape)
            self.setNeedsDisplay()
            let location = self.hoverOverlay.location
            if #available(iOS 17.5, *) {
                self.canvasFeedback.pathCompleted(at: location)
            } else {
                self.shapeFeedback.impactOccurred()
            }
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        stopSpring()
        for touch in touches {
            if touch.type == .pencil {
                guard activePencil == nil, scrubOriginal == nil,
                      containsPage(touch.location(in: self)) else { continue }
                holdTimer?.invalidate()
                pendingHistoryBefore = page.strokes
                heldShape = nil
                lastSnapAnchor = nil
                strokeStartSnap = tool == .fineliner
                    ? nearestShapeAnchor(to: normalized(touch.location(in: self)),
                                         excludingCurrent: false) : nil
                // Joining a new stroke at an old endpoint is silent; only
                // dragging an endpoint INTO an anchor gives snap feedback.
                activePencil = touch
                updateHistoryButtons()
                strokeStart = touch.timestamp
                lastEraserPoint = nil
                if tool == .fineliner {
                    page.strokes.append(InkStroke(samples: []))
                    if #available(iOS 17.5, *) { canvasFeedback.prepare() }
                    else { shapeFeedback.prepare() }
                }
                previewOverlay.location = touch.location(in: self)
                updateHoverCursor()
                drawPencil(touch, event: event)
            } else if touch.type == .direct {
                if fingers.isEmpty { gesturePan = pan; gestureZoom = zoom }
                fingers[touch] = touch.location(in: self)
            }
        }
        resetPinchReference()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches where touch === activePencil { drawPencil(touch, event: event) }
        let oldFingers = fingers
        for touch in touches where fingers[touch] != nil { fingers[touch] = touch.location(in: self) }
        let positions = Array(fingers.values)
        if positions.count >= 2 {
            let center = CGPoint(x: (positions[0].x + positions[1].x) / 2,
                                 y: (positions[0].y + positions[1].y) / 2)
            let distance = hypot(positions[0].x - positions[1].x, positions[0].y - positions[1].y)
            if let previous = lastPinchCenter, let previousDistance = lastPinchDistance,
               previousDistance > 1 {
                gestureZoom = min(maximumZoom, max(0.5, gestureZoom * distance / previousDistance))
                let displayedZoom = rubberBandZoom(gestureZoom)
                let previousPageX = (previous.x - canvasRect.midX - gesturePan.x) / zoom
                let previousPageY = (previous.y - canvasRect.midY - gesturePan.y) / zoom
                gesturePan = CGPoint(x: center.x - canvasRect.midX - previousPageX * displayedZoom,
                                     y: center.y - canvasRect.midY - previousPageY * displayedZoom)
                zoom = displayedZoom
                pan = rubberBand(gesturePan)
                setNeedsDisplay()
                updateHoverCursor()
            }
            lastPinchCenter = center
            lastPinchDistance = distance
        } else if positions.count == 1, let touch = fingers.keys.first,
                  let before = oldFingers[touch], let after = fingers[touch] {
            gesturePan.x += after.x - before.x
            gesturePan.y += after.y - before.y
            pan = rubberBand(gesturePan)
            setNeedsDisplay()
            updateHoverCursor()
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        finishTouches(touches, event: event, cancelled: false)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        finishTouches(touches, event: event, cancelled: true)
    }

    private func finishTouches(_ touches: Set<UITouch>, event: UIEvent?, cancelled: Bool) {
        let releasedFinger = touches.contains { fingers[$0] != nil }
        let releasedPencil = touches.contains { $0 === activePencil }
        for touch in touches {
            if touch === activePencil {
                holdTimer?.invalidate()
                if !cancelled { drawPencil(touch, event: event) }
                heldShape = nil
                strokeStartSnap = nil
                lastSnapAnchor = nil
                angleSnapDirection = nil
                if tool == .fineliner, page.strokes.last?.samples.isEmpty == true { page.strokes.removeLast() }
                if cancelled, let before = pendingHistoryBefore {
                    page.strokes = before
                    pendingHistoryBefore = nil
                    setNeedsDisplay()
                } else {
                    recordCompletedGesture()
                }
                activePencil = nil
                updateHistoryButtons()
                lastEraserPoint = nil
                // Hover recognition may pause during contact. Show a provisional
                // cursor immediately after lift, then expire it if hover does not resume.
                if hasSeenPencilHover {
                    hoverActive = true
                    hoverOverlay.location = touch.location(in: self)
                    hoverExpiry?.invalidate()
                    hoverExpiry = Timer.scheduledTimer(withTimeInterval: 0.55, repeats: false) { [weak self] _ in
                        self?.hoverActive = false
                        self?.updateHoverCursor()
                    }
                }
                updateHoverCursor() // Never fade the shadow between touch and hover.
                if let queued = queuedTool {
                    queuedTool = nil
                    select(queued.tool, pencilGesture: queued.pencil)
                } else if tool == .eraser && autoDeselectEraser && !cancelled {
                    select(lastNonEraserTool)
                }
            }
            fingers.removeValue(forKey: touch)
        }
        resetPinchReference()
        if (releasedFinger || releasedPencil) && fingers.isEmpty {
            gesturePan = pan
            gestureZoom = zoom
            startSpring()
        }
    }

    private func resetPinchReference() {
        lastPinchCenter = nil
        lastPinchDistance = nil
        if fingers.count >= 2 {
            let positions = Array(fingers.values)
            lastPinchCenter = CGPoint(x: (positions[0].x + positions[1].x) / 2,
                                      y: (positions[0].y + positions[1].y) / 2)
            lastPinchDistance = hypot(positions[0].x - positions[1].x,
                                      positions[0].y - positions[1].y)
        }
    }

    private func panLimit(_ dimension: CGFloat, viewport: CGFloat) -> CGFloat {
        guard pageSize.width * zoom > canvasRect.width ||
              pageSize.height * zoom > canvasRect.height else { return 0 }
        // As soon as ANY edge is no longer fully visible, EACH edge may reach
        // the center of the viewport, independently of zoom or aspect ratio.
        // The other edge stays at or past the center: the sheet cannot disappear.
        return dimension * zoom / 2
    }

    private func constrained(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(panLimit(pageSize.width, viewport: canvasRect.width),
                       max(-panLimit(pageSize.width, viewport: canvasRect.width), point.x)),
                y: min(panLimit(pageSize.height, viewport: canvasRect.height),
                       max(-panLimit(pageSize.height, viewport: canvasRect.height), point.y)))
    }

    private func rubberBandZoom(_ requested: CGFloat) -> CGFloat {
        guard requested < 1 else { return min(maximumZoom, requested) }
        // Same diminishing resistance as dragging past a page boundary: the
        // whole sheet can compress a little, but cannot be zoomed out freely.
        let excess = 1 - requested
        let resistance: CGFloat = 0.18
        return 1 - resistance * excess / (resistance + excess)
    }

    private func rubberBand(_ point: CGPoint) -> CGPoint {
        func softened(_ value: CGFloat, limit: CGFloat) -> CGFloat {
            guard abs(value) > limit else { return value }
            let excess = abs(value) - limit
            let resistance: CGFloat = 110
            return (value < 0 ? -1 : 1) * (limit + resistance * excess / (resistance + excess))
        }
        return CGPoint(x: softened(point.x, limit: panLimit(pageSize.width, viewport: canvasRect.width)),
                       y: softened(point.y, limit: panLimit(pageSize.height, viewport: canvasRect.height)))
    }

    private func startSpring() {
        let targetZoom = min(maximumZoom, max(1, zoom))
        let target = constrained(pan)
        guard abs(targetZoom - zoom) > 0.0003 ||
              hypot(target.x - pan.x, target.y - pan.y) > 0.25 else {
            zoom = targetZoom
            pan = target
            setNeedsDisplay()
            return
        }
        stopSpring()
        spring = CADisplayLink(target: self, selector: #selector(springStep))
        spring?.add(to: .main, forMode: .common)
    }

    private func stopSpring() { spring?.invalidate(); spring = nil }

    @objc private func springStep() {
        let targetZoom = min(maximumZoom, max(1, zoom))
        zoom += (targetZoom - zoom) * 0.23
        let target = constrained(pan)
        pan.x += (target.x - pan.x) * 0.23
        pan.y += (target.y - pan.y) * 0.23
        if abs(targetZoom - zoom) < 0.0003 &&
           hypot(target.x - pan.x, target.y - pan.y) < 0.25 {
            zoom = targetZoom
            pan = target
            stopSpring()
        }
        setNeedsDisplay()
        updateHoverCursor()
    }

    @objc private func handleHover(_ recognizer: UIHoverGestureRecognizer) {
        hoverExpiry?.invalidate()
        switch recognizer.state {
        case .began, .changed:
            // Altitude is 0 for a mouse/trackpad; only show the Pencil preview.
            guard recognizer.altitudeAngle > 0 else { return }
            hasSeenPencilHover = true
            hoverActive = true
            hoverOverlay.location = recognizer.location(in: self)
            hoverOverlay.azimuth = recognizer.azimuthAngle(in: self)
            hoverOverlay.altitude = recognizer.altitudeAngle
            if #available(iOS 17.5, *) {
                if abs(recognizer.rollAngle) > 0.001 { observedPencilRoll = true }
            }
            updateHoverCursor()
        case .ended, .cancelled, .failed:
            hoverActive = false
            updateHoverCursor()
        default: break
        }
    }

    private func updateHoverCursor() {
        let position = hoverOverlay.location
        let previewPosition = activePencil != nil && tool == .eraser
            ? previewOverlay.location : position
        let overControls = barContainer.frame.contains(position) ||
            floatingBar.frame.contains(position) || historyBar.frame.contains(position) ||
            (openPopover != nil && popover.frame.contains(position))
        let suppressPreview = draggingFloating || pencilOnAccessory || overControls ||
            (shadowContact && activePencil == nil)
        let showPreview = !suppressPreview && containsPage(previewPosition) &&
            (activePencil != nil && tool == .eraser || hoverActive && activePencil == nil)
        if showPreview {
            previewOverlay.location = previewPosition
            previewOverlay.paper = pageFrame.intersection(canvasRect)
            previewOverlay.tool = tool
            previewOverlay.inkDiameter = inkWidth
            previewOverlay.eraserDiameter = 2 * eraserRadius
            previewOverlay.isTouching = activePencil != nil && tool == .eraser
            previewOverlay.setNeedsDisplay()
        }
        // Keep the last drawn preview in place while fading OUT. Clearing the
        // drawing first would make the alpha animation visually instantaneous.
        if suppressPreview && !showPreview {
            previewOverlay.layer.removeAllAnimations()
            previewOverlay.alpha = 0
            previewTargetVisible = false
        } else if previewTargetVisible != showPreview {
            previewTargetVisible = showPreview
            UIView.animate(withDuration: showPreview ? 0.28 : 0.40,
                           delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.previewOverlay.alpha = showPreview ? 1 : 0
            }
        }

        let toolbarPoint = lowerBar.convert(position, from: self)
        let penHovered = hoverActive && activePencil == nil && penButton.frame.contains(toolbarPoint)
        let eraserHovered = hoverActive && activePencil == nil && eraserButton.frame.contains(toolbarPoint)
        let enteringTool = penHovered && !penButton.isPencilHovered ||
                           eraserHovered && !eraserButton.isPencilHovered
        penButton.isPencilHovered = penHovered
        eraserButton.isPencilHovered = eraserHovered
        let historyPoint = historyBar.convert(position, from: self)
        undoButton.isPencilHovered = activePencil == nil && hoverActive && !shadowContact &&
            undoButton.frame.contains(historyPoint)
        redoButton.isPencilHovered = activePencil == nil && hoverActive && !shadowContact &&
            redoButton.frame.contains(historyPoint)
        let accessoryPoint = floatingBar.convert(position, from: self)
        modeButton.isPencilHovered = hoverActive && !shadowContact &&
            !modeButton.isHidden && modeButton.frame.contains(accessoryPoint)
        controlsButton.isPencilHovered = hoverActive && !shadowContact &&
            !controlsButton.isHidden && controlsButton.frame.contains(accessoryPoint)
        for button in sizeButtons {
            button.isPencilHovered = hoverActive && !shadowContact &&
                !button.isHidden && button.frame.contains(accessoryPoint)
        }
        for choice in modeChoices {
            let choicePoint = choice.convert(position, from: self)
            choice.isPencilHovered = openPopover == .modes && hoverActive && !shadowContact &&
                choice.bounds.contains(choicePoint)
        }
        if enteringTool, #available(iOS 17.5, *) { canvasFeedback.prepare() }

        // A zero roll is valid on Pro and also reported by other Pencils; a
        // nonzero value is our evidence of roll-capable hardware.
        let showShadow = observedPencilRoll && (hoverActive || activePencil != nil || shadowContact)
        if showShadow {
            hoverOverlay.showShadow = true
            hoverOverlay.setNeedsDisplay()
        }
        if shadowTargetVisible != showShadow {
            shadowTargetVisible = showShadow
            UIView.animate(withDuration: showShadow ? 0.32 : 0.46,
                           delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.hoverOverlay.alpha = showShadow ? 1 : 0
            } completion: { finished in
                if finished && !showShadow && !self.shadowTargetVisible {
                    self.hoverOverlay.showShadow = false
                    self.hoverOverlay.setNeedsDisplay()
                }
            }
        }
    }
}

extension NotebookView: UIPencilInteractionDelegate {
    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction,
                           didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        // Respect the system setting: only the contextual palette action is
        // ours. A discrete squeeze arrives at .ended without a .began phase.
        guard UIPencilInteraction.preferredSqueezeAction == .showContextualPalette,
              squeeze.phase == .ended else { return }
        let position = squeeze.hoverPose?.location ??
            (hoverActive ? hoverOverlay.location : CGPoint(x: bounds.midX, y: bounds.midY))
        let x = min(max(76, position.x), bounds.width - 76)
        let y = min(max(76, position.y), bounds.height - 76)
        squeezeRing.frame = CGRect(x: x - 74, y: y - 74, width: 148, height: 148)
        squeezeRing.isHidden = false
        squeezeTimer?.invalidate()
        squeezeTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: false) { [weak self] _ in
            self?.squeezeRing.isHidden = true
        }
    }
    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction,
                           didReceiveTap tap: UIPencilInteraction.Tap) {
        togglePencilTool()
    }

    // Keep double tap working on iPadOS 17.0–17.4 without calling a deprecated
    // API on newer versions. UIKit uses the new callback when available.
    @available(iOS, introduced: 12.1, deprecated: 17.5)
    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
        if #available(iOS 17.5, *) { return }
        togglePencilTool()
    }
}

// Pencil hover and ordinary finger/Pencil presses use the SAME feedback.
// This button never changes the drawing tool or intercepts dock gestures.
private final class HistoryButton: UIButton {
    var wasPressedByPencil = false
    var showsUnavailable = false { didSet {
        if showsUnavailable != oldValue { updateAppearance() }
    } }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        wasPressedByPencil = touches.contains { $0.type == .pencil }
        super.touchesBegan(touches, with: event)
    }

    var isPencilHovered = false { didSet {
        if isPencilHovered != oldValue { updateAppearance() }
    } }

    override var isHighlighted: Bool { didSet {
        if isHighlighted != oldValue { updateAppearance() }
    } }

    override var isEnabled: Bool { didSet {
        if isEnabled != oldValue { updateAppearance() }
    } }

    func updateAppearance() {
        let color: UIColor = isHighlighted ? AppTheme.pressed :
            isPencilHovered && isEnabled ? AppTheme.hover : .clear
        // A disabled icon is NEUTRAL GRAY, without a green fill or glow.
        // While drawing, showsUnavailable is frozen by updateHistoryButtons().
        tintColor = showsUnavailable ? AppTheme.unavailableInk : AppTheme.ink
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.backgroundColor = color
            self.transform = self.isHighlighted
                ? CGAffineTransform(scaleX: 0.94, y: 0.94) : .identity
        }
        layer.cornerRadius = 11
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 11).cgPath
    }
}

// The translucent gray frame is a SIBLING behind the selection tile. A
// selected button therefore remains white on hover; gray appears around it.
private final class ToolButton: UIButton {
    weak var hoverFrame: UIView?
    var onPressedChange: (() -> Void)?
    var wasPressedByPencil = false
    var isSelectedTool = false { didSet {
        if isSelectedTool != oldValue { updateAppearance() }
    } }
    var isPencilHovered = false { didSet {
        if isPencilHovered != oldValue { updateAppearance() }
    } }

    override var isHighlighted: Bool { didSet {
        if isHighlighted != oldValue { updateAppearance() }
    } }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        wasPressedByPencil = touches.contains { $0.type == .pencil }
        super.touchesBegan(touches, with: event)
    }

    private func updateAppearance() {
        let pressed = isHighlighted
        let visible = pressed || isPencilHovered
        let scale = pressed ? CGAffineTransform(scaleX: 0.94, y: 0.94) : .identity
        UIView.animate(withDuration: 0.22, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.transform = scale
            self.hoverFrame?.transform = scale
            self.hoverFrame?.alpha = visible ? 1 : 0
        }
        onPressedChange?()
    }
}

// One vector preview for both tools; radius/ink width come from the SAME
// constants as rendering and erasing, then scale with the page, not the screen.
private final class ToolPreviewOverlay: UIView {
    var location: CGPoint = .zero
    var paper: CGRect = .zero
    var tool: DrawingTool = .fineliner
    var inkDiameter: CGFloat = 1.8
    var eraserDiameter: CGFloat = 20
    var isTouching = false

    override func draw(_ rect: CGRect) {
        guard !paper.isNull, paper.contains(location),
              let ctx = UIGraphicsGetCurrentContext() else { return }
        ctx.saveGState()
        ctx.clip(to: paper)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        switch tool {
        case .fineliner:
            let radius = inkDiameter / 2
            ctx.setFillColor(UIColor(red: 0.13, green: 0.17, blue: 0.15, alpha: 0.9).cgColor)
            ctx.fillEllipse(in: CGRect(x: location.x - radius, y: location.y - radius,
                                       width: inkDiameter, height: inkDiameter))
        case .eraser:
            let radius = eraserDiameter / 2
            let circle = CGRect(x: location.x - radius, y: location.y - radius,
                                width: eraserDiameter, height: eraserDiameter)
            if isTouching {
                ctx.setFillColor(UIColor(white: 0.42, alpha: 0.18).cgColor)
                ctx.fillEllipse(in: circle)
            }
            ctx.setStrokeColor(UIColor(white: 0.38, alpha: 0.80).cgColor)
            ctx.setLineWidth(max(1.1, min(2.3, 1.2 * eraserDiameter / 24)))
            ctx.strokeEllipse(in: circle)
        }
        ctx.restoreGState()
    }
}

// A separate, pass-through overlay keeps the projected shadow above every toolbar.
private final class PencilHoverOverlay: UIView {
    var location: CGPoint = .zero
    var azimuth: CGFloat = 0
    var altitude: CGFloat = .pi / 2
    var showShadow = false

    override func draw(_ rect: CGRect) {
        guard showShadow, let ctx = UIGraphicsGetCurrentContext() else { return }
        drawShadow(in: ctx)
    }

    private func drawShadow(in ctx: CGContext) {
        // 2.25× the previous silhouette. Upright => short visible shaft;
        // shallow shading => a long projected shaft and correspondingly long fade.
        let direction = CGVector(dx: cos(azimuth), dy: sin(azimuth))
        let normal = CGVector(dx: -direction.dy, dy: direction.dx)
        let tilt = pow(max(0, min(1, 1 - altitude / (.pi / 2))), 1.5)
        let scale: CGFloat = 2.25
        // At full sideways tilt the shaft and its fade are 1.5× longer.
        let length = (76 + 92 * tilt) * scale * (1 + 0.5 * tilt)
        // A fixed shaft thickness at EVERY altitude and roll angle.
        let halfWidth: CGFloat = 23
        // Upright => compact triangle; maximum sideways tilt retains V1's
        // 91-point triangle. Only its LENGTH follows the pencil's attitude.
        let shoulderX: CGFloat = 46 + 45 * tilt
        let tipX: CGFloat = 9
        let tipHalfWidth: CGFloat = 6 // Keep the approved rounded nib.
        // Each shoulder uses a *quadratic fillet* controlled by the actual
        // triangle/shaft intersection. Its tangents follow the sloping side
        // and then the horizontal shaft, with no overshoot or flattened tip.
        let cut = min(10, (shoulderX - tipX) * 0.23)
        let tipSlope = (halfWidth - tipHalfWidth) / (shoulderX - tipX)
        let shoulderSide = halfWidth - tipSlope * cut
        func p(_ forward: CGFloat, _ side: CGFloat) -> CGPoint {
            CGPoint(x: location.x + direction.dx * forward + normal.dx * side,
                    y: location.y + direction.dy * forward + normal.dy * side)
        }
        let path = UIBezierPath()
        // Straight triangular flanks until the short shoulder fillet.
        path.move(to: p(tipX, -tipHalfWidth))
        path.addLine(to: p(shoulderX - cut, -shoulderSide))
        path.addQuadCurve(to: p(shoulderX + cut, -halfWidth),
                          controlPoint: p(shoulderX, -halfWidth))
        path.addLine(to: p(length - halfWidth * 0.7, -halfWidth))
        path.addQuadCurve(to: p(length, -halfWidth * 0.3),
                          controlPoint: p(length, -halfWidth))
        path.addLine(to: p(length, halfWidth * 0.3))
        path.addQuadCurve(to: p(length - halfWidth * 0.7, halfWidth),
                          controlPoint: p(length, halfWidth))
        path.addLine(to: p(shoulderX + cut, halfWidth))
        path.addQuadCurve(to: p(shoulderX - cut, shoulderSide),
                          controlPoint: p(shoulderX, halfWidth))
        path.addLine(to: p(tipX, tipHalfWidth))
        path.addQuadCurve(to: p(tipX, -tipHalfWidth), controlPoint: p(-5, 0))
        path.close()
        ctx.saveGState()
        ctx.addPath(path.cgPath)
        ctx.clip()
        // 84% transparent at the tip (was 70%); the far end fades to zero.
        // At a vertical angle the body vanishes quickly; when shading the
        // gradient covers almost the entire, much longer body.
        let fadeEnd = length * (0.65 + 0.35 * tilt) // The longer tip stays visible upright.
        let colors = [UIColor.black.withAlphaComponent(0.16).cgColor,
                      UIColor.black.withAlphaComponent(0.12).cgColor,
                      UIColor.black.withAlphaComponent(0).cgColor] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                     colors: colors, locations: [0, 0.24, 1]) {
            ctx.drawLinearGradient(gradient, start: p(0, 0), end: p(fadeEnd, 0), options: [])
        }
        ctx.restoreGState()
    }
}
