#!/usr/bin/env python3
"""V156 source contracts.

V156 (P7): the "Geschlossene Form?" bubble is REMOVED ENTIRELY —
           ShapeClosePrompt.swift is deleted and every state, function and
           call site is gone; a closed freehand contour auto-closes again
           (proven V154 behaviour) without interrupting the drawing.
V156 (P6): showPenPanel reports the bubble attach SYNCHRONOUSLY
           (@discardableResult -> Bool); when the shared bubble declines
           (e.g. a close animation is still in flight) the overlay opens its
           card fallback in the SAME turn — the silent dead end is gone; the
           async superview re-check stays as the second safety net.
V156 (P1): the legacy V107 x-guidance in scrollViewDidScroll no longer
           fights the owned motion (!ownedNavigationActive,
           ownedMotionLink == nil) — the owned motion already covers the
           same stable horizontal envelope every frame via ownedLimits,
           and two x-writers produced the sideways pull / mid-drag
           resistance feeling.

V155 (P1): the scroll misbehaviour is fixed AT THE ROOT. The horizontal limit
           values are no longer recomputed from the live visible band every
           frame — they are quantised to the centre page with a layout
           fingerprint (stable span cache), so the limits are piecewise
           CONSTANT between page boundaries ("obstruction in the middle" and
           the sideways jitter at a line start are gone). An interrupted
           settle anchors the scroll MODEL to the actually visible paper
           position before the gesture takes over (no yank to the stale
           animation destination), and a settle dropped by a gesture cancel is
           re-armed so the resting insets still converge.
V155 (P2): zoom overview — the spacing limit is a small constant (0.015) that
           stops the DRAGGED line while the other never moves; nearest-line-wins
           hit testing; grips follow the line's true centre and scroll fully
           behind the visible area (mask-clipped, no edge pinning); solid lines
           stop at the green box border (only the dashed mark shows inside);
           the reset targets the template's standard writing margin (box /
           column edge, never the page edge for "Mit Rand" templates); the
           scroll-back to the green box after a finished stroke aligns the
           NEAREST box edge (minimal scroll, works fully zoomed out); a box
           across two pages shows the return lines on BOTH pages.
V155 (P5): the focused page changes DURING scrolling again (native + owned pan
           paths, overlap-hysteresis via mostVisiblePageIndex) and the incoming
           page's ink is force-refreshed with a one-shot async safety re-render
           ("Klappt immer noch nicht" fix).
V155 (P7): the V154 pressure-gated crayon tilt is fully REVERTED (raw tilt on
           every surface, shared visibility gate for alpha instead); endpoint
           force floors removed; the tape shadow alpha is halved (0.22 -> 0.12)
           so a second pass cannot darken it; drawShape shows the raw stroke
           (0.28) and the recognized shape preview (0.45) simultaneously; a
           closed freehand contour asked once per stroke (that V155 bubble
           was REMOVED again in V156 — closed contours auto-close now);
           other shapes keep being recognized.
V155 (P6): the settings windows that "opened not at all" are fixed — the hosted
           attach is VERIFIED on the next main-loop turn with an in-card
           fallback; the Papierfarbe dot sits before the VALUE; ratio/orientation
           examples are plain square tiles with a black border (no fill, no
           rounding, no hint lines); the custom cm-fields only appear for
           "Eigene Größe"; the thickness example keeps the page aspect; the
           edit-mode switch runs a two-phase spring choreography with staggered
           card pops.
These are pure static checks; there is still NO iPad runtime validation here.
"""
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

import sys
sys.path.insert(0, str(ROOT / "scripts"))
from check_v143 import check_swift_delimiters  # noqa: E402

VERSION = (ROOT / "VERSION").read_text().strip()
assert VERSION == "156", f"VERSION must be 156, got {VERSION}"

SRC = ROOT / "GoodNotesBetaV156.swiftpm" / "Sources"
assert SRC.is_dir(), f"missing source directory {SRC}"

swift_files = sorted(SRC.glob("*.swift"))
assert swift_files, "no Swift sources found"
for path in swift_files:
    check_swift_delimiters(path)

app = SRC / "GoodNotesBetaV156App.swift"
assert app.is_file(), "V156 app entry file missing"

