import Darwin
import Foundation
import QuartzCore
import UIKit

/// Opt-in, main-thread telemetry for one interactive canvas session.
/// Timing histograms remain available, while every accepted frame and every
/// render call is also kept as an individual raw event (within a large ring).
public final class PerformanceDiagnostics {
    public init() {}
    public enum RenderStage: String {
        case tileRaster
        case regionalRepair
        case canvas
        case liveCanvas
        case selection
        case selectionBackdrop
        case eraserPreview
        case vectorFallback
        case predictedGhost
        case export

        public var title: String {
            switch self {
            case .tileRaster: return "Tile-Raster"
            case .regionalRepair: return "Lokale Cache-Reparatur"
            case .canvas: return "Canvas"
            case .liveCanvas: return "Live-Canvas"
            case .selection: return "Lasso/Transform"
            case .selectionBackdrop: return "Lasso-Hintergrund"
            case .eraserPreview: return "Radierer-Vorschau"
            case .vectorFallback: return "Vektor-Fallback"
            case .predictedGhost: return "Pencil-Vorhersage"
            case .export: return "Export"
            }
        }
    }

    public enum Metric: Int, CaseIterable {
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
        case strokeRender
        case lassoFinish

        public var title: String {
            switch self {
            case .frameInterval: return "CADisplayLink-Intervall (Jank-Proxy)"
            case .canvasDraw: return "UIView draw(_:)"
            case .inkDraw: return "Ink-/Cache-Zeichnen"
            case .touchBegan: return "touchesBegan"
            case .touchMoved: return "touchesMoved"
            case .touchEnded: return "touchesEnded"
            case .pencilUpdate: return "Pencil-Sample-Verarbeitung"
            case .viewportCache: return "Viewport-Tile-Suche"
            case .tileRaster: return "Tile-Rasterisierung"
            case .regionalRepair: return "Lokale Cache-Reparatur"
            case .fullCacheRebuild: return "Vollständiger Ink-Cache-Neuaufbau"
            case .fullIndexRebuild: return "Vollständiger räumlicher Index-Neuaufbau"
            case .incrementalIndex: return "Inkrementelle Strich-Indizierung"
            case .vectorFallback: return "Ungecachter Vektor-Fallback"
            case .eraserWork: return "Radierer-Kandidaten/Bearbeitung"
            case .strokeRender: return "Einzelner renderInk-Aufruf"
            case .lassoFinish: return "Lasso-Auswahl beim Loslassen"
            }
        }
    }

    public enum Counter: Int, CaseIterable {
        case missedFrameIntervals
        case fullStrokeIndexRebuilds
        case incrementalStrokeIndexUpdates
        case incrementalTileStrokeAppends
        case tileBuilds
        case tileBuildFailures
        case tileResolutionUpgrades
        case tileQualityRefreshes
        case tileEvictions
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

        public var title: String {
            switch self {
            case .missedFrameIntervals: return "Geschätzte verpasste Refreshes (>1,5× Ziel)"
            case .fullStrokeIndexRebuilds: return "Vollständige räumliche Index-Neuaufbauten"
            case .incrementalStrokeIndexUpdates: return "Inkrementelle Stroke-Index-Updates"
            case .incrementalTileStrokeAppends: return "Neue Striche direkt an Tile-Layer angehängt"
            case .tileBuilds: return "Rasterisierte Tiles"
            case .tileBuildFailures: return "Fehlgeschlagene Tile-Raster"
            case .tileResolutionUpgrades: return "Tile-Auflösungs-Upgrades"
            case .tileQualityRefreshes: return "Tile-Neuraster wegen geänderter Qualitätsregler"
            case .tileEvictions: return "Wegen Speicherlimit entfernte Tiles"
            case .tileCandidateStrokes: return "Beim Rasterisieren betrachtete Striche"
            case .touchBeganCallbacks: return "touchesBegan-Callbacks"
            case .touchMovedCallbacks: return "touchesMoved-Callbacks"
            case .touchEndedCallbacks: return "touchesEnded/cancelled-Callbacks"
            case .pencilSamplesProcessed: return "Verarbeitete Pencil-/Coalesced-Samples"
            case .predictedPencilSamples: return "Gerenderte vorausgesagte Pencil-Samples"
            case .eraserSweepPoints: return "Interpolierte Radierer-Sweep-Punkte"
            case .regionalRepairSuccesses: return "Erfolgreiche lokale Cache-Reparaturen"
            case .regionalRepairFailures: return "Fehlgeschlagene lokale Reparaturen/Fallbacks"
            case .fullInkCacheRebuilds: return "Vollständige Ink-Cache-Neuaufbauten"
            case .vectorFallbackDraws: return "Ungecachte Vektor-Fallback-Zeichnungen"
            case .vectorFallbackStrokes: return "Beim Vektor-Fallback betrachtete Kandidaten"
            case .drawInvalidations: return "Canvas-Invalidierungsanforderungen"
            case .wideDrawInvalidations: return "Großflächige (>80 %) Invalidierungen"
            case .coalescedPencilSamples: return "Verarbeitete Coalesced Pencil-Samples"
            case .eraserCandidates: return "Räumliche Radierer-Kandidaten"
            }
        }
    }

