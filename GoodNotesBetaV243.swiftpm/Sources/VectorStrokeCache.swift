import PencilKit
import UIKit

/// V113: Immutable, thread-safe, pre-built Core Graphics vector representation of a committed
/// `InkStroke` in canonical reference page coordinates (`720 × 720 * aspect`).
///
/// Architectural rationale (GoodNotes 6 / Notability tile model):
/// - Every non-crayon committed stroke is compiled ONCE into immutable `CGPath` geometry that
///   matches live drawing (`NotebookView.renderInk`) **pixel-for-pixel** (exact `FountainNib`,
///   `BrushNib`, `MarkerNib`, `TapeNib`, Catmull-Rom ballpoint curves with hairpin guards,
///   dashed/dotted patterns, closed fragments, and filled arrowheads).
/// - Pure translations (Lasso move, duplicate, paste, page clone) reuse the exact same immutable
///   `CGPath` in **O(1)** time with zero allocations by only updating `translation` and `bounds`.
/// - Crayon (`.pencil`) keeps Apple's native Metal PencilKit `.crayon` shader (`PKStroke`),
///   batched per tile only when a tile actually contains crayon strokes.
/// - Because `CGPath` + `CGColor` are immutable Core Graphics objects, tiles can be rasterized
///   in parallel across all iPad CPU cores (`DispatchQueue.concurrentPerform`) at crisp retina
///   resolution with true Core Graphics antialiasing — zero `.nearest` pixelation, zero
///   `CIUnsharpMask` mini-pixel halos, and 10–25× faster than per-tile `PKDrawing.image(...)`!
struct CachedVectorStroke: @unchecked Sendable {
    enum RenderKind: @unchecked Sendable {
        /// Solid or translucent filled nib/ribbon/dot (Fountain, Brush, Rounded Marker, Tape, Dot).
        case filled(
            path: CGPath,
            color: CGColor,
            alpha: CGFloat,
            shadowOffset: CGSize,
            shadowColor: CGColor?,
            isHighlighter: Bool
        )
        /// Uniform-width stroked curve or polyline (Ballpoint, Round Highlighter, Shape outline,
        /// Dashed/Dotted lines).
        case stroked(
            path: CGPath,
            color: CGColor,
            lineWidth: CGFloat,
            dashLengths: [CGFloat]?,
            alpha: CGFloat,
            isHighlighter: Bool
        )
        /// Closed fragment / geometric shape that can carry an optional fill, optional outline
        /// (either stroked or filled nib path), and optional arrowheads as a single unified draw call.
        case decorated(
            fillPath: CGPath?,
            fillColor: CGColor?,
            outlineFillPath: CGPath?,
            outlineFillColor: CGColor?,
            strokePath: CGPath?,
            strokeColor: CGColor,
            lineWidth: CGFloat,
            dashLengths: [CGFloat]?,
            alpha: CGFloat,
            isHighlighter: Bool,
            arrowheadPoints: [CGPoint]?,
            arrowheadColor: UIColor?,
            startArrow: FormsArrowheadStyle,
            endArrow: FormsArrowheadStyle
        )
        /// Native Apple PencilKit Metal `.crayon` strokes for `.pencil`.
        case crayon(pkStrokes: [PKStroke])
    }

    let sourceStrokeID: UUID
    let layer: Int
    /// Tight bounding rect in reference coordinates (`720 × 720 * aspect`), already shifted by
    /// `translation` and expanded by stroke width / shadow / arrowhead margins.
    let bounds: CGRect
    /// O(1) pure-translation offset applied at draw time so moving/duplicating strokes never
    /// rebuilds or copies any `CGPath`!
    let translation: CGPoint
    let kind: RenderKind

    var isCrayon: Bool {
        if case .crayon = kind { return true }
        return false
    }

    /// Returns a translated copy in O(1) time with zero `CGPath` copies.
    func translated(by delta: CGPoint, newID: UUID) -> CachedVectorStroke {
        let nextTranslation = CGPoint(x: translation.x + delta.x, y: translation.y + delta.y)
        let nextBounds = bounds.offsetBy(dx: delta.x, dy: delta.y)
        let nextKind: RenderKind
        switch kind {
        case .crayon(let pkStrokes):
            if delta == .zero {
                nextKind = .crayon(pkStrokes: pkStrokes)
            } else {
                let shift = CGAffineTransform(translationX: delta.x, y: delta.y)
                let shifted = pkStrokes.map { s -> PKStroke in
                    var copy = s
                    copy.transform = copy.transform.concatenating(shift)
                    return copy
                }
                nextKind = .crayon(pkStrokes: shifted)
            }
        default:
            nextKind = kind
        }
        return CachedVectorStroke(
            sourceStrokeID: newID,
            layer: layer,
            bounds: nextBounds,
            translation: nextTranslation,
            kind: nextKind
        )
    }

