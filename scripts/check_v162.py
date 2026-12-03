#!/usr/bin/env python3
"""V162 source contracts (V161 contracts carried over plus V162 fixes).

V162 fixes:
- P1 (Pan/Zoom, A5 cold-start & return physics):
  - `primeCanvasGeometryOnWindowAttach()` invokes `anchorPaperModelAtIdleIfNeeded()`.
  - `anchorPaperModelCanonical` forces `fingerScrollView.layoutIfNeeded()`.
  - `ownedRubber`/`ownedUnrubber`/`ownedRubberVelocity` use native 0.55 / full-dimension curve.
  - `handleOwnedPinch(.ended)` only yields to pan when `pan.numberOfTouches > 0`;
    `handleOwnedPan(.ended)` checks `pinch.numberOfTouches >= 2` and anchors over-zoom return.
- P2 (Mid-scroll page focus switching):
  - `switchActivePage` commits `metalPageScene.setCommittedStrokes` BEFORE atomic presentation
    and preserves `metalCompositingNavigation = true` during finger navigation.
  - `refreshIncomingPageInkAfterFocusSwitch` skips redundant Metal renders and avoids
    `forceRefresh: true` during finger navigation; `captureOutgoingPageSnapshotIfNeeded`
    avoids synchronous CPU fallback rendering mid-scroll.
- P3 (Colored pencil):
  - Fixed inverted `thinFloor` (`0.28f` thin -> `0.52f` thick) in `MetalInkShaders.swift`.
  - Softened `PencilGrain.pressureVisibilityGate` (`0.38...1.0`) so light pressure stays visible.
  - Hover preview respects `ink.pencilPressure` and `ink.pencilTilt`.
- P4/P5 (Zoom View & Return Lines):
  - `ZoomOverviewOverlayView` renders `marginLineLayer`/`rightMarginLineLayer` above `boxLayer`.
  - `ZoomViewPanelView.refreshAutoAdvanceReturnLines` always guarantees both solid return lines.
- P6 (Template Settings Windows):
  - `presentSettingsWindow` calls `bubble.pinAnimationToPointer()`.
  - `dismissSettingsWindow` scales down toward pointer and disables interaction while closing.
"""
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))
from check_v143 import check_swift_delimiters  # noqa: E402

VERSION = (ROOT / "VERSION").read_text().strip()
assert VERSION == "162", f"VERSION must be 162, got {VERSION}"

SRC = ROOT / "GoodNotesBetaV162.swiftpm" / "Sources"
assert SRC.is_dir(), f"missing source directory {SRC}"

swift_files = sorted(SRC.glob("*.swift"))
assert swift_files, "no Swift sources found"
for path in swift_files:
    check_swift_delimiters(path)

app = SRC / "GoodNotesBetaV162App.swift"
assert app.is_file(), "V162 app entry file missing"
assert "struct GoodNotesBetaV162App: App" in app.read_text()

notebook = (SRC / "NotebookView.swift").read_text()
zoom = (SRC / "ZoomViewFeature.swift").read_text()
tess = (SRC / "MetalStrokeTessellator.swift").read_text()
shaders = (SRC / "MetalInkShaders.swift").read_text()
grain = (SRC / "PencilGrain.swift").read_text()
templates = (SRC / "PageTemplatesFeature.swift").read_text()
passive = (SRC / "MultiPageDocument.swift").read_text()
settings = (SRC / "TemplateSettingsWindows.swift").read_text()
overlay = (SRC / "MoreTemplatesOverlayView.swift").read_text()

# ---- P1: physics-contract regions remain pure physics ----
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
assert "private static let ownedOverLimitReturnOmega: CGFloat = 15" in step_region
assert "Self.ownedOverLimitReturnOmega" in step_region

# ---- P1: A5 cold-start anchoring + 0.55 rubber band + pan/pinch handover ----
assert "private var paperModelAnchorPending = true" in notebook
assert "private var paperModelAnchorRetryScheduled = false" in notebook
assert "private func anchorPaperModelCanonical(allowInsetSettle: Bool = true) -> Bool" in notebook
assert "private func anchorPaperModelForGestureIfNeeded()" in notebook
assert "private func anchorPaperModelAtIdleIfNeeded()" in notebook
assert "private func schedulePaperModelAnchorRetry()" in notebook
assert notebook.count("anchorPaperModelForGestureIfNeeded") == 2
assert notebook.count("anchorPaperModelAtIdleIfNeeded") == 4, \
    "idle entry called from primeCanvasGeometryOnWindowAttach, layoutSubviews, and retry gate"
assert "private var coldStartAnchorDone" not in notebook
chain = notebook[notebook.index("private func anchorPaperModelCanonical"):
                 notebook.index("private func anchorPaperModelForGestureIfNeeded")]
