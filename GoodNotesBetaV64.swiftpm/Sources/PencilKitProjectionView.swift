import PencilKit
import UIKit

/// A non-interactive PencilKit display surface. NotebookView remains the touch
/// controller and source of session-local InkStroke values; this view is the
/// only normal ink display path. Committed and live strokes are kept separate
/// so an unfinished stroke never requires rebuilding the committed drawing.
final class PencilKitProjectionView: UIView {
    static let referenceSize = CGSize(width: 720, height: 720 * 210 / 148)
    private static let layerCount = 3 // marker, ordinary ink, tape

    private let committedCanvases = (0..<3).map { _ in PKCanvasView(frame: .zero) }
    private let livePrefixCanvases = (0..<3).map { _ in PKCanvasView(frame: .zero) }
    private let liveCanvases = (0..<3).map { _ in PKCanvasView(frame: .zero) }
    private let fillOverlay = PencilKitObjectOverlay(frame: .zero)
    private let objectOverlay = PencilKitObjectOverlay(frame: .zero)
    private var committedRevision: UInt64?
    private var committedSourceCount = 0
    private var committedProjectedStrokes = Array(repeating: [PKStroke](), count: 3)
    private var hasLiveDrawing = false
    private var liveStrokeID: UUID?
    private var liveTool: DrawingTool?
    private var liveAppearance: InkAppearance?
    private var liveShape: InkShape?
    private var livePrefixSampleCount = 0
    private var livePrefixStrokes = Array(repeating: [PKStroke](), count: 3)
    private var liveHasFill = false
    private var liveProjectionGeneration: UInt64 = 0
    private var pendingLiveClear: DispatchWorkItem?
    private let liveChunkSize = 128
    private let liveTailSize = 48

    var drawFills: ((CGContext, CGRect) -> Void)? {
        didSet { fillOverlay.drawObjects = drawFills }
    }
    var drawObjects: ((CGContext, CGRect) -> Void)? {
        didSet { objectOverlay.drawObjects = drawObjects }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        clipsToBounds = true
        layer.shouldRasterize = false
        layer.allowsEdgeAntialiasing = true
        layer.magnificationFilter = .linear
        layer.minificationFilter = .trilinear
        for layer in 0..<Self.layerCount {
            configure(committedCanvases[layer])
            configure(livePrefixCanvases[layer])
            configure(liveCanvases[layer])
            // Keep both live portions in their semantic layer: highlighter
            // below ordinary ink, tape above it.
            addSubview(committedCanvases[layer])
            addSubview(livePrefixCanvases[layer])
            addSubview(liveCanvases[layer])
            if layer == 0 {
                fillOverlay.backgroundColor = .clear
                fillOverlay.isOpaque = false
                fillOverlay.isUserInteractionEnabled = false
                addSubview(fillOverlay) // Fill is decoration, not a stroke; keep PK ink above it.
            }
        }
        objectOverlay.backgroundColor = .clear
        objectOverlay.isOpaque = false
        objectOverlay.isUserInteractionEnabled = false
        addSubview(objectOverlay)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        let scale = window?.screen.scale ?? UIScreen.main.scale
        layer.contentsScale = scale
        for canvas in committedCanvases + livePrefixCanvases + liveCanvases {
            canvas.contentScaleFactor = scale
            canvas.layer.contentsScale = scale
            canvas.setNeedsDisplay()
        }
    }

    private func configure(_ canvas: PKCanvasView) {
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.isUserInteractionEnabled = false
        canvas.layer.shouldRasterize = false
        canvas.layer.allowsEdgeAntialiasing = true
        canvas.layer.magnificationFilter = .linear
        canvas.layer.minificationFilter = .trilinear
        canvas.isScrollEnabled = false
        canvas.contentInsetAdjustmentBehavior = .never
        canvas.bounces = false
        canvas.alwaysBounceHorizontal = false
        canvas.alwaysBounceVertical = false
        canvas.showsHorizontalScrollIndicator = false
        canvas.showsVerticalScrollIndicator = false
        canvas.contentInset = .zero
        canvas.contentOffset = .zero
        canvas.contentSize = Self.referenceSize
        canvas.minimumZoomScale = 1
        canvas.maximumZoomScale = 1
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let pageBounds = CGRect(origin: .zero, size: Self.referenceSize)
        for canvas in committedCanvases + livePrefixCanvases + liveCanvases {
            canvas.bounds = pageBounds
            canvas.center = CGPoint(x: pageBounds.midX, y: pageBounds.midY)
            canvas.transform = .identity
            canvas.frame = pageBounds
            canvas.contentSize = Self.referenceSize
            canvas.contentOffset = .zero
        }
        fillOverlay.frame = pageBounds
        objectOverlay.frame = pageBounds
    }