    /// Renders this vector stroke directly into a Core Graphics tile context whose coordinate
    /// system is already mapped to reference coordinates (`720 × 720 * aspect`).
    /// Crayon entries are skipped here and rendered in a single batched `PKDrawing` pass per tile.
    @inline(__always)
    func drawVector(in ctx: CGContext) {
        switch kind {
        case .crayon:
            return
        case .filled(let path, let color, let alpha, let shadowOffset, let shadowColor, let isHighlighter):
            ctx.saveGState()
            if translation != .zero {
                ctx.translateBy(x: translation.x, y: translation.y)
            }
            if isHighlighter {
                // V191 (#4b): Match canvas `.multiply` blend mode during PDF/image export
                // so highlighter strokes illuminate beneath dark text instead of washing it out.
                ctx.setBlendMode(.multiply)
                ctx.setAlpha(alpha)
                ctx.setFillColor(color)
                ctx.addPath(path)
                ctx.fillPath()
            } else {
                if let shadowColor, shadowOffset != .zero {
                    ctx.saveGState()
                    ctx.translateBy(x: shadowOffset.width, y: shadowOffset.height)
                    ctx.setAlpha(alpha)
                    ctx.setFillColor(shadowColor)
                    ctx.addPath(path)
                    ctx.fillPath()
                    ctx.restoreGState()
                }
                ctx.setAlpha(alpha)
                ctx.setFillColor(color)
                ctx.addPath(path)
                ctx.fillPath()
            }
            ctx.restoreGState()

        case .stroked(let path, let color, let lineWidth, let dashLengths, let alpha, let isHighlighter):
            ctx.saveGState()
            if translation != .zero {
                ctx.translateBy(x: translation.x, y: translation.y)
            }
            if isHighlighter {
                ctx.setBlendMode(.multiply)
            }
            ctx.setAlpha(alpha)
            if isHighlighter {
                ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            }
            ctx.setStrokeColor(color)
            ctx.setLineWidth(lineWidth)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            if let dash = dashLengths {
                ctx.setLineDash(phase: 0, lengths: dash)
            }
            ctx.addPath(path)
            ctx.strokePath()
            if isHighlighter {
                ctx.endTransparencyLayer()
            }
            ctx.restoreGState()

        case .decorated(let fillPath, let fillColor, let outlineFillPath, let outlineFillColor,
                        let strokePath, let strokeColor,
                        let lineWidth, let dashLengths, let alpha, let isHighlighter,
                        let arrowheadPoints, let arrowheadColor, let startArrow, let endArrow):
            ctx.saveGState()
            if translation != .zero {
                ctx.translateBy(x: translation.x, y: translation.y)
            }
            if isHighlighter {
                ctx.setBlendMode(.multiply)
            }
            ctx.setAlpha(alpha)
            if isHighlighter {
                ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            }
            if let fillPath, let fillColor {
                ctx.setFillColor(fillColor)
                ctx.addPath(fillPath)
                ctx.fillPath()
            }
            if let outlineFillPath, let outlineFillColor {
                ctx.setFillColor(outlineFillColor)
                ctx.addPath(outlineFillPath)
                ctx.fillPath()
            }
            if let strokePath {
                ctx.setStrokeColor(strokeColor)
                ctx.setLineWidth(lineWidth)
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                if let dash = dashLengths {
                    ctx.setLineDash(phase: 0, lengths: dash)
                }
                ctx.addPath(strokePath)
                ctx.strokePath()
                if dashLengths != nil {
                    ctx.setLineDash(phase: 0, lengths: [])
                }
            }
            if let arrowheadPoints, let arrowheadColor, arrowheadPoints.count >= 2 {
                DynamicCurveGeometry.drawArrowheads(
                    in: ctx,
                    points: arrowheadPoints,
                    lineWidth: lineWidth,
                    color: arrowheadColor,
                    startStyle: startArrow,
                    endStyle: endArrow
                )
            }
            if isHighlighter {
                ctx.endTransparencyLayer()
            }
            ctx.restoreGState()
        }
    }
}

/// Thread-safe LRU cache that compiles each `InkStroke` into an immutable `CachedVectorStroke`
/// exactly once and shares it across committed tiles, Lasso drag snapshots, page snapshots,
/// and passive pages.
enum VectorStrokeCache {
    private struct CacheKey: Hashable {
        let id: UUID
        let aspectMilli: Int
        /// V151 (#4): the cached reference-space width depends on the page's
        /// physical millimeter width, so mixed-format documents can never share
        /// a stale entry between e.g. A5 (148 mm) and A4 (210 mm) pages.
        let widthMilli: Int
        let includeDecorations: Bool
    }

    private struct CacheBox {
        let stroke: InkStroke
        let entry: CachedVectorStroke
        var lastUse: UInt64
    }

    private static let lock = NSLock()
    private static var entries: [CacheKey: CacheBox] = [:]
    private static var clock: UInt64 = 0
    private static let maxEntries = 16_000
    private static var memoryObserverInstalled = false

    static func installMemoryWarningObserverIfNeeded() {
        lock.lock()
        let shouldInstall = !memoryObserverInstalled
        if shouldInstall { memoryObserverInstalled = true }
        lock.unlock()
        guard shouldInstall else { return }
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { _ in
            clearCache()
        }
    }

    static func clearCache() {
        lock.lock()
        entries.removeAll(keepingCapacity: false)
        lock.unlock()
    }

