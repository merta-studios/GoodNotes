import CoreGraphics
import Foundation
import QuartzCore
import UIKit

/// V136 — records what actually happens on the device while the canvas moves.
///
/// WHY THIS EXISTS
/// ---------------
/// The delay between the paper and the contents has been attacked with guesses for thirty versions.
/// Every guess cost a build, a sync and a test on a real iPad, and none of them was checked against
/// a measurement. This writes the measurement to a file so it can be read afterwards instead of
/// watched live.
///
/// HOW IT IS USED
/// --------------
/// Double-tap the bar at the bottom of the app. A short beep-free banner confirms that recording has
/// started. Drag and pinch the canvas for a few seconds, then double-tap the same place again. A
/// `latency-<timestamp>.txt` file appears in the app's Documents folder, which is visible in the
/// Files app. Send that file over; nothing else is needed.
///
/// WHAT IS WRITTEN
/// ---------------
/// One header with the device and build, then one line per frame:
///
///   `t`    seconds since recording started
///   `gap`  distance in points between where the ink was drawn and where the paper really is
///   `dpr`  the same for the presentation layer, i.e. what is actually visible on screen
///   `rnd`  1 if the canvas rendered a frame at this instant, 0 if it did not
///   `skp`  1 if the drawable pool was exhausted and the frame was skipped
///   `scr`  1 if this instant came from a scroll callback, 0 if from the pinch/spring path
///   `ms`   how long the render call took, in milliseconds
///
/// With those columns it is decidable in one pass whether the offset is geometric, whether frames
/// are being dropped, and which of the two movement paths is responsible — the three questions that
/// have been guessed at so far.
final class LatencyRecorder {
    static let shared = LatencyRecorder()

    private struct Frame {
        let t: Double
        let gapModel: Double
        let gapVisible: Double
        let rendered: Bool
        let skipped: Bool
        let fromScroll: Bool
        let renderMilliseconds: Double
    }

    private var frames: [Frame] = []
    private var startedAt: CFTimeInterval = 0
    private var displayLink: CADisplayLink?
    private(set) var isRecording = false

    /// Set by `NotebookView` each time it knows both positions.
    var geometryProvider: (() -> (model: CGRect, visible: CGRect?))?
    /// Set by `NotebookView`; true while a scroll callback drove the last update.
    var sourceIsScroll = true
    /// Bumped by the canvas whenever it really renders a frame.
    var renderCount = 0
    /// Bumped by the canvas whenever it skips a frame because the pool was empty.
    var skipCount = 0
    /// Milliseconds of the most recent render.
    var lastRenderMilliseconds = 0.0

    private init() {}

    func start() {
        guard !isRecording else { return }
        frames.removeAll(keepingCapacity: true)
        frames.reserveCapacity(4000)
        startedAt = CACurrentMediaTime()
        isRecording = true
        renderCount = 0
        skipCount = 0
        let link = CADisplayLink(target: self, selector: #selector(tick))
        if #available(iOS 15.0, *) {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        }
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    /// Stops and returns the file URL, or nil when nothing was recorded.
    @discardableResult
    func stopAndWrite() -> URL? {
        guard isRecording else { return nil }
        isRecording = false
        displayLink?.invalidate()
        displayLink = nil
        guard !frames.isEmpty else { return nil }
        return write()
    }

    @objc private func tick() {
        guard isRecording else { return }
        let now = CACurrentMediaTime()
        let t = now - startedAt
        var gapModel = 0.0
        var gapVisible = 0.0
        if let g = geometryProvider?() {
            gapModel = hypot(g.model.minX, g.model.minY)
            if let v = g.visible {
                gapVisible = hypot(v.minX, v.minY)
            }
        }
        let rendered = renderCount > 0
        if rendered { renderCount = 0 }
        let skipped = skipCount > 0
        if skipped { skipCount = 0 }
        frames.append(Frame(t: t,
                            gapModel: gapModel,
                            gapVisible: gapVisible,
                            rendered: rendered,
                            skipped: skipped,
                            fromScroll: sourceIsScroll,
                            renderMilliseconds: lastRenderMilliseconds))
    }

    private func write() -> URL? {
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return nil
        }
        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let url = docs.appendingPathComponent("latency-\(stamp).txt")

        var out = ""
        out += "GoodNotes latency probe\n"
        out += "build            : \(Bundle.main.shortVersion) (\(Bundle.main.buildNumber))\n"
        out += "device           : \(UIDevice.current.model) / \(UIDevice.current.systemName) \(UIDevice.current.systemVersion)\n"
        out += "screen points    : \(UIScreen.main.bounds.width) x \(UIScreen.main.bounds.height), scale \(UIScreen.main.scale)\n"
        out += "proMotion        : \(UIScreen.main.maximumFramesPerSecond) Hz\n"
        out += "frames           : \(frames.count)\n"
        out += "\n"
        out += "Columns: t=seconds, gap=points between ink target and paper (model),\n"
        out += "         dpr=points between drawn ink and the presentation layer (what is on screen),\n"
        out += "         rnd=rendered this display tick, skp=frame skipped (drawable pool),\n"
        out += "         scr=1 scroll path / 0 pinch-spring path, ms=render duration\n"
        out += "\n"
        out += "#t\tgap\tdpr\trnd\tskp\tscr\tms\n"
        for f in frames {
            out += String(format: "%.4f\t%.3f\t%.3f\t%d\t%d\t%d\t%.3f\n",
                          f.t, f.gapModel, f.gapVisible,
                          f.rendered ? 1 : 0, f.skipped ? 1 : 0,
                          f.fromScroll ? 1 : 0, f.renderMilliseconds)
        }
        // A one-line summary so the worst cases are visible without reading the table.
        let gaps = frames.map(\.gapModel).sorted()
        let visibles = frames.map(\.gapVisible).sorted()
        let renders = frames.filter(\.rendered).count
        let skips = frames.filter(\.skipped).count
        let scrolls = frames.filter(\.fromScroll).count
        func pct(_ v: [Double], _ p: Double) -> Double {
            guard !v.isEmpty else { return 0 }
            let i = min(v.count - 1, max(0, Int(Double(v.count - 1) * p)))
            return v[i]
        }
        out += "\n#summary\n"
        out += String(format: "gap      p50 %.3f  p95 %.3f  max %.3f points\n",
                      pct(gaps, 0.50), pct(gaps, 0.95), gaps.last ?? 0)
        out += String(format: "visible  p50 %.3f  p95 %.3f  max %.3f points\n",
                      pct(visibles, 0.50), pct(visibles, 0.95), visibles.last ?? 0)
        out += "renders  \(renders) of \(frames.count) ticks\n"
        out += "skips    \(skips) of \(frames.count) ticks\n"
        out += "scroll   \(scrolls) ticks, pinch/spring \(frames.count - scrolls) ticks\n"

        do {
            try out.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            NSLog("LatencyRecorder write failed: %@", "\(error)")
            return nil
        }
    }
}

private extension Bundle {
    var shortVersion: String {
        (infoDictionary?["CFBundleShortVersionString"] as? String) ?? "?"
    }
    var buildNumber: String {
        (infoDictionary?["CFBundleVersion"] as? String) ?? "?"
    }
}
