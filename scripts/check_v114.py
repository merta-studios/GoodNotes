#!/usr/bin/env python3
"""Static contract & delimiter-balance verification for GoodNotesBetaV114."""

from __future__ import annotations

import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
APP_DIR = ROOT / "GoodNotesBetaV114.swiftpm"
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
    assert read(ROOT / "VERSION").strip() == "114", "VERSION must be 114"
    assert APP_DIR.is_dir(), "GoodNotesBetaV114.swiftpm must exist"

    shaders_src = read(SRC_DIR / "MetalInkShaders.swift")
    tess_src = read(SRC_DIR / "MetalStrokeTessellator.swift")
    scene_src = read(SRC_DIR / "MetalPageScene.swift")
    view_src = read(SRC_DIR / "MetalVectorCanvasView.swift")
    pk_src = read(SRC_DIR / "PencilKitProjectionView.swift")
    nb_src = read(SRC_DIR / "NotebookView.swift")
    zoom_src = read(SRC_DIR / "ZoomViewFeature.swift")
    mp_src = read(SRC_DIR / "MultiPageDocument.swift")

    # 2. MetalInkShaders.swift — Runtime MSL compilation, 6 pipelines, 10 stencil states, paper grain
    for needle in [
        "final class MetalInkContext",
        "device.makeLibrary(source: Self.mslSource",
        "let solidTrianglePipeline: MTLRenderPipelineState",
        "let sdfCapsulePipeline: MTLRenderPipelineState",
        "let crayonRibbonPipeline: MTLRenderPipelineState",
        "let stencilOnlyPipeline: MTLRenderPipelineState",
        "let texturedQuadPipeline: MTLRenderPipelineState",
        "let backdropBlitPipeline: MTLRenderPipelineState",
        "let dsNoteClipWrite: MTLDepthStencilState",
        "let dsHighlighterUnclipped: MTLDepthStencilState",
        "let dsHighlighterClipped: MTLDepthStencilState",
        "let dsFillWindingFrontBack: MTLDepthStencilState",
        "let dsFillCoverUnclipped: MTLDepthStencilState",
        "let dsFillCoverClipped: MTLDepthStencilState",
        "let paperGrainTexture: MTLTexture",
        "vertex CapsuleVertexOut capsule_vertex(",
        "fragment float4 capsule_fragment(",
        "vertex CrayonVertexOut crayon_vertex(",
        "fragment float4 crayon_fragment(",
        "vertex BlitOut blit_vertex(",
    ]:
        assert needle in shaders_src, f"Missing MetalInkShaders contract: {needle}"

    # 3. Shared nib sweptPolygons consumed identically by Metal & Core Graphics
    for nib_file in ["FountainNib.swift", "BrushNib.swift", "MarkerNib.swift", "TapeNib.swift"]:
        nib_src = read(SRC_DIR / nib_file)
        assert "static func sweptPolygons(" in nib_src, f"Missing sweptPolygons in {nib_file}"
        assert "let polygons = sweptPolygons(" in nib_src, f"sweptPath must delegate to sweptPolygons in {nib_file}"

    # 4. MetalStrokeTessellator.swift — Geometry cache, texture cache, all tools & objects
    for needle in [
        "final class MetalCompiledStroke",
        "enum MetalStrokeGeometryCache",
        "static func seedTranslated(",
        "final class MetalTextureCache",
        "enum MetalStrokeTessellator",
        "static func compile(",
        "TextBoxGeometry.boxTransform(",
        "TableGeometry.outerCornerRadius(for: table, in:",
        "FountainNib.sweptPolygons(",
        "BrushNib.sweptPolygons(",
        "MarkerNib.sweptPolygons(",
        "TapeNib.sweptPolygons(",
        "PencilGrain.pressureStrength(",
        "PencilGrain.tiltAmount(",
    ]:
        assert needle in tess_src, f"Missing MetalStrokeTessellator contract: {needle}"

    # 5. MetalPageScene.swift — O(1)/O(K) mutations, batched GPU encoding, sticky-note empty live fix
    for needle in [
        "enum MetalMatrix",
        "final class MetalDynamicArena",
        "final class MetalPageScene",
        "var canUseLiveBackdropCache: Bool",
        "func appendCommittedStroke(",
        "func appendCommittedBatch(",
        "func updateCommittedStrokes(",
        "func applyEraserDiff(",
        "func beginSelectionTransform(",
        "func updateSelectionTransform(",
        "func setLiveOverride(",
        "func setEraserState(",
        "func setGeneralHiddenIDs(",
        "let hasLiveNoteWork =",
        "func encode(",
    ]:
        assert needle in scene_src, f"Missing MetalPageScene contract: {needle}"

    # 6. MetalVectorCanvasView.swift — Viewport CAMetalLayer, 4x memoryless MSAA + 1x fallback,
    #    presentsWithTransaction sync, backdrop cache, offscreen GPU snapshot
    for needle in [
        "override class var layerClass: AnyClass { CAMetalLayer.self }",
        "metalLayer.presentsWithTransaction = syncWithTransaction",
        "let useMemoryless = device.supportsFamily(.apple1)",
        "let useMSAA = ctx.sampleCount > 1",
        "enc.setScissorRect(scissorRect)",
        "encodeFullscreenTextureBlit(enc: enc, ctx: ctx, texture: bTex)",
        "ctx.backdropBlitPipeline",
        "static func renderOffscreenSnapshot(",
        "func releaseBackdropCache()",
    ]:
        assert needle in view_src, f"Missing MetalVectorCanvasView contract: {needle}"
    assert "MetalInkContext.msaaSampleCount" not in view_src, (
        "Must use instance `ctx.sampleCount`, not nonexistent `MetalInkContext.msaaSampleCount`"
    )

    # 7. PencilKitProjectionView.swift — Metal Proxy-Dispatcher bridge
    for needle in [
        "weak var metalScene: MetalPageScene?",
        "var onMetalSceneNeedsRender: ((Bool) -> Void)?",
        "var onMetalLiveStateSyncRequested: (() -> Void)?",
        "MetalStrokeGeometryCache.seedTranslated(pairs, dx: dx, dy: dy, aspect: aspect)",
        "metalScene.setCommittedStrokes(strokes, aspect: activePageAspect)",
        "metalScene.appendCommittedStroke(stroke, aspect: activePageAspect)",
        "metalScene.updateCommittedStrokes(at: indices, in: newSource, aspect: activePageAspect)",
        "metalScene.applyEraserDiff(newOrderedStrokes: newSource, aspect: activePageAspect)",
        "metalScene.setGeneralHiddenIDs(ids)",
        "MetalVectorCanvasView.renderOffscreenSnapshot(",
    ]:
        assert needle in pk_src, f"Missing PencilKitProjectionView Metal bridge: {needle}"

    # 8. NotebookView.swift — All 6 Metal Fast-Paths wired
    for needle in [
        "private let metalPageScene = MetalPageScene()",
        "private let metalCanvasView = MetalVectorCanvasView(frame: .zero)",
        "private let metalZoomAlternateScene = MetalPageScene()",
        "pencilKitProjection.metalScene = metalPageScene",
        "insertSubview(metalCanvasView, aboveSubview: fingerScrollView)",
        "insertSubview(selectionOverlay, aboveSubview: metalCanvasView)",
        "private func syncMetalCanvasGeometry(syncWithTransaction: Bool)",
        "private func startMetalPresentationTracking(duration: TimeInterval)",
        "private func renderMetalCanvases(syncWithTransaction: Bool)",
        "private func syncMetalInteractiveStateAndRender()",
        "metalPageScene.beginSelectionTransform(",
        "metalPageScene.updateSelectionTransform(refTransform, clipNoteID: nil)",
        "metalPageScene.clearLiveStrokes()",
        "metalPageScene.clearEraserState()",
        "zoomViewPanel.metalZoomCanvasView.updatePageScreenFrame(",
        "metalCanvasView.releaseBackdropCache()",
    ]:
        assert needle in nb_src, f"Missing NotebookView V114 Metal fast-path: {needle}"

    # 9. ZoomViewFeature.swift & MultiPageDocument.swift
    assert "let metalZoomCanvasView = MetalVectorCanvasView(frame: .zero)" in zoom_src
    assert "zoomCanvasStage.addSubview(metalZoomCanvasView)" in zoom_src
    assert "MetalVectorCanvasView.renderOffscreenSnapshot(" in mp_src

    # 10. Strict On-Demand IPA workflow untouched
    ipa_trigger = read(ROOT / ".github/ipa-build-trigger.txt").strip()
    assert "114" not in ipa_trigger, ".github/ipa-build-trigger.txt must NOT be bumped without explicit user IPA request"

    # 11. Check balanced delimiters across ALL Swift source files
    swift_files = sorted(SRC_DIR.glob("*.swift"))
    assert len(swift_files) >= 60, f"Expected >= 60 Swift source files, got {len(swift_files)}"
    for path in swift_files:
        check_swift_delimiters(path)

    print(
        f"OK: GoodNotesBetaV114 static contracts & delimiter balance verified "
        f"({len(swift_files)} Swift source files)."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
