#!/usr/bin/env python3
"""Static contract & delimiter-balance verification for GoodNotesBetaV118."""

from __future__ import annotations

import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
APP_DIR = ROOT / "GoodNotesBetaV118.swiftpm"
SRC_DIR = APP_DIR / "Sources"


def read(path: pathlib.Path) -> str:
    assert path.is_file(), f"Missing file: {path}"
    return path.read_text(encoding="utf-8")


def check_swift_delimiters(path: pathlib.Path) -> None:
    """Verify balanced (), [], {} while respecting Swift strings, raw strings, and nested /* */ comments."""
    src = read(path)
    stack: list[tuple[str, int]] = []
    i = 0
    n = len(src)
    line = 1
    block_comment_depth = 0
    in_line_comment = False

    while i < n:
        ch = src[i]
        nxt = src[i + 1] if i + 1 < n else ""

        if ch == "\n":
            line += 1
            in_line_comment = False
            i += 1
            continue

        if in_line_comment:
            i += 1
            continue

        if block_comment_depth > 0:
            if ch == "/" and nxt == "*":
                block_comment_depth += 1
                i += 2
            elif ch == "*" and nxt == "/":
                block_comment_depth -= 1
                i += 2
            else:
                i += 1
            continue

        if ch == "/" and nxt == "/":
            in_line_comment = True
            i += 2
            continue

        if ch == "/" and nxt == "*":
            block_comment_depth = 1
            i += 2
            continue

        # Raw / normal / multiline string literals
        if ch == '"' or (ch == "#" and nxt == '"'):
            hashes = 0
            j = i
            while j < n and src[j] == "#":
                hashes += 1
                j += 1
            if j < n and src[j] == '"':
                if src[j : j + 3] == '"""':
                    i = j + 3
                    closing = '"""' + ("#" * hashes)
                    while i < n:
                        if src[i] == "\n":
                            line += 1
                            i += 1
                        elif src[i] == "\\" and hashes == 0 and i + 1 < n:
                            i += 2
                        elif src[i : i + len(closing)] == closing:
                            i += len(closing)
                            break
                        else:
                            i += 1
                    continue
                i = j + 1
                closing = '"' + ("#" * hashes)
                interp_prefix = "\\" + ("#" * hashes) + "("
                interp_depth = 0
                while i < n:
                    if src[i] == "\n":
                        line += 1
                        i += 1
                        break
                    if interp_depth > 0:
                        if src[i] == "(":
                            interp_depth += 1
                        elif src[i] == ")":
                            interp_depth -= 1
                        elif src[i] == '"':
                            i += 1
                            while i < n and src[i] != "\n":
                                if src[i] == "\\" and i + 1 < n:
                                    i += 2
                                elif src[i] == '"':
                                    i += 1
                                    break
                                else:
                                    i += 1
                            continue
                        i += 1
                        continue
                    if src[i : i + len(interp_prefix)] == interp_prefix:
                        interp_depth = 1
                        i += len(interp_prefix)
                        continue
                    if src[i] == "\\" and hashes == 0 and i + 1 < n:
                        i += 2
                        continue
                    if src[i : i + len(closing)] == closing:
                        i += len(closing)
                        break
                    i += 1
                continue

        if ch in "([{":
            stack.append((ch, line))
        elif ch in ")]}":
            expected = {")": "(", "]": "[", "}": "{"}[ch]
            assert stack, f"{path.name}:{line}: unmatched '{ch}'"
            top, open_line = stack.pop()
            assert top == expected, (
                f"{path.name}:{line}: mismatched '{ch}' closing '{top}' from line {open_line}"
            )
        i += 1

    assert block_comment_depth == 0, f"{path.name}: unclosed block comment"
    assert not stack, f"{path.name}: unclosed delimiters: {stack[:5]}"