    /// `InkStroke` coordinates are normalized to A5. Keep PencilKit's internal
    /// coordinate system fixed and transform the whole surface with the page.
    func setPageFrame(_ pageFrame: CGRect) {
        guard pageFrame.width > 0, pageFrame.height > 0 else {
            isHidden = true
            return
        }
        isHidden = false
        bounds = CGRect(origin: .zero, size: Self.referenceSize)
        center = CGPoint(x: pageFrame.midX, y: pageFrame.midY)
        transform = CGAffineTransform(scaleX: pageFrame.width / Self.referenceSize.width,
                                      y: pageFrame.height / Self.referenceSize.height)
    }

    func setCommitted(_ strokes: [InkStroke], revision: UInt64, force: Bool = false) {
        guard force || committedRevision != revision else { return }
        committedRevision = revision
        committedSourceCount = strokes.count
        committedProjectedStrokes = Self.project(strokes)
        for layer in 0..<Self.layerCount {
            committedCanvases[layer].drawing =
                PKDrawing(strokes: committedProjectedStrokes[layer])
        }
        fillOverlay.setNeedsDisplay()
        objectOverlay.setNeedsDisplay()
    }

    /// Reuse immutable PencilKit strokes for a simple page append. Structural
    /// edits and note-owned marks take the full-sync path instead.
    func appendCommitted(_ stroke: InkStroke, previousSourceCount: Int,
                         revision: UInt64) -> Bool {
        guard previousSourceCount == committedSourceCount,
              !stroke.isNote, stroke.noteParent == nil,
              !stroke.samples.isEmpty else { return false }
        let appended = Self.project([stroke])
        guard appended.contains(where: { !$0.isEmpty }) else { return false }
        for layer in 0..<Self.layerCount where !appended[layer].isEmpty {
            committedProjectedStrokes[layer].append(contentsOf: appended[layer])
            committedCanvases[layer].drawing =
                PKDrawing(strokes: committedProjectedStrokes[layer])
        }
        committedSourceCount += 1
        committedRevision = revision
        if stroke.appearance.fillOpacity > 0 { fillOverlay.setNeedsDisplay() }
        // PKCanvasView commits its drawing through a later layer update. Keep
        // the identical live stroke visible for one short handoff window so a
        // lift cannot expose the paper between the two retained surfaces.
        finishLiveHandoff(for: stroke.id)
        return true
    }

