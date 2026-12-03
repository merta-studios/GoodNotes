#!/usr/bin/env python3
"""V157 edit round — P6 in-overlay bubble, P1 faster returns + cold-start anchor,
P2 green-strip return lines, P7 drawShape dual lines + closed loop, crayon gate."""
from pathlib import Path
import sys

SRC = Path("/home/user/GoodNotes/GoodNotesBetaV156.swiftpm/Sources")
errors = []

def rd(name):
    return (SRC / name).read_text()

def wr(name, text):
    (SRC / name).write_text(text)

def rep(text, old, new, count=1, label=""):
    n = text.count(old)
    if n != count:
        errors.append(f"rep[{label}]: expected {count}, found {n} for: {old[:90]!r}")
        return text
    return text.replace(old, new)

# ============================================================ PencilGrain.swift
g = rd("PencilGrain.swift")
g = rep(g,
"""    /// V155: visibility gate — while merely resting on the paper the wax stays
    /// faint; the full pigmentation opens only under a real press ("erst beim
    /// Aufdrücken"). At the hover-preview force (0.55 → strength >= 0.45) this
    /// is exactly 1.0, so preview and pressed output stay identical.
    static func pressureVisibilityGate(_ strength: CGFloat) -> CGFloat {
        let g = max(0, min(1, (strength - 0.10) / 0.35))
        return g * g * (3 - 2 * g)
    }""",
"""    /// V155: visibility gate — while merely resting on the paper the wax stays
    /// faint; the full pigmentation opens only under a real press ("erst beim
    /// Aufdrücken"). V157: the opening point moves UP (0.10 -> 0.22 start,
    /// 0.45 -> 0.62 full) because a normal drawing stroke still looked too
    /// strong; only a real press now reaches full pigment. Preview and pressed
    /// output stay identical because every surface shares this one gate.
    static func pressureVisibilityGate(_ strength: CGFloat) -> CGFloat {
        let g = max(0, min(1, (strength - 0.22) / 0.40))
        return g * g * (3 - 2 * g)
    }""", 1, "grain-gate")
wr("PencilGrain.swift", g)

# ============================================================ ZoomViewFeature.swift
z = rd("ZoomViewFeature.swift")

# (1) properties for the strip return lines
z = rep(z,
"""    // Auto-advance left-35% blue preview box
    private var previewWidthFraction: CGFloat = 0.35
    private let lowerReturnLines = CAShapeLayer()""",
"""    // Auto-advance left-35% blue preview box
    private var previewWidthFraction: CGFloat = 0.35
    private let lowerReturnLines = CAShapeLayer()
    // V157 (P2): the two return lines marked SOLID inside the green
    // auto-advance strip (the box that was blue before V106) — the user
    // explicitly wants them "bei der mit der man weiter schreibt".
    private let autoAdvanceReturnLines = CAShapeLayer()
    private var autoAdvanceReturnDocRect: CGRect = .zero
    private var autoAdvanceReturnLeftX: CGFloat = 0
    private var autoAdvanceReturnRightX: CGFloat = 0""", 1, "zoom-props")

# (2) configure the layer next to lowerReturnLines
z = rep(z,
"""        zoomArea.addSubview(liveOverlay)
        lowerReturnLines.strokeColor = UIColor(red: 0.08, green: 0.44, blue: 0.24, alpha: 0.92).cgColor
        lowerReturnLines.lineWidth = 2.5
        lowerReturnLines.fillColor = UIColor.clear.cgColor
        zoomArea.layer.addSublayer(lowerReturnLines)""",
"""        zoomArea.addSubview(liveOverlay)
        lowerReturnLines.strokeColor = UIColor(red: 0.08, green: 0.44, blue: 0.24, alpha: 0.92).cgColor
        lowerReturnLines.lineWidth = 2.5
        lowerReturnLines.fillColor = UIColor.clear.cgColor
        zoomArea.layer.addSublayer(lowerReturnLines)
        // V157 (P2): solid dark-green marks inside the green auto-advance strip.
        autoAdvanceReturnLines.strokeColor = UIColor(red: 0.08, green: 0.44, blue: 0.24, alpha: 0.92).cgColor
        autoAdvanceReturnLines.lineWidth = 2.5
        autoAdvanceReturnLines.fillColor = UIColor.clear.cgColor
        bluePreviewContainer.layer.addSublayer(autoAdvanceReturnLines)""", 1, "zoom-config")