notebook = (SRC / "NotebookView.swift").read_text()
zoom = (SRC / "ZoomViewFeature.swift").read_text()
grain = (SRC / "PencilGrain.swift").read_text()
tess = (SRC / "MetalStrokeTessellator.swift").read_text()
pk = (SRC / "PencilKitProjectionView.swift").read_text()
settings = (SRC / "TemplateSettingsWindows.swift").read_text()
overlay = (SRC / "MoreTemplatesOverlayView.swift").read_text()
eraser = (SRC / "EraserControls.swift").read_text()

# ---- P1: root-cause scroll stability ----
assert "private var stableHorizontalSpanCache:" in notebook
assert "private func stableHorizontalSpan(bandMinY: CGFloat, bandMaxY: CGFloat)" in notebook
assert "let span = stableHorizontalSpan(bandMinY: visMinY, bandMaxY: visMaxY)" in notebook, \
    "the resting-inset limits must read the STABLE span (labels must match the declaration!)"
assert "private func anchorModelToVisiblePaperIfNeeded()" in notebook
assert notebook.count("anchorModelToVisiblePaperIfNeeded()") >= 2, \
    "the gesture takeover must anchor the model to the visible paper position"
assert "fingerInsetSettleRetryCount = 0" in notebook, \
    "a settle dropped by the gesture cancel must be re-armed"
assert "private func scheduleFingerInsetSettleRetry()" in notebook
assert "!ownedNavigationActive, ownedMotionLink == nil," in notebook, \
    "the legacy V107 x-guide must never fight owned motion (V156 P1)"

# ---- P2: zoom overview ----
assert "static let minMarginLineSpacingNorm: CGFloat = 0.015" in zoom, \
    "the spacing limit must be a small constant"
assert "mutating func clampMarginLine(docMinX: CGFloat = 0.0, docMaxX: CGFloat = 1.0," in zoom
assert "moving: MarginLine? = nil)" in zoom, \
    "the dragged line must own the limit — the stationary line never moves"
assert "moving: .left)" in notebook and "moving: .right)" in notebook, \
    "both margin-drag callbacks must name the dragged line"
assert "private func nearestMarginLine(to point: CGPoint) -> MarginLine?" in zoom, \
    "overlapping grips must resolve nearest-line-wins"
assert "handleY = (lineTop + lineBottom) * 0.5" in zoom, \
    "grips sit at the middle of the visible line segment"
assert "maskLayer.path = UIBezierPath(rect: overviewViewport).cgPath" in zoom, \
    "grips must be able to scroll fully behind the visible area (mask clips them)"
assert "func lineSegments(at x: CGFloat)" in zoom
assert "segments.append((top, min(greenBox.minY, bottom)))" in zoom
assert "segments.append((max(greenBox.maxY, top), bottom))" in zoom, \
    "solid lines stop at the green box border — no see-through inside the box"
assert "panel.onResetMarginLine" in notebook and "standardWritingMarginMM" in notebook, \
    "the reset must target the template's standard writing margin (box/column edge)"
assert "private func ensureZoomBoxVisibleInOverview(animated: Bool, allowRetry: Bool = true)" in notebook
assert "dy = abs(dyTop) <= abs(dyBottom) ? dyTop : dyBottom" in notebook, \
    "the scroll-back to the green box must align the NEAREST edge (minimal scroll)"
assert "dx = abs(dxLeft) <= abs(dxRight) ? dxLeft : dxRight" in notebook
assert "pageSpansY: [(minY: CGFloat, maxY: CGFloat)] = []" in zoom
assert "let boxPageIdxs = zoomIntersectingPageIdxs(docRect: r)" in notebook, \
    "a two-page box must show the return lines on BOTH pages"
assert "for span in spansY {" in zoom

# ---- P5: live focus during scrolling + ink guarantee ----
assert "private func updateActivePageFocusDuringScroll()" in notebook
assert notebook.count("updateActivePageFocusDuringScroll()") >= 3, \
    "both the native and the owned pan path must switch focus live"
assert "let dominant = mostVisiblePageIndex()" not in notebook, \
    "the V154 at-rest-only replacement must not return"
assert "private func refreshIncomingPageInkAfterFocusSwitch()" in notebook
assert notebook.count("refreshIncomingPageInkAfterFocusSwitch()") >= 3, \
    "every focus switch must force-refresh the incoming page ink"
assert "metalPageScene.setCommittedStrokes(page.strokes," in notebook
assert "updateVisiblePassivePages(forceRefresh: true)" in notebook
assert "activateCenteredVisiblePageIfIdle()" in notebook, \
    "the at-rest re-focus paths must stay"