    private static let histogramUpperBounds: [Double] = [
        1, 2, 3, 4, 6, 8, 12, 16.7, 20, 25, 33.3, 50, 75, 100, 250, 500
    ]
    private static let slowEventLimit = 100
    private static let rawEventLimit = 80_000
    private static let qualityRatioUpperBounds: [Double] = [
        0.90, 1.00, 1.10, 1.25, 1.50, 2.00, 3.00, 5.00
    ]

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

    private struct RenderCostStats {
        var timings = TimingStats()
        var sourceSamples = 0
        var selectedSamples = 0
        var pathPoints = 0
        var grainClouds = 0
        var grainParticles = 0

        mutating func add(milliseconds: Double, sourceSamples: Int,
                          selectedSamples: Int, pathPoints: Int,
                          grainClouds: Int, grainParticles: Int) {
            timings.count += 1
            timings.totalMilliseconds += milliseconds
            timings.maximumMilliseconds = max(timings.maximumMilliseconds, milliseconds)
            let bucket = PerformanceDiagnostics.histogramUpperBounds.firstIndex {
                milliseconds <= $0
            } ?? PerformanceDiagnostics.histogramUpperBounds.count
            timings.histogram[bucket] += 1
            self.sourceSamples += sourceSamples
            self.selectedSamples += selectedSamples
            self.pathPoints += pathPoints
            self.grainClouds += grainClouds
            self.grainParticles += grainParticles
        }
    }

    private struct FrameEvent {
        let sequence: Int
        let elapsedSeconds: Double
        let actualMilliseconds: Double
        let expectedMilliseconds: Double
        let estimatedMissedRefreshes: Int
        let quality: RenderQualitySettings
        let interactionPath: String

        var line: String {
            String(format: "#%06d +%.3fs FRAME actual=%.2fms ziel=%.2fms verpasst≈%d path=%@ | %@",
                sequence, elapsedSeconds, actualMilliseconds, expectedMilliseconds,
                estimatedMissedRefreshes, interactionPath, quality.shortDescription)
        }
    }

    private struct StrokeRenderEvent {
        let sequence: Int
        let elapsedSeconds: Double
        let strokeID: UUID
        let tool: DrawingTool
        let style: String
        let pattern: PenLinePattern
        let shapeKind: String
        let stage: RenderStage
        let sourceSampleCount: Int
        let sourceStride: Int
        let selectedSampleCount: Int
        let pathPointCount: Int
        let widthMillimeters: Double
        let pressureSetting: Int
        let roundingSetting: Int
        let sharpnessSetting: Int
        let preview: Bool
        let cachedBase: Bool
        let opacity: Double
        let grainClouds: Int
        let grainParticles: Int
        let durationMilliseconds: Double
        let quality: RenderQualitySettings

        var line: String {
            String(format: "#%06d +%.3fs STROKE id=%@ tool=%@ style=%@ pattern=%@ shape=%@ stage=%@ samples=%d stride=%d selected=%d pathPoints=%d width=%.3fmm pressure=%d round=%d sharp=%d preview=%@ cached=%@ opacity=%.3f grainClouds=%d grainParticles=%d time=%.3fms quality=[%@]",
                sequence, elapsedSeconds, strokeID.uuidString, tool.rawValue, style,
                pattern.rawValue, shapeKind, stage.title, sourceSampleCount,
                sourceStride, selectedSampleCount, pathPointCount, widthMillimeters,
                pressureSetting, roundingSetting, sharpnessSetting,
                preview ? "yes" : "no", cachedBase ? "yes" : "no", opacity,
                grainClouds, grainParticles, durationMilliseconds,
                quality.shortDescription)
        }
    }

    private struct TileRasterEvent {
        let sequence: Int
        let elapsedSeconds: Double
        let x: Int
        let y: Int
        let scale: Double
        let candidateCount: Int
        let markerStrokes: Int
        let inkStrokes: Int
        let tapeStrokes: Int
        let noteStrokes: Int
        let succeeded: Bool
        let durationMilliseconds: Double
        let quality: RenderQualitySettings

