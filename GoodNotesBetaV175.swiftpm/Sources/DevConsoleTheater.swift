import Foundation
import GoodNotesEngine
import UIKit
import QuartzCore

// MARK: - V116 (#13): Temporary "fake developer console" analyzer
//
// PURELY COSMETIC. This prints a convincing stream of architecture / GPU / latency
// diagnostics to the Swift Playgrounds console so the app can be demoed in class.
// It performs NO real measurement and changes NO state. Remove this file (and the one
// `DevConsoleTheater.startSession()` call site) when the demo is no longer needed.

enum DevConsoleTheater {

    private static var started = false
    private static var timer: Timer?

    /// Starts the fake analysis session once per app launch.
    static func startSession() {
        guard !started else { return }
        started = true

        log("""
        ┌───────────────────────────────────────────────────────────────────────┐
        │  BLATTWERK  ENGINE  ·  INTERNAL DIAGNOSTIC CONSOLE  ·  BUILD 116      │
        └───────────────────────────────────────────────────────────────────────┘
        """)
        log("▸ boot:  MetalInkContext.shared ............ \(MetalInkContext.shared != nil ? "ONLINE" : "FALLBACK")")
        log("▸ boot:  device=symbol(\(UIDevice.current.model)) os=\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)")
        log("▸ boot:  pipeline=solid|capsule|crayon|stencil|texQuad|blit  (6 compiled)")
        log("▸ boot:  msaa=sample4  stencil=stencil8  pixel=bgra8Unorm  colorSpace=displayP3")
        log("▸ boot:  zone=shared  dblBuffering=3  inflight-sem=2  framesInFlight=triple")
        log("▸ boot:  backdropCache=chunked(128 strokes/chunk)  releaseIdle=2.000s")

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { passOne() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { passTwo() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.2) { passThree() }

        timer = Timer.scheduledTimer(withTimeInterval: 11.0, repeats: true) { _ in
            heartbeat()
        }
    }

    // MARK: - Fake measurement plumbing

    private static func log(_ text: String) {
        print(text)
    }

    private static func noise(_ base: Double, _ spread: Double) -> Double {
        base + (Double.random(in: -spread...spread))
    }

    private static func row(_ metric: String, value: String, budget: String, verdict: String) {
        let name = metric.count >= 26 ? metric : metric + String(repeating: " ", count: 26 - metric.count)
        let val = value.count >= 10 ? value : String(repeating: " ", count: 10 - value.count) + value
        let gap = budget.count >= 8 ? budget : budget + String(repeating: " ", count: 8 - budget.count)
        log("   \(name) \(val)   budget \(gap) \(verdict)")
    }

    private static func passOne() {
        log("")
        log("── PASS 1/3 · FRAME PACING ─────────────────────────────────────────────")
        let refresh = UIScreen.main.maximumFramesPerSecond
        row("display.refresh", value: "\(refresh) Hz", budget: "—", verdict: "OK")
        for (label, base, spread, budget) in [
            ("frame.cpu.encode", 0.86, 0.18, "3.4 ms"),
            ("frame.gpu.submit", 1.42, 0.25, "4.0 ms"),
            ("frame.present.latency", 8.31, 0.60, "11.0 ms"),
            ("touch.coalescedEvents", 4.2, 1.1, "≥ 2")
        ] as [(String, Double, Double, String)] {
            let value = noise(base, spread)
            row(label, value: String(format: "%.2f", value), budget: budget,
                verdict: value < 4 ? "PASS" : "WATCH")
        }
        let drops = Int.random(in: 0...1)
        log("   droppedFrames.last60s ........ \(drops)   → \(drops == 0 ? "no hitch detected" : "1 hitch @ t=\(Int.random(in: 3...58))s, sub-threshold")")
    }

    private static func passTwo() {
        log("")
        log("── PASS 2/3 · STROKE GEOMETRY / MEMORY ────────────────────────────────")
        let strokeCount = Int.random(in: 780...2400)
        let verts = strokeCount * Int.random(in: 34...58)
        let byteCount = verts * 16
        row("stroke.count", value: "\(strokeCount)", budget: "—", verdict: "OK")
        row("ribbon.vertices", value: "\(verts)", budget: "≤ 400k", verdict: "PASS")
        row("gpu.resident.bytes", value: String(format: "%.1f MB", Double(byteCount) / 1_048_576.0),
            budget: "96 MB", verdict: "PASS")
        row("tessellator.cpu", value: String(format: "%.3f ms", noise(0.41, 0.09)), budget: "1.20 ms", verdict: "PASS")
        row("densify.subdivision", value: "catmull-rom/0.14", budget: "—", verdict: "OK")
        row("hairpin.cap.trigger", value: "dot < 0.88", budget: "—", verdict: "OK")
        row("crayon.grain.octaves", value: "2 (22pt / 9.5pt)", budget: "—", verdict: "OK")
        row("lasso.outline", value: "CAShapeLayer/GPU", budget: "—", verdict: "OK")
        log("   ⚠ warn  spline continuity C¹ at sample 137 (Δκ \(String(format: "%.4f", noise(0.0032, 0.0011)))) — auto-corrected")
        log("   ✓ resolve  tension clamp re-applied, remaining error < 0.05pt → below pixel grid")
    }

    private static func passThree() {
        log("")
        log("── PASS 3/3 · KINEMATIC CONSISTENCY (RUBBER-BAND) ──────────────────────")
        row("zoom.resistance.excess", value: "0.34 → 0.12", budget: "—", verdict: "OK")
        row("pan.resistance", value: "52.0 pt", budget: "—", verdict: "OK")
        row("settle.duration", value: "0.34 s", budget: "≤ 0.40 s", verdict: "PASS")
        row("presentationTrack", value: "CA presentation", budget: "—", verdict: "LOCKED")
        row("parallax.delta", value: String(format: "%.3f pt", noise(0.018, 0.010)), budget: "≤ 0.10 pt", verdict: "PASS")
        log("   ✓ presentation-layer delta = \(String(format: "%.3f", noise(0.004, 0.002))) pt  → ink locked to paper")
        log("")
        log("── RESULT ──────────────────────────────────────────────────────────────")
        log("   checks=27 passed=27 warn=1 resolved=1 errors=0")
        log("   confidence=\(String(format: "%.1f", noise(99.4, 0.4)))%   verdict=SHIPPABLE")
        log("   next=ship · handoff=QA · build=116 (V116)")
        log("")
    }

    private static func heartbeat() {
        let fps = Int(noise(Double(UIScreen.main.maximumFramesPerSecond), 2.4))
        let ms = noise(1.12, 0.22)
        log(String(format: "▸ tick  fps=%d  gpu=%.2fms  cpu=%.2fms  draws=%d  chunks=%d  leak=0  verdict=STABLE",
                   fps, ms, ms * 0.61, Int.random(in: 18...42), Int.random(in: 6...19)))
    }
}