def main() -> int:
    # 1. Version & App checks
    assert read(ROOT / "VERSION").strip() == "118", "VERSION must be 118"
    assert APP_DIR.is_dir(), "GoodNotesBetaV118.swiftpm must exist"

    shaders_src = read(SRC_DIR / "MetalInkShaders.swift")
    tess_src = read(SRC_DIR / "MetalStrokeTessellator.swift")
    scene_src = read(SRC_DIR / "MetalPageScene.swift")
    view_src = read(SRC_DIR / "MetalVectorCanvasView.swift")
    sel_src = read(SRC_DIR / "SelectionOverlay.swift")
    pk_src = read(SRC_DIR / "PencilKitProjectionView.swift")
    nb_src = read(SRC_DIR / "NotebookView.swift")
    zoom_src = read(SRC_DIR / "ZoomViewFeature.swift")
    mp_src = read(SRC_DIR / "MultiPageDocument.swift")

    # 2. V115 Lever #1: Persistent Zero-Copy GPU Chunks (committed + selection)
    for needle in [
        "enum StaticBatchKind",
        "var staticBatchKind: StaticBatchKind",
    ]:
        assert needle in tess_src, f"Missing V115 StaticBatchKind contract: {needle}"

    for needle in [
        "final class MetalStaticChunk",
        "static let maxStrokesPerChunk = 128",
        "private var layer1Segments: [Layer1Segment]",
        "private var selectionLayer1Segments: [Layer1Segment]",
        "private func appendSegment(",
        "func drawStaticChunk(",
        "private(set) var structureEpoch: UInt64",
    ]:
        assert needle in scene_src, f"Missing V115 persistent GPU chunk contract: {needle}"

    # 3. V115 Lever #2: Smart GPU Backdrop Cache (>=16 strokes) for live writing + Lasso drag + 2s idle release
    assert "committedEntries.count >= 16" in scene_src, (
        "V115 backdrop cache threshold must be >= 16 (not > 1500)"
    )
    assert "committedEntries.count > 1500" not in scene_src, (
        "Old V114 > 1500 backdrop threshold must be replaced"
    )
    assert "var hasActiveSelectionTransform: Bool" in scene_src, (
        "MetalPageScene must expose hasActiveSelectionTransform for backdrop lifecycle"
    )
    for needle in [
        "backdropIdleReleaseWorkItem",
        "func scheduleBackdropIdleRelease()",
        "func cancelBackdropIdleRelease()",
        "scene.hasActiveSelectionTransform",
    ]:
        assert needle in view_src, f"Missing V115 backdrop lifecycle contract: {needle}"

    # 4. V115 Lever #3: Analytical Fountain & Brush Ribbons + Balanced Catmull-Rom Subdivision
    for needle in [
        "private static func buildFountainRibbon(",
        "private static func buildBrushRibbon(",
        "private static func ellipseSupportOffset(",
        "private static func appendEllipseWedgeJoin(",
        "taperStart: true, taperEnd: true, rgba8: rgba",
        "if sagitta < 0.06",
        "min(8, max(2, Int(ceil(sqrt(sagitta / 0.07)))))",
    ]:
        assert needle in tess_src, f"Missing V115 analytical ribbon / subdivision contract: {needle}"

    # 5. V115 Lever #4: Incremental O(1) Live Stroke Compiler + Separate Predicted Ghost Tail
    for needle in [
        "final class MetalLiveStrokeCompiler",
        "func compileLive(",
        "private func compileIncrementalBallpoint(",
        "static func compilePredictedTail(",
    ]:
        assert needle in tess_src, f"Missing V115 incremental live compiler contract: {needle}"

    for needle in [
        "private let liveCompiler = MetalLiveStrokeCompiler()",
        "func setLiveStroke(",
        "MetalLiveStrokeCompiler.compilePredictedTail(",
    ]:
        assert needle in scene_src, f"Missing V115 scene live-stroke separation contract: {needle}"

    assert "metalPageScene.setLiveStroke(" in nb_src, (
        "NotebookView.syncMetalInteractiveStateAndRender must use separated setLiveStroke"
    )

    # 6. V115 Lever #5a: Zero-CPU GPU CAShapeLayer Lasso Outline Drag
    for needle in [
        "private let gpuOutlineClipLayer = CALayer()",
        "private let gpuOutlineShapeLayer = CAShapeLayer()",
        "private(set) var isGPUOutlineDragActive: Bool = false",
        "func beginGPUOutlineDrag()",
        "func updateGPUOutlineDrag(screenTranslation: CGPoint)",
        "func endGPUOutlineDrag()",
        "if !isGPUOutlineDragActive && !showsSolidBox && !directShape && route.count >= 2",
    ]:
        assert needle in sel_src, f"Missing V115 GPU outline drag contract in SelectionOverlay: {needle}"

    for needle in [
        "selectionOverlay.beginGPUOutlineDrag()",
        "selectionOverlay.updateGPUOutlineDrag(",
        "selectionOverlay.endGPUOutlineDrag()",
    ]:
        assert needle in nb_src, f"Missing V115 GPU outline drag wiring in NotebookView: {needle}"

    # 7. V115 Lever #5b: WWDC Triple-Buffering Semaphore Order + ProMotion 80..120 Hz Range
    sem_idx = view_src.find("inFlightSemaphore.wait(")
    draw_idx = view_src.find("metalLayer.nextDrawable()")
    assert 0 <= sem_idx < draw_idx, (
        "V115 WWDC Triple-Buffering contract violated: inFlightSemaphore.wait() MUST run BEFORE metalLayer.nextDrawable()!"
    )
    assert "CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)" in view_src, (
        "MetalVectorCanvasView DisplayLink must target ProMotion 80..120 Hz"
    )
    assert "CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)" in nb_src, (
        "NotebookView presentation tracking DisplayLink must target ProMotion 80..120 Hz"
    )

    # 8. Core V114 Metal Architecture Regression Contracts
    for needle in [
        "final class MetalInkContext",
        "device.makeLibrary(source: Self.mslSource",
        "let solidTrianglePipeline: MTLRenderPipelineState",
        "let sdfCapsulePipeline: MTLRenderPipelineState",
        "let crayonRibbonPipeline: MTLRenderPipelineState",
        "let stencilOnlyPipeline: MTLRenderPipelineState",
        "let texturedQuadPipeline: MTLRenderPipelineState",
        "let backdropBlitPipeline: MTLRenderPipelineState",
    ]:
        assert needle in shaders_src, f"Missing MetalInkShaders contract: {needle}"

    for needle in [
        "weak var metalScene: MetalPageScene?",
        "MetalStrokeGeometryCache.seedTranslated(pairs, dx: dx, dy: dy, aspect: aspect)",
        "metalScene.appendCommittedStroke(stroke, aspect: activePageAspect)",
    ]:
        assert needle in pk_src, f"Missing PencilKitProjectionView Metal bridge contract: {needle}"

    for needle in [
        "let metalZoomCanvasView = MetalVectorCanvasView(frame: .zero)",
        "zoomCanvasStage.addSubview(metalZoomCanvasView)",
    ]:
        assert needle in zoom_src, f"Missing ZoomViewFeature Metal contract: {needle}"

    assert "MetalVectorCanvasView.renderOffscreenSnapshot(" in mp_src, (
        "MultiPageDocument passive page snapshots must use GPU renderOffscreenSnapshot"
    )

    # 9. V116 (#1..#13) Polish Contracts
    brush_src = read(SRC_DIR / "BrushNib.swift")
    fountain_src = read(SRC_DIR / "FountainNib.swift")
    pencil_src = read(SRC_DIR / "PencilGrain.swift")
    sidebar_src = read(SRC_DIR / "PagesSidebarView.swift")
    templates_src = read(SRC_DIR / "PageTemplatesFeature.swift")
    more_src = read(SRC_DIR / "MoreTemplatesOverlayView.swift")
    app_src = read(SRC_DIR / "GoodNotesBetaV118App.swift")

    # #1 Elastic rubber-band parity for page + Lasso outlines
    for needle in [
        "private func presentationAwarePageFrame()",
        "private var isSettlingKinematics: Bool",
        "usePresentation: isSettlingKinematics",
        "selectionOverlay.paper = presentationAwarePageFrame()",
        "let activeScreenFrame = presentationAwarePageFrame()",
    ]:
        assert needle in nb_src, f"Missing V116 rubber-band parity contract: {needle}"

    # #2/#3 Fountain & Brush ribbon gaps + round hairpins
    for needle in [
        "private static func densifyNibPoints(",
        "private static func densifyNibWidths(",
        "if turnDot < 0.88",
    ]:
        assert needle in tess_src, f"Missing V116 ribbon gap/hairpin contract: {needle}"

    # #4 Colored pencil density + hover parity
    assert "metrics.minorRadius * 0.40" in pencil_src, "V116 pencil stamp spacing must be denser"
    assert "pageFrame: fullPage.width > 1 ? fullPage : nil" in nb_src, (
        "V116 pencil hover must use the page-locked grain frame"
    )
    assert "0.52f, 1.0f, pow(strength, 0.62f)" in shaders_src, (
        "V116 crayon shader must use the denser wax fill curve"
    )

    # #5 Tape shadow as one solid ribbon
    assert "appendTapeRibbonTriangles(" in tess_src, "V116 tape shadow must be one non-overlapping ribbon"

    # #6 Hover parity + start/end profiles
    assert "taperStart: false, taperEnd: false" in nb_src, (
        "V116 fountain hover must not preview the tip taper"
    )
    assert "let minEndTaper: CGFloat = max(0.52, 1.0 - tip * 0.42)" in fountain_src
    assert "let minEndTaper: CGFloat = max(0.52, 1.0 - tip * 0.42)" in tess_src
    assert "hoverWidth" in brush_src, "V116 brush start must ramp from the hover width"

    # #7 Zoom view: elastic pan, near-max start, right return line, auto line height, settings
    for needle in [
        "hasZoomViewBeenActivated",
        "preferMaximumZoom: !hasZoomViewBeenActivated",
        "private func endZoomAreaGesture()",
        "zoomAreaSettleTarget",
        "zoomReturnLinePageDocRect",
        "rightMarginXDoc",
        "zoomAutomaticLineStepNorm",
    ]:
        assert needle in nb_src, f"Missing V116 Zoom View contract: {needle}"

    for needle in [
        "var rightMarginXDoc: CGFloat = 1.0",
        "var autoLineHeightEnabled = true",
        "func applyReturnLineOffsets(toPage page: CGRect)",
        "func rubberBanded(_ rect: CGRect",
        "func effectiveReturnLineStepNorm(",
        "rightMarginLineLayer",
        "onDragRightMarginLineX",
        "Zoom-Ansicht Einstellungen",
        "Rücksprunglinien zurücksetzen",
        "Automatische Zeilenhöhe",
        "automaticStep: CGFloat? = nil",
        "panDeltaPoints",
    ]:
        assert needle in zoom_src, f"Missing V116 Zoom View feature contract: {needle}"

    assert "Zoomansicht zentrieren" not in zoom_src, (
        "V116 must remove the 'Zoomansicht zentrieren' option"
    )
    assert "supportsAutomaticLineHeight" in templates_src
    assert "automaticLineStepMillimeters" in templates_src

    # #8 More templates: "Mit Rand" inversion, nested windows, paper colour circle
    assert 'borderlessLabel.text = "Mit Rand"' in more_src
    assert "func setLeadingSwatch(" in read(SRC_DIR / "EraserControls.swift")
    assert "colorRowButton.setLeadingSwatch(" in more_src
    for needle in [
        "class TemplateSettingsWindow",
        "final class TemplateSizeWindow",
        "final class TemplateOrientationWindow",
        "final class TemplateThicknessWindow",
        "final class TemplateAspectCell",
    ]:
        assert needle in read(SRC_DIR / "TemplateSettingsWindows.swift"), (
            f"Missing V116 nested settings window contract: {needle}"
        )
    assert "openSizeWindow" in more_src and "openOrientationWindow" in more_src
    assert "openThicknessWindow" in more_src

    # #9 Pages sidebar
    for needle in [
        "var onRequestDuplicate: ((Int) -> Void)?",
        "func setControlsLocked(",
        "refreshChevronAppearance()",
        "UIImpactFeedbackGenerator(style: .light).impactOccurred()",
    ]:
        assert needle in sidebar_src, f"Missing V117 sidebar contract: {needle}"
    assert "V116 (#9): Body drags inside a scrollable sheet NEVER dismiss it" in read(
        SRC_DIR / "EraserControls.swift"
    )

    # #10 Smoother multi-page transitions
    assert "usingSpringWithDamping: 1.0," in nb_src and "initialSpringVelocity: 0.06" in nb_src

    # V118: the paper-size confirmation is a native UIAlertController again
    assert "shouldConfirmResize" in more_src
    assert "presentResizeConfirmationAlert" in more_src
    assert "UIAlertController(" in more_src
    assert "scaleExistingContent: Bool = false" in nb_src

    # #12 Draw Shape live outline has no double-alpha circles
    assert "appendRoundStencilStroke(" in tess_src

    # #13 Temporary fake developer console
    dev_src = read(SRC_DIR / "DevConsoleTheater.swift")
    assert "enum DevConsoleTheater" in dev_src
    assert "startSession()" in dev_src
    assert "DevConsoleTheater.startSession()" in app_src

    # 10. V117 (#1..#15) contracts
    zoom_feature_src = zoom_src
    settings_src = read(SRC_DIR / "TemplateSettingsWindows.swift")
    eraser_src = read(SRC_DIR / "EraserControls.swift")
    stroke_src = read(SRC_DIR / "Stroke.swift")

    # #1 System status bar is visible again
    assert ".statusBarHidden()" not in app_src, "V117 must show the system status bar"
    assert "prefersStatusBarHidden" in app_src or "preferredStatusBarStyle" in app_src

    # #2 Text editing: promote to box edit + caret panning
    for needle in [
        "promoteLiveTextEditToBoxEditIfNeeded",
        "enum TextEditDismissReason",
        "func ensureTextCaretVisible(",
        "func panCanvasByScreenShift(",
        "keyboardClearance",
    ]:
        assert needle in nb_src, f"Missing V117 text editing contract: {needle}"

    # #3 Tape shadow: caps are never appended to the swept polygon strip
    tape_src = read(SRC_DIR / "TapeNib.swift")
    assert "static func sweptSections(" in tape_src, "tape shadow needs the cap-free quad strip"
    assert "firstCap" in tape_src

    # #4 Elastic overscroll / zoom bounce presentation tracking
    assert "isZoomBouncing" in nb_src
    for needle in ["startMetalPresentationTracking(duration: 0.30)",
                   "startMetalPresentationTracking(duration: 0.45)",
                   "startMetalPresentationTracking(duration: 0.55)"]:
        assert needle in nb_src, f"Missing V117 elastic tracking contract: {needle}"

    # #5/#8 Brush & fountain seams + the rebuilt fountain nib
    for needle in [
        "static let restNibAngle: CGFloat",
        "static func nibAngle(rotates: Bool, roll: CGFloat)",
        "static func inkFlowFactor(force: CGFloat)",
        "static func insertMidPoint(",
        "static func insertMidValue(",
        "dense.count < 16000",
    ]:
        assert needle in fountain_src or needle in tess_src, (
            f"Missing V117 brush/fountain contract: {needle}"
        )
    assert "FountainNib.nibAngle(" in tess_src, "Metal ribbon must use the shared nib angle"
    assert "FountainNib.inkFlowFactor(" in tess_src, "Metal ribbon must use the ink-flow factor"
    assert "if turnDot < 0.995" in tess_src, "brush ribbon must fill the outer arc on tight turns"

    # #6 Draw Shape shows BOTH translucent outlines again
    assert "Draw Shape keeps BOTH translucent outlines" in nb_src

    # #7 Paper size limits 7..50 cm + fit zoom-out + flicker-free passive pages
    for needle in [
        "static let minimumMillimeters: Double = 70",
        "static let maximumMillimeters: Double = 500",
        "static func limitedMillimeters(width: Double, height: Double)",
        "Runterskaliert",
        "Hochskaliert",
    ]:
        assert needle in templates_src, f"Missing V117 paper limit contract: {needle}"
    assert "private var effectiveMinimumZoom: CGFloat" in nb_src
    assert "fingerScrollView.minimumZoomScale = effectiveMinimumZoom" in nb_src
    assert "only now — correct frame, correct paper, correct template" in nb_src
    assert "let slotChangedPage = slot.pageIndex != idx" in nb_src

    # #9/#10/#11 Colored pencil ends + tighter particles, pen stabilisation, double underline
    assert "let rimAcross: Float = 0.90" in tess_src
    assert "smoothstep(0.84f, 1.0f, absAcross)" in shaders_src
    assert "finalized: Bool = false" in nb_src
    assert "let settleLimit = finalized ? count : max(2, count - 3 * radius - 4)" in nb_src
    assert "func applyDoubleUnderlineSnapIfDetected(" in nb_src
    assert "private func insertionIndex(in entry: CategorySectionEntry, atX x: CGFloat) -> Int" in more_src

    # #12 Zwischenablage + fitting paste
    assert ('("Zwischenablage"' in templates_src)
    assert "onPasteClipboardImage" in templates_src
    assert "clipboardObjectsFromSystemPasteboard" in nb_src

    # #9 Sidebar: bookmark button, custom menu, end tile, screen-centred toasts
    for needle in [
        "var isBookmarked: Bool = false",
        "var onToggleBookmark: ((Int, Bool) -> Void)?",
        "func showCustomPageMenu(for index: Int, from source: UIView)",
        "private let endTileButton = UIButton(type: .custom)",
        "private func refreshVisiblePageIndices()",
    ]:
        assert needle in sidebar_src or needle in stroke_src, (
            f"Missing V117 sidebar contract: {needle}"
        )
    assert "B01BookmarkFilledBlack" in sidebar_src and "B01BookmarkRemoveRed" in sidebar_src
    assert "func screenCentredNoticeRect(" in nb_src
    assert "restrictsSheetDismissToGrabber" in eraser_src

    # #10 Speech-bubble sub windows + unfilled format previews
    assert "func present(in host: UIView)" in settings_src
    assert "bubbleTail" not in settings_src
    assert "V118 fix: the size previews are real paper tiles again" in settings_src

    # #12 Millimetre paper margin
    assert "V117 (#12): millimetre paper looked" in templates_src

    # 10. V118 contracts
    assert "hoverCrayonForce" in nb_src, "crayon hover preview must mirror the drawn stroke"
    assert "let fountainHoverForce: CGFloat = 0.28" in nb_src
    assert "let brushHoverForce: CGFloat = 0.24" in nb_src
    assert "let minor: CGFloat = 1 - 0.45 * oval" in fountain_src
    assert "let minorRatio: CGFloat = 1 - 0.45 * oval" in tess_src
    assert "let settleStart = max(1, count - 2 * radius - 2)" in nb_src
    assert "0.92" in nb_src and "effectiveMinimumZoom" in nb_src
    assert "func requiredContentHeight() -> CGFloat" in templates_src
    assert "onBubbleSizeChange" in templates_src and "onBubbleSizeChange?()" in templates_src
    assert "nudgeZoomBoxOntoRightEdgeIfNeeded" in nb_src
    assert "leadingSwatchIsTrailing = true" in more_src or "leadingSwatchIsTrailing" in eraser_src
    assert "func presentResizeConfirmationAlert(" in more_src
    assert "func commitConfirmedDescriptor(" in more_src
    assert "inlineConfirmOverlay" not in more_src
    assert "positionCard" in settings_src
    assert "func pasteClipboardImageIntoPage()" in nb_src
    assert "let noun = fromMenu ? \"Favorit\" : \"Lesezeichen\"" in nb_src
    assert "let addPanelOpen = (self.penPanel is AddPagePopoverViewController)" in nb_src
    assert "func snappedLeg(_ leg: (CGPoint, CGPoint)) -> (CGPoint, CGPoint)" in nb_src
    # presentation settle must carry the selection over the whole bounce
    assert "selectionOverlay.paper = presFrame" in nb_src

    # 9. Check balanced Swift delimiters across every Swift source in GoodNotesBetaV118.swiftpm
    swift_files = sorted(SRC_DIR.glob("*.swift"))
    assert len(swift_files) >= 34, f"Expected >=34 Swift sources, found {len(swift_files)}"
    for sf in swift_files:
        check_swift_delimiters(sf)

    print(
        f"GoodNotesBetaV118 verification passed "
        f"({len(swift_files)} Swift files balanced, all V115 Zero-Copy GPU & 120 FPS contracts intact, "
        f"all V116/V117 contracts and the new V118 fixes)."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
