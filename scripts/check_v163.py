#!/usr/bin/env python3
"""V163 source contracts (V162 invariants carried over plus V163 fixes).

V163 fixes:
- P1 (Pan/Zoom without snap-back):
  - `syncFingerScrollViewGeometry` guards against `!ownedNavigationActive`,
    `ownedMotionLink == nil`, and `ownedGlideLink == nil`.
  - `handleOwnedPan` tracks `ownedPanTouchCount` to neutralize 1<->2 finger centroid jumps.
  - `stableHorizontalSpan` uses continuous `visibleHorizontalSpan(minY:maxY:)`.
  - `scrollViewDidScroll` and `scrollViewDidZoom` yield cleanly to owned navigation/glide.
- P2/P4/P5 (Zoom View & Return Lines & Non-Focused Page Sharpness & Overview Scroll):
  - `autoAdvanceReturnLines` is mounted on `bluePreviewContainer.layer` above `blueTintOverlay`
    (`zPosition = 50`) and refreshed after `setBluePreview`.
  - `onDragMarginLineX` / `onDragRightMarginLineX` derive `marginPageOffset` / `rightMarginPageOffset`
    strictly AFTER `clampMarginLine`.
  - `secondaryZoomPageTemplateView` renders neighboring visible pages sharply with `CATiledLayer`;
    `ensureZoomCommittedSlice` flags `needsCrispUpgrade = true` when magnification exceeds the
    1600px full-page bake; `scheduleZoomVectorCrispUp` uses `max(2.0, window?.screen.scale ?? contentScaleFactor)`.
  - `beginZoomAreaPencilTouch`, `normalizedFromZoomAreaScreenPoint`, and `drawZoomAreaLiveStroke`
    enforce strict per-page bounds and clipping.
  - `ensureZoomBoxVisibleInOverview` uses the unified DisplayLink `startOwnedGlide` and Zoom View
    safe insets in `restingFingerScrollViewInsets`.
- P6 (Template Settings Popovers & Adaptive Bottom Sheets):
  - `TemplateSettingsWindow` uses `preferredWindowSize`, `onContentSizeChange`, `updatePreferredWindowHeight`,
    and unified 54pt chrome with `GlassCloseButton`.
  - `MoreTemplatesOverlayView` supports `usesBottomSheetSettings`, `settingsSheetBackdrop`,
    `layoutSettingsBubble`, `scrollViewWillBeginDragging`, and outside-tap `UIGestureRecognizerDelegate`.
"""
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))
from check_v143 import check_swift_delimiters  # noqa: E402

VERSION = (ROOT / "VERSION").read_text().strip()
assert VERSION == "163", f"VERSION must be 163, got {VERSION}"

SRC = ROOT / "GoodNotesBetaV163.swiftpm" / "Sources"
assert SRC.is_dir(), f"missing source directory {SRC}"

swift_files = sorted(SRC.glob("*.swift"))
assert swift_files, "no Swift sources found"
for path in swift_files:
    check_swift_delimiters(path)

app = SRC / "GoodNotesBetaV163App.swift"
assert app.is_file(), "V163 app entry file missing"
assert "struct GoodNotesBetaV163App: App" in app.read_text()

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

# ---- P1: Pan/Zoom single-owner & centroid jump & continuous horizontal span ----
assert "private var ownedPanTouchCount = 0" in notebook
assert "gesture.numberOfTouches != ownedPanTouchCount" in notebook
assert "!ownedNavigationActive, ownedMotionLink == nil,\n              ownedGlideLink == nil" in notebook
assert "if ownedNavigationActive || ownedMotionLink != nil || ownedGlideLink != nil { return }" in notebook
assert "private func startOwnedGlide(toOffset target: CGPoint, zoom: CGFloat, duration: TimeInterval = 0.26)" in notebook
assert "return layout.visibleHorizontalSpan(minY: bandMinY, maxY: bandMaxY)" in notebook
assert "private var paperModelAnchorPending = true" in notebook
assert "private func anchorPaperModelCanonical(allowInsetSettle: Bool = true) -> Bool" in notebook

rubber_region = notebook[notebook.index("    private func ownedRubber("):
                         notebook.index("    private func ownedRebasePan(")]