# (3) new API + refresh hooked into layoutBluePreview
z = rep(z,
"""    private func layoutBluePreview() {
        let w = zoomArea.bounds.width
        let h = zoomArea.bounds.height
        let pw = floor(w * previewWidthFraction)
        bluePreviewContainer.frame = CGRect(x: 0, y: 0, width: pw, height: h)
        bluePreviewImageView.frame = bluePreviewContainer.bounds
        blueTintOverlay.frame = bluePreviewContainer.bounds
        bluePreviewCloseButton.isHidden = pw < 38
        bluePreviewCloseButton.setRestingFrame(CGRect(x: max(4, pw - 30), y: 6, width: 24, height: 24))
    }""",
"""    private func layoutBluePreview() {
        let w = zoomArea.bounds.width
        let h = zoomArea.bounds.height
        let pw = floor(w * previewWidthFraction)
        bluePreviewContainer.frame = CGRect(x: 0, y: 0, width: pw, height: h)
        bluePreviewImageView.frame = bluePreviewContainer.bounds
        blueTintOverlay.frame = bluePreviewContainer.bounds
        bluePreviewCloseButton.isHidden = pw < 38
        bluePreviewCloseButton.setRestingFrame(CGRect(x: max(4, pw - 30), y: 6, width: 24, height: 24))
        refreshAutoAdvanceReturnLines()
    }

    /// V157 (P2): marks the two return lines SOLID inside the green
    /// auto-advance strip — exactly where writing continues. The document-X
    /// positions are mapped through the strip's preview document rect.
    func updateAutoAdvanceReturnLines(docRect: CGRect, leftX: CGFloat, rightX: CGFloat) {
        autoAdvanceReturnDocRect = docRect
        autoAdvanceReturnLeftX = leftX
        autoAdvanceReturnRightX = rightX
        refreshAutoAdvanceReturnLines()
    }

    private func refreshAutoAdvanceReturnLines() {
        guard isBluePreviewVisible, !bluePreviewContainer.isHidden,
              autoAdvanceReturnDocRect.width > 0.0001 else {
            autoAdvanceReturnLines.path = nil
            return
        }
        let w = bluePreviewContainer.bounds.width
        let h = bluePreviewContainer.bounds.height
        guard w > 1, h > 1 else {
            autoAdvanceReturnLines.path = nil
            return
        }
        let path = UIBezierPath()
        for x in [autoAdvanceReturnLeftX, autoAdvanceReturnRightX] {
            let px = (x - autoAdvanceReturnDocRect.minX) / autoAdvanceReturnDocRect.width * w
            guard px >= 0, px <= w else { continue }
            path.move(to: CGPoint(x: px, y: 0))
            path.addLine(to: CGPoint(x: px, y: h))
        }
        autoAdvanceReturnLines.frame = bluePreviewContainer.bounds
        autoAdvanceReturnLines.path = path.cgPath
    }""", 1, "zoom-api")

# (4) clear the marks when the strip hides
z = rep(z,
"""        if !visible {
            guard wasVisible || !bluePreviewContainer.isHidden else {
                bluePreviewImageView.image = nil
                return
            }""",
"""        if !visible {
            autoAdvanceReturnLines.path = nil
            guard wasVisible || !bluePreviewContainer.isHidden else {
                bluePreviewImageView.image = nil
                return
            }""", 1, "zoom-clear")

