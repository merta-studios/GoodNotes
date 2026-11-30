#!/usr/bin/env python3
"""Static contract & delimiter-balance verification for GoodNotesBetaV112."""

from __future__ import annotations

import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
APP_DIR = ROOT / "GoodNotesBetaV112.swiftpm"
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
                # Multiline """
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
                # Single-line string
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
                            # Nested string inside interpolation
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
            assert stack, f"{path.name}:{line}: unmatched closing {ch!r}"
            top_ch, top_line = stack.pop()
            assert top_ch == expected, (
                f"{path.name}:{line}: mismatched closing {ch!r} for {top_ch!r} opened at line {top_line}"
            )
        i += 1

    assert block_comment_depth == 0, f"{path.name}: unclosed block comment"
    assert not stack, f"{path.name}: unclosed delimiters: {stack[:5]}"


def main() -> int:
    # 1. Version & App checks
    assert read(ROOT / "VERSION").strip() == "112", "VERSION must be 112"
    assert APP_DIR.is_dir(), "GoodNotesBetaV112.swiftpm must exist"

    stroke_src = read(SRC_DIR / "Stroke.swift")
    mp_src = read(SRC_DIR / "MultiPageDocument.swift")
    pk_src = read(SRC_DIR / "PencilKitProjectionView.swift")
    nb_src = read(SRC_DIR / "NotebookView.swift")
    ipa_wf = read(ROOT / ".github" / "workflows" / "build-ipa.yml")
    ipa_script = read(ROOT / "scripts" / "build_sideload_ipa.py")
    agents_md = read(ROOT / "AGENTS.md")

    # 2. Problem #1: Zero-CoW hot paths, tile-culled BoundedPKStroke, autoreleasepool, O(1) InkStroke.==
    assert "static func samplesEqualFast" in stroke_src
    assert "withUnsafeBufferPointer" in stroke_src
    assert "static func == (lhs: InkStroke, rhs: InkStroke)" in stroke_src
    assert "pages[activeIdx].strokes[last].samples[index].x" in nb_src
    assert "pages[activeIdx].strokes[lastIdx].samples.append(next)" in nb_src
    assert "pages[activeIdx].strokes[index] = updatedStroke(transformBefore[index])" in nb_src
    assert "pages[activeIdx].strokes[index] = applier(transformBefore[index])" in nb_src

    assert "private struct BoundedPKStroke" in pk_src
    assert "private static let zoomTileSize: CGFloat = 256" in pk_src
    assert "private static let zoomTileMemoryBudget = 64 * 1024 * 1024" in pk_src
    assert "private static let pageProjectionCacheLimit = 4" in pk_src
    assert "private func materializedLayerDrawing(for layer: Int) -> PKDrawing" in pk_src
    assert "private func appendToLayer1BakeSegments(_ entries: [BoundedPKStroke])" in pk_src
    assert "let localDrawing = PKDrawing(strokes: localStrokes)" in pk_src
    assert "autoreleasepool" in pk_src
    assert "autoreleasepool" in mp_src
    assert "committedProjectedStrokes" not in pk_src, "Stale committedProjectedStrokes reference in PencilKitProjectionView"
    assert ".pkDrawing(" not in pk_src, "Stale .pkDrawing segment reference in PencilKitProjectionView"

    # 3. Problem #2: Switched-away page quality & zero hover flicker
    assert "if px <= 1440 { return 1440 }" in mp_src
    assert "func captureCompositeFromZoomTiles(pixelSize: CGSize)" in pk_src
    assert "captureCompositeFromZoomTiles(" in nb_src
    assert "let fastBucket = min(bucket, 1600)" in nb_src
    assert "return (gpuSnap, fastBucket >= bucket)" in nb_src
    assert "clearLegacyLiveInk(includeHandoff: true)" in nb_src
    assert "pencilKitProjection.alpha = 0" in nb_src
    assert "pencilKitProjection.alpha = 1" in nb_src
    assert "dismissActivePageBridge()" in nb_src

    # 4. Problem #3: Eraser freeze eliminated
    assert "debounceDelay: TimeInterval = 0" in pk_src
    assert "if let existing = eraserWorkingStrokes[index], existing.isEmpty { continue }" in nb_src
    assert "debounceDelay: hadHiddenBefore ? 0.025 : 0" in nb_src
    assert "let segMinX = ax < bx ? ax : bx" in stroke_src
    # Ensure setHiddenStrokeIDs does NOT call rebuildProjectedDrawingsFromSource
    m = re.search(r"func setHiddenStrokeIDs\([^)]*\)\s*\{(.*?)^\s*\}", pk_src, re.S | re.M)
    assert m, "Could not locate setHiddenStrokeIDs"
    assert "rebuildProjectedDrawingsFromSource" not in m.group(1), (
        "setHiddenStrokeIDs must be O(1) and MUST NOT call rebuildProjectedDrawingsFromSource"
    )

    # 5. On-demand IPA workflow strictly manual-only & properly configured
    assert "workflow_dispatch:" in ipa_wf
    assert not re.search(r"^\s*(push|pull_request|schedule)\s*:", ipa_wf, re.M), (
        "build-ipa.yml MUST NOT have push, pull_request, or schedule triggers!"
    )
    assert "runs-on: macos-15" in ipa_wf
    assert "actions/upload-artifact@v4" in ipa_wf
    assert "CODE_SIGNING_ALLOWED=NO" in ipa_script
    assert "static let module: Bundle = .main" in ipa_script
    assert "ToolIcons.xcassets" in ipa_script
    assert "build-ipa.yml" in agents_md

    # 6. Delimiter balance on all modified Swift files
    for fname in (
        "GoodNotesBetaV112App.swift",
        "Stroke.swift",
        "MultiPageDocument.swift",
        "PencilKitProjectionView.swift",
        "NotebookView.swift",
    ):
        check_swift_delimiters(SRC_DIR / fname)

    print("V112 contract checks & delimiter balance passed.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
