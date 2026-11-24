import Darwin
import Foundation
import QuartzCore
import UIKit

/// Bounded, opt-in, main-thread telemetry for one interactive canvas session.
/// It stores timing histograms and counters, never handwriting or coordinates.
final class PerformanceDiagnostics {
    enum Metric: Int, CaseIterable {
        case frameInterval
        case canvasDraw
        case inkDraw
        case touchBegan
        case touchMoved
        case touchEnded
        case pencilUpdate
        case viewportCache
        case tileRaster
        case regionalRepair
        case fullCacheRebuild
        case fullIndexRebuild
        case incrementalIndex
        case vectorFallback
        case eraserWork

        var title: String {
            switch self {
            case .frameInterval: return "Display frame interval"
            case .canvasDraw: return "UIView draw(_:)"
            case .inkDraw: return "Ink/cache draw"
            case .touchBegan: return "touchesBegan"
            case .touchMoved: return "touchesMoved"
            case .touchEnded: return "touchesEnded"
            case .pencilUpdate: return "Pencil sample processing"
            case .viewportCache: return "Viewport tile lookup"
            case .tileRaster: return "Tile rasterization"
            case .regionalRepair: return "Regional cache repair"
            case .fullCacheRebuild: return "Full ink-cache rebuild"
            case .fullIndexRebuild: return "Full spatial-index rebuild"
            case .incrementalIndex: return "Incremental stroke indexing"
            case .vectorFallback: return "Uncached vector fallback"
            case .eraserWork: return "Eraser candidate/edit work"
            }
        }
    }

    enum Counter: Int, CaseIterable {
        case missedFrameIntervals
        case fullStrokeIndexRebuilds
        case incrementalStrokeIndexUpdates
        case tileBuilds
        case tileBuildFailures
        case tileResolutionUpgrades
        case tileEvictions
        case viewportTileRemovals
        case tileCandidateStrokes
        case touchBeganCallbacks
        case touchMovedCallbacks
        case touchEndedCallbacks
        case pencilSamplesProcessed
        case predictedPencilSamples
        case eraserSweepPoints
        case regionalRepairSuccesses
        case regionalRepairFailures
        case fullInkCacheRebuilds
        case vectorFallbackDraws
        case vectorFallbackStrokes
        case drawInvalidations
        case wideDrawInvalidations
        case coalescedPencilSamples
        case eraserCandidates

        var title: String {
            switch self {
            case .missedFrameIntervals: return "Frame intervals > 1.5× target (estimated missed refreshes)"
            case .fullStrokeIndexRebuilds: return "Full spatial-index rebuilds"
            case .incrementalStrokeIndexUpdates: return "Incremental stroke index updates"
            case .tileBuilds: return "Tiles rasterized"
            case .tileBuildFailures: return "Tile rasterization failures"
            case .tileResolutionUpgrades: return "Tile resolution upgrades"
            case .tileEvictions: return "Tiles evicted for the memory limit"
            case .viewportTileRemovals: return "Tiles removed after leaving the viewport cache"
            case .tileCandidateStrokes: return "Candidate strokes examined while rasterizing"
            case .touchBeganCallbacks: return "touchesBegan callbacks"
            case .touchMovedCallbacks: return "touchesMoved callbacks"
            case .touchEndedCallbacks: return "touchesEnded/cancelled callbacks"
            case .pencilSamplesProcessed: return "Pencil/coalesced samples processed"
            case .predictedPencilSamples: return "Predicted Pencil samples rendered"
            case .eraserSweepPoints: return "Interpolated eraser sweep points"
            case .regionalRepairSuccesses: return "Regional cache repairs succeeded"
            case .regionalRepairFailures: return "Regional cache repairs fell back"
            case .fullInkCacheRebuilds: return "Full ink-cache rebuilds"
            case .vectorFallbackDraws: return "Uncached vector fallback draw calls"
            case .vectorFallbackStrokes: return "Vector candidates considered"
            case .drawInvalidations: return "Canvas invalidation requests"
            case .wideDrawInvalidations: return "Wide (>80% canvas) invalidations"
            case .coalescedPencilSamples: return "Coalesced Pencil samples processed"
            case .eraserCandidates: return "Eraser spatial candidates"
            }
        }
    }

