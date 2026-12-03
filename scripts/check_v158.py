#!/usr/bin/env python3
"""V158 source contracts.

V158 (P2): the zoom overview's green auto-advance strip is now ALWAYS laid
           out (the `isBluePreviewVisible` gate in `layoutSubviews` is gone,
           so a rotation/resize can no longer leave it on a stale frame) and
           its solid return lines survive dismissing the preview
           (`dismissZoomAutoAdvancePreview` no longer zeroes the cached strip
           doc-rect — `syncZoomOverviewOverlay` re-feeds the lines from the
           cached rect whenever it exists). The two-line default box frames
           exactly TWO writing lines on foreign templates too: isometric /
           hexagonal / music templates now report their real automatic line
           step (7.0 / 7.8 / 20.0 mm), blank/imported fall back to the app's
           own writing-line height instead of a blind 10 mm, and the derived
           box keeps its exact width/height through a position-only clamp
           (`clampTwoLineBoxPosition`) instead of being inflated by the
           generic `clamp`'s hard `minBoxWidthNorm` floor.
V158 (P2 zoom correction): "just enough" scroll correction now measures the
           LIVE presentation frame (`visibleDocumentScreenFrame`), starts the
           glide from the presentation-aware rect (`paperMotion.setCurrent`
           from that frame — no interpolation from a stale model rectangle)
           and treats every in-flight motion (coordinator animation, native
           release motion, inset settle) as blocked, retrying once after
           0.35 s instead of correcting mid-flight.
V158 (P2 sync bake): the committed zoom slice bakes synchronously for every
           page intersecting the zoom rect (`bakeZoomPageNow(forPage:)`)
           instead of waiting for the async per-page pipeline that used to
           show template-only filler after a stroke.
V158 (P5): the focus-follow-scroll ink refresh no longer presents a SECOND
           Metal drawable while the finger still drives the scroll view (the
           V155 one-shot async safety re-render was exactly the "neue Seite
           flackert" mid-scroll report). The page switch itself is atomic;
           during finger navigation only the scene data is re-committed and
           `finishMetalCompositingNavigation` publishes it at the live frame.
V158 (P7): Buntstift committed-ink double layer fixed — when the zoom
           projection accepted the stroke immediately (`appendedZoom`) the
           handoff copy is no longer appended on top (the same semi-transparent
           crayon was drawn TWICE for the whole 0.30 s fallback window), and
           the non-Metal live pencil surface renders only when the Metal live
           surface is truly absent (`pkLiveCrayonSurface`). The crayon
           tessellator no longer drops single-point fans (per-angle support
           discs), the ribbon edge keeps its support rim and the caps keep
           their half-oval rim — so a crayon stroke is one consistent layer
           from first sample to last.
V158 (P6): Größe / Ausrichtung / Dicke ride the app's REAL window host again
           — the classic shared pen bubble (`showOverlaySettingsPanel` ->
           `showPenPanel`) through the new `TemplateSettingsPanelController`
           (a `UIViewController & BubbleHostedPanel`), exactly like Haupt
           Stift / Lasso / "mal ansehen und kopieren": identical liquid-glass
           chrome, pointer-anchored placement, bottom-sheet slide-in at small
           app sizes and the one true intro/close animation. The V157
           overlay-local arrow bubble is deleted. The real V154-V156 failure
           cause is fixed at its source: the geometry pass's
           `bringSubviewToFront(overlay)` re-buried the shared `penBubble`
           under the modal overlay on every layout; it now re-fronts the
           bubble right after the overlay. A tap anywhere else in the overlay
           card still closes the window (classic close animation), the row
           toggles, and the host-driven `dismissAllOpenPopovers` keeps the
           overlay's toggle state in sync.
These are pure static checks; there is still NO iPad runtime validation here.
"""
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

import sys
sys.path.insert(0, str(ROOT / "scripts"))
from check_v143 import check_swift_delimiters  # noqa: E402

VERSION = (ROOT / "VERSION").read_text().strip()
assert VERSION == "158", f"VERSION must be 158, got {VERSION}"

SRC = ROOT / "GoodNotesBetaV158.swiftpm" / "Sources"
assert SRC.is_dir(), f"missing source directory {SRC}"

swift_files = sorted(SRC.glob("*.swift"))
assert swift_files, "no Swift sources found"
for path in swift_files:
    check_swift_delimiters(path)

app = SRC / "GoodNotesBetaV158App.swift"
assert app.is_file(), "V158 app entry file missing"

notebook = (SRC / "NotebookView.swift").read_text()
zoom = (SRC / "ZoomViewFeature.swift").read_text()
tess = (SRC / "MetalStrokeTessellator.swift").read_text()
templates = (SRC / "PageTemplatesFeature.swift").read_text()
settings = (SRC / "TemplateSettingsWindows.swift").read_text()
overlay = (SRC / "MoreTemplatesOverlayView.swift").read_text()

