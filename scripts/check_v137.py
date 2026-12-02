#!/usr/bin/env python3
"""Static contract & delimiter-balance verification for GoodNotesBetaV137."""

from __future__ import annotations

import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
APP_DIR = ROOT / "GoodNotesBetaV137.swiftpm"
SRC_DIR = APP_DIR / "Sources"


def read(path: pathlib.Path) -> str:
    assert path.is_file(), f"Missing file: {path}"
    return path.read_text(encoding="utf-8")


def check_swift_delimiters(path: pathlib.Path) -> None:
    """Balance (), [], {} while respecting strings and nested comments."""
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
        if block_comment_depth:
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
        if ch == '"' or (ch == "#" and nxt == '"'):
            hashes = 0
            j = i
            while j < n and src[j] == "#":
                hashes += 1
                j += 1
            if j < n and src[j] == '"':
                if src[j:j + 3] == '"""':
                    i = j + 3
                    closing = '"""' + ("#" * hashes)
                    while i < n:
                        if src[i] == "\n":
                            line += 1
                            i += 1
                        elif src[i] == "\\" and hashes == 0 and i + 1 < n:
                            i += 2
                        elif src[i:i + len(closing)] == closing:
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
                    if interp_depth:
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
                    if src[i:i + len(interp_prefix)] == interp_prefix:
                        interp_depth = 1
                        i += len(interp_prefix)
                        continue
                    if src[i] == "\\" and hashes == 0 and i + 1 < n:
                        i += 2
                        continue
                    if src[i:i + len(closing)] == closing:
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
    assert read(ROOT / "VERSION").strip() == "137", "VERSION must be 137"
    assert APP_DIR.is_dir(), "GoodNotesBetaV137.swiftpm must exist"
    nb = read(SRC_DIR / "NotebookView.swift")
    metal = read(SRC_DIR / "MetalVectorCanvasView.swift")
    app = read(SRC_DIR / "GoodNotesBetaV137App.swift")

    # V137 native rubber-band/zoom-bounce fix: follow the real presentation
    # rectangle, never mirror a guessed CAAnimation and never write the final
    # model while UIKit animates the paper.
    for needle in [
        "private var nativePaperMotionActive = false",
        "private var nativePaperMotionStableFrames = 0",
        "private var nativePaperMotionSawActivity = false",
        "private func startNativePaperMotionFollowing()",
        "private func tickNativePaperMotion()",
        "private func finishNativePaperMotion()",
        "private func resumeLiveFingerMotionIfNeeded()",
        "private func nativePresentationPageFrame() -> CGRect",
        "nativePaperMotionActive = true",
        "if nativePaperMotionActive {\n            tickNativePaperMotion()",
        "paperMotion.setCurrent(rect, notify: false)",
        "applyPaperMotionFrame(rect)",
        "let model = livePageScreenFrame()",
        "nativePaperMotionStableFrames >= 3",
        "elapsed > 5.0",
        "guard paperMotionOwnsConsumers, !nativePaperMotionActive else { return }",
        "if paperMotionOwnsConsumers || nativePaperMotionActive { return }",
        "guard !paperMotionOwnsConsumers || nativePaperMotionActive else { return }",
        "resumeLiveFingerMotionIfNeeded()",
    ]:
        assert needle in nb, f"Missing V137 native-motion contract: {needle}"

    # V134 ordinary pan/pinch remains the live affine-composited path.
    for needle in [
        "private func liveDocumentScreenFrame(from scrollView: UIScrollView) -> CGRect",
        "private func livePageScreenFrame() -> CGRect",
        "private func adoptFingerScrollViewState(_ scrollView: UIScrollView,",
        "private var isFingerNavigationActive: Bool",
        "metalCompositingNavigation = true",
        "updateMetalNavigationTransform()",
        "private func renderMetalPageRectInSelf(_ rect: CGRect, syncWithTransaction: Bool)",
        "} else if isFingerNavigationActive {\n            return livePageScreenFrame()\n        }",
    ]:
        assert needle in nb, f"Missing V134 compatibility contract: {needle}"

    # App-driven motion (page jumps, sidebar/layout, zoom-box correction) keeps
    # the V136 coordinator and starts from the currently visible frame.
    for needle in [
        "private let paperMotion = PaperMotionCoordinator()",
        "private var paperMotionOwnsConsumers = false",
        "private func applyPaperMotionFrame(_ rect: CGRect)",
        "private func finishPaperMotionIfNeeded()",
        "private func startCanvasOffsetAnimation(from: CGPoint, to: CGPoint,",
        "paperMotion.setCurrent(livePageScreenFrame(), notify: false)",
        "paperMotion.animate(to: targetFrame, duration: duration, beforeWrite: {",
        "paperMotion.animateInCurrentContext(to: targetFrame)",
    ]:
        assert needle in nb, f"Missing coordinator contract: {needle}"

    # Direct offset writers must not fight either motion owner.
    for needle in [
        "private func panCanvasForSqueezeMove(delta: CGPoint)",
        "if paperMotionOwnsConsumers || paperMotion.isAnimating {\n            cancelPaperMotionForGesture()",
        "private func ensureEditingTextBoxVisibleAboveKeyboard(animated: Bool)",
        "private func syncZoomOverviewOverlay()",
        "visibleDocumentScreenFrame",
    ]:
        assert needle in nb, f"Missing direct-writer guard: {needle}"

    # Native release must not render the destination model at gesture end.
    for needle in [
        "let nativeRelease = !isAnimatingPageJump && !paperMotion.isAnimating &&",
        "if nativeRelease {\n                    needsFingerInsetSettle = true\n                    startNativePaperMotionFollowing()",
        "if !nativePaperMotionActive && !paperMotionOwnsConsumers {\n                settleFingerScrollViewInsets(animated: true)",
        "if nativePaperMotionActive || paperMotionOwnsConsumers {",
    ]:
        assert needle in nb, f"Missing native-release handoff: {needle}"

    # The old guessed native animation mirroring is gone.
    for needle in [
        "private func nativePaperAnimation() -> CAAnimation?",
        "private func startPaperMotionForZoomBounce(retarget: Bool = false)",
        "paperMotion.animate(mirroring: native, to: target)",
    ]:
        assert needle not in nb, f"Removed V136 native-mirroring remains: {needle}"

    # One coherent consumer update during motion.
    for needle in [
        "private func updateLaserVisibleRegion()",
        "private func syncRulerOverlayGeometry()",
        "selectionOverlay.paper = rect",
        "pencilKitProjection.setPageFrame(\n                rect, viewport: canvasRect,",
        "if isZoomViewActive { syncZoomOverviewOverlay() }",
        "if editingTextStrokeID != nil { layoutActiveTextEditor() }",
    ]:
        assert needle in nb, f"Missing coherent consumer update: {needle}"

    # The synchronous transactional Metal API remains the rendering primitive.
    assert "func updatePageScreenFrame(" in metal, (
        "MetalVectorCanvasView must retain the synchronous same-transaction path")
    assert "struct GoodNotesBetaV137App: App" in app

    check_swift_delimiters(SRC_DIR / "NotebookView.swift")
    print("OK: V137 native rubber-band/zoom-bounce contract, V134 compatibility, balanced delimiters")
    return 0


if __name__ == "__main__":
    sys.exit(main())
