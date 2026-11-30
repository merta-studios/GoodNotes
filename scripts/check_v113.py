#!/usr/bin/env python3
"""Static contract & delimiter-balance verification for GoodNotesBetaV113."""

from __future__ import annotations

import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
APP_DIR = ROOT / "GoodNotesBetaV113.swiftpm"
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
    assert read(ROOT / "VERSION").strip() == "113", "VERSION must be 113"
    assert APP_DIR.is_dir(), "GoodNotesBetaV113.swiftpm must exist"

    vec_src = read(SRC_DIR / "VectorStrokeCache.swift")
    pk_src = read(SRC_DIR / "PencilKitProjectionView.swift")
    nb_src = read(SRC_DIR / "NotebookView.swift")
    mp_src = read(SRC_DIR / "MultiPageDocument.swift")
    ipa_wf = read(ROOT / ".github" / "workflows" / "build-ipa.yml")
    agents_md = read(ROOT / "AGENTS.md")

    # 2. Vector-crisp committed rendering (zero Mini-Pixel / zero CIUnsharpMask)
    assert "struct CachedVectorStroke: @unchecked Sendable" in vec_src
    assert "enum VectorStrokeCache" in vec_src
    assert "static func seedTranslated(" in vec_src
    assert "static func renderTileImage(" in vec_src
    assert "static func drawEntries(" in vec_src
    assert "TileImageSharpener" not in pk_src, "Grainy CIUnsharpMask TileImageSharpener must be removed!"
    assert "magnificationFilter = .linear" in pk_src
    assert "minificationFilter = .trilinear" in pk_src
    assert "magnificationFilter = scale >= screenScale ? .nearest" not in pk_src
    assert "zoomTileSupersampling: CGFloat = 1.25" in pk_src
    assert "DispatchQueue.concurrentPerform" in pk_src, "Multi-core parallel tile rasterization required!"
    assert "VectorStrokeCache.entry(" in mp_src, "Passive pages must share VectorStrokeCache for crispness!"

    # 3. True O(K) Lasso Drop & 2D Tile Spatial Grid
    assert "private var tileGridBuckets:" in pk_src
    assert "private var vectorSlotByID:" in pk_src
    assert "func updateCommittedStrokes(" in pk_src
    assert "func applyCommittedEraserDiff(" in pk_src
    assert "private func updateStrokeIndexInPlace(" in nb_src
    assert "strokeSpatialFingerprintCache" in nb_src
    assert "pencilKitProjection.updateCommittedStrokes(" in nb_src

    # 4. Zero-Flicker 1-in-flight + 1-coalesced-pending pipeline & guarded safety timers
    assert "if inFlightBakeGeneration != nil {" in pk_src
    assert "if hasQueuedFollowUp {" in pk_src
    assert "scheduleLassoTransformSwapSafetyFallback(" in nb_src
    assert "schedulePrecisionEraserSwapSafetyFallback(" in nb_src
    assert "scheduleActivePageBridgeSafetyFallback(" in nb_src
    assert "self.pencilKitProjection.hasPendingTileRefresh && CACurrentMediaTime() < deadline" in nb_src

    # 5. Fast 120 FPS Eraser (O(|changedIDs|) hidden tracking + clip culling + O(K) lift)
    assert "tableStrokeIDs" in pk_src and "nonInkObjectIDs" in pk_src
    assert "eraserWorkingNormBounds" in nb_src
    assert "if !screenBounds.intersects(clipRect) { continue }" in nb_src
    assert "pencilKitProjection.applyCommittedEraserDiff(" in nb_src
    m = re.search(r"func setHiddenStrokeIDs\([^)]*\)\s*\{(.*?)^\s*\}", pk_src, re.S | re.M)
    assert m, "Could not locate setHiddenStrokeIDs"
    assert "committedSourceStrokes.contains" not in m.group(1), (
        "setHiddenStrokeIDs MUST be O(|changedIDs|) and not scan committedSourceStrokes!"
    )
    assert "rebuildProjectedDrawingsFromSource" not in m.group(1)

    # 6. On-demand IPA workflow strictly guarded (only workflow_dispatch or .github/ipa-build-trigger.txt)
    assert "workflow_dispatch:" in ipa_wf
    assert "'.github/ipa-build-trigger.txt'" in ipa_wf
    assert not re.search(r"^\s*(pull_request|schedule)\s*:", ipa_wf, re.M), (
        "build-ipa.yml MUST NOT run on pull_request or schedule!"
    )
    assert ".github/ipa-build-trigger.txt" in agents_md

    # 7. Delimiter balance across ALL Swift files in GoodNotesBetaV113.swiftpm/Sources
    for swift_file in sorted(SRC_DIR.glob("*.swift")):
        check_swift_delimiters(swift_file)

    print("V113 architecture contracts & full-project Swift delimiter balance passed.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
