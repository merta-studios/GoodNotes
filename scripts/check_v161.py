#!/usr/bin/env python3
"""V161 source contracts (V160 contracts carried over, adapted where V161
deliberately replaces a mechanism, plus the new main-system fixes).

V161 (P1 main system — THE one paper anchor): the V157/V159 cold-start anchor
           pair (`coldStartAnchorDone`/`coldStartAnchorInFlight`) is replaced
           by ONE canonical chain, `anchorPaperModelCanonical`: geometry sync
           -> resting-inset settle -> publish the live page frame to
           `paperMotion` + the Metal base drawable -> adopt the scroll state.
           The pending flag flips off EXCLUSIVELY after the whole chain
           succeeded; every bail re-arms one retry gate. Gesture entry
           (`beginOwnedNavigation`, pan AND pinch) anchors SYNCHRONOUSLY
           before the first owned frame (inset settle skipped while the drag
           owns the offset), the idle/layout entry runs the full chain, and
           both "never anchored" bail-outs (`anchorModelToVisiblePaperIfNeeded`,
           `startNativePaperMotionFollowing`) now publish the live geometry
           instead of silently skipping. This is the root-cause fix for the
           cold-start reports: first over-limit release jumps, first zoom
           release flicker, "extrem zu schnell und wird nicht abgefedert"
           until the first stroke.
V161 (P1 commit-first takeover): `resumeLiveFingerMotionIfNeeded` publishes
           the displayed rect (`paperMotion.setCurrent(displayed)`) BEFORE the
           live consumers take over — a finger landing mid-flight can no longer
           render one frame from a stale model ("beim Zoomen flackert es beim
           Loslassen"). Landing stays the default path.
V161 (P1 CI contract repair): the scroll-physics extraction regions
           (`ownedSpring(` -> `stepOwnedMotion(` / `viewForZooming(`) are PURE
           physics again. The V157 cold-start block sat INSIDE the step
           region and referenced harness-absent symbols, and the
           `ownedOverLimitReturnOmega` declaration sat OUTSIDE both regions —
           "Run owned scroll physics contracts" has been red since V157
           because of exactly this. The constant is now declared between
           `ownedSpring` and `stepOwnedMotion`; this file re-asserts the
           region purity statically.
V161 (P2 return lines — ONE mapping rule): `solidReturnLineX` is the single
           solid-line X mapping used by BOTH the visible-area canvas
           (`updateReturnLines`) and the advance strip
           (`refreshAutoAdvanceReturnLines`): true position inside the shown
           slice, otherwise pinned to the matching slice edge. A degenerate Y
           span no longer wipes the visible-area lines (full-height fallback).
           Still no dashed line anywhere in the zoom panel; the
           Sichtbereichs-Kasten keeps its two normal solid lines.
V161 (P6 speech bubbles restored): Größe / Ausrichtung / Dicke are the
           overlay's OWN `AccessoryBubble` arrow speech bubbles again (V157
           path) — "überhaupt nicht das Verhalten der anderen Fenster" was the
           verdict on V159's classic card. The content is the transparent
           `hosted: true` settings window; V157's dead close button is FIXED
           (`onClose` is wired), and a downward swipe dismisses the bubble
           when its content does not scroll.
V160 (build fix): `CATiledLayer` has NO `clearContents()` member — gone;
           a template change on the REUSED view invalidates through
           `setNeedsDisplay()`.
V159 (P2b/P2c/P4/P5/P7): carried over unchanged — pencil-down full
           projection re-sync, persistent green-box correction retries with
           live measurement and the ACTUAL zoom scale, one pan/zoom spring
           system (zoom comfort bounds 1 ... `effectiveMaximumZoom`, omega 19
           beyond a bound), the focused page's tiled template view is REUSED
           across focus switches, and the Buntstift particle spacing follows
           the lead width with merged near-duplicate samples.
These are pure static checks; there is still NO iPad runtime validation here.
"""
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

import sys
sys.path.insert(0, str(ROOT / "scripts"))
from check_v143 import check_swift_delimiters  # noqa: E402

VERSION = (ROOT / "VERSION").read_text().strip()
assert VERSION == "161", f"VERSION must be 161, got {VERSION}"

SRC = ROOT / "GoodNotesBetaV161.swiftpm" / "Sources"
assert SRC.is_dir(), f"missing source directory {SRC}"

swift_files = sorted(SRC.glob("*.swift"))
assert swift_files, "no Swift sources found"
for path in swift_files:
    check_swift_delimiters(path)

app = SRC / "GoodNotesBetaV161App.swift"
assert app.is_file(), "V161 app entry file missing"
assert "struct GoodNotesBetaV161App: App" in app.read_text()

