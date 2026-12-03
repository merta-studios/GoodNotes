#!/usr/bin/env python3
"""V154 source contracts.

V154 (P1): the over-limit return spring is gentler on the offset axes
           (omega 6.5 instead of 14) so the paper GLIDES back from a large
           comfort-margin overshoot instead of snapping ("springt zurück
           statt zu gleiten"). The zoom spring keeps its stiffness.
V154 (P2): zoom overview — minimum spacing between the two return lines is a
           tiny constant; grips sit at the MIDDLE of the visible line
           segment; box marks are drawn only where the line genuinely runs
           inside the green box (no edge clamp); the panel reset moves both
           lines to the TEMPLATE's standard writing margin; the committed
           slice refreshes after every finished stroke and stale async
           slices are discarded; the live overlay only shows while a pencil
           really draws on a non-primary page; "visible" strictly means
           "not covered by the Zoom panel".
V154 (P3): every focus switch forces the incoming page's ink immediately
           (Metal re-commit + present, PencilKit high-res frame, passive
           slot refresh) — no more bare background until the next gesture.
V154 (P5): the focused page no longer changes mid-scroll. The V110
           didScroll re-focus is REMOVED (it switched pages in the release
           gap while the paper still glided and stalled the ink — the
           recording shows ink frozen off the paper). Refocus happens only
           on a true finger lift with the motion settled.
V154 (P6): template settings (size / orientation / line thickness) open in
           the shared arrow bubble (AccessoryBubble) anchored to their row,
           hosted through `showPenPanel`; tapping the row toggles it closed;
           the bubble never outlives the overlay; the modal hit-test
           exemption keeps the bubble touchable above the modal overlay.
V154 (P7): pencil hatching (Schraffur) opens only under real pressure —
           one pressure-gated tilt shared by hover preview, CG commit,
           Metal ribbon and the PencilKit commit; line ends get a force
           floor in every path; the crayon cap rim is no longer discarded
           by the shader (across 0.985); the tape shadow is a continuous
           ring ribbon instead of overlapping hulls.
These are pure static checks; there is still NO iPad runtime validation here.
"""
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

from check_v143 import check_swift_delimiters  # noqa: E402

VERSION = (ROOT / "VERSION").read_text().strip()
assert VERSION == "154", f"VERSION must be 154, got {VERSION}"

SRC = ROOT / "GoodNotesBetaV154.swiftpm" / "Sources"
assert SRC.is_dir(), f"missing source directory {SRC}"

swift_files = sorted(SRC.glob("*.swift"))
assert swift_files, "no Swift sources found"
for path in swift_files:
    check_swift_delimiters(path)

app = SRC / "GoodNotesBetaV154App.swift"
assert app.is_file(), "V154 app entry file missing"

notebook = (SRC / "NotebookView.swift").read_text()
zoom = (SRC / "ZoomViewFeature.swift").read_text()
grain = (SRC / "PencilGrain.swift").read_text()
tape = (SRC / "TapeNib.swift").read_text()
tess = (SRC / "MetalStrokeTessellator.swift").read_text()
pk = (SRC / "PencilKitProjectionView.swift").read_text()
settings = (SRC / "TemplateSettingsWindows.swift").read_text()
overlay = (SRC / "MoreTemplatesOverlayView.swift").read_text()

# ---- P1: gentle over-limit return spring ----
assert "private static let ownedOverLimitReturnOmega: CGFloat = 6.5" in notebook, \
    "the over-limit return omega must be softened to 6.5"
assert notebook.count("omega: Self.ownedOverLimitReturnOmega") == 2, \
    "both offset axes must use the softened spring; the zoom spring keeps 14"
assert "omega: CGFloat = 14" in notebook, "the zoom spring default must stay untouched"

# ---- P2: zoom overview geometry / slice / overlay gating ----
assert "static let minMarginLineSpacingNorm: CGFloat = 0.004" in zoom, \
    "the return-line minimum spacing must be a tiny shared constant"
assert "handleY = (lineTop + lineBottom) * 0.5" in zoom, \
    "grips must sit at the middle of the visible line segment"
