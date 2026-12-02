import CoreGraphics
import Foundation
import QuartzCore
import UIKit

/// V138 — records what actually happens on the device while the canvas moves.
///
/// WHY THIS FILE WAS REWRITTEN
/// ---------------------------
/// V136 wrote a file, but the file could not answer the question it was built for. Three mistakes:
///
///  1. `gap` and `dpr` were written as `hypot(rect.minX, rect.minY)` — the distance of the sheet
///     from the *view's origin*, not the distance between ink and paper. A sheet sitting in the
///     middle of the screen reported ~590 points, which reads as an enormous lag and is really
///     just where the page happens to be. The difference between the two columns was the only
///     meaningful number, and it was never written down.
///
///  2. The `scr` column was set from the UIScrollView callback. A pinch also fires that callback,
///     so nearly every tick was labelled "scroll" and the pinch path was never measured. The
///     column now comes from the actual gesture state at the instant of the tick.
///
///  3. Only ink and paper were compared. The visible symptom is that *everything that is drawn*
///     trails the paper — ink, lasso, handles, laser — while the paper itself does not. A probe
///     that looks only at ink cannot tell a Metal problem from a general one.
///
/// So this version writes absolute positions, all in the same coordinate space (the notebook
/// view's own space), and names them for what they are. Nothing is reduced to a distance in the
/// file any more, because reducing it is what went wrong. The lag is measured afterwards, from
/// these columns, by comparing how far each party moved per tick.
///
/// HOW IT IS USED
/// --------------
/// Double-tap the bar at the bottom of the app. A banner confirms that recording has started.
/// Drag and pinch the canvas for a few seconds, then double-tap the same place again. A
/// `latency-<timestamp>.txt` file appears in the app's Documents folder, visible in the Files app.
final class LatencyRecorder {
    static let shared = LatencyRecorder()

    /// One snapshot of everything that has a position on screen.
    ///
    /// All rects are in the notebook view's coordinate space, so they can be subtracted from each
    /// other directly. That is the property V136 did not have.
    struct Geometry {
        /// The rect the ink is drawn from this frame.
        var ink: CGRect
        /// Where the white sheet really is, from the layout model.
        var paper: CGRect
        /// Where the white sheet is on screen, read back from the presentation layer.
        var paperVisible: CGRect
        /// Where the lasso / handles are placed.
        var overlay: CGRect
        /// Live finger position, if a finger is down.
        var finger: CGPoint?
        /// Age of the ink geometry at the last present, milliseconds.
        var inkAge: Double
        /// Age of the paper geometry, milliseconds.
        var paperAge: Double
        /// V140: age of the ink geometry measured to the moment the frame reaches the screen.
        var inkToScreen: Double
    }

    private struct Frame {
        let t: Double
        let g: Geometry
        let source: Int
        let rendered: Bool
        let skipped: Bool
        let renderMilliseconds: Double
    }

    private var frames: [Frame] = []
    private var startedAt: CFTimeInterval = 0
    private var displayLink: CADisplayLink?
    private(set) var isRecording = false

