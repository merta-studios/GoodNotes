#!/usr/bin/env python3
"""Static contract & delimiter-balance verification for GoodNotesBetaV115."""

from __future__ import annotations

import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
APP_DIR = ROOT / "GoodNotesBetaV115.swiftpm"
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
    assert read(ROOT / "VERSION").strip() == "115", "VERSION must be 115"
    assert APP_DIR.is_dir(), "GoodNotesBetaV115.swiftpm must exist"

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
        "if sagitta < 0.14",
        "min(5, max(2, Int(ceil(sqrt(sagitta / 0.16)))))",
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

    # 9. Check balanced Swift delimiters across every Swift source in GoodNotesBetaV115.swiftpm
    swift_files = sorted(SRC_DIR.glob("*.swift"))
    assert len(swift_files) >= 34, f"Expected >=34 Swift sources, found {len(swift_files)}"
    for sf in swift_files:
        check_swift_delimiters(sf)

    print(
        f"GoodNotesBetaV115 verification passed "
        f"({len(swift_files)} Swift files balanced, all V115 Zero-Copy GPU & 120 FPS contracts intact)."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