# ---- P7: drawing ----
assert "static func pressureVisibilityGate(_ strength: CGFloat) -> CGFloat" in grain
assert "* pressureVisibilityGate(strength)" in grain
assert "* PencilGrain.pressureVisibilityGate(strength)" in pk
assert "pressureGatedTilt" not in grain and "pressureGatedTilt" not in pk \
    and "pressureGatedTilt" not in tess, \
    "the V154 pressure-gated tilt must be fully reverted"
assert "isEndpoint ? max(softenedForce, 0.30)" not in grain, \
    "the V154 endpoint force floor must be gone"
assert "MetalColorPack.packRGBA8(r: 0.5, g: 0.5, b: 0.5, a: 0.12)" in tess, \
    "the tape shadow must be halved so a second pass cannot darken it"
assert "opacity: 0.28, stage: .liveCanvas" in notebook, \
    "drawShape keeps the raw stroke visible while drawing"
assert "opacity: 0.45, stage: .liveCanvas" in notebook, \
    "the recognized shape preview draws stronger on top"
# ---- P7 follow-up (V156): the close-confirmation bubble is REMOVED ----
assert not (SRC / "ShapeClosePrompt.swift").exists(), \
    "ShapeClosePrompt.swift must be gone — the user wants no close question"
assert "ShapeClosePrompt" not in notebook, \
    "no ShapeClosePrompt reference may remain in NotebookView"
assert "Geschlossene Form?" not in notebook, \
    "the question bubble text must not survive anywhere in the notebook"
assert "shapeCloseUserAnswer" not in notebook
assert "page.strokes[index].wasPrecisionClipped = true" in notebook, \
    "a contour returning to its start point closes automatically again (V154 behaviour)"

# ---- P6: template windows ----
assert "private func presentSettingsWindow(from source: UIView," in overlay
assert "makeWindow: @escaping (Bool) -> TemplateSettingsWindow" in overlay
assert "if panel.view.superview == nil {" in overlay, \
    "the hosted attach must be verified on the next main-loop turn"
assert "fallback.present(in: self)" in overlay, \
    "the in-card fallback must never silently drop the window"
assert "if host(panel, source) {" in overlay, \
    "the synchronous attach result must gate the hosted path (V156 P6)"
assert "private func presentSettingsFallback(" in overlay, \
    "the refused-attach fallback must be a named first-class path (V156 P6)"
assert "self?.showPenPanel(panel, from: source) ?? false" in notebook, \
    "the host closure must report the attach result (V156 P6)"
assert "private func pruneStaleSettingsHost()" in overlay
assert "overlay.settingsWindowHost" in notebook
assert "colorRowButton.swatchBeforeValue = true" in overlay, \
    "the Papierfarbe dot must sit before the value"
assert "var swatchBeforeValue = false" in eraser
assert "let showCustom = selected == .custom" in settings, \
    "the custom cm-fields only appear while 'Eigene Größe' is picked"
assert "final class TemplateAspectCell: UIButton" in settings, \
    "ratio tiles must be UIButton: isHighlightedDidChange/isHighlighted are UIButton-only and only UIButton fires .touchUpInside natively"
assert "final class TemplateOrientationCell: UIButton" in settings, \
    "orientation tiles must be UIButton for the same reason"
assert "TemplateAspectCell: UIControl" not in settings and "TemplateOrientationCell: UIControl" not in settings
assert "override func isHighlightedDidChange" not in settings \
    and "super.isHighlightedDidChange" not in settings, \
    "the V155 UIControl-only override is gone — press feedback uses the proven isHighlighted observer"
assert settings.count("override var isHighlighted: Bool {") == 2, \
    "both tile cells observe UIButton's native isHighlighted for the spring press feedback"
assert "ctx.setStrokeColor(UIColor.black.cgColor)" in settings, \
    "ratio/orientation examples are plain tiles with a black border"
assert "let aspect = template.heightMillimeters / max(1.0, template.widthMillimeters)" in settings, \
    "the thickness example must keep the page aspect"
assert "private func transitionMode(to newMode: ModalMode, animated: Bool)" in overlay
assert "usingSpringWithDamping: 0.82" in overlay, \
    "the edit-mode switch must use the two-phase spring choreography"
assert "if cardIndex >= 14 { break }" in overlay
assert "let delay = 0.022 * Double(cardIndex)" in overlay, \
    "the card pops must stay staggered"
assert "CGAffineTransform(translationX: 0, y: 16)" in overlay, \
    "the edit footer must slide up"

print("V156 source contracts passed")