# (5) remove the rejected dashed mark inside the overview green box
z = rep(z,
"""        func boxMarkPath(at screenX: CGFloat) -> CGPath? {
            guard greenBox.height >= 10 else { return nil }
            guard screenX >= greenBox.minX + 1.5,
                  screenX <= greenBox.maxX - 1.5 else { return nil }
            let path = UIBezierPath()
            path.move(to: CGPoint(x: screenX, y: greenBox.minY + 3))
            path.addLine(to: CGPoint(x: screenX, y: greenBox.maxY - 3))
            return path.cgPath
        }
        boxMarginLineLayer.path = boxMarkPath(at: marginX)
        boxRightMarginLineLayer.path = boxMarkPath(at: resolvedRight)""",
"""        // V157 (P2): the user explicitly rejected ANY line inside the
        // overview's green box ("Nein, da wollte ich keine!" — the V152/V155
        // dashed mark, also "sie soll nicht in der Box gestrichelt sein").
        // The return lines are now marked SOLID inside the green
        // auto-advance strip of the Zoom panel instead (see
        // `updateAutoAdvanceReturnLines`). The solid overview lines still
        // stop at the box border so they never show through the fill.
        boxMarginLineLayer.path = nil
        boxRightMarginLineLayer.path = nil""", 1, "zoom-dashed-removal")
wr("ZoomViewFeature.swift", z)

# ============================================================ TemplateSettingsWindows.swift
s = rd("TemplateSettingsWindows.swift")
# remove the now-unused bubble wrapper class (marker slice, keep the next doc comment)
start_marker = "// MARK: - V154 (P6): Arrow-bubble hosting for the template settings windows"
end_marker = "/// Renders a close-up slice of the selected template so single dots/squares grow"
i = s.find(start_marker)
j = s.find(end_marker)
if i < 0 or j < 0 or j <= i:
    errors.append(f"settings class slice: start={i} end={j}")
else:
    s = s[:i] + s[j:]
wr("TemplateSettingsWindows.swift", s)

# ============================================================ MoreTemplatesOverlayView.swift
o = rd("MoreTemplatesOverlayView.swift")

# (1) replace the whole V154-V156 host/fallback block with the in-overlay bubble
start_marker = "    // MARK: - V116 (#8): Nested Größe / Ausrichtung / Dicke windows"
end_marker = "    @objc private func openSizeWindow() {"
i = o.find(start_marker)
j = o.find(end_marker)
if i < 0 or j < 0 or j <= i:
    errors.append(f"overlay block slice: start={i} end={j}")