    private static let histogramUpperBounds: [Double] = [
        1, 2, 3, 4, 6, 8, 12, 16.7, 20, 25, 33.3, 50, 75, 100, 250, 500
    ]
    private static let slowEventLimit = 100

    private struct TimingStats {
        var count = 0
        var totalMilliseconds = 0.0
        var maximumMilliseconds = 0.0
        var histogram = Array(repeating: 0, count: PerformanceDiagnostics.histogramUpperBounds.count + 1)
    }

    private struct ResourceSnapshot {
        let userCPUSeconds: Double
        let systemCPUSeconds: Double
        let peakResidentBytes: Double
        var totalCPUSeconds: Double { userCPUSeconds + systemCPUSeconds }
    }

    private(set) var isRecording = false
    private(set) var hasSession = false
    private var startedAt: CFTimeInterval = 0
    private var stoppedAt: CFTimeInterval = 0
    private var startedDate = Date()
    private var expectedFrameMilliseconds = 16.67
    private var initialContext = ""
    private var initialLowPowerMode = false
    private var initialThermalState = "unbekannt"
    private var initialResources: ResourceSnapshot?
    private var finalResources: ResourceSnapshot?
    private var timings = Array(repeating: TimingStats(), count: Metric.allCases.count)
    private var counters = Array(repeating: 0, count: Counter.allCases.count)
    private var slowEvents: [String] = []

    func start(expectedFrameMilliseconds: Double, context: String) {
        isRecording = true
        hasSession = true
        startedAt = CACurrentMediaTime()
        stoppedAt = 0
        startedDate = Date()
        self.expectedFrameMilliseconds = max(1, expectedFrameMilliseconds)
        initialContext = context
        initialLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        initialThermalState = Self.thermalStateName(ProcessInfo.processInfo.thermalState)
        initialResources = resourceSnapshot()
        finalResources = nil
        timings = Array(repeating: TimingStats(), count: Metric.allCases.count)
        counters = Array(repeating: 0, count: Counter.allCases.count)
        slowEvents.removeAll(keepingCapacity: true)
    }

    func stop() {
        guard isRecording else { return }
        stoppedAt = CACurrentMediaTime()
        finalResources = resourceSnapshot()
        isRecording = false
    }

    func record(_ metric: Metric, milliseconds: Double) {
        guard isRecording, milliseconds.isFinite, milliseconds >= 0 else { return }
        let index = metric.rawValue
        timings[index].count += 1
        timings[index].totalMilliseconds += milliseconds
        timings[index].maximumMilliseconds = max(timings[index].maximumMilliseconds, milliseconds)
        let bucket = Self.histogramUpperBounds.firstIndex(where: { milliseconds <= $0 }) ??
            Self.histogramUpperBounds.count
        timings[index].histogram[bucket] += 1

        let threshold = metric == .frameInterval
            ? max(8, expectedFrameMilliseconds * 1.5)
            : max(4, expectedFrameMilliseconds * 0.65)
        if milliseconds >= threshold {
            let elapsed = max(0, CACurrentMediaTime() - startedAt)
            slowEvents.append(String(format: "+%.2fs  %@  %.2f ms", elapsed,
                                     metric.title, milliseconds))
            if slowEvents.count > Self.slowEventLimit { slowEvents.removeFirst() }
        }
    }

    func recordFrameInterval(actualMilliseconds: Double, expectedMilliseconds: Double) {
        if expectedMilliseconds.isFinite && expectedMilliseconds > 0 {
            expectedFrameMilliseconds = expectedMilliseconds
        }
        record(.frameInterval, milliseconds: actualMilliseconds)
        guard isRecording, expectedFrameMilliseconds > 0,
              actualMilliseconds > expectedFrameMilliseconds * 1.5 else { return }
        let estimate = max(1, Int(actualMilliseconds / expectedFrameMilliseconds) - 1)
        increment(.missedFrameIntervals, by: estimate)
    }

    func increment(_ counter: Counter, by amount: Int = 1) {
        guard isRecording, amount > 0 else { return }
        counters[counter.rawValue] += amount
    }

    func value(for counter: Counter) -> Int {
        counters[counter.rawValue]
    }

