#!/usr/bin/env python3
"""V157 source contracts.

V157 (P1): the limits PULL BACK FASTER (over-limit return spring 6.5 -> 11,
           inset settle 0.34 -> 0.22) and the cold-start anchor kills the
           first-gesture bugs on a fresh launch: `scheduleColdStartAnchorIfNeeded`
           runs ONCE as soon as the real geometry exists (fresh app, empty page,
           no stored data) and anchors the paper-motion model + Metal base
           drawable + resting insets BEFORE any gesture can grab the
           unanchored model — the reason the first pan past a limit jumped on
           release and the first zoom release flickered, while everything was
           fine after the very first stroke.
V157 (P2): the return lines are marked SOLID inside the green auto-advance
           strip ("bei der mit der man weiter schreibt"); ANY mark inside the
           overview's green box is gone (`boxMarkPath` deleted, the dashed
           line the user rejected twice no longer exists).
V157 (P7): drawShape shows BOTH lines simultaneously on every render path —
           raw stroke 28 % under the pencil, recognized shape preview 45 % on
           top (the V116 single-line behaviour is reversed for real); a
           contour returning to its start point keeps its polygon and gets
           `isClosedFragment` (no endpoint snapping — the closed loop stays
           closed so shapes drawn right after still recognize); the crayon
           pressure gate opens later (0.10/0.45 -> 0.22/0.62) because a
           normal stroke still looked too strong.
V157 (P6): Größe / Ausrichtung / Dicke open the overlay's OWN arrow bubble
           anchored above/below the tapped row — the V154-V156 hosted-attach
           chain through the shared pen bubble is deleted (it never became
           visible inside the modal-exclusive overlay); no system menu on
           those rows anymore; a tap anywhere else in the overlay card closes
           the bubble.
These are pure static checks; there is still NO iPad runtime validation here.
"""
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

import sys
sys.path.insert(0, str(ROOT / "scripts"))
from check_v143 import check_swift_delimiters  # noqa: E402

VERSION = (ROOT / "VERSION").read_text().strip()
assert VERSION == "157", f"VERSION must be 157, got {VERSION}"

SRC = ROOT / "GoodNotesBetaV157.swiftpm" / "Sources"
assert SRC.is_dir(), f"missing source directory {SRC}"

swift_files = sorted(SRC.glob("*.swift"))
assert swift_files, "no Swift sources found"
for path in swift_files:
    check_swift_delimiters(path)

app = SRC / "GoodNotesBetaV157App.swift"
assert app.is_file(), "V157 app entry file missing"

notebook = (SRC / "NotebookView.swift").read_text()
zoom = (SRC / "ZoomViewFeature.swift").read_text()
grain = (SRC / "PencilGrain.swift").read_text()
tess = (SRC / "MetalStrokeTessellator.swift").read_text()
pk = (SRC / "PencilKitProjectionView.swift").read_text()
settings = (SRC / "TemplateSettingsWindows.swift").read_text()
overlay = (SRC / "MoreTemplatesOverlayView.swift").read_text()
eraser = (SRC / "EraserControls.swift").read_text()

# ---- P1: faster pull-back + cold-start root cause ----
assert "private static let ownedOverLimitReturnOmega: CGFloat = 11" in notebook, \
    "the over-limit return spring must pull back faster (V157: 6.5 -> 11)"
assert "paperMotion.animate(to: targetFrame, duration: 0.22," in notebook, \
    "the resting-inset settle must converge faster (V157: 0.34 -> 0.22)"
assert "private var coldStartAnchorDone = false" in notebook
assert "private func scheduleColdStartAnchorIfNeeded()" in notebook
assert notebook.count("scheduleColdStartAnchorIfNeeded()") >= 2, \
    "the cold-start anchor must run exactly once from the geometry pass"
assert "self.paperMotion.setCurrent(frame, notify: false)" in notebook, \
    "a fresh launch must anchor the motion model before the first gesture"