else:
    new_block = """    // MARK: - V116 (#8): Nested Größe / Ausrichtung / Dicke windows

    private var activeSettingsWindow: TemplateSettingsWindow?

    /// V157 (P6): the settings bubble is now the overlay's OWN arrow bubble —
    /// a sibling of the centered card, not the app's shared pen bubble. The
    /// V154-V156 chain (hosted attach into NotebookView's `penBubble`,
    /// sync/async attach verification, card fallback) kept failing silently
    /// inside the overlay's modal-exclusive environment: the panel attached
    /// but never became visible, so the user saw "gar nichts passiert".
    /// A bubble inside the overlay cannot be swallowed by outside hit
    /// routing, cannot be covered by the overlay and cannot depend on any
    /// pen-panel state — it simply appears above or below the tapped row.
    private var settingsBubble: AccessoryBubble?
    private var settingsBubbleOpenedAt: CFTimeInterval = 0

    /// V157 (P6): arrow speech bubble above/below the tapped option row, on
    /// the same proven `AccessoryBubble` chrome as the app's other bubbles.
    /// The content is the transparent `hosted: true` settings window (title
    /// + tiles) — no second chrome, no dimmed card.
    private func presentSettingsWindow(from source: UIView,
                                       makeWindow: @escaping (Bool) -> TemplateSettingsWindow) {
        dismissSettingsWindow(animated: false)
        guard bounds.width > 40, bounds.height > 40 else { return }
        let window = makeWindow(true)
        activeSettingsWindow = window

        let bubble = AccessoryBubble(frame: .zero)
        bubble.clipsContentToBody = true
        bubble.isHidden = false
        bubble.isUserInteractionEnabled = true
        bubble.alpha = 0
        bubble.contentView.contentInsetAdjustmentBehavior = .never
        bubble.contentView.contentOffset = .zero
        bubble.contentView.addSubview(window)

        let contentSize = window.bounds.size
        let width = min(contentSize.width + 8, bounds.width - 24)
        let pointerReserve: CGFloat = 12
        let bottomBreath: CGFloat = 4
        let desiredHeight = contentSize.height + pointerReserve + bottomBreath
        let anchor = source.convert(source.bounds, to: self)
        let minY: CGFloat = 12
        let bottomLimit = bounds.height - 12
        let spaceBelow = max(0, bottomLimit - (anchor.maxY + 9))
        let spaceAbove = max(0, (anchor.minY - 9) - minY)
        let below: Bool
        if spaceBelow >= desiredHeight { below = true }
        else if spaceAbove >= desiredHeight { below = false }
        else { below = spaceBelow > spaceAbove }
        let available = max(120, below ? spaceBelow : spaceAbove)
        let height = min(desiredHeight, available)
        let maxY = max(minY, bottomLimit - height)
        let x = min(bounds.width - width - 12, max(12, anchor.midX - width * 0.5))
        let y = min(maxY, max(minY, below ? anchor.maxY + 9 : anchor.minY - height - 9))
        let target = CGRect(x: x, y: y, width: width, height: height)

        bubble.pointerEdge = below ? .top : .bottom
        bubble.pointerX = anchor.midX - target.minX
        bubble.pointerY = 0
        let bodyHeight = max(1, height - pointerReserve)
        let panelWidth = max(1, width - 8)
        let contentNeededH = bottomBreath + contentSize.height
        let allowScroll = contentNeededH > bodyHeight + 1
        bubble.contentView.contentSize = CGSize(width: width,
                                                height: allowScroll ? contentNeededH : bodyHeight)
        bubble.contentView.isScrollEnabled = allowScroll
        bubble.contentView.alwaysBounceVertical = allowScroll
        window.frame = CGRect(x: 4, y: 0, width: panelWidth, height: contentSize.height)
        addSubview(bubble)
        // V89 order: frame at identity transform BEFORE any scale animation.
        bubble.setAnchorSafeFrame(target)
        settingsBubble = bubble
        settingsBubbleOpenedAt = CACurrentMediaTime()

        bubble.transform = CGAffineTransform(scaleX: 0.92, y: 0.92)
        UIView.animate(withDuration: 0.26, delay: 0,
                       usingSpringWithDamping: 0.82, initialSpringVelocity: 0.06,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            bubble.alpha = 1
            bubble.transform = .identity
        }
    }

    private func dismissSettingsWindow(animated: Bool) {
        guard let bubble = settingsBubble else {
            activeSettingsWindow = nil
            return
        }
        settingsBubble = nil
        activeSettingsWindow = nil
        let finish = {
            bubble.contentView.subviews.forEach { $0.removeFromSuperview() }
            bubble.removeFromSuperview()
        }
        guard animated else { finish(); return }
        UIView.animate(withDuration: 0.15, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseIn]) {
            bubble.alpha = 0
        } completion: { _ in finish() }
    }

    /// V157 (P6): "irgendwo was anderes machen schließt das kleine Fenster" —
    /// a tap anywhere in the overlay card (outside the bubble) closes it.
    /// The bubble that was just opened is never closed by its own opening tap.
    @objc private func settingsBubbleOutsideTapped() {
        guard settingsBubble != nil else { return }
        guard CACurrentMediaTime() - settingsBubbleOpenedAt > 0.35 else { return }
        dismissSettingsWindow(animated: true)
    }

"""
    o = o[:i] + new_block + o[j:]

# (2) drop the three pruneStaleSettingsHost() calls
n = o.count("        pruneStaleSettingsHost()\n")
if n != 3:
    errors.append(f"prune calls: expected 3, found {n}")
o = o.replace("        pruneStaleSettingsHost()\n", "")

# (3) no system menus on Größe/Ausrichtung anymore
o = rep(o,
"""            sizeRowButton.isEnabled = true
            sizeRowButton.menu = buildSizeMenu()""",
"""            sizeRowButton.isEnabled = true
            // V157 (P6): Größe opens the overlay's own arrow bubble — the
            // system menu on long-press ("die schlechte Standard Auswahl")
            // is gone for good.
            sizeRowButton.menu = nil""", 1, "size-menu-off")
o = rep(o,
"""            orientationRowButton.isEnabled = true
            orientationRowButton.menu = buildOrientationMenu()""",
"""            orientationRowButton.isEnabled = true
            // V157 (P6): same for Ausrichtung — no system menu anymore.
            orientationRowButton.menu = nil""", 1, "orientation-menu-off")

