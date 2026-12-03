"""Instrument only the temporary isim copy; never modify the iOS sources."""
from pathlib import Path

p = Path('NotebookView.swift')
s = p.read_text()

def insert(anchor, addition):
    global s
    assert s.count(anchor) == 1, anchor
    s = s.replace(anchor, anchor + addition, 1)

insert('    private var ownedNavigationActive = false\n', '    private var ciPageAddScheduled = false\n')
insert('    override func didMoveToWindow() {\n        super.didMoveToWindow()\n        if window == nil { cancelInkTileBake() }\n', """        if window != nil && !ciPageAddScheduled {
            ciPageAddScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
                guard let self else { return }
                print("CI_PAGE_ADD_BEGIN")
                self.appendNewPage()
                print("CI_PAGE_ADD_END count=\\(self.pages.count)")
            }
        }
""")
# Instruments a temporary copy only. Core Animation's real iOS image-provider
# threads are not reproduced by isim; these assertions still catch any probe
# callbacks that do reach UIKit from a worker thread.
insert('    private func applyPaperMotionFrame(_ rect: CGRect) {\n',
       '        precondition(Thread.isMainThread, "CI: paper consumers must run on main")\n')
insert('    func paperMotionDisplay(_ rect: CGRect) {\n',
       '        precondition(Thread.isMainThread, "CI: motion display must run on main")\n')
insert('    private func beginOwnedNavigation() {\n', '        v139Probe("owned-begin")\n')
insert('    private func startOwnedMotion() {\n', '        v139Probe("owned-release")\n')
insert('    @objc private func stepOwnedMotion(_ link: CADisplayLink) {\n', '        v139Probe("owned-frame")\n')
insert('    private func stopOwnedMotion() {\n', '        v139Probe("owned-stop")\n')
insert('    private func startNativePaperMotionFollowing() {\n', '        v139Probe("release-start")\n')
insert('    private func tickNativePaperMotion() {\n', '        v139Probe("release-tick")\n')
insert('    private func finishNativePaperMotion() {\n', '        v139Probe("release-finish")\n')
# V150 extended this guard (!ownedApplyingFrame, !syncingFingerScrollView);
# the anchor must match the current source or the whole probe step dies.
insert('    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {\n        guard scrollView === fingerScrollView, !ownedApplyingFrame, !syncingFingerScrollView else { return }\n', '        v139Probe("zoom-begin")\n')
insert('    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {\n', '        if scrollView === fingerScrollView { v139Probe("drag-begin") }\n')
insert('    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {\n', '        if scrollView === fingerScrollView { v139Probe("drag-end") }\n')
insert('    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {\n', '        if scrollView === fingerScrollView { v139Probe("deceleration-end") }\n')
insert('    private func startNativePaperMotionFollowing() {\n', '') # assert unique
marker = '    private func startNativePaperMotionFollowing() {\n'
method = '''    private func v139Probe(_ event: String) {
        let live = livePageScreenFrame()
        let pres = nativePresentationPageFrame()
        print("V139PROBE event=\\(event) time=\\(CACurrentMediaTime()) offset=\\(fingerScrollView.contentOffset) zoom=\\(fingerScrollView.zoomScale) driving=\\(isFingerDrivingScrollView) exceeded=\\(fingerGestureExceededLimits) overscroll=\\(isOverscrollOutOfRange) bouncing=\\(fingerScrollView.isZoomBouncing) native=\\(nativePaperMotionActive) owns=\\(paperMotionOwnsConsumers) live=\\(live) presentation=\\(pres) canvasTransform=\\(metalCanvasView.transform)")
    }

'''
s = s.replace(marker, method + marker, 1)
p.write_text(s)