assert "private var stableHorizontalSpanCache:" in notebook
assert "private func stableHorizontalSpan(bandMinY: CGFloat, bandMaxY: CGFloat)" in notebook
assert "let span = stableHorizontalSpan(bandMinY: visMinY, bandMaxY: visMaxY)" in notebook
assert "private func anchorModelToVisiblePaperIfNeeded()" in notebook
assert notebook.count("anchorModelToVisiblePaperIfNeeded()") >= 2
assert "fingerInsetSettleRetryCount = 0" in notebook
assert "private func scheduleFingerInsetSettleRetry()" in notebook
assert "!ownedNavigationActive, ownedMotionLink == nil," in notebook

# ---- P2: solid return lines in the green strip, NO mark in the box ----
assert "func updateAutoAdvanceReturnLines(docRect: CGRect, leftX: CGFloat, rightX: CGFloat)" in zoom, \
    "the green auto-advance strip must mark the return lines itself"
assert "autoAdvanceReturnLines.path = path.cgPath" in zoom
assert "zoomViewPanel.updateAutoAdvanceReturnLines(docRect: previewDoc," in notebook, \
    "the strip feed must run whenever the preview rect is computed"
assert "zoomViewPanel.updateAutoAdvanceReturnLines(docRect: .zero, leftX: 0, rightX: 0)" in notebook, \
    "the strip marks must clear with the preview"
assert "boxMarginLineLayer.path = nil" in zoom and "boxRightMarginLineLayer.path = nil" in zoom, \
    "NO mark inside the overview's green box anymore (user rejected it twice)"
assert "func boxMarkPath" not in zoom, \
    "the dashed in-box mark must be fully deleted"
assert "static let minMarginLineSpacingNorm: CGFloat = 0.015" in zoom
assert "mutating func clampMarginLine(docMinX: CGFloat = 0.0, docMaxX: CGFloat = 1.0," in zoom
assert "moving: MarginLine? = nil)" in zoom
assert "moving: .left)" in notebook and "moving: .right)" in notebook
assert "private func nearestMarginLine(to point: CGPoint) -> MarginLine?" in zoom
assert "handleY = (lineTop + lineBottom) * 0.5" in zoom
assert "maskLayer.path = UIBezierPath(rect: overviewViewport).cgPath" in zoom
assert "func lineSegments(at x: CGFloat)" in zoom
assert "segments.append((top, min(greenBox.minY, bottom)))" in zoom
assert "segments.append((max(greenBox.maxY, top), bottom))" in zoom
assert "panel.onResetMarginLine" in notebook and "standardWritingMarginMM" in notebook
assert "private func ensureZoomBoxVisibleInOverview(animated: Bool, allowRetry: Bool = true)" in notebook
assert "dy = abs(dyTop) <= abs(dyBottom) ? dyTop : dyBottom" in notebook
assert "dx = abs(dxLeft) <= abs(dxRight) ? dxLeft : dxRight" in notebook
assert "pageSpansY: [(minY: CGFloat, maxY: CGFloat)] = []" in zoom
assert "let boxPageIdxs = zoomIntersectingPageIdxs(docRect: r)" in notebook
assert "for span in spansY {" in zoom

# ---- P5: live focus during scrolling + ink guarantee ----
assert "private func updateActivePageFocusDuringScroll()" in notebook
assert notebook.count("updateActivePageFocusDuringScroll()") >= 3
assert "let dominant = mostVisiblePageIndex()" not in notebook
assert "private func refreshIncomingPageInkAfterFocusSwitch()" in notebook
assert notebook.count("refreshIncomingPageInkAfterFocusSwitch()") >= 3
assert "metalPageScene.setCommittedStrokes(page.strokes," in notebook
assert "updateVisiblePassivePages(forceRefresh: true)" in notebook
assert "activateCenteredVisiblePageIfIdle()" in notebook

# ---- P7: drawing ----
assert "static func pressureVisibilityGate(_ strength: CGFloat) -> CGFloat" in grain
assert "(strength - 0.22) / 0.40" in grain, \
    "the crayon gate must open later (0.22 start, full at 0.62) — V157"
assert "* pressureVisibilityGate(strength)" in grain
assert "* PencilGrain.pressureVisibilityGate(strength)" in pk
assert "pressureGatedTilt" not in grain and "pressureGatedTilt" not in pk \
    and "pressureGatedTilt" not in tess