# (4) delete the now-unused buildSizeMenu + buildOrientationMenu (keep buildColorMenu)
start_marker = "    private func buildSizeMenu() -> UIMenu {"
end_marker = "    private func buildColorMenu() -> UIMenu {"
i = o.find(start_marker)
j = o.find(end_marker)
if i < 0 or j < 0 or j <= i:
    errors.append(f"menu builder slice: start={i} end={j}")
else:
    o = o[:i] + o[j:]

# (5) backdrop tap closes the bubble too
o = rep(o,
"""    @objc private func backdropTappedBounce() {
        // V110 (#5): Tapping dimmed backdrop never dismisses or scales centered modals.
        endEditing(true)
    }""",
"""    @objc private func backdropTappedBounce() {
        // V110 (#5): Tapping dimmed backdrop never dismisses or scales centered modals.
        endEditing(true)
        // V157 (P6): ...but it DOES close the open settings bubble.
        dismissSettingsWindow(animated: true)
    }""", 1, "backdrop-close")

# (6) any tap inside the card closes the bubble (without cancelling button touches)
o = rep(o,
"""        panel.layer.shadowOffset = CGSize(width: 0, height: 14)
        panel.clipsToBounds = true
        addSubview(panel)""",
"""        panel.layer.shadowOffset = CGSize(width: 0, height: 14)
        panel.clipsToBounds = true
        addSubview(panel)
        // V157 (P6): "irgendwo was anderes machen schließt das kleine Fenster" —
        // any tap inside the overlay card closes the open settings bubble.
        // cancelsTouchesInView=false keeps every button, switch and slider
        // working exactly as before.
        let bubbleOutsideTap = UITapGestureRecognizer(
            target: self, action: #selector(settingsBubbleOutsideTapped))
        bubbleOutsideTap.cancelsTouchesInView = false
        panel.addGestureRecognizer(bubbleOutsideTap)""", 1, "panel-tap-gesture")
wr("MoreTemplatesOverlayView.swift", o)

# ============================================================ NotebookView.swift
nb = rd("NotebookView.swift")

# (1) remove the settingsWindowHost wiring
nb = rep(nb,
"""        // V154 (P6): Größe / Ausrichtung / Dicke open in the shared arrow
        // bubble (same AccessoryBubble as the pen & eraser panels), anchored
        // to the row that opened them — no more dimmed centered modal card.
        overlay.settingsWindowHost = { [weak self] panel, source in
            // V156 (P6): report the attach result — a refused bubble must
            // open the in-overlay card fallback in the same turn.
            self?.showPenPanel(panel, from: source) ?? false
        }
""",
"""        // V157 (P6): Größe / Ausrichtung / Dicke open the overlay's OWN arrow
        // bubble anchored to the tapped row. The shared pen-bubble host and
        // its attach-verification chain are gone — inside the
        // modal-exclusive overlay they never became visible.
""", 1, "host-wiring-removal")

# (2) faster over-limit return spring (explicit user request)
nb = rep(nb,
"""    /// V154 (P1): stiffness of the over-limit return spring. 14 was a violent
    /// snap from large comfort-margin overshoots; 6.5 glides back smoothly.
    private static let ownedOverLimitReturnOmega: CGFloat = 6.5""",
"""    /// V154 (P1): stiffness of the over-limit return spring. 14 was a violent
    /// snap from large comfort-margin overshoots; 6.5 glided back too slowly.
    /// V157 (P1): the user explicitly wants the limits to PULL BACK FASTER
    /// ("generell die Verschiebe- und Zoom-Limits schneller zurückziehen") —
    /// 11 is still critically damped (no overshoot, velocity-continuous) but
    /// returns ~70 % faster than 6.5. The zoom spring keeps its 14.
    private static let ownedOverLimitReturnOmega: CGFloat = 11""", 1, "omega-11")