# ---- P2: strip always laid out + return lines survive dismissal ----
# The layout gate is gone: `layoutSubviews` relayouts the strip unconditionally.
assert "private func layoutBluePreview()" in zoom
assert zoom.count("layoutBluePreview()") >= 3, \
    "the green strip must relayout unconditionally in layoutSubviews and on every visibility change"
assert "func clampTwoLineBoxPosition(aspect: CGFloat, docHeightNorm: CGFloat," in zoom, \
    "the two-line box needs a position-only clamp (V158: no hard width floor)"
assert "zoomViewState.clampTwoLineBoxPosition(aspect: aspect," in notebook, \
    "the derived two-line box must keep its exact width/height (V158)"
assert "zoomViewState.effectiveReturnLineStepNorm(docWidthMM: widthMM," in notebook, \
    "foreign templates fall back to the app's own writing-line step, not a blind 10 mm"
assert "private func bakeZoomPageNow(forPage idx: Int)" in notebook, \
    "the committed zoom slice bakes synchronously for every intersecting page (V158)"
assert "for idx in zoomIntersectingPageIdxs(docRect: zoomViewState.zoomRectDoc)" in notebook
assert "func autoAdvancePreviewDocRect() -> CGRect" in zoom
# The dismissal must NOT zero the cached strip doc-rect any more (the V157
# zeroing destroyed the stored position; the feed re-populates it on every
# overview sync).
assert "setBluePreview(visible: false, image: nil, animated: true)" in notebook
assert "do NOT zero the cached strip doc-rect" in notebook, \
    "the dismissal comment contract must stay: the cached strip rect survives"
assert "func updateAutoAdvanceReturnLines(docRect: CGRect, leftX: CGFloat, rightX: CGFloat)" in zoom

# ---- P2d: real automatic line steps ----
assert "case .isometric: return 7.0" in templates
assert "case .hexagonal: return 7.8" in templates
assert "case .music: return 20.0" in templates
assert "case .blank, .importedImage: return nil" in templates

# ---- P5: no second drawable mid-gesture ----
assert "private func refreshIncomingPageInkAfterFocusSwitch()" in notebook
p5_body = notebook[notebook.index("private func refreshIncomingPageInkAfterFocusSwitch()"):]
p5_body = p5_body[:p5_body.index("\n    ///") if "\n    ///" in p5_body else 4000]
assert "if !isFingerNavigationActive {" in p5_body, \
    "the focus-switch refresh must not re-present the Metal canvas during a gesture (V155 flicker root cause)"
assert "DispatchQueue.main.async" not in p5_body, \
    "the V155 one-shot async safety re-render must be gone (it flickered mid-scroll)"

# ---- P7: no double crayon layer ----
assert "!appendedZoom" in notebook, \
    "the handoff copy must not stack on top of an already-rendered zoom stroke (V158 double layer)"
assert "let pkLiveCrayonSurface =" in notebook, \
    "the non-Metal live crayon surface is gated on the Metal live surface being absent"
assert "struct CrayonSample" in tess
assert tess.count("alpha8") >= 4, "crayon ribbon quads and caps fade per-sample, not per-stroke"
assert "isClosedFragment" in tess

# ---- P6: classic hosted settings windows ----
assert "final class TemplateSettingsPanelController: UIViewController, BubbleHostedPanel" in settings, \
    "the settings windows need a real BubbleHostedPanel wrapper for the classic host"
assert "preferredContentSize = CGSize(width: max(1, window.bounds.width)," in settings, \
    "the wrapper drives the bubble size from the settings window"
assert "private func layoutHostedChrome()" in settings
assert 'closeButton.accessibilityLabel = "Schließen"' in settings
assert "titleLabel.font = AppTheme.futuraDemi(18)" in settings, \
    "the hosted chrome mirrors the classic window title"
assert "func showOverlaySettingsPanel(_ panel: UIViewController & BubbleHostedPanel," in notebook
assert "func closeOverlaySettingsPanel()" in notebook
assert "showOverlaySettingsPanel(controller, from: source)" in notebook
assert "var onRequestHostedSettingsPanel: ((TemplateSettingsPanelController, UIView) -> Void)?" in overlay
assert "onRequestHostedSettingsPanel?(controller, source)" in overlay
assert "func hostedSettingsPanelClosedExternally()" in overlay
# The real V154-V156 failure cause: the bubble must stay ABOVE the modal overlay.
assert "if penPanel != nil, !penBubble.isHidden {" in notebook, \
    "the geometry pass must re-front the pen bubble above the modal overlay (the V154-V156 dead-end cause)"
# The V157 overlay-local bubble is gone for good.
assert "AccessoryBubble" not in overlay, \
    "the overlay-local arrow bubble is deleted; the classic host owns the windows now"
assert "settingsBubbleOutsideTapped" in overlay, \
    "a tap elsewhere in the overlay card still closes the open hosted window"

print("check_v158: all V158 source contracts passed")