    /// O(1) pure-translation cache seeding for Lasso move, duplicate, paste, and page clone.
    /// Shares the immutable `CGPath` with zero path reconstruction!
    static func seedTranslated(
        _ pairs: [(source: InkStroke, copy: InkStroke)],
        dx: CGFloat,
        dy: CGFloat,
        aspect: CGFloat
    ) {
        guard !pairs.isEmpty else { return }
        let aspectMilli = Int((aspect * 1000).rounded())
        let widthMilli = Int((InkGeometry.pageWidthMM * 100).rounded())
        let refWidth = PencilKitProjectionView.referenceSize.width
        let delta = CGPoint(x: dx * refWidth, y: dy * refWidth * aspect)

        lock.lock()
        defer { lock.unlock() }
        for (source, copy) in pairs {
            for inc in [true, false] {
                let srcKey = CacheKey(id: source.id, aspectMilli: aspectMilli, widthMilli: widthMilli, includeDecorations: inc)
                guard let existing = entries[srcKey], existing.stroke == source else { continue }
                clock &+= 1
                let dstKey = CacheKey(id: copy.id, aspectMilli: aspectMilli, widthMilli: widthMilli, includeDecorations: inc)
                let translated = existing.entry.translated(by: delta, newID: copy.id)
                entries[dstKey] = CacheBox(stroke: copy, entry: translated, lastUse: clock)
            }
        }
        evictIfNeededLocked()
    }

    /// Returns (or builds & caches) the immutable `CachedVectorStroke` for `stroke`.
    /// Returns `nil` for non-ink items (notes, images, text boxes, tables, empty strokes).
    /// Note: For normal strokes (`hideOutline == false`), shape fill & arrowheads are included
    /// directly inside `.decorated` ONLY when `includeShapeDecorations == true`; when `false`,
    /// `Layer1BakeSegment` handles Z-ordered fills/arrowheads separately if needed.
    static func entry(
        for stroke: InkStroke,
        aspect: CGFloat,
        includeShapeDecorations: Bool = true,
        widthMM: CGFloat = InkGeometry.pageWidthMM
    ) -> CachedVectorStroke? {
        guard !stroke.isNote, !stroke.isImage, !stroke.isText, !stroke.isTable,
              stroke.tool != .eraser, stroke.tool != .lasso,
              !stroke.samples.isEmpty else { return nil }

        installMemoryWarningObserverIfNeeded()
        let aspectMilli = Int((aspect * 1000).rounded())
        let widthMilli = Int((max(1.0, widthMM) * 100).rounded())
        let key = CacheKey(
            id: stroke.id,
            aspectMilli: aspectMilli,
            widthMilli: widthMilli,
            includeDecorations: includeShapeDecorations
        )

        lock.lock()
        if var hit = entries[key], hit.stroke == stroke {
            clock &+= 1
            hit.lastUse = clock
            entries[key] = hit
            lock.unlock()
            return hit.entry
        }
        lock.unlock()

        guard let built = buildEntry(
            for: stroke,
            aspect: aspect,
            includeShapeDecorations: includeShapeDecorations,
            widthMM: widthMM
        ) else { return nil }

        lock.lock()
        clock &+= 1
        entries[key] = CacheBox(stroke: stroke, entry: built, lastUse: clock)
        evictIfNeededLocked()
        lock.unlock()
        return built
    }

    private static func evictIfNeededLocked() {
        guard entries.count > maxEntries else { return }
        // Evict oldest 20% in one pass instead of thrashing on every single insert.
        let removeCount = max(1, entries.count / 5)
        let oldest = entries.sorted { $0.value.lastUse < $1.value.lastUse }.prefix(removeCount)
        for item in oldest {
            entries.removeValue(forKey: item.key)
        }
    }

    // MARK: - Canonical Geometry Compilation (100% Parity with Live `NotebookView.renderInk`)

    private static func smoothReferencePoints(_ points: [CGPoint]) -> [CGPoint] {
        guard points.count >= 4 else { return points }
        var result = points
        // Matches `NotebookView.smoothStroke` at canonical zoom = 1.0 in reference space.
        for _ in 0..<2 {
            var next = result
            for i in 1..<(points.count - 1) {
                let a = result[max(0, i - 2)]
                let b = result[i - 1]
                let c = result[i]
                let d = result[i + 1]
                let e = result[min(result.count - 1, i + 2)]
                let average = CGPoint(
                    x: (a.x + 4 * b.x + 6 * c.x + 4 * d.x + e.x) / 16,
                    y: (a.y + 4 * b.y + 6 * c.y + 4 * d.y + e.y) / 16
                )
                let dx = average.x - c.x
                let dy = average.y - c.y
                let distance = hypot(dx, dy)
                let weight = min(1, 1.8 / max(0.0001, distance))
                next[i] = CGPoint(x: c.x + dx * weight, y: c.y + dy * weight)
            }
            result = next
        }
        return result
    }