assert "syncFingerScrollViewGeometry()" in chain
assert "fingerScrollView.layoutIfNeeded()" in chain
assert "settleFingerScrollViewInsets(animated: false)" in chain
assert "paperMotion.setCurrent(frame, notify: false)" in chain
assert "adoptFingerScrollViewState(fingerScrollView, allowsHighResolutionRefresh: true)" in chain
assert "paperModelAnchorPending = false\n        return true" in chain

rubber_region = notebook[notebook.index("    private func ownedRubber("):
                         notebook.index("    private func ownedRebasePan(")]
assert "excess * 0.55 * d / (d + 0.55 * abs(excess))" in rubber_region
assert "dimension * 0.55" not in rubber_region
assert "pan.numberOfTouches > 0" in notebook
assert "pinch.numberOfTouches >= 2" in notebook
assert "private static let ownedOverLimitReturnOmega: CGFloat = 15" in notebook
assert "omega: CGFloat = 17" in notebook
assert "duration: 0.17" in notebook

# ---- P2: mid-scroll focus switching ----
switch_body = notebook[notebook.index("    private func switchActivePage("):
                       notebook.index("        if scrollToVisible && pageSize.width > 0",
                                      notebook.index("    private func switchActivePage("))]
assert "metalPageScene.setCommittedStrokes(page.strokes," in switch_body
assert "renderMetalPageRectInSelf(livePageScreenFrame(), syncWithTransaction: true)" in switch_body
refresh_body = notebook[notebook.index("    private func refreshIncomingPageInkAfterFocusSwitch()"):
                        notebook.index("    private func updateActivePageFocusDuringScroll()")]
assert "updateVisiblePassivePages(forceRefresh: !isFingerNavigationActive)" in refresh_body
capture_body = notebook[notebook.index("    private func captureOutgoingPageSnapshotIfNeeded("):
                        notebook.index("    private func switchActivePage(")]
assert "if isFingerNavigationActive {" in capture_body

# ---- P4/P5: return lines & Zoom View ----
assert "private func solidReturnLineX(documentX: CGFloat, docRect: CGRect, width: CGFloat," in zoom
assert zoom.count("solidReturnLineX(documentX:") >= 3
assert "func addSolidLine(documentX: CGFloat, pinLeft: Bool)" in zoom
assert "lineDashPattern" not in zoom
assert zoom.count("layoutBluePreview()") >= 3
assert "zoomViewPanel.updateAutoAdvanceReturnLines(docRect: stripDoc," in notebook
assert "let lineTop = y2 > y1 ? y1 : 0" in zoom
assert zoom.index("layer.addSublayer(boxLayer)") < zoom.index("layer.addSublayer(marginLineLayer)")
assert zoom.index("layer.addSublayer(boxLayer)") < zoom.index("layer.addSublayer(rightMarginLineLayer)")
assert "let writingOnSecondaryPage = isZoomAreaDrawing &&" in notebook
assert "if isZoomAreaDrawing, zoomViewPanel.committedImageView.image != nil {" in notebook
assert "private func ensureZoomBoxVisibleInOverview(animated: Bool, attempt: Int = 0)" in notebook

# ---- P5: tiled template view reused ----
assert "activePaperTemplateView.template = newTemplate" in notebook
assert "templateView.template = template" in passive
assert "tiled.clearContents()" not in templates
assert "setNeedsDisplay()" in templates

# ---- P6: template settings bubbles ----
assert "private var settingsBubble: AccessoryBubble?" in overlay
assert "let window = makeWindow(true)" in overlay
assert "makeWindow(false)" not in overlay
assert "window.onClose = { [weak self] in" in overlay
assert "bubble.pinAnimationToPointer()" in overlay
assert "bubble.isUserInteractionEnabled = false" in overlay
assert "bubble.transform = CGAffineTransform(scaleX: 0.86, y: 0.86)" in overlay
assert "@objc private func settingsBubbleSwipedDown" in overlay
assert "swipe.direction = .down" in overlay
assert "@objc private func swipeDismissed(_ gesture: UISwipeGestureRecognizer)" in settings

# ---- P3: colored pencil grain & light-pressure visibility ----
assert "var leadWidthPacked: UInt32 = 0" in shaders
assert "static func packLeadWidth(_ width: CGFloat) -> UInt32" in shaders
assert "uint leadWidthPacked;" in shaders
assert "float leadWidth;" in shaders
assert "thinFloor = mix(0.28f, 0.52f, smoothstep(1.2f, 6.5f, leadWidth))" in shaders
assert tess.count("packLeadWidth(baseWidth)") == 12
assert "let mergeDist = max(0.35, width * 0.35)" in tess
assert "let thinLead = max(0, min(1, (7.0 - diameter) / 5.5))" in grain
assert "return 0.38 + 0.62 * smooth" in grain
assert "pressureEnabled: pencilPressureEnabled" in notebook
assert "tiltEnabled: pencilTiltEnabled" in notebook

print("check_v162: all V162 source contracts passed")