    func finishLiveHandoff(for expectedStrokeID: UUID? = nil) {
        guard hasLiveDrawing, let liveStrokeID,
              expectedStrokeID == nil || expectedStrokeID == liveStrokeID else { return }
        pendingLiveClear?.cancel()
        let generation = liveProjectionGeneration
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.liveProjectionGeneration == generation,
                  self.liveStrokeID == liveStrokeID else { return }
            self.pendingLiveClear = nil
            self.setLive([])
        }
        pendingLiveClear = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04, execute: work)
    }

    func setLive(_ strokes: [InkStroke]) {
        pendingLiveClear?.cancel()
        pendingLiveClear = nil
        liveProjectionGeneration &+= 1
        let previousLiveHadFill = liveHasFill
        guard let stroke = strokes.last else {
            guard hasLiveDrawing else { return }
            hasLiveDrawing = false
            resetLiveProjection()
            if previousLiveHadFill { fillOverlay.setNeedsDisplay() }
            return
        }

        let newLiveHasFill = stroke.appearance.fillOpacity > 0 && stroke.shape != nil
        if previousLiveHadFill || newLiveHasFill { fillOverlay.setNeedsDisplay() }
        let changedStroke = liveStrokeID != stroke.id || liveTool != stroke.tool ||
            liveAppearance != stroke.appearance || liveShape != stroke.shape ||
            stroke.samples.count < livePrefixSampleCount
        if changedStroke {
            resetLiveProjection()
            liveStrokeID = stroke.id
            liveTool = stroke.tool
            liveAppearance = stroke.appearance
            liveShape = stroke.shape
        }
        hasLiveDrawing = true
        liveHasFill = newLiveHasFill
        // Note-owned ink is an app object rather than a normal PencilKit
        // stroke, but its live samples still need repainting in the clip overlay.
        if stroke.isNote || stroke.noteParent != nil { objectOverlay.setNeedsDisplay() }

        // Keep only a bounded sample tail hot. PencilKit still owns the visible
        // stroke; stable 128-sample prefixes are handed to its retained canvas
        // in chunks so a long gesture does not rebuild its entire path at every
        // Pencil callback. Highlighter alpha, custom patterns and shaped paths
        // stay whole to avoid visible seams or a reset dash phase.
        guard canChunkLiveStroke(stroke), stroke.samples.count > liveTailSize else {
            let projected = Self.project([stroke])
            for layer in 0..<Self.layerCount {
                if !livePrefixStrokes[layer].isEmpty {
                    livePrefixCanvases[layer].drawing = PKDrawing()
                    livePrefixStrokes[layer].removeAll(keepingCapacity: true)
                }
                liveCanvases[layer].drawing = PKDrawing(strokes: projected[layer])
            }
            livePrefixSampleCount = 0
            return
        }

        let stableCount = stroke.samples.count - liveTailSize
        if stableCount - livePrefixSampleCount >= liveChunkSize {
            let start = livePrefixSampleCount == 0 ? 0 : livePrefixSampleCount - 1
            var prefix = stroke
            prefix.samples = Array(stroke.samples[start..<stableCount])
            prefix.shape = nil
            let projected = Self.project([prefix])
            for layer in 0..<Self.layerCount where !projected[layer].isEmpty {
                livePrefixStrokes[layer].append(contentsOf: projected[layer])
                livePrefixCanvases[layer].drawing =
                    PKDrawing(strokes: livePrefixStrokes[layer])
            }
            livePrefixSampleCount = stableCount
        }

        let tailStart = livePrefixSampleCount > 0 ? livePrefixSampleCount - 1 : 0
        var tail = stroke
        tail.samples = Array(stroke.samples[tailStart...])
        tail.shape = nil
        let projected = Self.project([tail])
        for layer in 0..<Self.layerCount {
            liveCanvases[layer].drawing = PKDrawing(strokes: projected[layer])
        }
    }

    private func resetLiveProjection() {
        for canvas in livePrefixCanvases + liveCanvases { canvas.drawing = PKDrawing() }
        livePrefixStrokes = Array(repeating: [PKStroke](), count: Self.layerCount)
        livePrefixSampleCount = 0
        liveHasFill = false
        liveStrokeID = nil
        liveTool = nil
        liveAppearance = nil
        liveShape = nil
    }

    private func canChunkLiveStroke(_ stroke: InkStroke) -> Bool {
        guard stroke.shape == nil, stroke.tool != .highlighter,
              stroke.tool != .tape, stroke.tool != .pencil else { return false }
        let styleUsesPattern = stroke.tool == .drawShape ||
            (stroke.tool == .fineliner && stroke.appearance.kind == "ballpoint")
        return !styleUsesPattern || stroke.appearance.pattern == .solid
    }

    private static func project(_ source: [InkStroke]) -> [[PKStroke]] {
        // Note-owned marks and note cards remain app objects and are painted by
        // the overlay because PencilKit has no note/clip primitive.
        let ordered = source.enumerated().filter {
            !$0.element.isNote && $0.element.noteParent == nil &&
                !$0.element.samples.isEmpty &&
                $0.element.tool != .eraser && $0.element.tool != .lasso
        }.sorted { left, right in
            let leftLayer = layer(for: left.element)
            let rightLayer = layer(for: right.element)
            return leftLayer == rightLayer ? left.offset < right.offset : leftLayer < rightLayer
        }
        var result = Array(repeating: [PKStroke](), count: layerCount)
        for item in ordered {
            result[layer(for: item.element)].append(contentsOf: makeStrokes(item.element))
        }
        return result
    }

    private static func layer(for stroke: InkStroke) -> Int {
        if stroke.tool == .highlighter { return 0 }
        if stroke.tool == .tape { return 2 }
        return 1
    }

    private static func makeStrokes(_ stroke: InkStroke) -> [PKStroke] {
        guard let first = stroke.samples.first else { return [] }
        let appearance = stroke.appearance
        let straightTape = stroke.tool == .tape && appearance.straightTape &&
            stroke.samples.count > 1
        let samples: [StrokeSample]
        if straightTape, let last = stroke.samples.last { samples = [first, last] }
        else { samples = stroke.samples }

        let requestedBaseWidth = CGFloat(max(0.1, appearance.widthMM) / 148) *
            referenceSize.width
        // A .1 mm ballpoint becomes less than half a reference point on the
        // paper. Keep its minimum safely above a single antialiased pixel; the
        // user's stored millimeter setting remains unchanged.
        let minimumBallpointWidth: CGFloat =
            stroke.tool == .fineliner && appearance.kind == "ballpoint" ? 1.35 : 0.7
        let baseWidth = max(minimumBallpointWidth, requestedBaseWidth)
        let inkType = inkType(for: stroke)
        var alpha: CGFloat = 1
        if stroke.tool == .highlighter { alpha = CGFloat(appearance.markerOpacity) }
        if stroke.tool == .pencil { alpha = 0.72 }
        if stroke.tool == .tape && appearance.tapeRevealed { alpha = 0.25 }
        let ink = PKInk(inkType,
                        color: PenPalette.color(appearance.color).withAlphaComponent(alpha))

        let straightTapeAngle: CGFloat
        if straightTape, let last = samples.last {
            straightTapeAngle = atan2(CGFloat(last.y - first.y) * InkGeometry.pageAspect,
                                      CGFloat(last.x - first.x))
        } else {
            straightTapeAngle = 0
        }

        let isFountain = stroke.tool == .fineliner && appearance.kind == "fountain"
        let fountainSharpness = CGFloat(max(0, min(100, appearance.sharpness))) / 100
        let fountainRounding = CGFloat(max(0, min(3, appearance.rounding))) / 3
        let fountainCapLength = max(2, baseWidth *
            (0.8 + fountainSharpness * 4.8 + fountainRounding * 1.2))
        var totalTravel: CGFloat = 0
        if isFountain && samples.count > 1 {
            var previous = location(for: samples[0])
            for sample in samples.dropFirst() {
                let point = location(for: sample)
                totalTravel += hypot(point.x - previous.x, point.y - previous.y)
                previous = point
            }
        }

        var controlPoints: [PKStrokePoint] = []
        controlPoints.reserveCapacity(samples.count + 1)
        var easedForce = CGFloat(first.force).clamped(to: 0...1)
        var previousTime = first.time
        var previousLocation = location(for: first)
        var distanceAlong: CGFloat = 0
        for (index, sample) in samples.enumerated() {
            let point = location(for: sample)
            let rawForce = CGFloat(sample.force).clamped(to: 0...1)
            let elapsed = max(0, sample.time - first.time)
            let interval = max(0.004, sample.time - previousTime)
            let distance = index == 0 ? 0 : hypot(point.x - previousLocation.x,
                                                  point.y - previousLocation.y)
            distanceAlong += distance
            let force: CGFloat
            if isFountain && appearance.speedPressure {
                force = FountainNib.speedForce(distance: distance, interval: interval)
            } else {
                force = rawForce
            }
            easedForce += (force - easedForce) * (isFountain ? 0.50 : 0.38)

            let untrimmedWidth = width(for: stroke, base: baseWidth, force: easedForce,
                                       distance: distance, interval: interval)
            let nibWidth: CGFloat
            if isFountain && samples.count > 1 {
                let edgeDistance = min(distanceAlong, max(0, totalTravel - distanceAlong))
                let capProgress = min(1, edgeDistance / fountainCapLength)
                let taper = 1 - fountainSharpness * (1 - capProgress) *
                    (0.998 - fountainRounding * 0.85)
                nibWidth = max(0.16, untrimmedWidth * taper)
            } else {
                nibWidth = untrimmedWidth
            }
            let minorFactor: CGFloat
            if isFountain {
                minorFactor = 1 - 0.68 * fountainRounding
            } else if stroke.tool == .highlighter && appearance.kind == "rounded" {
                minorFactor = 0.18 // Match MarkerNib's flat rounded capsule.
            } else {
                minorFactor = 1
            }

            let rotation: CGFloat
            if straightTape {
                rotation = straightTapeAngle
            } else if stroke.tool == .fineliner && appearance.kind == "fountain" {
                rotation = appearance.fountainRotation ? -CGFloat(sample.roll) : 0
            } else if stroke.tool == .highlighter && appearance.kind == "rounded" {
                rotation = appearance.reactToRotation ? -CGFloat(sample.roll) : 0
            } else if stroke.tool == .tape {
                rotation = appearance.reactToRotation ? -CGFloat(sample.roll) : 0
            } else {
                rotation = CGFloat(sample.azimuth)
            }

            let pointSize: CGSize
            if stroke.tool == .tape {
                pointSize = CGSize(width: max(1, nibWidth * 0.19),
                                   height: max(8, nibWidth))
            } else {
                pointSize = CGSize(width: nibWidth,
                    height: max(isFountain ? 0.16 : 0.5, nibWidth * minorFactor))
            }
            let altitude = CGFloat(sample.altitude).clamped(to: 0...(.pi / 2))
            let projectedForce: CGFloat
            if stroke.tool == .pencil {
                // PencilKit's pencil texture becomes almost invisible when a
                // low raw Pencil force is passed straight through. Preserve
                // the pressure response, but give ordinary contact a visible
                // baseline instead of dropping it into the near-zero range.
                projectedForce = appearance.pencilPressure ?
                    max(0.18, sqrt(easedForce)) : 0.35
            } else if usesExplicitNibWidth(stroke) {
                // Ballpoint, fountain, brush and rounded-marker width is already
                // encoded in PKStrokePoint.size; avoid multiplying it by force
                // a second time inside PencilKit's pressure-sensitive ink.
                projectedForce = 0.5
            } else {
                projectedForce = rawForce
            }
            let projectedAltitude = stroke.tool == .pencil && !appearance.pencilTilt
                ? CGFloat.pi / 2 : altitude
            controlPoints.append(PKStrokePoint(
                location: point,
                timeOffset: elapsed,
                size: pointSize,
                opacity: 1,
                force: projectedForce,
                azimuth: rotation,
                altitude: projectedAltitude))
            previousTime = sample.time
            previousLocation = point
        }

        let patternGroups = patternGroups(for: stroke, points: controlPoints,
                                          baseWidth: baseWidth)
        var result: [PKStroke] = []
        result.reserveCapacity(patternGroups.count * (stroke.tool == .tape ? 2 : 1))
        for points in patternGroups {
            guard let path = makePath(points) else { continue }
            if stroke.tool == .tape {
                let shadowAlpha = 0.36 * alpha
                let shadowInk = PKInk(inkType,
                    color: UIColor.gray.withAlphaComponent(shadowAlpha))
                if let shadow = makeStroke(ink: shadowInk, path: path,
                    transform: CGAffineTransform(translationX: 0, y: 3)) {
                    result.append(shadow)
                }
            }
            if let mark = makeStroke(ink: ink, path: path, transform: .identity) {
                result.append(mark)
            }
        }
        return result
    }

    private static func usesExplicitNibWidth(_ stroke: InkStroke) -> Bool {
        if stroke.tool == .fineliner {
            return ["ballpoint", "brush", "fountain"].contains(stroke.appearance.kind)
        }
        return stroke.tool == .highlighter && stroke.appearance.kind == "rounded"
    }

    private static func inkType(for stroke: InkStroke) -> PKInk.InkType {
        switch stroke.tool {
        case .pencil:
            return .pencil
        case .highlighter:
            // The rounded marker is a thin, explicitly rotated capsule rather
            // than PencilKit's broad chisel marker.
            return stroke.appearance.kind == "rounded" ? .monoline : .pen
        case .tape:
            return .marker
        case .fineliner:
            // Width/pressure are encoded in each point by the app's nib model.
            // A monoline PKInk prevents PencilKit from applying a second,
            // uncontrolled pressure curve on top of that geometry.
            return usesExplicitNibWidth(stroke) ? .monoline : .pen
        case .drawShape, .eraser, .lasso:
            return .pen
        }
    }

    private static func width(for stroke: InkStroke, base: CGFloat, force: CGFloat,
                              distance: CGFloat, interval: TimeInterval) -> CGFloat {
        if stroke.tool == .fineliner && stroke.appearance.kind == "fountain" {
            return max(0.7, base * FountainNib.widthFactor(force: force,
                sensitivity: stroke.appearance.pressure))
        }
        if stroke.tool == .fineliner && stroke.appearance.kind == "brush" {
            let velocity = distance / CGFloat(max(0.004, interval))
            let fast = min(1, max(0, (velocity - 250) / 750))
            let adjustedForce = force * (1 - 0.58 * fast)
            return max(0.7, base * BrushNib.widthFactor(pressure: adjustedForce,
                sensitivity: stroke.appearance.pressure))
        }
        if stroke.tool == .pencil { return base }
        return base
    }

    private static func patternGroups(for stroke: InkStroke, points: [PKStrokePoint],
                                      baseWidth: CGFloat) -> [[PKStrokePoint]] {
        let pattern = stroke.appearance.pattern
        let usesPattern = stroke.tool == .drawShape ||
            (stroke.tool == .fineliner && stroke.appearance.kind == "ballpoint") ||
            (stroke.tool == .highlighter && stroke.appearance.kind != "rounded")
        guard usesPattern, pattern != .solid, points.count > 1 else { return [points] }

        let dashLength: CGFloat
        let gapLength: CGFloat
        switch pattern {
        case .solid:
            return [points]
        case .dashed:
            dashLength = max(0.5, baseWidth * 3)
            gapLength = max(0.5, baseWidth * 2)
        case .dotted:
            dashLength = max(0.1, baseWidth * 0.1)
            gapLength = max(0.5, baseWidth * 2.3)
        }

        var paths: [[PKStrokePoint]] = []
        var current: [PKStrokePoint] = []
        var drawing = true
        var phase: CGFloat = 0
        for index in 1..<points.count {
            let start = points[index - 1]
            let end = points[index]
            let length = hypot(end.location.x - start.location.x,
                               end.location.y - start.location.y)
            guard length > 0.0001 else { continue }
            var distance: CGFloat = 0
            while distance < length - 0.0001 {
                let stepLimit = drawing ? dashLength : gapLength
                let remaining = stepLimit - phase
                let step = min(length - distance, remaining)
                if drawing, step > 0 {
                    let first = interpolate(start, end, fraction: distance / length)
                    let last = interpolate(start, end, fraction: (distance + step) / length)
                    if current.isEmpty {
                        current.append(first)
                    } else if let previous = current.last,
                              hypot(previous.location.x - first.location.x,
                                    previous.location.y - first.location.y) > 0.05 {
                        current.append(first)
                    }
                    current.append(last)
                }
                distance += step
                phase += step
                if phase >= stepLimit - 0.0001 {
                    if drawing && !current.isEmpty {
                        paths.append(current)
                        current = []
                    }
                    drawing.toggle()
                    phase = 0
                }
            }
        }
        if !current.isEmpty { paths.append(current) }
        return paths.isEmpty ? [points] : paths
    }

    private static func interpolate(_ start: PKStrokePoint, _ end: PKStrokePoint,
                                    fraction: CGFloat) -> PKStrokePoint {
        let t = Double(fraction.clamped(to: 0...1))
        let angleDelta = atan2(sin(end.azimuth - start.azimuth),
                               cos(end.azimuth - start.azimuth))
        return PKStrokePoint(
            location: CGPoint(x: start.location.x + (end.location.x - start.location.x) * CGFloat(t),
                              y: start.location.y + (end.location.y - start.location.y) * CGFloat(t)),
            timeOffset: start.timeOffset + (end.timeOffset - start.timeOffset) * t,
            size: CGSize(width: start.size.width + (end.size.width - start.size.width) * CGFloat(t),
                         height: start.size.height + (end.size.height - start.size.height) * CGFloat(t)),
            opacity: start.opacity + (end.opacity - start.opacity) * CGFloat(t),
            force: start.force + (end.force - start.force) * CGFloat(t),
            azimuth: start.azimuth + angleDelta * CGFloat(t),
            altitude: start.altitude + (end.altitude - start.altitude) * CGFloat(t))
    }

    private static func makePath(_ points: [PKStrokePoint]) -> PKStrokePath? {
        guard !points.isEmpty else { return nil }
        var controlPoints = points
        if controlPoints.count == 1, let only = controlPoints.first {
            controlPoints.append(PKStrokePoint(
                location: only.location,
                timeOffset: only.timeOffset + 1.0 / 60.0,
                size: only.size,
                opacity: only.opacity,
                force: only.force,
                azimuth: only.azimuth,
                altitude: only.altitude))
        }
        return PKStrokePath(controlPoints: controlPoints, creationDate: Date())
    }

    private static func makeStroke(ink: PKInk, path: PKStrokePath,
                                   transform: CGAffineTransform) -> PKStroke? {
        PKStroke(ink: ink, path: path, transform: transform, mask: nil)
    }

    private static func location(for sample: StrokeSample) -> CGPoint {
        CGPoint(x: CGFloat(sample.x) * referenceSize.width,
                y: CGFloat(sample.y) * referenceSize.height)
    }
}

private final class PencilKitObjectOverlay: UIView {
    var drawObjects: ((CGContext, CGRect) -> Void)?

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        drawObjects?(context, rect)
    }
}

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}