        var line: String {
            String(format: "#%06d +%.3fs TILE x=%d y=%d scale=%.3f candidates=%d layers=[marker:%d,ink:%d,tape:%d,note:%d] ok=%@ time=%.3fms quality=[%@]",
                sequence, elapsedSeconds, x, y, scale, candidateCount,
                markerStrokes, inkStrokes, tapeStrokes, noteStrokes,
                succeeded ? "yes" : "no", durationMilliseconds,
                quality.shortDescription)
        }
    }

    private struct RepairEvent {
        let sequence: Int
        let elapsedSeconds: Double
        let width: Double
        let height: Double
        let candidateCount: Int
        let tileCount: Int
        let renderedStrokeCount: Int
        let succeeded: Bool
        let durationMilliseconds: Double
        let quality: RenderQualitySettings

        var line: String {
            String(format: "#%06d +%.3fs REPAIR region=%.1f×%.1fpt candidates=%d tiles=%d rendered=%d ok=%@ time=%.3fms quality=[%@]",
                sequence, elapsedSeconds, width, height, candidateCount, tileCount,
                renderedStrokeCount, succeeded ? "yes" : "no",
                durationMilliseconds, quality.shortDescription)
        }
    }

    private struct LassoEvent {
        let sequence: Int
        let elapsedSeconds: Double
        let mode: LassoMode
        let polygonPoints: Int
        let candidateStrokes: Int
        let candidateSamples: Int
        let selectedStrokes: Int
        let durationMilliseconds: Double

        var line: String {
            String(format: "#%06d +%.3fs LASSO mode=%@ polygonPoints=%d candidates=%d candidateSamples=%d selected=%d time=%.3fms",
                sequence, elapsedSeconds, mode.rawValue, polygonPoints,
                candidateStrokes, candidateSamples, selectedStrokes,
                durationMilliseconds)
        }
    }

    private struct QualityChangeEvent {
        let sequence: Int
        let elapsedSeconds: Double
        let quality: RenderQualitySettings

        var line: String {
            "#\(String(format: "%06d", sequence)) +\(String(format: "%.3f", elapsedSeconds))s QUALITY " + quality.shortDescription
        }
    }

    private enum RawEvent {
        case frame(FrameEvent)
        case stroke(StrokeRenderEvent)
        case tile(TileRasterEvent)
        case repair(RepairEvent)
        case lasso(LassoEvent)
        case quality(QualityChangeEvent)

        var line: String {
            switch self {
            case .frame(let event): return event.line
            case .stroke(let event): return event.line
            case .tile(let event): return event.line
            case .repair(let event): return event.line
            case .lasso(let event): return event.line
            case .quality(let event): return event.line
            }
        }
    }

    /// Fixed-capacity ring: keeps individual events without formatting strings
    /// on hot paths, and overwrites the oldest records rather than aggregating.
    private struct RawEventBuffer {
        let capacity: Int
        private(set) var storage: [RawEvent] = []
        private(set) var nextWriteIndex = 0
        private(set) var overwrittenCount = 0

        mutating func append(_ event: RawEvent) {
            if storage.count < capacity {
                storage.append(event)
                return
            }
            storage[nextWriteIndex] = event
            nextWriteIndex = (nextWriteIndex + 1) % capacity
            overwrittenCount += 1
        }

        mutating func reset() {
            storage.removeAll(keepingCapacity: true)
            nextWriteIndex = 0
            overwrittenCount = 0
        }

        var chronological: [RawEvent] {
            guard storage.count == capacity, nextWriteIndex != 0 else { return storage }
            return Array(storage[nextWriteIndex...]) + Array(storage[..<nextWriteIndex])
        }

        func recent(_ count: Int) -> [RawEvent] {
            let wanted = min(max(0, count), storage.count)
            guard wanted > 0 else { return [] }
            guard storage.count == capacity else { return Array(storage.suffix(wanted)) }
            let start = (nextWriteIndex + capacity - wanted) % capacity
            return (0..<wanted).map { storage[(start + $0) % capacity] }
        }
    }

    private struct QualityFrameKey: Hashable {
        let quality: RenderQualitySettings
        let interactionPath: String
    }

    private struct QualityFrameStats {
        var count = 0
        var intervalRatioTotal = 0.0
        var missedIntervalCount = 0
        var estimatedMissedRefreshes = 0
        var ratioHistogram = Array(repeating: 0, count: PerformanceDiagnostics.qualityRatioUpperBounds.count + 1)