    private static func buildEntry(
        for stroke: InkStroke,
        aspect: CGFloat,
        includeShapeDecorations: Bool,
        widthMM: CGFloat = InkGeometry.pageWidthMM
    ) -> CachedVectorStroke? {
        let refWidth = PencilKitProjectionView.referenceSize.width
        let refHeight = refWidth * aspect
        let appearance = stroke.appearance
        let color = PenPalette.color(appearance.color)
        let layer = stroke.tool == .highlighter ? 0 : 1
        // V151 (#4): millimeters are converted against the page's physical
        // width instead of the fixed A5 constant, so a 2 mm pen is 2 mm on every
        // format. A5 stays byte-identical (widthMM == 148).
        let mm = max(0.1, appearance.widthMM)
        let width = max(0.05, CGFloat(mm) / max(1.0, widthMM) * refWidth)

        // 1. Native Metal PencilKit Crayon (`.pencil`) — preserves waxy crayon texture 100%!
        if stroke.tool == .pencil && !stroke.isClosedFragment {
            let pkStrokes = PencilKitProjectionView.makePencilStrokes(
                stroke, baseWidth: width, aspect: aspect
            )
            guard !pkStrokes.isEmpty else { return nil }
            var union = CGRect.null
            for s in pkStrokes {
                let b = s.renderBounds
                if !b.isNull && !b.isEmpty {
                    union = union.isNull ? b : union.union(b)
                }
            }
            if union.isNull { return nil }
            return CachedVectorStroke(
                sourceStrokeID: stroke.id,
                layer: layer,
                bounds: union.insetBy(dx: -4, dy: -4),
                translation: .zero,
                kind: .crayon(pkStrokes: pkStrokes)
            )
        }

        // Sample selection matching `NotebookView.renderInk` at full 100% detail.
        let step = max(1, stroke.samples.count / 700)
        var sourceIndices = Array(stride(from: 0, to: stroke.samples.count, by: step))
        if let last = stroke.samples.indices.last, sourceIndices.last != last {
            sourceIndices.append(last)
        }
        var rawPoints = sourceIndices.map { index -> CGPoint in
            let s = stroke.samples[index]
            return CGPoint(x: CGFloat(s.x) * refWidth, y: CGFloat(s.y) * refHeight)
        }

        // Straight tape direction smoothing (exact match with `renderInk`).
        if stroke.tool == .tape && appearance.straightTape && rawPoints.count > 4 {
            let count = min(9, rawPoints.count - 1)
            let tail = rawPoints.suffix(count)
            let averageX = tail.reduce(CGFloat(0)) { $0 + $1.x } / CGFloat(count)
            let averageY = tail.reduce(CGFloat(0)) { $0 + $1.y } / CGFloat(count)
            rawPoints[rawPoints.count - 1] = CGPoint(x: averageX, y: averageY)
        }

        let points: [CGPoint]
        if appearance.straightTape && stroke.tool == .tape && rawPoints.count > 1 {
            points = [rawPoints[0], rawPoints[rawPoints.count - 1]]
        } else if stroke.shape == nil && !stroke.wasPrecisionClipped &&
                    stroke.tool != .highlighter && stroke.tool != .tape &&
                    stroke.tool != .pencil {
            points = smoothReferencePoints(rawPoints)
        } else {
            points = rawPoints
        }
        guard let first = points.first else { return nil }

        let alpha: CGFloat = stroke.tool == .highlighter ? CGFloat(appearance.markerOpacity) : 1.0
        let isHighlighter = stroke.tool == .highlighter

        // 2. Single-point tap marks.
        let refScale = refWidth > 0 ? (720.0 / refWidth) : 1.0
        if points.count == 1 {
            let diameter: CGFloat
            if stroke.tool == .tape {
                diameter = max(7, width)
            } else if stroke.tool == .fineliner && appearance.kind == "brush" {
                diameter = max(0.7, width * BrushNib.widthFactor(
                    pressure: CGFloat(stroke.samples[0].force),
                    sensitivity: appearance.pressure,
                    baseWidthRef: width * refScale
                ))
            } else if stroke.tool == .fineliner && appearance.kind == "fountain" {
                let force = appearance.speedPressure ? CGFloat(0.28) :
                    max(0.05, min(1, CGFloat(stroke.samples[0].force)))
                diameter = max(0.7, width * FountainNib.widthFactor(
                    force: force, sensitivity: appearance.pressure,
                    baseWidthRef: width * refScale
                ))
            } else {
                diameter = width
            }

            if stroke.tool == .highlighter && appearance.kind == "rounded" {
                let roll = (appearance.reactToRotation ? -CGFloat(stroke.samples[0].roll) : 0) + .pi / 2
                let path = MarkerNib.sweptPath(points: [first], inkWidth: diameter, rolls: [roll])
                let bounds = path.boundingBoxOfPath.insetBy(dx: -2, dy: -2)
                return CachedVectorStroke(
                    sourceStrokeID: stroke.id, layer: layer, bounds: bounds, translation: .zero,
                    kind: .filled(
                        path: path, color: color.cgColor, alpha: alpha,
                        shadowOffset: .zero, shadowColor: nil, isHighlighter: true
                    )
                )
            } else if stroke.tool == .tape {
                let nib = TapeNib.sweptPath(
                    points: [first], height: max(8, diameter),
                    rolls: [appearance.reactToRotation ? -CGFloat(stroke.samples[0].roll) : 0]
                )
                let shadowOffset: CGSize = stroke.tapeRevealed ? .zero : CGSize(width: 0, height: 1.5)
                let shadowColor: CGColor? = stroke.tapeRevealed
                    ? nil
                    : UIColor.gray.withAlphaComponent(0.22).cgColor
                let fillColor = color.withAlphaComponent(stroke.tapeRevealed ? 0.38 : 1).cgColor
                let bounds = nib.boundingBoxOfPath.insetBy(dx: -3, dy: -4)
                return CachedVectorStroke(
                    sourceStrokeID: stroke.id, layer: layer, bounds: bounds, translation: .zero,
                    kind: .filled(
                        path: nib, color: fillColor, alpha: 1.0,
                        shadowOffset: shadowOffset, shadowColor: shadowColor, isHighlighter: false
                    )
                )
            } else if stroke.tool == .fineliner && appearance.kind == "fountain" {
                let force = appearance.speedPressure ? CGFloat(0.28) :
                    max(0.05, min(1, CGFloat(stroke.samples[0].force)))
                let path = FountainNib.sweptPath(
                    points: [first], forces: [force], rolls: [-CGFloat(stroke.samples[0].roll)],
                    baseWidth: width, pressure: appearance.pressure,
                    rounding: appearance.rounding, sharpness: appearance.sharpness,
                    rotates: appearance.fountainRotation, referenceScale: refScale
                )
                let bounds = path.boundingBoxOfPath.insetBy(dx: -2, dy: -2)
                return CachedVectorStroke(
                    sourceStrokeID: stroke.id, layer: layer, bounds: bounds, translation: .zero,
                    kind: .filled(
                        path: path, color: color.cgColor, alpha: 1.0,
                        shadowOffset: .zero, shadowColor: nil, isHighlighter: false
                    )
                )
            } else {
                let rect = CGRect(
                    x: first.x - diameter / 2, y: first.y - diameter / 2,
                    width: diameter, height: diameter
                )
                let path = CGPath(ellipseIn: rect, transform: nil)
                let bounds = rect.insetBy(dx: -2, dy: -2)
                return CachedVectorStroke(
                    sourceStrokeID: stroke.id, layer: layer, bounds: bounds, translation: .zero,
                    kind: .filled(
                        path: path, color: color.cgColor, alpha: alpha,
                        shadowOffset: .zero, shadowColor: nil, isHighlighter: isHighlighter
                    )
                )
            }
        }

        // 3. Tape ribbon.
        if stroke.tool == .tape {
            let rolls: [CGFloat] = sourceIndices.map { source in
                appearance.reactToRotation ? -CGFloat(stroke.samples[source].roll) : 0
            }
            let tapePoints = appearance.straightTape && rawPoints.count > 1
                ? [rawPoints[0], rawPoints[rawPoints.count - 1]]
                : rawPoints
            let tapeRolls: [CGFloat]
            if appearance.straightTape && tapePoints.count > 1 {
                let angle = atan2(tapePoints[1].y - tapePoints[0].y, tapePoints[1].x - tapePoints[0].x)
                tapeRolls = [angle, angle]
            } else {
                tapeRolls = TapeNib.stabilizedRolls(rolls)
            }
            let ribbon = TapeNib.sweptPath(points: tapePoints, height: max(8, width), rolls: tapeRolls)
            let shadowOffset: CGSize = stroke.tapeRevealed ? .zero : CGSize(width: 0, height: 1.5)
            let shadowColor: CGColor? = stroke.tapeRevealed
                ? nil
                : UIColor.gray.withAlphaComponent(0.22).cgColor
            let fillColor = color.withAlphaComponent(stroke.tapeRevealed ? 0.38 : 1).cgColor
            let bounds = ribbon.boundingBoxOfPath.insetBy(dx: -3, dy: -4)
            return CachedVectorStroke(
                sourceStrokeID: stroke.id, layer: layer, bounds: bounds, translation: .zero,
                kind: .filled(
                    path: ribbon, color: fillColor, alpha: 1.0,
                    shadowOffset: shadowOffset, shadowColor: shadowColor, isHighlighter: false
                )
            )
        }

        // 4. Closed fragment (precision-erased filled shapes / polygons).
        if stroke.isClosedFragment {
            let outline = CGMutablePath()
            outline.move(to: first)
            for vertex in points.dropFirst() { outline.addLine(to: vertex) }
            outline.closeSubpath()
            let fillPath: CGPath? = (includeShapeDecorations && appearance.fillOpacity > 0) ? outline : nil
            let fillColor: CGColor? = (includeShapeDecorations && appearance.fillOpacity > 0)
                ? appearance.interiorColor(color).withAlphaComponent(CGFloat(appearance.fillOpacity)).cgColor
                : nil
            let pad = max(2, width * 0.65 + 1.5)
            let bounds = outline.boundingBoxOfPath.insetBy(dx: -pad, dy: -pad)
            return CachedVectorStroke(
                sourceStrokeID: stroke.id, layer: layer, bounds: bounds, translation: .zero,
                kind: .decorated(
                    fillPath: fillPath, fillColor: fillColor,
                    outlineFillPath: nil, outlineFillColor: nil,
                    strokePath: outline, strokeColor: color.cgColor,
                    lineWidth: width, dashLengths: nil, alpha: alpha, isHighlighter: isHighlighter,
                    arrowheadPoints: nil, arrowheadColor: nil, startArrow: .none, endArrow: .none
                )
            )
        }

        // 5. Rounded Highlighter (`MarkerNib` uniform swept ribbon; non-line shapes stay round).
        if MarkerNib.usesRoundedNib(for: stroke) {
            let rolls: [CGFloat]
            if stroke.shape?.kind == .line, let last = points.last {
                let direction = atan2(last.y - first.y, last.x - first.x)
                let snappedRoll = MarkerNib.straightLineRoll(
                    direction: direction,
                    samples: stroke.samples,
                    reactToRotation: appearance.reactToRotation,
                    lockedThinEdge: stroke.shape?.markerThinEdge)
                rolls = Array(repeating: snappedRoll, count: points.count)
            } else {
                rolls = sourceIndices.map { index in
                    (appearance.reactToRotation ? -CGFloat(stroke.samples[index].roll) : 0) + .pi / 2
                }
            }
            let path = MarkerNib.sweptPath(points: points, inkWidth: width, rolls: rolls)
            let bounds = path.boundingBoxOfPath.insetBy(dx: -2, dy: -2)
            return CachedVectorStroke(
                sourceStrokeID: stroke.id, layer: layer, bounds: bounds, translation: .zero,
                kind: .filled(
                    path: path, color: color.cgColor, alpha: alpha,
                    shadowOffset: .zero, shadowColor: nil, isHighlighter: true
                )
            )
        }

        // 6. Fountain pen (`FountainNib.sweptPath`).
        let hideOutline = appearance.hideOutline && appearance.fillOpacity > 0.001 && stroke.isClosedGeometricShape
        if stroke.tool == .fineliner && appearance.kind == "fountain" && !hideOutline {
            let mappedSamples = sourceIndices.map { stroke.samples[$0] }
            let forces = FountainNib.resolvedForces(
                samples: mappedSamples,
                speedPressure: appearance.speedPressure,
                speedEffect: appearance.speedEffect
            )
            let rolls = mappedSamples.map { -CGFloat($0.roll) }
            let path = FountainNib.sweptPath(
                points: points, forces: forces, rolls: rolls, baseWidth: width,
                pressure: appearance.pressure, rounding: appearance.rounding,
                sharpness: appearance.sharpness, rotates: appearance.fountainRotation,
                taperStart: true, taperEnd: true, referenceScale: refScale
            )
            let fillTuple = buildOptionalShapeFill(
                stroke: stroke, points: points, color: color,
                includeShapeDecorations: includeShapeDecorations
            )
            let bounds = path.boundingBoxOfPath.insetBy(dx: -2, dy: -2)
            if let fillPath = fillTuple.path, let fillColor = fillTuple.color {
                let unionBounds = bounds.union(fillPath.boundingBoxOfPath.insetBy(dx: -2, dy: -2))
                return CachedVectorStroke(
                    sourceStrokeID: stroke.id, layer: layer, bounds: unionBounds, translation: .zero,
                    kind: .decorated(
                        fillPath: fillPath, fillColor: fillColor,
                        outlineFillPath: path, outlineFillColor: color.cgColor,
                        strokePath: nil, strokeColor: color.cgColor,
                        lineWidth: width, dashLengths: nil, alpha: 1.0, isHighlighter: false,
                        arrowheadPoints: nil, arrowheadColor: nil, startArrow: .none, endArrow: .none
                    )
                )
            }
            return CachedVectorStroke(
                sourceStrokeID: stroke.id, layer: layer, bounds: bounds, translation: .zero,
                kind: .filled(
                    path: path, color: color.cgColor, alpha: 1.0,
                    shadowOffset: .zero, shadowColor: nil, isHighlighter: false
                )
            )
        }

        // 7. Brush pen (`BrushNib.sweptPath`).
        if stroke.tool == .fineliner && appearance.kind == "brush" && !hideOutline {
            let brushSamples = sourceIndices.map { stroke.samples[$0] }
            let widths = BrushNib.strokeWidths(
                points: points, samples: brushSamples, baseWidth: width,
                pageWidth: refWidth, sensitivity: appearance.pressure,
                initialForce: 0,
                speedPressure: appearance.speedPressure,
                speedEffect: appearance.speedEffect
            )
            let path = BrushNib.sweptPath(points: points, widths: widths)
            let bounds = path.boundingBoxOfPath.insetBy(dx: -2, dy: -2)
            let fillTuple = buildOptionalShapeFill(
                stroke: stroke, points: points, color: color,
                includeShapeDecorations: includeShapeDecorations
            )
            if let fillPath = fillTuple.path, let fillColor = fillTuple.color {
                let unionBounds = bounds.union(fillPath.boundingBoxOfPath.insetBy(dx: -2, dy: -2))
                return CachedVectorStroke(
                    sourceStrokeID: stroke.id, layer: layer, bounds: unionBounds, translation: .zero,
                    kind: .decorated(
                        fillPath: fillPath, fillColor: fillColor,
                        outlineFillPath: path, outlineFillColor: color.cgColor,
                        strokePath: nil, strokeColor: color.cgColor,
                        lineWidth: width, dashLengths: nil, alpha: 1.0, isHighlighter: false,
                        arrowheadPoints: nil, arrowheadColor: nil, startArrow: .none, endArrow: .none
                    )
                )
            }
            return CachedVectorStroke(
                sourceStrokeID: stroke.id, layer: layer, bounds: bounds, translation: .zero,
                kind: .filled(
                    path: path, color: color.cgColor, alpha: 1.0,
                    shadowOffset: .zero, shadowColor: nil, isHighlighter: false
                )
            )
        }

        // 8. Ballpoint, Round Highlighter, Geometric Shapes, Dashed/Dotted lines, and Hidden-Outline Fills.
        var curvePoints: [CGPoint] = [first]
        curvePoints.reserveCapacity(points.count)
        for point in points.dropFirst().dropLast() {
            if let previous = curvePoints.last,
               hypot(point.x - previous.x, point.y - previous.y) >= 0.15 {
                curvePoints.append(point)
            }
        }
        if let last = points.last {
            if let previous = curvePoints.last,
               hypot(last.x - previous.x, last.y - previous.y) >= 0.15 {
                curvePoints.append(last)
            } else if curvePoints.count > 1 {
                curvePoints[curvePoints.count - 1] = last
            }
        }

        if curvePoints.count == 1 {
            let dot = curvePoints[0]
            let rect = CGRect(x: dot.x - width / 2, y: dot.y - width / 2, width: width, height: width)
            let path = CGPath(ellipseIn: rect, transform: nil)
            return CachedVectorStroke(
                sourceStrokeID: stroke.id, layer: layer, bounds: rect.insetBy(dx: -2, dy: -2),
                translation: .zero,
                kind: .filled(
                    path: path, color: color.cgColor, alpha: alpha,
                    shadowOffset: .zero, shadowColor: nil, isHighlighter: isHighlighter
                )
            )
        }

        let dashLengths: [CGFloat]?
        if appearance.pattern == .dashed {
            dashLengths = [width * 3, width * 2]
        } else if appearance.pattern == .dotted {
            dashLengths = [0.1, width * 2.3]
        } else {
            dashLengths = nil
        }

        let fillTuple = buildOptionalShapeFill(
            stroke: stroke, points: curvePoints, color: color,
            includeShapeDecorations: includeShapeDecorations
        )
        let shouldDrawOutline = !(appearance.hideOutline && stroke.isClosedGeometricShape)

        let strokePath: CGPath?
        if shouldDrawOutline {
            let path = CGMutablePath()
            if let shape = stroke.shape, shape.hasArrowheads,
               (shape.startArrowhead == .filled || shape.endArrowhead == .filled) {
                let trimmed = DynamicCurveGeometry.trimmedStrokePoints(
                    curvePoints, lineWidth: width,
                    startStyle: shape.startArrowhead, endStyle: shape.endArrowhead
                )
                let pts = trimmed.count >= 2 ? trimmed : curvePoints
                path.move(to: pts[0])
                for pt in pts.dropFirst() { path.addLine(to: pt) }
            } else if stroke.shape != nil || stroke.tool == .tape || stroke.wasShapeFragment {
                path.move(to: curvePoints[0])
                for pt in curvePoints.dropFirst() { path.addLine(to: pt) }
            } else {
                // Exact Catmull-Rom curve with backward hairpin cusp guard matching `renderInk`.
                path.move(to: curvePoints[0])
                for i in 0..<(curvePoints.count - 1) {
                    let a = curvePoints[max(0, i - 1)]
                    let b = curvePoints[i]
                    let c = curvePoints[i + 1]
                    let d = curvePoints[min(curvePoints.count - 1, i + 2)]
                    let segX = c.x - b.x
                    let segY = c.y - b.y
                    let segLength = hypot(segX, segY)
                    guard segLength > 0.0001 else { continue }
                    var t1x = (c.x - a.x) / 6
                    var t1y = (c.y - a.y) / 6
                    var t2x = (d.x - b.x) / 6
                    var t2y = (d.y - b.y) / 6
                    if (t1x * segX + t1y * segY) < 0 {
                        t1x = segX / 3; t1y = segY / 3
                    }
                    if (t2x * segX + t2y * segY) < 0 {
                        t2x = segX / 3; t2y = segY / 3
                    }
                    let maxHandle = segLength * 0.45
                    let len1 = hypot(t1x, t1y)
                    if len1 > maxHandle {
                        let scale = maxHandle / len1
                        t1x *= scale; t1y *= scale
                    }
                    let len2 = hypot(t2x, t2y)
                    if len2 > maxHandle {
                        let scale = maxHandle / len2
                        t2x *= scale; t2y *= scale
                    }
                    path.addCurve(
                        to: c,
                        control1: CGPoint(x: b.x + t1x, y: b.y + t1y),
                        control2: CGPoint(x: c.x - t2x, y: c.y - t2y)
                    )
                }
            }
            strokePath = path
        } else {
            strokePath = nil
        }

        let hasArrows = includeShapeDecorations && (stroke.shape?.hasArrowheads == true) && curvePoints.count >= 2
        let pad = max(2.5, width * 0.65 + (hasArrows ? max(16.0, width * 5.0) : 1.5))

        var bounds = CGRect.null
        if let sp = strokePath {
            bounds = sp.boundingBoxOfPath.insetBy(dx: -pad, dy: -pad)
        }
        if let fp = fillTuple.path {
            let fb = fp.boundingBoxOfPath.insetBy(dx: -2, dy: -2)
            bounds = bounds.isNull ? fb : bounds.union(fb)
        }
        guard !bounds.isNull else { return nil }

        if fillTuple.path == nil && !hasArrows, let sp = strokePath {
            return CachedVectorStroke(
                sourceStrokeID: stroke.id, layer: layer, bounds: bounds, translation: .zero,
                kind: .stroked(
                    path: sp, color: color.cgColor, lineWidth: width,
                    dashLengths: dashLengths, alpha: alpha, isHighlighter: isHighlighter
                )
            )
        }

        return CachedVectorStroke(
            sourceStrokeID: stroke.id, layer: layer, bounds: bounds, translation: .zero,
            kind: .decorated(
                fillPath: fillTuple.path,
                fillColor: fillTuple.color,
                outlineFillPath: nil,
                outlineFillColor: nil,
                strokePath: strokePath,
                strokeColor: color.cgColor,
                lineWidth: width,
                dashLengths: dashLengths,
                alpha: alpha,
                isHighlighter: isHighlighter,
                arrowheadPoints: hasArrows ? curvePoints : nil,
                arrowheadColor: hasArrows ? color.withAlphaComponent(alpha) : nil,
                startArrow: hasArrows ? (stroke.shape?.startArrowhead ?? .none) : .none,
                endArrow: hasArrows ? (stroke.shape?.endArrowhead ?? .none) : .none
            )
        )
    }