    func liveSummary(context: String) -> String {
        var lines = [
            "STATUS: \(isRecording ? "AUFZEICHNUNG LÄUFT" : hasSession ? "GESTOPPT" : "BEREIT")",
            String(format: "Dauer: %.1f s  |  Zielintervall: %.2f ms",
                   elapsedSeconds, expectedFrameMilliseconds),
            "",
            "AKTUELLER CANVAS-ZUSTAND",
            context,
            "",
            "LAUFZEIT-MESSWERTE"
        ]
        let keyMetrics: [Metric] = [.frameInterval, .canvasDraw, .inkDraw, .touchMoved,
                                    .pencilUpdate, .tileRaster, .regionalRepair,
                                    .fullCacheRebuild, .fullIndexRebuild, .vectorFallback,
                                    .eraserWork]
        for metric in keyMetrics {
            let stats = timings[metric.rawValue]
            guard stats.count > 0 else { continue }
            lines.append(Self.timingLine(metric, stats))
        }
        if timings.allSatisfy({ $0.count == 0 }) {
            lines.append("Noch keine Canvas-Messwerte. Starte die Diagnose und nutze die App.")
        }
        lines.append("")
        lines.append("ZÄHLER")
        for counter in [Counter.missedFrameIntervals, .tileBuilds, .tileBuildFailures,
                        .tileEvictions, .viewportTileRemovals, .regionalRepairFailures,
                        .fullStrokeIndexRebuilds,
                        .incrementalStrokeIndexUpdates, .vectorFallbackDraws,
                        .vectorFallbackStrokes, .eraserCandidates, .eraserSweepPoints] {
            lines.append("\(counter.title): \(counters[counter.rawValue])")
        }
        lines.append("")
        lines.append("GERÄT / SYSTEM")
        lines.append("\(UIDevice.current.localizedModel) · \(Self.hardwareIdentifier) · \(UIDevice.current.systemName) \(UIDevice.current.systemVersion)")
        lines.append("Thermik: \(Self.thermalStateName(ProcessInfo.processInfo.thermalState)) · Energiesparmodus: \(ProcessInfo.processInfo.isLowPowerModeEnabled ? "ein" : "aus")")
        if let resources = resourceSnapshot() {
            lines.append(String(format: "RAM gesamt: %.1f GiB · Prozess-RSS-Spitze: %.1f MiB",
                Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824,
                resources.peakResidentBytes / 1_048_576))
        }
        lines.append("")
        lines.append("Langsame Stellen werden im teilbaren Bericht mit Zeitstempel aufgelistet.")
        return lines.joined(separator: "\n")
    }