assert "excess * 0.55 * d / (d + 0.55 * abs(excess))" in rubber_region
assert "dimension * 0.55" not in rubber_region
assert "pan.numberOfTouches > 0" in notebook
assert "pinch.numberOfTouches >= 2" in notebook

# ---- P2: mid-scroll focus switching ----
switch_body = notebook[notebook.index("    private func switchActivePage("):
                       notebook.index("        if scrollToVisible && pageSize.width > 0",
                                      notebook.index("    private func switchActivePage("))]
assert "metalPageScene.setCommittedStrokes(page.strokes," in switch_body
assert "renderMetalPageRectInSelf(livePageScreenFrame(), syncWithTransaction: true)" in switch_body

# ---- P4/P5: Zoom View return lines, secondary page sharpness, per-page clip, overview glide ----
assert "private func solidReturnLineX(documentX: CGFloat, docRect: CGRect, width: CGFloat," in zoom
assert zoom.count("solidReturnLineX(documentX:") >= 3
assert "func addSolidLine(documentX: CGFloat, pinLeft: Bool)" in zoom
assert "lineDashPattern" not in zoom
assert "autoAdvanceReturnLines.zPosition = 50" in zoom
assert "secondaryZoomPageTemplateView" in zoom and "secondaryZoomPageTemplateView" in notebook
assert zoom.index("layer.addSublayer(boxLayer)") < zoom.index("layer.addSublayer(marginLineLayer)")
assert zoom.index("layer.addSublayer(boxLayer)") < zoom.index("layer.addSublayer(rightMarginLineLayer)")
assert "neededPx > bakedPx * 1.05" in notebook
assert "max(2.0, window?.screen.scale ?? contentScaleFactor)" in notebook
assert "startOwnedGlide(toOffset: finalTarget, zoom: finalZoom, duration: 0.26)" in notebook

drag_left = notebook[notebook.index("zoomOverviewOverlay.onDragMarginLineX"):
                     notebook.index("zoomOverviewOverlay.onDragRightMarginLineX")]
assert drag_left.index("clampMarginLine(") < drag_left.index("marginPageOffset =")
drag_right = notebook[notebook.index("zoomOverviewOverlay.onDragRightMarginLineX"):
                      notebook.index("// Bottom Zoom Panel callbacks")]
assert drag_right.index("clampMarginLine(") < drag_right.index("rightMarginPageOffset =")

draw_live = notebook[notebook.index("private func drawZoomAreaLiveStroke("):
                     notebook.index("private func rulerConstrainedPredictedSamples(")]
assert "zoomPageScreenRect(forPage: activePageIndex, in: bounds.size)" in draw_live
assert "if isZoomAreaDrawing, tool != .lasso, preparedTool != .laser" in notebook
assert "if r.contains(docPt)" in notebook

# ---- P5: tiled template view reused ----
assert "activePaperTemplateView.template = newTemplate" in notebook
assert "templateView.template = template" in passive
assert "tiled.clearContents()" not in templates
assert "setNeedsDisplay()" in templates

# ---- P6: template settings bubbles & bottom sheet ----
assert "private var settingsBubble: AccessoryBubble?" in overlay
assert "private var usesBottomSheetSettings: Bool" in overlay
assert "private let settingsSheetBackdrop = UIView()" in overlay
assert "func scrollViewWillBeginDragging(_ scrollView: UIScrollView)" in overlay
assert "let window = makeWindow(true)" in overlay
assert "makeWindow(false)" not in overlay
assert "window.onClose = { [weak self] in" in overlay
assert "window.onContentSizeChange = { [weak self] in" in overlay
assert "var preferredWindowSize: CGSize" in settings
assert "func updatePreferredWindowHeight(_ height: CGFloat)" in settings
assert "GlassCloseButton" in settings

# ---- P3: colored pencil grain & light-pressure visibility ----
assert "var leadWidthPacked: UInt32 = 0" in shaders
assert "thinFloor = mix(0.28f, 0.52f, smoothstep(1.2f, 6.5f, leadWidth))" in shaders
assert tess.count("packLeadWidth(baseWidth)") == 12
assert "return 0.38 + 0.62 * smooth" in grain
assert "pressureEnabled: pencilPressureEnabled" in notebook
assert "tiltEnabled: pencilTiltEnabled" in notebook

print("check_v163: all V163 source contracts passed")