    private static func buildOptionalShapeFill(
        stroke: InkStroke,
        points: [CGPoint],
        color: UIColor,
        includeShapeDecorations: Bool
    ) -> (path: CGPath?, color: CGColor?) {
        guard includeShapeDecorations,
              let first = points.first,
              let shape = stroke.shape,
              stroke.appearance.fillOpacity > 0,
              [.circle, .ellipse, .rectangle, .polyline].contains(shape.kind),
              shape.kind != .polyline || shape.isClosed else {
            return (nil, nil)
        }
        let path = CGMutablePath()
        path.move(to: first)
        for pt in points.dropFirst() { path.addLine(to: pt) }
        path.closeSubpath()
        return (path, stroke.appearance.interiorColor(color)
            .withAlphaComponent(CGFloat(stroke.appearance.fillOpacity)).cgColor)
    }

    // MARK: - High-Speed Thread-Safe Core Graphics Tile & Snapshot Rasterization

    /// Draws `entries` intersecting `renderRect` (in reference coordinates) into `ctx`, whose
    /// origin is already aligned to `renderRect.origin` (i.e. `ctx` translates by
    /// `(-renderRect.minX, -renderRect.minY)` internally). Preserves exact Z-order even when
    /// native PencilKit `.crayon` strokes are interleaved with crisp Core Graphics vector strokes.
    static func drawEntries(
        _ entries: [CachedVectorStroke],
        in ctx: CGContext,
        renderRect: CGRect,
        scale: CGFloat,
        hiddenIDs: Set<UUID>
    ) {
        guard !entries.isEmpty else { return }
        ctx.saveGState()
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setShouldSubpixelPositionFonts(true)

        var pendingCrayons: [PKStroke] = []
        @inline(__always) func flushCrayons() {
            guard !pendingCrayons.isEmpty else { return }
            let batch = pendingCrayons
            pendingCrayons.removeAll(keepingCapacity: true)
            autoreleasepool {
                let drawing = PKDrawing(strokes: batch)
                var pkImage: UIImage?
                UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                    pkImage = drawing.image(from: renderRect, scale: scale)
                }
                if let cgImg = pkImage?.cgImage {
                    ctx.saveGState()
                    ctx.translateBy(x: 0, y: renderRect.height)
                    ctx.scaleBy(x: 1, y: -1)
                    ctx.draw(cgImg, in: CGRect(origin: .zero, size: renderRect.size))
                    ctx.restoreGState()
                }
            }
        }