    func report(context: String) -> String {
        let finalTime = isRecording ? CACurrentMediaTime() : stoppedAt
        let elapsed = max(0, finalTime - startedAt)
        let isoDate = ISO8601DateFormatter().string(from: startedDate)
        var lines = [
            "GOODNOTES – PERFORMANCE-DIAGNOSE",
            "Version: V59",
            "Messung gestartet: \(isoDate)",
            String(format: "Messdauer: %.2f s | Status: %@", elapsed,
                   isRecording ? "läuft noch" : "gestoppt"),
            "Gerät: \(UIDevice.current.localizedModel) (\(UIDevice.current.model))",
            "Hardwarekennung: \(Self.hardwareIdentifier)",
            "System: \(UIDevice.current.systemName) \(UIDevice.current.systemVersion)",
            String(format: "Gerätespeicher gesamt: %.1f GiB",
                   Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824),
            "Energiesparmodus Start/aktuell: \(initialLowPowerMode ? "ein" : "aus") / \(ProcessInfo.processInfo.isLowPowerModeEnabled ? "ein" : "aus")",
            "Thermik Start/aktuell: \(initialThermalState) / \(Self.thermalStateName(ProcessInfo.processInfo.thermalState))",
            String(format: "Bildwiederholrate (geschätzt): %.0f Hz", 1000 / expectedFrameMilliseconds),
            String(format: "Frame-Zielintervall zuletzt: %.2f ms", expectedFrameMilliseconds),
            "",
            "ZUSTAND BEI DIAGNOSESTART",
            initialContext.isEmpty ? "(nicht verfügbar)" : initialContext,
            "",
            "ZUSTAND BEIM BERICHT",
            context,
            "",
            "MESSWERTE (p50/p95 aus begrenztem Histogramm angenähert; Zeiten in ms)",
        ]
        for metric in Metric.allCases {
            let stats = timings[metric.rawValue]
            guard stats.count > 0 else { continue }
            lines.append(Self.timingLine(metric, stats))
        }
        lines.append("")
        lines.append("ZÄHLER")
        for counter in Counter.allCases {
            lines.append("\(counter.title): \(counters[counter.rawValue])")
        }
        lines.append("")
        lines.append("PROZESSRESSOURCEN")
        if let initialResources, let finalResources {
            let cpuSeconds = max(0, finalResources.totalCPUSeconds - initialResources.totalCPUSeconds)
            let cpuPercent = elapsed > 0 ? cpuSeconds / elapsed * 100 : 0
            let peakMB = max(initialResources.peakResidentBytes,
                             finalResources.peakResidentBytes) / 1_048_576
            lines.append(String(format: "CPU-Zeit: %.2f s | Ø Prozess-CPU: %.1f%% eines logischen Kerns",
                                cpuSeconds, cpuPercent))
            lines.append(String(format: "Max. Resident Set (ru_maxrss): %.1f MiB", peakMB))
        } else if let resources = resourceSnapshot() {
            lines.append(String(format: "Max. Resident Set bis jetzt: %.1f MiB",
                                resources.peakResidentBytes / 1_048_576))
            lines.append("CPU-Differenz ist erst nach Stoppen der Messung verfügbar.")
        } else {
            lines.append("Prozessressourcen konnten vom System nicht abgefragt werden.")
        }
        lines.append("")
        lines.append("LETZTE LANGSAME EREIGNISSE (max. \(Self.slowEventLimit), chronologisch)")
        if slowEvents.isEmpty { lines.append("Keine Ereignisse oberhalb der Diagnose-Schwelle aufgezeichnet.") }
        else { lines.append(contentsOf: slowEvents) }
        lines.append("")
        lines.append("Datenschutz: Es werden keine Striche, Handschrift, Farben, Dokumentinhalte oder Touch-Koordinaten aufgezeichnet.")
        lines.append("Hinweis: Displaywerte sind CADisplayLink-Callback-Intervalle (Jank-Proxy), keine vollständige Core-Animation-Present-Messung. Die Diagnose ist kein synthetischer Benchmark und kein Ersatz für Instruments.")
        return lines.joined(separator: "\n")
    }

    private var elapsedSeconds: Double {
        guard hasSession else { return 0 }
        let end = isRecording ? CACurrentMediaTime() : stoppedAt
        return max(0, end - startedAt)
    }

    private static func timingLine(_ metric: Metric, _ stats: TimingStats) -> String {
        let average = stats.count > 0 ? stats.totalMilliseconds / Double(stats.count) : 0
        return String(format: "%@: n=%d avg=%.2f p50≈%@ p95≈%@ max=%.2f",
                      metric.title, stats.count, average,
                      percentile(stats, fraction: 0.50),
                      percentile(stats, fraction: 0.95), stats.maximumMilliseconds)
    }

    private static func percentile(_ stats: TimingStats, fraction: Double) -> String {
        guard stats.count > 0 else { return "n/a" }
        let desired = max(1, Int(ceil(Double(stats.count) * fraction)))
        var accumulated = 0
        for index in stats.histogram.indices {
            accumulated += stats.histogram[index]
            if accumulated >= desired {
                if index < histogramUpperBounds.count {
                    return String(format: "≤%.1fms", histogramUpperBounds[index])
                }
                return ">500ms"
            }
        }
        return ">500ms"
    }

    private static func thermalStateName(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "unbekannt"
        }
    }

    private static var hardwareIdentifier: String {
        var systemInfo = utsname()
        guard uname(&systemInfo) == 0 else { return "nicht verfügbar" }
        let capacity = MemoryLayout.size(ofValue: systemInfo.machine)
        return withUnsafePointer(to: &systemInfo.machine) { machinePointer in
            machinePointer.withMemoryRebound(to: CChar.self, capacity: capacity) {
                String(cString: $0)
            }
        }
    }

    private func resourceSnapshot() -> ResourceSnapshot? {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return nil }
        let user = Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1_000_000
        let system = Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1_000_000
        return ResourceSnapshot(userCPUSeconds: user, systemCPUSeconds: system,
                                peakResidentBytes: Double(usage.ru_maxrss))
    }
}
