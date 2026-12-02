#!/usr/bin/env python3
"""Static contract & delimiter-balance verification for GoodNotesBetaV136."""

from __future__ import annotations

import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
APP_DIR = ROOT / "GoodNotesBetaV136.swiftpm"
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
    assert read(ROOT / "VERSION").strip() == "136", "VERSION must be 136"
    assert APP_DIR.is_dir(), "GoodNotesBetaV136.swiftpm must exist"
    nb = read(SRC_DIR / "NotebookView.swift")
    metal = read(SRC_DIR / "MetalVectorCanvasView.swift")
    app = read(SRC_DIR / "GoodNotesBetaV136App.swift")

    # V136 architecture: one animatable paper-motion owner, no destination
    # fan-out and no per-frame presentation polling for coordinator motion.
    for needle in [
        "private let paperMotion = PaperMotionCoordinator()",
        "private var paperMotionOwnsConsumers = false",
        "private var paperMotionPageJump = false",
        "private func applyPaperMotionFrame(_ rect: CGRect)",
        "private func finishPaperMotionIfNeeded()",
        "private func startPaperMotionForZoomBounce(retarget: Bool = false)",
        "private func pageFrame(forScrollOffset offset: CGPoint,",
        "private var visibleDocumentScreenFrame: CGRect",
        "if paperMotionOwnsConsumers { return }",
        "if paperMotionOwnsConsumers || metalPresTrackDisplayLink != nil { return }",
        "renderMetalPageRectInSelf(rect, syncWithTransaction: true)",
        "paperMotion.onDisplay = { [weak self] rect in",
        "paperMotion.onFinish = { [weak self] in",
    ]:
        assert needle in nb, f"Missing V136 motion contract: {needle}"

    for needle in [
        "private protocol PaperMotionDisplayTarget: AnyObject, CAAnimationDelegate",
        "var paperMotionGeneration: UInt64 { get }",
        "private final class PaperMotionLayer: CALayer",
        "@NSManaged var paperX: CGFloat",
        "@NSManaged var paperY: CGFloat",
        "@NSManaged var paperWidth: CGFloat",
        "@NSManaged var paperHeight: CGFloat",
        "override class func needsDisplay(forKey key: String) -> Bool",
        "override class func defaultValue(forKey key: String) -> Any?",
        "override func action(forKey event: String) -> CAAction?",
        "override func display()",
        "private final class PaperMotionHostView: UIView",
        "override class var layerClass: AnyClass { PaperMotionLayer.self }",
        "private final class PaperMotionCoordinator: NSObject, PaperMotionDisplayTarget",
    ]:
        assert needle in nb, f"Missing PaperMotion layer contract: {needle}"

    # Native animation context/mirroring and generation guards.
    for needle in [
        "private func nativePaperAnimation() -> CAAnimation?",
        "private var hasNativeLayoutAnimation: Bool",
        "func animate(mirroring source: CAAnimation, to rect: CGRect,",
        "func animateInCurrentContext(to rect: CGRect,",
        "animation.setValue(NSNumber(value: generation), forKey: \"paperMotionGeneration\")",
        "if let token = (anim.value(forKey: \"paperMotionGeneration\") as? NSNumber)?.uint64Value,",
        "let token = generation",
        "guard let animation = source?.copy() as? CABasicAnimation else { return nil }",
        "animation.fromValue = (presentation() ?? self).value(forKey: event)",
        "animation.toValue = nil",
        "paperMotionGeneration",
    ]:
        assert needle in nb, f"Missing animation-context contract: {needle}"

    # V134 ordinary pan/pinch compositing must survive untouched.
    for needle in [
        "private func liveDocumentScreenFrame(from scrollView: UIScrollView) -> CGRect",
        "private func livePageScreenFrame() -> CGRect",
        "private func adoptFingerScrollViewState(_ scrollView: UIScrollView,",
        "private func presentationAwarePageFrame() -> CGRect",
        "private var isFingerNavigationActive: Bool",
        "metalCompositingNavigation = true",
        "updateMetalNavigationTransform()",
        "private func renderMetalPageRectInSelf(_ rect: CGRect, syncWithTransaction: Bool)",
    ]:
        assert needle in nb, f"Missing V134 navigation contract: {needle}"

    # Zoom bounce: no final model write, defer inset settle until the motion
    # has landed, then commit once and retry if UIKit is still elastic.
    for needle in [
        "if scrollView.isZoomBouncing {\n            startPaperMotionForZoomBounce(retarget: true)",
        "let zoomBounceOwnsMotion = scrollView.isZoomBouncing || isOverscrollOutOfRange ||",
        "private func scheduleFingerInsetSettleRetry()",
        "fingerInsetSettleRetryCount < 40",
        "if zoomBounceOwnsMotion {\n                // finishPaperMotionIfNeeded performs the settle after the",
        "needsFingerInsetSettle = true",
        "guard !nativeScrollMotionIsRunning,",
        "!fingerScrollView.isZoomBouncing,",
        "!isOverscrollOutOfRange,",
        "private func scheduleFingerInsetSettleRetry()",
        "private func settleFingerScrollViewInsets(animated: Bool)",
        "fingerScrollView.contentInset = targetInsets",
        "self.fingerScrollView.contentOffset = targetOffset",
    ]:
        assert needle in nb, f"Missing zoom-bounce/settle contract: {needle}"

    # Direct offset writers must never fight the coordinator.
    for needle in [
        "private func panCanvasForSqueezeMove(delta: CGPoint)",
        "if paperMotionOwnsConsumers || paperMotion.isAnimating {\n            cancelPaperMotionForGesture()",
        "private func ensureEditingTextBoxVisibleAboveKeyboard(animated: Bool)",
        "paperMotionOwnsConsumers = false\n            paperMotionPageJump = false\n            isAnimatingPageJump = false\n            settlingFingerScrollInsets = false",
        "private func syncZoomOverviewOverlay()",
        "visibleDocumentScreenFrame",
    ]:
        assert needle in nb, f"Missing direct-writer guard: {needle}"

    # App-driven motion (page jumps, sidebar/layout, zoom-box correction) is
    # coordinator-owned and starts from the currently visible frame.
    for needle in [
        "private func startCanvasOffsetAnimation(from: CGPoint, to: CGPoint,",
        "paperMotion.setCurrent(livePageScreenFrame(), notify: false)",
        "paperMotion.animate(to: targetFrame, duration: duration, beforeWrite: {",
        "paperMotion.animate(to: targetFrame, duration: 0.34, beforeWrite: {",
        "paperMotion.animate(to: targetFrame, duration: 0.26, beforeWrite: {",
        "paperMotion.animateInCurrentContext(to: targetFrame)",
    ]:
        assert needle in nb, f"Missing app-motion contract: {needle}"

    # The old Metal follower is retained only for V134 rubber-band release,
    # never as a second renderer while the coordinator owns the frame.
    for needle in [
        "private func startMetalPresentationTracking(duration: TimeInterval)",
        "guard isMetalEngineActive, !paperMotionOwnsConsumers else { return }",
        "if paperMotionOwnsConsumers {\n            stopMetalPresentationTracking()",
        "if paperMotionOwnsConsumers || metalPresTrackDisplayLink != nil { return }",
    ]:
        assert needle in nb, f"Missing Metal ownership guard: {needle}"

    # Consumers must not use the destination model frame while CA moves the
    # visible paper.
    for needle in [
        "private func updateLaserVisibleRegion()",
        "private func syncRulerOverlayGeometry()",
        "selectionOverlay.paper = rect",
        "pencilKitProjection.setPageFrame(\n                rect, viewport: canvasRect,",
        "if isZoomViewActive { syncZoomOverviewOverlay() }",
        "if editingTextStrokeID != nil { layoutActiveTextEditor() }",
    ]:
        assert needle in nb, f"Missing coherent consumer update: {needle}"

    # V133/V134 display-link page-jump machinery must be gone.
    for needle in [
        "stepCanvasOffsetAnimation",
        "canvasOffsetAnimationFrom",
        "canvasOffsetAnimationTo",
    ]:
        assert needle not in nb, f"Removed V135 page-jump machinery remains: {needle}"

    # The synchronous transactional Metal API remains the rendering primitive.
    assert "func updatePageScreenFrame(" in metal, (
        "MetalVectorCanvasView must retain the synchronous same-transaction path")
    assert "struct GoodNotesBetaV136App: App" in app

    check_swift_delimiters(SRC_DIR / "NotebookView.swift")
    print("OK: V136 paper-motion contract, V134 compatibility, and balanced delimiters")
    return 0


if __name__ == "__main__":
    sys.exit(main())