        var translatedToRef = false
        for entry in entries {
            if !hiddenIDs.isEmpty && hiddenIDs.contains(entry.sourceStrokeID) { continue }
            guard entry.bounds.intersects(renderRect) else { continue }
            switch entry.kind {
            case .crayon(let pkStrokes):
                if translatedToRef {
                    ctx.restoreGState()
                    translatedToRef = false
                }
                pendingCrayons.append(contentsOf: pkStrokes)
            default:
                if !pendingCrayons.isEmpty {
                    flushCrayons()
                }
                if !translatedToRef {
                    ctx.saveGState()
                    ctx.translateBy(x: -renderRect.minX, y: -renderRect.minY)
                    translatedToRef = true
                }
                entry.drawVector(in: ctx)
            }
        }
        if translatedToRef {
            ctx.restoreGState()
        }
        flushCrayons()
        ctx.restoreGState()
    }

    /// Renders a single crisp tile `UIImage` for `entries` intersecting `renderRect`.
    /// Returns `nil` (zero allocation) when no visible entry intersects `renderRect`.
    static func renderTileImage(
        entries: [CachedVectorStroke],
        renderRect: CGRect,
        scale: CGFloat,
        hiddenIDs: Set<UUID>
    ) -> UIImage? {
        guard !entries.isEmpty, renderRect.width > 0.5, renderRect.height > 0.5 else { return nil }
        var hasVisible = false
        for entry in entries {
            if !hiddenIDs.isEmpty && hiddenIDs.contains(entry.sourceStrokeID) { continue }
            if entry.bounds.intersects(renderRect) {
                hasVisible = true
                break
            }
        }
        guard hasVisible else { return nil }

        let fmt = UIGraphicsImageRendererFormat()
        fmt.opaque = false
        fmt.scale = scale
        fmt.preferredRange = .standard
        return UIGraphicsImageRenderer(size: renderRect.size, format: fmt).image { renderer in
            drawEntries(
                entries,
                in: renderer.cgContext,
                renderRect: renderRect,
                scale: scale,
                hiddenIDs: hiddenIDs
            )
        }
    }
}