assert "handleY = lineBottom" not in zoom, \
    "the V153 edge grip must be replaced by the centered grip"
assert "screenX <= greenBox.maxX - 1.5 else { return nil }" in zoom, \
    "box marks must be skipped where the line does not genuinely run in the box"
assert "min(greenBox.maxX - 1.5, max(greenBox.minX + 1.5, screenX))" not in zoom, \
    "the V153 edge clamp must be gone"
assert "let panelTop: CGFloat" in notebook, \
    "\"visible\" must mean \"not covered by the Zoom panel\""
assert "panel.onResetMarginLine" in notebook and "standardWritingMarginMM" in notebook, \
    "the reset must target the template's standard writing margin"
assert "syncZoomAreaProjection(forceCommitted: true, allowsHighResolutionRefresh: true)" in notebook, \
    "every finished stroke must refresh the committed zoom slice"

# ---- P3: incoming page ink immediately on focus switch ----
assert "private func refreshIncomingPageInkAfterFocusSwitch()" in notebook
assert notebook.count("refreshIncomingPageInkAfterFocusSwitch()") >= 2, \
    "the focus switch must call the ink refresh"
assert "metalPageScene.setCommittedStrokes(page.strokes," in notebook
assert "updateVisiblePassivePages(forceRefresh: true)" in notebook

# ---- P5: no mid-scroll re-focus; lift-only ----
assert "let dominant = mostVisiblePageIndex()" not in notebook, \
    "the V110 didScroll re-focus must be removed (it stalled ink mid-glide)"
assert "updateActivePageFocusDuringScroll" not in notebook, \
    "no live mid-scroll re-focus helper may remain"
assert "activateCenteredVisiblePageIfIdle()" in notebook, \
    "the at-rest re-focus paths must stay"

# ---- P6: template settings in the shared arrow bubble ----
assert "isHosted: Bool = false" in settings
assert "final class TemplateSettingsBubblePanel: UIViewController, BubbleHostedPanel" in settings
assert "var settingsWindowHost: ((UIViewController & BubbleHostedPanel, UIView) -> Void)?" in overlay
assert "TemplateSettingsBubblePanel(content: window)" in overlay
assert "PopoverChrome.dismiss(panel)" in overlay
assert "overlay.settingsWindowHost" in notebook
assert "penBubble.hitTest(point, with: event) ?? penBubble" in notebook, \
    "the hosted bubble must stay touchable above a modal overlay"
assert "dismissSettingsWindow(animated: false)" in overlay, \
    "the bubble must not outlive the overlay"
# ---- V154 compile fix: no UIView lifecycle API on the UIViewController wrapper ----
assert "override func viewDidMoveToWindow" not in settings, \
    "UIViewController has no viewDidMoveToWindow — that is UIView.didMoveToWindow"
assert "override func viewDidMoveToWindow" not in overlay
assert "onDetached" not in settings and "onDetached" not in overlay, \
    "detachment is pruned synchronously via superview, not via a lifecycle hook"
assert "private func pruneStaleSettingsHost()" in overlay
assert overlay.count("pruneStaleSettingsHost()") >= 4, \
    "every opener and the dismiss path must prune stale hosts first"

# ---- P7: gated hatching, endpoint floors, cap rim, tape ring shadow ----
assert "static func pressureGatedTilt(" in grain
assert "let tilt = pressureGatedTilt(tiltAmount(" in grain, \
    "stampMetrics must gate the tilt so every surface agrees"
assert "isEndpoint ? max(softenedForce, 0.30)" in grain, \
    "the CG commit path must floor the stroke endpoints"
assert "PencilGrain.stampMetrics(" in tess, \
    "the Metal crayon ribbon must reuse the preview's stamp metrics"
assert tess.count("across: 0.985") >= 2, \
    "cap rims must survive the shader's |across| >= 1 discard"
assert "TapeNib.outlineRings(" in tess and "static func outlineRings(" in tape, \
    "the tape shadow ribbon must be built from raw footprint rings"
assert "PencilGrain.pressureGatedTilt(" in pk
assert "idx == keptIndices.first || idx == keptIndices.last" in pk

print(f"OK: V{VERSION} source contracts (no iPad runtime validation)")