notebook = (SRC / "NotebookView.swift").read_text()
zoom = (SRC / "ZoomViewFeature.swift").read_text()
tess = (SRC / "MetalStrokeTessellator.swift").read_text()
shaders = (SRC / "MetalInkShaders.swift").read_text()
grain = (SRC / "PencilGrain.swift").read_text()
templates = (SRC / "PageTemplatesFeature.swift").read_text()
passive = (SRC / "MultiPageDocument.swift").read_text()
settings = (SRC / "TemplateSettingsWindows.swift").read_text()
overlay = (SRC / "MoreTemplatesOverlayView.swift").read_text()

# ---- V161 P1: the physics-contract regions are PURE physics again ----
# This statically encodes the CI contract of check_owned_motion.py /
# check_owned_step.py: the regions they extract must only reference symbols
# the test harness provides (or stdlib math).
step_region = notebook[notebook.index("    private func ownedSpring("):
                       notebook.index("    func viewForZooming(",
                                      notebook.index("    private func ownedSpring("))]
motion_spring = notebook[notebook.index("    private func ownedSpring("):
                         notebook.index("    @objc private func stepOwnedMotion(")]
BANNED = ["pageSize", "canvasRect", "DispatchQueue", "paperMotion",
          "syncFingerScrollViewGeometry", "livePageScreenFrame",
          "renderMetalPageRectInSelf", "isMetalEngineActive",
          "coldStartAnchor", "retryColdStartAnchor"]
for tag, region in (("step", step_region), ("motion-spring", motion_spring)):
    for banned in BANNED:
        assert banned not in region, \
            f"the {tag} physics region references `{banned}` — the harness cannot compile it"
assert "private static let ownedOverLimitReturnOmega: CGFloat = 15" in step_region, \
    "the omega constant is declared INSIDE both contract regions (V157 left it outside)"
assert "Self.ownedOverLimitReturnOmega" in step_region

# ---- V161 P1: THE one paper anchor ----
assert "private var paperModelAnchorPending = true" in notebook
assert "private var paperModelAnchorRetryScheduled = false" in notebook
assert "private func anchorPaperModelCanonical(allowInsetSettle: Bool = true) -> Bool" in notebook
assert "private func anchorPaperModelForGestureIfNeeded()" in notebook
assert "private func anchorPaperModelAtIdleIfNeeded()" in notebook
assert "private func schedulePaperModelAnchorRetry()" in notebook
assert notebook.count("anchorPaperModelForGestureIfNeeded") == 2, \
    "the gesture entry hooks in exactly once — from `beginOwnedNavigation`"
assert notebook.count("anchorPaperModelAtIdleIfNeeded") == 3, \
    "the idle entry is called from layoutSubviews AND re-armed by the retry gate"
assert "private var coldStartAnchorDone" not in notebook, \
    "the V157/V159 anchor pair is fully replaced — one system, no exceptions"
assert "func scheduleColdStartAnchorIfNeeded" not in notebook
assert "self.coldStartAnchorDone" not in notebook
# The canonical chain runs the FULL sync, and the flag flips off only at its end.
chain = notebook[notebook.index("private func anchorPaperModelCanonical"):
                 notebook.index("private func anchorPaperModelForGestureIfNeeded")]
assert "syncFingerScrollViewGeometry()" in chain
assert "settleFingerScrollViewInsets(animated: false)" in chain
assert "paperMotion.setCurrent(frame, notify: false)" in chain
assert "adoptFingerScrollViewState(fingerScrollView, allowsHighResolutionRefresh: true)" in chain
assert "paperModelAnchorPending = false\n        return true" in chain, \
    "the pending flag flips off exclusively after the whole chain succeeded"
# Both "never anchored" bail-outs publish the live geometry instead of skipping.
assert "_ = anchorPaperModelCanonical(allowInsetSettle: false)" in notebook, \
    "the takeover and the native follower fall back to the canonical anchor"
assert 'var rect = nativePresentationPageFrame()' in notebook, \
    "the native release follower samples a rect it can repair when never anchored"
assert "V161: a takeover must COMMIT" in notebook, \
    "the takeover commits the displayed rect before the live consumers take over"

# ---- V161 P1 (carried over): stronger/faster pull-back constants ----
assert "private static let ownedOverLimitReturnOmega: CGFloat = 15" in notebook, \
    "the over-limit return spring runs at omega 15 (V159: strongest pull-back)"
assert "omega: CGFloat = 17" in notebook, "the default spring omega is 17 (V159)"
assert "duration: 0.17" in notebook, "the resting-inset settle runs in 0.17 s (V159)"
assert "private func syncFingerScrollViewGeometry()" in notebook
assert "self.syncFingerScrollViewGeometry()" in notebook or \
       "        syncFingerScrollViewGeometry()" in notebook, \
    "the canonical chain runs the FULL geometry sync, never a partial one"