assert "isEndpoint ? max(softenedForce, 0.30)" not in grain
assert "MetalColorPack.packRGBA8(r: 0.5, g: 0.5, b: 0.5, a: 0.12)" in tess
assert "opacity: 0.28, stage: .liveCanvas" in notebook
assert notebook.count("opacity: 0.28, stage: .liveCanvas") >= 2, \
    "BOTH CG and tile paths draw the raw stroke at 0.28 while a shape previews"
assert "opacity: 0.45, stage: .liveCanvas" in notebook
assert notebook.count("opacity: 0.45, stage: .liveCanvas") >= 2, \
    "BOTH CG and tile paths draw the shape preview at 0.45 on top"
assert "liveItems.append((stroke: rawStroke, alpha: 0.28, cacheAsPrimary: false))" in notebook, \
    "the Metal path must draw the raw stroke even while a shape is recognized"
assert "if previewShape == nil {\n                var rawStroke = stroke" not in notebook, \
    "the V116 raw-stroke hiding must be gone from the Metal path"
assert not (SRC / "ShapeClosePrompt.swift").exists()
assert "ShapeClosePrompt" not in notebook
assert "Geschlossene Form?" not in notebook
assert "shapeCloseUserAnswer" not in notebook
assert "page.strokes[index].wasPrecisionClipped = true" in notebook
assert notebook.count("page.strokes[index].isClosedFragment = true") >= 2, \
    "a closed contour keeps its polygon AND gets the closed-fragment flag (V157)"
assert "page.strokes[index].setShape(polygon)\n                    page.strokes[index].isClosedFragment = true" in notebook, \
    "the near-start branch must NOT endpoint-snap a closed loop any more"

# ---- P6: the overlay's own arrow bubble ----
assert "private func presentSettingsWindow(from source: UIView," in overlay
assert "makeWindow: @escaping (Bool) -> TemplateSettingsWindow" in overlay
assert "private var settingsBubble: AccessoryBubble?" in overlay, \
    "the settings bubble must live INSIDE the overlay (V157 P6)"
assert "bubble.pointerEdge = below ? .top : .bottom" in overlay, \
    "the bubble must be a real arrow bubble anchored to the tapped row"
assert "settingsBubbleOutsideTapped" in overlay and overlay.count("settingsBubbleOutsideTapped") >= 2, \
    "a tap anywhere else in the overlay closes the bubble"
assert "sizeRowButton.menu = nil" in overlay, \
    "Größe must not offer the bad system menu anymore"
assert "orientationRowButton.menu = nil" in overlay, \
    "Ausrichtung must not offer the bad system menu anymore"
assert "private func buildSizeMenu" not in overlay and "private func buildOrientationMenu" not in overlay, \
    "the dead system-menu builders are deleted"
assert "settingsWindowHost" not in notebook, \
    "the shared-pen-bubble host chain is gone (it never became visible)"
assert "pruneStaleSettingsHost" not in overlay and "presentSettingsFallback" not in overlay
assert "TemplateSettingsBubblePanel" not in settings, \
    "the unused hosted wrapper class is deleted"
assert "colorRowButton.swatchBeforeValue = true" in overlay
assert "var swatchBeforeValue = false" in eraser
assert "let showCustom = selected == .custom" in settings
assert "final class TemplateAspectCell: UIButton" in settings
assert "final class TemplateOrientationCell: UIButton" in settings
assert "TemplateAspectCell: UIControl" not in settings and "TemplateOrientationCell: UIControl" not in settings
assert "override func isHighlightedDidChange" not in settings \
    and "super.isHighlightedDidChange" not in settings
assert settings.count("override var isHighlighted: Bool {") == 2
assert "ctx.setStrokeColor(UIColor.black.cgColor)" in settings
assert "let aspect = template.heightMillimeters / max(1.0, template.widthMillimeters)" in settings
assert "private func transitionMode(to newMode: ModalMode, animated: Bool)" in overlay
assert "usingSpringWithDamping: 0.82" in overlay
assert "if cardIndex >= 14 { break }" in overlay
assert "let delay = 0.022 * Double(cardIndex)" in overlay
assert "CGAffineTransform(translationX: 0, y: 16)" in overlay

print("V157 source contracts passed")