        mutating func add(actualMilliseconds: Double, expectedMilliseconds: Double,
                          estimatedMissed: Int) {
            guard expectedMilliseconds > 0 else { return }
            let ratio = actualMilliseconds / expectedMilliseconds
            guard ratio.isFinite else { return }
            count += 1
            intervalRatioTotal += ratio
            if ratio > 1.5 { missedIntervalCount += 1 }
            estimatedMissedRefreshes += estimatedMissed
            let bucket = PerformanceDiagnostics.qualityRatioUpperBounds.firstIndex(where: {
                ratio <= $0
            }) ?? PerformanceDiagnostics.qualityRatioUpperBounds.count
            ratioHistogram[bucket] += 1
        }

        var p95Ratio: Double? {
            guard count > 0 else { return nil }
            let desired = max(1, Int(ceil(Double(count) * 0.95)))
            var accumulated = 0
            for index in ratioHistogram.indices {
                accumulated += ratioHistogram[index]
                if accumulated >= desired {
                    if index < PerformanceDiagnostics.qualityRatioUpperBounds.count {
                        return PerformanceDiagnostics.qualityRatioUpperBounds[index]
                    }
                    return PerformanceDiagnostics.qualityRatioUpperBounds.last! * 2
                }
            }
            return nil
        }

        var hitchPercent: Double {
            count > 0 ? Double(missedIntervalCount) / Double(count) * 100 : 0
        }

        var classification: String {
            guard count >= 60, let p95Ratio else { return "NOCH NICHT GENUG FRAMES (\(count)/60)" }
            if p95Ratio <= 1.25 && hitchPercent <= 3 { return "FLÜSSIG GEMESSEN" }
            if p95Ratio >= 1.5 || hitchPercent >= 8 { return "RUCKLER GEMESSEN" }
            return "GRENZBEREICH"
        }
    }

    public private(set) var isRecording = false
    public private(set) var hasSession = false
    public private(set) var currentRenderQuality = RenderQualitySettings.default
    private var startedAt: CFTimeInterval = 0
    private var stoppedAt: CFTimeInterval = 0
    private var startedDate = Date()
    private var expectedFrameMilliseconds = 16.67
    private var initialContext = ""
    private var initialLowPowerMode = false
    private var initialThermalState = "unbekannt"
    private var initialRenderQuality = RenderQualitySettings.default
    private var initialResources: ResourceSnapshot?
    private var finalResources: ResourceSnapshot?
    private var timings = Array(repeating: TimingStats(), count: Metric.allCases.count)
    private var counters = Array(repeating: 0, count: Counter.allCases.count)
    private var slowEvents: [String] = []
    private var rawEvents = RawEventBuffer(capacity: 80_000)
    private var qualityFrames: [QualityFrameKey: QualityFrameStats] = [:]
    private var renderCostsByStyle: [String: RenderCostStats] = [:]
    private var nextSequence = 1

    public func start(expectedFrameMilliseconds: Double, context: String,
               renderQuality: RenderQualitySettings) {
        isRecording = true
        hasSession = true
        startedAt = CACurrentMediaTime()
        stoppedAt = 0
        startedDate = Date()
        self.expectedFrameMilliseconds = max(1, expectedFrameMilliseconds)
        initialContext = context
        currentRenderQuality = renderQuality
        initialRenderQuality = renderQuality
        initialLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        initialThermalState = Self.thermalStateName(ProcessInfo.processInfo.thermalState)
        initialResources = resourceSnapshot()
        finalResources = nil
        timings = Array(repeating: TimingStats(), count: Metric.allCases.count)
        counters = Array(repeating: 0, count: Counter.allCases.count)
        slowEvents.removeAll(keepingCapacity: true)
        rawEvents.reset()
        qualityFrames.removeAll(keepingCapacity: true)
        renderCostsByStyle.removeAll(keepingCapacity: true)
        nextSequence = 1
        append(.quality(QualityChangeEvent(sequence: takeSequence(), elapsedSeconds: 0,
                                           quality: renderQuality)))
    }

    public func stop() {
        guard isRecording else { return }
        stoppedAt = CACurrentMediaTime()
        finalResources = resourceSnapshot()
        isRecording = false
    }

    public func updateRenderQuality(_ quality: RenderQualitySettings) {
        guard quality != currentRenderQuality else { return }
        currentRenderQuality = quality
        guard isRecording else { return }
        append(.quality(QualityChangeEvent(sequence: takeSequence(),
            elapsedSeconds: elapsedSeconds, quality: quality)))
    }