# (3) faster inset settle
nb = rep(nb,
"""        paperMotion.animate(to: targetFrame, duration: 0.34, beforeWrite: {""",
"""        // V157 (P1): faster settle (0.34 -> 0.22) — the limits pull back quicker.
        paperMotion.animate(to: targetFrame, duration: 0.22, beforeWrite: {""", 1, "settle-022")

# (4) cold-start anchor: property + method before stepOwnedMotion
anchor = "    @objc private func stepOwnedMotion(_ link: CADisplayLink) {"
cold = """    /// V157 (P1): one-shot cold-start anchor. On a fresh launch (empty page,
    /// no stored data) the presentation anchor chain — `paperMotion.current`,
    /// settled resting insets and the Metal base drawable — stayed
    /// UNINITIALIZED until the first stroke accidentally synced it. That is
    /// exactly why the first pan past a limit jumped on release and the first
    /// zoom release flickered ("erst nach dem ersten Strich funktioniert
    /// alles"). As soon as the geometry is real for the first time, anchor
    /// everything once — BEFORE any gesture can grab an unanchored model.
    private var coldStartAnchorDone = false
    private func scheduleColdStartAnchorIfNeeded() {
        guard !coldStartAnchorDone,
              pageSize.width > 1, pageSize.height > 1,
              canvasRect.width > 1, canvasRect.height > 1,
              window != nil else { return }
        coldStartAnchorDone = true
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.ownedNavigationActive,
                  !self.fingerScrollView.isDragging, !self.fingerScrollView.isZooming,
                  self.pageSize.width > 1, self.canvasRect.width > 1 else { return }
            self.settleFingerScrollViewInsets(animated: false)
            let frame = self.livePageScreenFrame()
            guard frame.width > 1, frame.height > 1,
                  frame.minX.isFinite, frame.minY.isFinite else { return }
            self.paperMotion.setCurrent(frame, notify: false)
            if self.isMetalEngineActive {
                self.renderMetalPageRectInSelf(frame, syncWithTransaction: true)
            }
            self.adoptFingerScrollViewState(self.fingerScrollView,
                                            allowsHighResolutionRefresh: true)
        }
    }

"""
nb = rep(nb, anchor, cold + anchor, 1, "coldstart-method")

# (5) call the cold-start check from the canvas geometry pass
seq = """        updateLaserVisibleRegion()
        updateSelectionOverlay()
"""
n = nb.count(seq)
if n != 1:
    errors.append(f"coldstart call site: expected 1, found {n}")
else:
    nb = nb.replace(seq, seq + "        scheduleColdStartAnchorIfNeeded()\n")

# (6) drawShape dual lines — Metal path (V116 single-line behaviour is reversed)
nb = rep(nb,
"""            // V116 (#12): never stack raw 25% ink beneath the 50% recognized shape —
            // the overlap used to composite to ~62% and read as a darker "double alpha".
            if previewShape == nil {
                var rawStroke = stroke
                if !predictedGhostSamples.isEmpty && rawStroke.shape == nil {
                    rawStroke.samples.append(contentsOf: predictedGhostSamples)
                }
                liveItems.append((stroke: rawStroke, alpha: 0.25, cacheAsPrimary: false))
            }
            if let shape = previewShape {
                var shaped = stroke
                shaped.setShape(shape)
                liveItems.append((stroke: shaped, alpha: 0.50, cacheAsPrimary: false))
            }""",
"""            // V157 (P7): BOTH lines are ALWAYS visible while drawing — the raw
            // stroke under the pencil (28 %) and the recognized shape preview
            // on top (45 %, slightly stronger). The old V116 behaviour hid the
            // raw stroke as soon as a shape was recognized; the user
            // explicitly rejected the resulting "es ist nur eine Linie da".
            // The CG and tile paths below use the same 28/45 pairing.
            var rawStroke = stroke
            if !predictedGhostSamples.isEmpty && rawStroke.shape == nil {
                rawStroke.samples.append(contentsOf: predictedGhostSamples)
            }
            liveItems.append((stroke: rawStroke, alpha: 0.28, cacheAsPrimary: false))
            if let shape = previewShape {
                var shaped = stroke
                shaped.setShape(shape)
                liveItems.append((stroke: shaped, alpha: 0.45, cacheAsPrimary: false))
            }""", 1, "metal-dual")