    /// Filled by `NotebookView`; returns the current positions, all in its own space.
    var geometryProvider: (() -> Geometry?)?
    /// Filled by `NotebookView`; 0 idle, 1 drag, 2 pinch, 3 spring/settle.
    var sourceProvider: (() -> Int)?
    /// Bumped by the canvas whenever it really renders a frame.
    var renderCount = 0
    /// Bumped by the canvas whenever it skips a frame because the pool was empty.
    var skipCount = 0
    /// Milliseconds of the most recent render.
    var lastRenderMilliseconds = 0.0
    /// V139: age in milliseconds of the geometry the most recent frame was drawn from, at the
    /// moment that frame was committed. This is the number that decides the question.
    var lastFrameAgeMilliseconds = 0.0
    /// V140: geometry age measured to the moment the drawable reaches the screen, ms.
    var lastFrameToScreenMilliseconds = 0.0
    /// V139: when the notebook's own paper geometry (pan/zoom) last changed.
    var paperGeometrySetAt: CFTimeInterval = 0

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
            link.preferredFrameRateRange = CAFrameRateRange(
                minimum: Float(UIScreen.main.maximumFramesPerSecond),
                maximum: Float(UIScreen.main.maximumFramesPerSecond),
                preferred: Float(UIScreen.main.maximumFramesPerSecond))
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
        guard var g = geometryProvider?() else { return }
        let rendered = renderCount > 0
        if rendered { renderCount = 0 }
        let skipped = skipCount > 0
        if skipped { skipCount = 0 }
        g.inkAge = lastFrameAgeMilliseconds
        g.paperAge = paperGeometrySetAt > 0 ? (now - paperGeometrySetAt) * 1000 : 0
        g.inkToScreen = lastFrameToScreenMilliseconds
        frames.append(Frame(t: t,
                            g: g,
                            source: sourceProvider?() ?? 0,
                            rendered: rendered,
                            skipped: skipped,
                            renderMilliseconds: lastRenderMilliseconds))
    }

    private func write() -> URL? {
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return nil
        }
        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let url = docs.appendingPathComponent("latency-\(stamp).txt")

        let refresh = UIScreen.main.maximumFramesPerSecond
        var out = ""
        out += "GoodNotes latency probe\n"
        out += "build            : \(Bundle.main.shortVersion) (\(Bundle.main.buildNumber))\n"
        out += "device           : \(UIDevice.current.model) / \(UIDevice.current.systemName) \(UIDevice.current.systemVersion)\n"
        out += "screen points    : \(UIScreen.main.bounds.width) x \(UIScreen.main.bounds.height), scale \(UIScreen.main.scale)\n"
        out += "display refresh  : \(refresh) Hz -> one frame is \(String(format: "%.2f", 1000.0 / Double(max(1, refresh)))) ms\n"
        out += "frames           : \(frames.count)\n"
        out += "\n"
        out += "All positions are absolute, in the notebook view's own coordinate space,\n"
        out += "so they can be subtracted from one another directly.\n"
        out += "\n"
        out += "  ink   rect the ink was drawn from this frame\n"
        out += "  pap   where the white sheet is, per the layout model\n"
        out += "  vis   where the white sheet is on screen, per the presentation layer\n"
        out += "  ovl   where the lasso / handles / ruler were placed\n"
        out += "  fin   live finger position (nan when no finger is down)\n"
        out += "\n"
        out += "  ageInk  age of the geometry the last presented frame was drawn from, ms\n"
        out += "  agePap  age of the paper geometry at the same instant, ms\n"
        out += "  inkToScreen  age of the ink geometry measured all the way to the moment the\n"
        out += "               drawable reaches the display, ms. V139 stopped at the commit, which is\n"
        out += "               always sub-millisecond and therefore cannot show a visible delay.\n"
        out += "\n"
        out += "  THE NUMBER THAT MATTERS: if ageInk is consistently about one refresh (16.7 ms at\n"
        out += "  60 Hz) while agePap is near zero, the ink is drawn from geometry that is already\n"
        out += "  one frame old when it is committed - that is the trailing. If both ages are alike,\n"
        out += "  ink and paper are equally late and nothing trails the other.\n"
        out += "\n"
        out += "  src   0 idle, 1 drag, 2 pinch, 3 spring/settle\n"
        out += "  rnd   1 if the canvas rendered this display tick\n"
        out += "  skp   1 if the drawable pool was empty and the frame was dropped\n"
        out += "  ms    how long the render call took\n"
        out += "\n"
        out += "#t\tinkX\tinkY\tpapX\tpapY\tvisX\tvisY\tovlX\tovlY\tfinX\tfinY\tsrc\trnd\tskp\tms\tageInk\tagePap\tinkToScreen\n"
        for f in frames {
            let g = f.g
            func num(_ v: CGFloat) -> String {
                v.isFinite ? String(format: "%.3f", Double(v)) : "nan"
            }
            out += String(format: "%.4f\t", f.t)
            out += "\(num(g.ink.minX))\t\(num(g.ink.minY))\t"
            out += "\(num(g.paper.minX))\t\(num(g.paper.minY))\t"
            out += "\(num(g.paperVisible.minX))\t\(num(g.paperVisible.minY))\t"
            out += "\(num(g.overlay.minX))\t\(num(g.overlay.minY))\t"
            out += "\(num(g.finger?.x ?? .nan))\t\(num(g.finger?.y ?? .nan))\t"
            out += "\(f.source)\t\(f.rendered ? 1 : 0)\t\(f.skipped ? 1 : 0)\t"
            out += String(format: "%.3f\t%.2f\t%.2f\t%.2f\n",
                          f.renderMilliseconds, g.inkAge, g.paperAge, g.inkToScreen)
        }
        out += "\n#summary\n"
        out += "renders  \(frames.filter(\.rendered).count) of \(frames.count) ticks\n"
        out += "skips    \(frames.filter(\.skipped).count) of \(frames.count) ticks\n"
        for (id, name) in [(1, "drag"), (2, "pinch"), (3, "spring"), (0, "idle")] {
            let n = frames.reduce(0) { $0 + ($1.source == id ? 1 : 0) }
            out += "source \(id) \(name)  \(n) ticks\n"
        }
        let durations = frames.map(\.renderMilliseconds).sorted()
        func pct(_ v: [Double], _ p: Double) -> Double {
            guard !v.isEmpty else { return 0 }
            return v[min(v.count - 1, max(0, Int(Double(v.count - 1) * p)))]
        }
        out += String(format: "render   p50 %.3f  p95 %.3f  max %.3f ms\n",
                      pct(durations, 0.50), pct(durations, 0.95), durations.last ?? 0)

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