# ---- V161 P2: ONE solid-line mapping rule for BOTH return-line surfaces ----
assert "private func solidReturnLineX(documentX: CGFloat, docRect: CGRect, width: CGFloat," in zoom
assert zoom.count("solidReturnLineX(documentX:") >= 3, \
    "the visible-area canvas AND the advance strip share the one mapping rule"
assert "func addSolidLine(documentX: CGFloat, pinLeft: Bool)" in zoom, \
    "the strip draws both lines through the shared rule (V159 liesBehind/liesAhead replaced)"
assert "lineDashPattern" not in zoom, \
    "no dashed line may exist in the zoom panel (V159/V161)"
assert zoom.count("layoutBluePreview()") >= 3, \
    "the strip relayouts unconditionally and re-feeds its lines"
assert "zoomViewPanel.updateAutoAdvanceReturnLines(docRect: stripDoc," in notebook
assert "let lineTop = y2 > y1 ? y1 : 0" in zoom, \
    "a degenerate Y span no longer wipes the visible-area lines"

# ---- P2b: pencil-down re-sync, overlay gate, live-stroke slice guard (V159) ----
assert "let writingOnSecondaryPage = isZoomAreaDrawing &&" in notebook
assert "// V159 (P2b): FULL projection re-sync the moment the pencil lands." in notebook
assert "if isZoomAreaDrawing, zoomViewPanel.committedImageView.image != nil {" in notebook
assert "zoomBakedPageCache[idx]?.revision == rev" in notebook

# ---- P2c: persistent retry, live measurement, actual zoom scale (V159) ----
assert "private func ensureZoomBoxVisibleInOverview(animated: Bool, attempt: Int = 0)" in notebook
assert "if motionBlocked, attempt < 8, !zoomBoxVisibilityRetryPending {" in notebook
assert "doc = liveDocumentScreenFrame(from: fingerScrollView)" in notebook
assert "let curZoom = max(0.5, fingerScrollView.zoomScale)" in notebook
assert "allowRetry" not in notebook

# ---- P4: one spring system for pan AND zoom (V159) ----
assert "max(1, fingerScrollView.zoomScale))" in notebook
assert "let zoomOutOfRange = z < 1 - 0.0005 || z > effectiveMaximumZoom + 0.0005" in notebook
assert "let zoomOmega = zoomOutOfRange ? CGFloat(19) : CGFloat(17)" in notebook
assert notebook.count("Self.ownedOverLimitReturnOmega") >= 5
assert "// V159 (P4): latch the over-limit fact on EVERY fingers-driven" in notebook
assert "// V159 (P4): same latch as the pinch path" in notebook

# ---- P5: the tiled template view is reused, never replaced (V159/V160) ----
assert "activePaperTemplateView.template = newTemplate" in notebook
assert "// V159 (P5): the user's suggested fix" in notebook
assert "// V159 (P5): REUSE the tiled backing" in passive
assert "templateView.template = template" in passive
assert "tiled.clearContents()" not in templates
assert "setNeedsDisplay()" in templates

# ---- V161 P6: the speech bubbles are back — with a WORKING close button ----
assert "private var settingsBubble: AccessoryBubble?" in overlay, \
    "Größe / Ausrichtung / Dicke ride the app's proven arrow-bubble chrome again"
assert "let window = makeWindow(true)" in overlay, \
    "the hosted content window (title + liquid-glass close) fills the bubble"
assert "makeWindow(false)" not in overlay, \
    "the V159 classic card presentation is gone — it was NOT the behaviour of the other windows"
assert "window.present(in: self)" not in overlay
assert "window.onClose = { [weak self] in" in overlay, \
    "the Kreuz-Knopf is WIRED — V157's dead close button is fixed"
assert "@objc private func settingsBubbleSwipedDown" in overlay
assert "swipe.direction = .down" in overlay, \
    "a downward swipe dismisses the bubble when its content does not scroll"
assert "var onRequestHostedSettingsPanel" not in overlay
assert "showOverlaySettingsPanel" not in notebook
assert "@objc private func swipeDismissed(_ gesture: UISwipeGestureRecognizer)" in settings, \
    "the classic window class keeps its downward-swipe dismissal"

# ---- P7: particle spacing follows the lead width, one oval per hatch (V159) ----
assert "var leadWidthPacked: UInt32 = 0" in shaders
assert "static func packLeadWidth(_ width: CGFloat) -> UInt32" in shaders
assert "uint leadWidthPacked;" in shaders
assert "float leadWidth;" in shaders
assert "thinFloor = mix(0.86f, 0.52f, smoothstep(1.2f, 6.5f, leadWidth))" in shaders
assert tess.count("packLeadWidth(baseWidth)") == 12
assert "let mergeDist = max(0.35, width * 0.35)" in tess
assert "let thinLead = max(0, min(1, (7.0 - diameter) / 5.5))" in grain

print("check_v161: all V161 source contracts passed")