    public func record(_ metric: Metric, milliseconds: Double) {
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

    public func recordFrameInterval(actualMilliseconds: Double, expectedMilliseconds: Double,
                             interactionPath: String) {
        if expectedMilliseconds.isFinite && expectedMilliseconds > 0 {
            expectedFrameMilliseconds = expectedMilliseconds
        }
        guard isRecording, actualMilliseconds.isFinite, actualMilliseconds >= 0 else { return }
        let expected = expectedFrameMilliseconds
        let estimate = actualMilliseconds > expected * 1.5
            ? max(1, Int(actualMilliseconds / expected) - 1) : 0
        let elapsed = max(0, CACurrentMediaTime() - startedAt)
        append(.frame(FrameEvent(sequence: takeSequence(), elapsedSeconds: elapsed,
            actualMilliseconds: actualMilliseconds, expectedMilliseconds: expected,
            estimatedMissedRefreshes: estimate, quality: currentRenderQuality,
            interactionPath: interactionPath)))
        let key = QualityFrameKey(quality: currentRenderQuality,
                                  interactionPath: interactionPath)
        var qualityStats = qualityFrames[key] ?? QualityFrameStats()
        qualityStats.add(actualMilliseconds: actualMilliseconds,
                         expectedMilliseconds: expected, estimatedMissed: estimate)
        qualityFrames[key] = qualityStats
        record(.frameInterval, milliseconds: actualMilliseconds)
        if estimate > 0 { increment(.missedFrameIntervals, by: estimate) }
    }

    public func recordStrokeRender(stroke: InkStroke, stage: RenderStage,
                            sourceStride: Int, selectedSampleCount: Int,
                            pathPointCount: Int, preview: Bool, cachedBase: Bool,
                            opacity: Double, grainClouds: Int, grainParticles: Int,
                            quality: RenderQualitySettings, milliseconds: Double) {
        guard isRecording else { return }
        record(.strokeRender, milliseconds: milliseconds)
        let appearance = stroke.appearance
        let shapeKind = stroke.shape?.kind.rawValue ??
            (stroke.wasPrecisionClipped ? "fragment" : stroke.isClosedFragment ? "closed-fragment" : "freehand")
        let event = StrokeRenderEvent(sequence: takeSequence(),
            elapsedSeconds: max(0, CACurrentMediaTime() - startedAt),
            strokeID: stroke.id, tool: stroke.tool, style: appearance.kind,
            pattern: appearance.pattern, shapeKind: shapeKind, stage: stage,
            sourceSampleCount: stroke.samples.count, sourceStride: sourceStride,
            selectedSampleCount: selectedSampleCount, pathPointCount: pathPointCount,
            widthMillimeters: appearance.widthMM, pressureSetting: appearance.pressure,
            roundingSetting: appearance.rounding, sharpnessSetting: appearance.sharpness,
            preview: preview, cachedBase: cachedBase, opacity: opacity,
            grainClouds: grainClouds, grainParticles: grainParticles,
            durationMilliseconds: milliseconds, quality: quality)
        let costKey = "\(stroke.tool.rawValue)/\(appearance.kind)/\(appearance.pattern.rawValue) width=\(String(format: "%.2f", appearance.widthMM))mm · \(stage.rawValue) · \(quality.shortDescription)"
        var styleStats = renderCostsByStyle[costKey] ?? RenderCostStats()
        styleStats.add(milliseconds: milliseconds, sourceSamples: stroke.samples.count,
            selectedSamples: selectedSampleCount, pathPoints: pathPointCount,
            grainClouds: grainClouds, grainParticles: grainParticles)
        renderCostsByStyle[costKey] = styleStats
        append(.stroke(event))
    }

    public func recordTileRaster(x: Int, y: Int, scale: CGFloat, candidates: Int,
                          layerCounts: [Int], succeeded: Bool,
                          milliseconds: Double) {
        guard isRecording else { return }
        append(.tile(TileRasterEvent(sequence: takeSequence(),
            elapsedSeconds: max(0, CACurrentMediaTime() - startedAt), x: x, y: y,
            scale: Double(scale), candidateCount: candidates,
            markerStrokes: layerCounts.indices.contains(0) ? layerCounts[0] : 0,
            inkStrokes: layerCounts.indices.contains(1) ? layerCounts[1] : 0,
            tapeStrokes: layerCounts.indices.contains(2) ? layerCounts[2] : 0,
            noteStrokes: layerCounts.indices.contains(3) ? layerCounts[3] : 0,
            succeeded: succeeded, durationMilliseconds: milliseconds,
            quality: currentRenderQuality)))
    }

    public func recordRegionalRepair(width: CGFloat, height: CGFloat, candidates: Int,
                              tiles: Int, renderedStrokes: Int, succeeded: Bool,
                              milliseconds: Double) {
        guard isRecording else { return }
        append(.repair(RepairEvent(sequence: takeSequence(),
            elapsedSeconds: max(0, CACurrentMediaTime() - startedAt),
            width: Double(width), height: Double(height), candidateCount: candidates,
            tileCount: tiles, renderedStrokeCount: renderedStrokes,
            succeeded: succeeded, durationMilliseconds: milliseconds,
            quality: currentRenderQuality)))
    }

    public func recordLassoFinish(mode: LassoMode, polygonPoints: Int,
                           candidateStrokes: Int, candidateSamples: Int,
                           selectedStrokes: Int, milliseconds: Double) {
        guard isRecording else { return }
        record(.lassoFinish, milliseconds: milliseconds)
        append(.lasso(LassoEvent(sequence: takeSequence(),
            elapsedSeconds: max(0, CACurrentMediaTime() - startedAt), mode: mode,
            polygonPoints: polygonPoints, candidateStrokes: candidateStrokes,
            candidateSamples: candidateSamples, selectedStrokes: selectedStrokes,
            durationMilliseconds: milliseconds)))
    }

    public func increment(_ counter: Counter, by amount: Int = 1) {
        guard isRecording, amount > 0 else { return }
        counters[counter.rawValue] += amount
    }

    public func value(for counter: Counter) -> Int {
        counters[counter.rawValue]
    }

    public func qualityStatus(for quality: RenderQualitySettings) -> String {
        let matching = qualityFrames.filter { $0.key.quality == quality }
        guard !matching.isEmpty else { return "Diese Kombination wurde noch nicht gemessen." }
        let active = matching.filter { $0.key.interactionPath != "LEERLAUF" }
        let candidates = active.isEmpty
            ? matching.filter { $0.key.interactionPath == "LEERLAUF" } : active
        let measured = candidates.filter { $0.value.count >= 60 }
        guard let worst = measured.max(by: { left, right in
            let leftSeverity: Int
            switch left.value.classification {
            case "RUCKLER GEMESSEN": leftSeverity = 2
            case "GRENZBEREICH": leftSeverity = 1
            case "FLÜSSIG GEMESSEN": leftSeverity = 0
            default: leftSeverity = -1
            }
            let rightSeverity: Int
            switch right.value.classification {
            case "RUCKLER GEMESSEN": rightSeverity = 2
            case "GRENZBEREICH": rightSeverity = 1
            case "FLÜSSIG GEMESSEN": rightSeverity = 0
            default: rightSeverity = -1
            }
            if leftSeverity != rightSeverity { return leftSeverity < rightSeverity }
            return (left.value.p95Ratio ?? 0) < (right.value.p95Ratio ?? 0)
        }) else {
            let detail = candidates.map {
                "\($0.key.interactionPath) \($0.value.count)/60"
            }.joined(separator: ", ")
            return active.isEmpty
                ? "Nur Leerlauf erfasst (\(detail)); aktive Interaktion noch nicht gemessen."
                : "Noch nicht genug Frames je Interaktionspfad (\(detail))."
        }
        let p95 = worst.value.p95Ratio.map { String(format: "p95≈%.2f× Framebudget", $0) } ?? "p95=n/a"
        let pendingCount = candidates.filter { $0.value.count < 60 }.count
        let pending: String
        if active.isEmpty { pending = " · nur Leerlauf, Interaktion nicht gemessen" }
        else if pendingCount > 0 { pending = " · \(pendingCount) Pfad(e) noch unter 60 Frames" }
        else { pending = "" }
        return "\(worst.value.classification) · \(worst.key.interactionPath) · n=\(worst.value.count) Frames · \(p95) · >1,5×: \(String(format: "%.1f", worst.value.hitchPercent)) %\(pending)"
    }

    private func qualityAssessmentLines() -> [String] {
        guard !qualityFrames.isEmpty else {
            return ["Noch keine Qualitätskombination gemessen. Nach dem Schließen dichte Canvas-Aktion testen; Interaktionspfade werden getrennt gezählt."]
        }
        let sorted = qualityFrames.sorted { left, right in
            let leftQuality = left.key.quality, rightQuality = right.key.quality
            if leftQuality.totalQualityPercent != rightQuality.totalQualityPercent {
                return leftQuality.totalQualityPercent > rightQuality.totalQualityPercent
            }
            if leftQuality.pointDetailPercent != rightQuality.pointDetailPercent {
                return leftQuality.pointDetailPercent > rightQuality.pointDetailPercent
            }
            if leftQuality.pencilGrainPercent != rightQuality.pencilGrainPercent {
                return leftQuality.pencilGrainPercent > rightQuality.pencilGrainPercent
            }
            if leftQuality.tileResolutionPercent != rightQuality.tileResolutionPercent {
                return leftQuality.tileResolutionPercent > rightQuality.tileResolutionPercent
            }
            return left.key.interactionPath < right.key.interactionPath
        }
        var lines = ["Frameintervalle nach exakter Regler-Kombination UND Interaktionspfad; mindestens 60 Frames je Pfad. Leerlauf zählt nicht als Interaktionsnachweis."]
        for (key, stats) in sorted {
            let p95 = stats.p95Ratio.map { String(format: "%.2f×", $0) } ?? "n/a"
            lines.append("\(stats.classification): path=\(key.interactionPath) | \(key.quality.shortDescription) | n=\(stats.count) | p95≈\(p95) | >1,5×=\(String(format: "%.1f", stats.hitchPercent))% | verpasste Refreshes≈\(stats.estimatedMissedRefreshes)")
        }
        let paths = Set(qualityFrames.keys.map(\.interactionPath)
            .filter { $0 != "LEERLAUF" }).sorted()
        if paths.isEmpty {
            lines.append("Bisher nur Leerlauf-Frames: daraus lässt sich keine flüssige Zeichen-/Pan-/Lasso-Qualität ableiten.")
        } else {
            for path in paths {
                let stable = sorted.first {
                    $0.key.interactionPath == path && $0.value.count >= 60 &&
                        $0.value.classification == "FLÜSSIG GEMESSEN"
                }
                let lagging = sorted.first {
                    $0.key.interactionPath == path && $0.value.count >= 60 &&
                        $0.value.classification == "RUCKLER GEMESSEN"
                }
                if let stable {
                    lines.append("Höchste bislang flüssige Kombination für \(path): \(stable.key.quality.shortDescription)")
                } else if let lagging {
                    lines.append("\(path) bislang ruckelig bei: \(lagging.key.quality.shortDescription)")
                } else {
                    lines.append("Für \(path) fehlen noch 60 Frames je exakter Regler-Kombination.")
                }
            }
        }
        return lines
    }

    private func renderCostLines() -> [String] {
        renderCostsByStyle.sorted {
            $0.value.timings.totalMilliseconds > $1.value.timings.totalMilliseconds
        }.map { key, stats in
            let timing = stats.timings
            let average = timing.count > 0 ? timing.totalMilliseconds / Double(timing.count) : 0
            return String(format: "%@: calls=%d total=%.2fms avg=%.3f p95≈%@ max=%.3f | samples=%d selected=%d pathPoints=%d grainClouds=%d grainParticles=%d",
                key, timing.count, timing.totalMilliseconds, average,
                Self.percentile(timing, fraction: 0.95), timing.maximumMilliseconds,
                stats.sourceSamples, stats.selectedSamples, stats.pathPoints,
                stats.grainClouds, stats.grainParticles)
        }
    }

    public func liveSummary(context: String) -> String {
        var lines = [
            "STATUS: \(isRecording ? "AUFZEICHNUNG LÄUFT" : hasSession ? "GESTOPPT" : "BEREIT")",
            String(format: "Dauer: %.1f s | Frame-Ziel zuletzt: %.2f ms | angezeigte Rate≈%.0f Hz",
                   elapsedSeconds, expectedFrameMilliseconds, 1000 / expectedFrameMilliseconds),
            "",
            "DEV-MENÜ / RENDERQUALITÄT",
            "Aktuell: \(currentRenderQuality.shortDescription)",
            qualityStatus(for: currentRenderQuality),
            "",
            "TESTERGEBNISSE JE REGLER-KOMBINATION"
        ]
        lines.append(contentsOf: qualityAssessmentLines())
        lines += ["", "AKTUELLER CANVAS-ZUSTAND", context, "", "LAUFZEIT-MESSWERTE"]
        let keyMetrics: [Metric] = [.frameInterval, .canvasDraw, .inkDraw, .strokeRender,
                                    .touchMoved, .pencilUpdate, .tileRaster,
                                    .regionalRepair, .fullCacheRebuild, .fullIndexRebuild,
                                    .lassoFinish, .vectorFallback, .eraserWork]
        for metric in keyMetrics {
            let stats = timings[metric.rawValue]
            guard stats.count > 0 else { continue }
            lines.append(Self.timingLine(metric, stats))
        }
        if timings.allSatisfy({ $0.count == 0 }) {
            lines.append("Noch keine Canvas-Messwerte. Messung starten, schließen und auf der Seite arbeiten.")
        }
        lines.append("")
        lines.append("ZÄHLER")
        for counter in [Counter.missedFrameIntervals, .tileBuilds, .tileBuildFailures,
                        .tileQualityRefreshes, .tileEvictions, .incrementalTileStrokeAppends,
                        .regionalRepairFailures,
                        .fullStrokeIndexRebuilds, .incrementalStrokeIndexUpdates,
                        .vectorFallbackDraws, .vectorFallbackStrokes,
                        .eraserCandidates, .eraserSweepPoints] {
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
        lines.append("KOSTEN JE STIFT/STIL/RENDERPFAD (abgeleitete Vergleichsansicht; Rohdaten folgen)")
        let renderCosts = renderCostLines()
        if renderCosts.isEmpty { lines.append("Noch keine einzelnen Striche gerendert.") }
        else { lines.append(contentsOf: renderCosts) }
        lines.append("")
        lines.append("NEUESTE ROHE EINZELEREIGNISSE (nicht nach Stift/Strich zusammengefasst)")
        let recent = rawEvents.recent(18)
        if recent.isEmpty { lines.append("Noch keine Einzelereignisse.") }
        else { lines.append(contentsOf: recent.map(\.line)) }
        lines.append("Ringpuffer: \(rawEvents.storage.count)/\(Self.rawEventLimit), älteste überschrieben: \(rawEvents.overwrittenCount)")
        lines.append("")
        lines.append("Einzelne renderInk-Aufrufe und Frame-Intervalle stehen vollständig im teilbaren Bericht.")
        return lines.joined(separator: "\n")
    }

    public func report(context: String) -> String {
        let finalTime = isRecording ? CACurrentMediaTime() : stoppedAt
        let elapsed = max(0, finalTime - startedAt)
        let isoDate = ISO8601DateFormatter().string(from: startedDate)
        var lines = [
            "GOODNOTES – PERFORMANCE-DEV-DIAGNOSE",
            "Version: V66",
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
            String(format: "Bildwiederholrate zuletzt (geschätzt): %.0f Hz", 1000 / expectedFrameMilliseconds),
            String(format: "Frame-Zielintervall zuletzt: %.2f ms", expectedFrameMilliseconds),
            "Renderqualität beim Start: \(initialRenderQuality.shortDescription)",
            "Renderqualität aktuell: \(currentRenderQuality.shortDescription)",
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
        lines.append("QUALITÄTSTESTS JE EXAKTER REGLER-KOMBINATION")
        lines.append(contentsOf: qualityAssessmentLines())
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
        lines.append("KOSTEN JE STIFT/STIL/RENDERPFAD (abgeleitete Vergleichsansicht; keine Rohereignisse entfernt)")
        let renderCosts = renderCostLines()
        if renderCosts.isEmpty { lines.append("Keine Strich-Renderaufrufe aufgezeichnet.") }
        else { lines.append(contentsOf: renderCosts) }
        lines.append("")
        lines.append("ROHE EINZELEREIGNISSE (älteste zuerst; nicht zusammengefasst)")
        lines.append("Gespeichert: \(rawEvents.storage.count) von max. \(Self.rawEventLimit); wegen Ringpuffer überschrieben: \(rawEvents.overwrittenCount)")
        lines.append("Format: jede FRAME-Zeile ist ein CADisplayLink-Callback-Intervall; jede STROKE-Zeile ist genau ein renderInk-Aufruf. TILE/REPAIR/LASSO/QUALITY protokollieren jeweils einen einzelnen Aufruf/Wechsel.")
        let events = rawEvents.chronological
        if events.isEmpty { lines.append("Keine Rohereignisse aufgezeichnet.") }
        else { lines.append(contentsOf: events.map(\.line)) }
        lines.append("")
        lines.append("Die Stroke-Sample-Arrays werden durch diese Diagnose nicht verändert. Der Bericht nennt pro Renderaufruf Original-Samplezahl, tatsächlich gewählten Darstellungsumfang, Werkzeug/Stil, Renderpfad, Qualität und Laufzeit.")
        lines.append("Hinweis: Displaywerte sind CADisplayLink-Callback-Intervalle (Jank-Proxy), keine vollständige Core-Animation-Present- oder GPU-Auslastungsmessung. Die Frame-Grenze ist relativ zum gemessenen Zielintervall und zu den gerade sichtbaren Inhalten.")
        lines.append("Die Messung selbst erzeugt etwas CPU- und Speicheraufwand für die Einzelprotokolle. Sie ist kein synthetischer Benchmark und kein Ersatz für Instruments oder den iPad-/Pencil-Test.")
        return lines.joined(separator: "\n")
    }

    private func append(_ event: RawEvent) {
        guard isRecording else { return }
        rawEvents.append(event)
    }

    private func takeSequence() -> Int {
        defer { nextSequence += 1 }
        return nextSequence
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