# (7) drawShape dual lines — tile path
nb = rep(nb,
"""                       tool == .drawShape {
                        if previewShape == nil {
                            renderInk(current, in: ctx, frame: frame, preview: false,
                                      opacity: 0.25, stage: .liveCanvas)
                        }
                        if let shape = previewShape {
                            var preview = current
                            preview.setShape(shape)
                            renderInk(preview, in: ctx, frame: frame, preview: false,
                                      opacity: 0.50, stage: .liveCanvas)
                        }
                    } else {""",
"""                       tool == .drawShape {
                        // V157 (P7): both lines simultaneously — raw 28 % under
                        // the pencil, recognized shape preview 45 % on top
                        // (identical pairing to the CG and Metal paths).
                        renderInk(current, in: ctx, frame: frame, preview: false,
                                  opacity: 0.28, stage: .liveCanvas)
                        if let shape = previewShape {
                            var preview = current
                            preview.setShape(shape)
                            renderInk(preview, in: ctx, frame: frame, preview: false,
                                      opacity: 0.45, stage: .liveCanvas)
                        }
                    } else {""", 1, "tile-dual")

# (8) closed contour: no endpoint snapping + closed-fragment flag
nb = rep(nb,
"""            if let polygon, recognized == nil || recognized?.kind == .polyline ||
                recognized?.kind == .line || recognized?.kind == .curve {
                // V88 (#14): Snap silently ONLY on lift — no haptics in Draw Shape.
                page.strokes[index].setShape(ShapeChains.snappingEndpoints(polygon,
                    to: existingAnchors, pageWidth: pageFrame.width,
                    connectedLinePairs: existingLinePairs))
            } else if nearStart, recognized == nil ||""",
"""            if let polygon, recognized == nil || recognized?.kind == .polyline ||
                recognized?.kind == .line || recognized?.kind == .curve {
                if nearStart {
                    // V157 (P7): a contour returning to its start point is a
                    // CLOSED loop — endpoint snapping would tear the loop open
                    // and poison the shapes drawn right afterwards ("zeichnet
                    // weiter, geht es immer noch nicht richtig"). It keeps its
                    // raw polygon shape and gets the closed-fragment flag so
                    // every renderer draws the closing edge.
                    page.strokes[index].setShape(polygon)
                    page.strokes[index].isClosedFragment = true
                } else {
                    // V88 (#14): Snap silently ONLY on lift — no haptics in Draw Shape.
                    page.strokes[index].setShape(ShapeChains.snappingEndpoints(polygon,
                        to: existingAnchors, pageWidth: pageFrame.width,
                        connectedLinePairs: existingLinePairs))
                }
            } else if nearStart, recognized == nil ||""", 1, "closed-loop")

# (9) P2: feed the green strip the return-line positions
nb = rep(nb,
"""        let previewDoc = zoomViewState.autoAdvancePreviewDocRect()""",
"""        let previewDoc = zoomViewState.autoAdvancePreviewDocRect()
        // V157 (P2): the green auto-advance strip marks the two return lines
        // SOLID — exactly "bei der mit der man weiter schreibt".
        zoomViewPanel.updateAutoAdvanceReturnLines(docRect: previewDoc,
                                                   leftX: zoomViewState.marginXDoc,
                                                   rightX: zoomViewState.rightMarginXDoc)""", 1, "strip-lines-feed")

nb = rep(nb,
"""        zoomViewState.autoAdvancePreviewActive = false
        zoomViewState.autoAdvanceIsNextLine = false
        zoomViewPanel.setBluePreview(visible: false, image: nil, animated: true)
    }""",
"""        zoomViewState.autoAdvancePreviewActive = false
        zoomViewState.autoAdvanceIsNextLine = false
        zoomViewPanel.updateAutoAdvanceReturnLines(docRect: .zero, leftX: 0, rightX: 0)
        zoomViewPanel.setBluePreview(visible: false, image: nil, animated: true)
    }""", 1, "strip-lines-clear")

wr("NotebookView.swift", nb)

if errors:
    print("ERRORS:")
    for e in errors:
        print(" -", e)
    sys.exit(1)
print("All V157 source edits applied cleanly.")