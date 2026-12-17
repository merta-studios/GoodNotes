import UIKit

// Selection geometry is kept in normalized page coordinates. A selected item
// is always an entire InkStroke, never a partially clipped visual fragment.
enum LassoMode: String, Equatable { case freehand, rectangle }

enum SelectionGeometry {
    // Douglas–Peucker in page-aspect coordinates: preserve meaningful corners
    // while avoiding a grip for every sampled point of an erased fragment.
    static func editableIndices(of stroke: InkStroke) -> [Int] {
        // Shape fragments have already been simplified in the model: EVERY
        // stored vertex has a corresponding grip, with no invisible extras.
        if stroke.wasShapeFragment { return Array(stroke.samples.indices) }
        let points = stroke.samples.map(\.point)
        guard points.count > 2 else { return Array(points.indices) }
        var kept: Set<Int> = [0, points.count - 1]
        var intervals = [(0, points.count - 1)]
        while let (start, end) = intervals.popLast() {
            guard end > start + 1 else { continue }
            let a = CGPoint(x: points[start].x, y: points[start].y * InkGeometry.pageAspect)
            let b = CGPoint(x: points[end].x, y: points[end].y * InkGeometry.pageAspect)
            var farthest = start, distance: CGFloat = 0
            for index in (start + 1)..<end {
                let p = CGPoint(x: points[index].x, y: points[index].y * InkGeometry.pageAspect)
                let deviation = InkGeometry.distance(p, to: a, b)
                if deviation > distance { distance = deviation; farthest = index }
            }
            if distance > 0.003 {
                kept.insert(farthest)
                intervals.append((start, farthest))
                intervals.append((farthest, end))
            }
        }
        return kept.sorted()
    }

    static func editablePoints(of stroke: InkStroke) -> [CGPoint] {
        let indices = editableIndices(of: stroke)
        return indices.map { stroke.samples[$0].point }
    }

    /// Returns the half-extents (dx, dy) in normalized page coordinates for a
    /// single sample of `stroke`, accurately reflecting tall upright rounded
    /// highlighter nibs, tapes, and thick pens/brushes.
    static func sampleVisualHalfExtents(for stroke: InkStroke,
                                        sample: StrokeSample) -> (dx: CGFloat, dy: CGFloat) {
        let aspect = InkGeometry.pageAspect
        if stroke.isNote || stroke.isImage || stroke.isText { return (0, 0) }
        let halfW = paintedHalfWidth(for: stroke)
        if stroke.tool == .highlighter && stroke.appearance.kind == "rounded" {
            // MarkerNib draws a tall upright capsule (halfLength = halfW along
            // nib axis, halfThickness = 0.28 * halfW perpendicular).
            let nibAngle: CGFloat = stroke.appearance.reactToRotation
                ? (CGFloat(sample.roll) - .pi / 2)
                : (-.pi / 2)
            let halfLength = halfW
            let halfThick = halfW * 0.28
            let c = abs(cos(nibAngle))
            let s = abs(sin(nibAngle))
            let physX = hypot(halfLength * c, halfThick * s)
            let physY = hypot(halfLength * s, halfThick * c)
            return (physX, physY / aspect)
        }
        return (halfW, halfW / aspect)
    }

    static func bounds(of stroke: InkStroke, in frame: CGRect) -> CGRect {
        guard let norm = bounds(of: [stroke]) else { return .null }
        return CGRect(
            x: frame.minX + norm.minX * frame.width,
            y: frame.minY + norm.minY * frame.height,
            width: norm.width * frame.width,
            height: norm.height * frame.height
        )
    }

    static func bounds(of strokes: [InkStroke], visualTextBounds: Bool = false) -> CGRect? {
        var foundPoint = false
        var minX: CGFloat = 0, maxX: CGFloat = 0
        var minY: CGFloat = 0, maxY: CGFloat = 0
        func includeRect(_ r: CGRect) {
            if !foundPoint {
                minX = r.minX; maxX = r.maxX; minY = r.minY; maxY = r.maxY
                foundPoint = true
            } else {
                minX = min(minX, r.minX); maxX = max(maxX, r.maxX)
                minY = min(minY, r.minY); maxY = max(maxY, r.maxY)
            }
        }
        for stroke in strokes {
            if stroke.isTable, let tb = stroke.tableData?.bounds, !tb.isEmpty {
                includeRect(tb)
                continue
            }
            if stroke.isNote {
                includeRect(StickyNoteGeometry.rect(stroke))
                continue
            }
            if stroke.isText && visualTextBounds {
                includeRect(TextBoxGeometry.visualBoundsNormalized(of: stroke))
                continue
            }
            if stroke.isImage || stroke.isText {
                let corners = stroke.isText ? TextBoxGeometry.corners(of: stroke) : ImageGeometry.corners(of: stroke)
                if let first = corners.first {
                    var rMinX = first.x, rMaxX = first.x, rMinY = first.y, rMaxY = first.y
                    for p in corners.dropFirst() {
                        rMinX = min(rMinX, p.x); rMaxX = max(rMaxX, p.x)
                        rMinY = min(rMinY, p.y); rMaxY = max(rMaxY, p.y)
                    }
                    includeRect(CGRect(x: rMinX, y: rMinY, width: rMaxX - rMinX, height: rMaxY - rMinY))
                }
                continue
            }
            guard let firstSample = stroke.samples.first else { continue }
            // V111: Compute constant visual half-extents once per stroke instead of per sample
            // (preserving exact per-sample anisotropic bounds for rotation-reactive rounded highlighters).
            let perSampleRotation = stroke.tool == .highlighter &&
                stroke.appearance.kind == "rounded" &&
                stroke.appearance.reactToRotation
            if perSampleRotation {
                for sample in stroke.samples {
                    let point = sample.point
                    let ext = sampleVisualHalfExtents(for: stroke, sample: sample)
                    includeRect(CGRect(x: point.x - ext.dx, y: point.y - ext.dy,
                                       width: ext.dx * 2, height: ext.dy * 2))
                }
            } else {
                let ext = sampleVisualHalfExtents(for: stroke, sample: firstSample)
                var sMinX = firstSample.x, sMaxX = firstSample.x
                var sMinY = firstSample.y, sMaxY = firstSample.y
                for sample in stroke.samples.dropFirst() {
                    if sample.x < sMinX { sMinX = sample.x }
                    if sample.x > sMaxX { sMaxX = sample.x }
                    if sample.y < sMinY { sMinY = sample.y }
                    if sample.y > sMaxY { sMaxY = sample.y }
                }
                includeRect(CGRect(
                    x: CGFloat(sMinX) - ext.dx,
                    y: CGFloat(sMinY) - ext.dy,
                    width: CGFloat(sMaxX - sMinX) + ext.dx * 2,
                    height: CGFloat(sMaxY - sMinY) + ext.dy * 2))
            }
        }
        guard foundPoint else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    static func contains(_ point: CGPoint, polygon: [CGPoint]) -> Bool {
        guard polygon.count >= 3 else { return false }
        var inside = false
        for i in polygon.indices {
            let a = polygon[i], b = polygon[(i + 1) % polygon.count]
            if (a.y > point.y) != (b.y > point.y) {
                let crossing = a.x + (point.y - a.y) * (b.x - a.x) / (b.y - a.y)
                if point.x < crossing { inside.toggle() }
            }
        }
        return inside
    }

    /// Even-odd OR non-zero winding containment so self-overlapping freehand
    /// lasso regions never cancel out their enclosed interior.
    static func containsRegion(_ point: CGPoint, polygon: [CGPoint]) -> Bool {
        guard polygon.count >= 3 else { return false }
        var inside = false
        var winding = 0
        for i in polygon.indices {
            let a = polygon[i], b = polygon[(i + 1) % polygon.count]
            if (a.y > point.y) != (b.y > point.y) {
                let crossing = a.x + (point.y - a.y) * (b.x - a.x) / (b.y - a.y)
                if point.x < crossing {
                    inside.toggle()
                    winding += b.y > a.y ? 1 : -1
                }
            }
        }
        return inside || winding != 0
    }

    private static func segmentsCross(_ a: CGPoint, _ b: CGPoint,
                                      _ c: CGPoint, _ d: CGPoint) -> Bool {
        func turn(_ p: CGPoint, _ q: CGPoint, _ r: CGPoint) -> CGFloat {
            (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x)
        }
        let abC = turn(a, b, c), abD = turn(a, b, d)
        let cdA = turn(c, d, a), cdB = turn(c, d, b)
        return (abC <= 0 && abD >= 0 || abC >= 0 && abD <= 0) &&
               (cdA <= 0 && cdB >= 0 || cdA >= 0 && cdB <= 0) &&
               max(a.x, b.x) >= min(c.x, d.x) && max(c.x, d.x) >= min(a.x, b.x) &&
               max(a.y, b.y) >= min(c.y, d.y) && max(c.y, d.y) >= min(a.y, b.y)
    }

    static func paintedHalfWidth(for stroke: InkStroke) -> CGFloat {
        if stroke.isNote || stroke.isImage || stroke.isText { return 0 }
        // V151 (#4): normalized painted width follows the active page's physical width.
        let base = CGFloat(max(0.1, stroke.appearance.widthMM)) / max(1.0, InkGeometry.pageWidthMM) * 0.5
        if stroke.tool == .tape { return max(base, 4.0 / 720.0) }
        if stroke.tool == .pencil { return max(base * 1.15, 1.4 / 720.0) }
        return base
    }

    /// True if `point` lies within the painted nib envelope of `stroke` (with
    /// extra touch tolerance `radius`), properly accounting for thick strokes
    /// and tall upright rounded highlighter nibs.
    static func hitsPaintedStroke(_ point: CGPoint, stroke: InkStroke, radius: CGFloat) -> Bool {
        let aspect = InkGeometry.pageAspect
        let target = CGPoint(x: point.x, y: point.y * aspect)
        if stroke.isNote { return StickyNoteGeometry.contains(point, note: stroke) }
        if stroke.isImage { return contains(point, polygon: ImageGeometry.corners(of: stroke)) }
        // Treffer nur auf der wirklichen Glyphenfläche (nicht Feldrand).
        if stroke.isText { return TextBoxGeometry.hitsActualText(at: point, stroke: stroke) }
        let isRoundedHighlighter = stroke.tool == .highlighter && stroke.appearance.kind == "rounded"
        let halfW = paintedHalfWidth(for: stroke)
        if isRoundedHighlighter {
            // Anisotropic tall upright nib check: tall along nib axis (`halfW`),
            // narrow perpendicular (`halfW * 0.28`), plus touch tolerance `radius`.
            let halfLen = halfW + radius
            let halfThick = halfW * 0.28 + radius
            func hitsOrientedNib(_ center: CGPoint, roll: CGFloat) -> Bool {
                let nibAngle: CGFloat = stroke.appearance.reactToRotation ? (roll - .pi / 2) : (-.pi / 2)
                let dx = target.x - center.x
                let dy = target.y - center.y
                let ux = cos(nibAngle), uy = sin(nibAngle)
                let along = abs(dx * ux + dy * uy)
                let perp = abs(-dx * uy + dy * ux)
                return along <= halfLen && perp <= halfThick
            }
            for (i, sample) in stroke.samples.enumerated() {
                let p = CGPoint(x: CGFloat(sample.x), y: CGFloat(sample.y) * aspect)
                if hitsOrientedNib(p, roll: CGFloat(sample.roll)) { return true }
                if i > 0 {
                    let prevSample = stroke.samples[i - 1]
                    let prev = CGPoint(x: CGFloat(prevSample.x), y: CGFloat(prevSample.y) * aspect)
                    // Project target onto segment [prev, p] and test the upright nib at closest point.
                    let vx = p.x - prev.x, vy = p.y - prev.y
                    let l2 = vx * vx + vy * vy
                    let t = l2 > 1e-10 ? max(0, min(1, ((target.x - prev.x) * vx + (target.y - prev.y) * vy) / l2)) : 0
                    let closest = CGPoint(x: prev.x + t * vx, y: prev.y + t * vy)
                    let roll = CGFloat(prevSample.roll) + t * (CGFloat(sample.roll) - CGFloat(prevSample.roll))
                    if hitsOrientedNib(closest, roll: roll) { return true }
                }
            }
            return false
        }
        let paintedRadius = radius + halfW
        if stroke.isClosedFragment, let first = stroke.samples.first?.point,
           let last = stroke.samples.last?.point,
           InkGeometry.distance(target,
               to: CGPoint(x: last.x, y: last.y * aspect),
               CGPoint(x: first.x, y: first.y * aspect)) <= paintedRadius {
            return true
        }
        for (i, sample) in stroke.samples.enumerated() {
            let p = CGPoint(x: CGFloat(sample.x), y: CGFloat(sample.y) * aspect)
            if hypot(target.x - p.x, target.y - p.y) <= paintedRadius { return true }
            if i > 0 {
                let q = stroke.samples[i - 1].point
                let previous = CGPoint(x: q.x, y: q.y * aspect)
                if InkGeometry.distance(target, to: previous, p) <= paintedRadius { return true }
            }
        }
        return false
    }

    static func isClosedShape(_ stroke: InkStroke) -> Bool {
        if let shape = stroke.shape { return shape.isClosed }
        return stroke.isClosedFragment
    }

    static func containsShapeInterior(_ point: CGPoint, stroke: InkStroke) -> Bool {
        if stroke.isClosedFragment {
            return contains(point, polygon: stroke.samples.map(\.point))
        }
        guard let shape = stroke.shape else { return false }
        let aspect = InkGeometry.pageAspect
        switch shape.kind {
        case .circle:
            let r = hypot(shape.end.x - shape.start.x,
                          (shape.end.y - shape.start.y) * aspect)
            guard r > 0 else { return false }
            let dx = point.x - shape.start.x
            let dy = (point.y - shape.start.y) * aspect
            return (dx * dx + dy * dy) <= r * r
        case .ellipse:
            let (rx, ry) = shape.radialSemiAxes()
            guard rx > 0, ry > 0 else { return false }
            let dx = point.x - shape.start.x
            let dy = (point.y - shape.start.y) * aspect
            let c = cos(-shape.rotation), s = sin(-shape.rotation)
            let localU = dx * c - dy * s
            let localV = dx * s + dy * c
            return (localU / rx) * (localU / rx) + (localV / ry) * (localV / ry) <= 1
        case .rectangle:
            let outline = shape.normalizedCorners()
            return outline.count == 4 && contains(point, polygon: outline)
        case .polyline:
            return shape.isClosed && shape.vertices.count >= 4 &&
                contains(point, polygon: shape.vertices)
        case .line, .curve, .dynamicCurve, .dynamicElbow:
            return false
        }
    }

    private static func isWithinPolygonBoundary(_ point: CGPoint, polygon: [CGPoint],
                                                threshold: CGFloat, aspect: CGFloat) -> Bool {
        let tx = point.x
        let ty = point.y * aspect
        let polyCount = polygon.count
        guard polyCount >= 2 else { return false }
        let target = CGPoint(x: tx, y: ty)
        for i in 0..<polyCount {
            let a = polygon[i]
            let b = polygon[i + 1 < polyCount ? i + 1 : 0]
            // Fast 1D AABB reject before computing segment projection/hypot.
            if max(a.x, b.x) < tx - threshold || min(a.x, b.x) > tx + threshold { continue }
            let ay = a.y * aspect
            let by = b.y * aspect
            if max(ay, by) < ty - threshold || min(ay, by) > ty + threshold { continue }
            if InkGeometry.distance(target, to: CGPoint(x: a.x, y: ay),
                                    CGPoint(x: b.x, y: by)) <= threshold {
                return true
            }
        }
        return false
    }

    private static func strokeCrossesPolygon(_ stroke: InkStroke,
                                             polygon: [CGPoint],
                                             minX: CGFloat, maxX: CGFloat,
                                             minY: CGFloat, maxY: CGFloat,
                                             requiredCrossings: Int) -> Bool {
        let count = stroke.samples.count
        guard count >= 2, polygon.count >= 3 else { return false }
        let polyCount = polygon.count
        var crossings = 0
        let totalSegments = stroke.isClosedFragment ? count : (count - 1)
        for sIdx in 0..<totalSegments {
            let a = stroke.samples[sIdx].point
            let b = stroke.samples[sIdx + 1 < count ? sIdx + 1 : 0].point
            let segMinX = min(a.x, b.x), segMaxX = max(a.x, b.x)
            let segMinY = min(a.y, b.y), segMaxY = max(a.y, b.y)
            // Fast AABB reject per stroke segment against polygon bounds.
            if segMaxX < minX || segMinX > maxX ||
               segMaxY < minY || segMinY > maxY { continue }
            for pIdx in 0..<polyCount {
                let c = polygon[pIdx]
                let d = polygon[pIdx + 1 < polyCount ? pIdx + 1 : 0]
                // Fast per-edge AABB reject skips ~95% of polygon edges before cross-product math.
                if max(c.x, d.x) < segMinX || min(c.x, d.x) > segMaxX ||
                   max(c.y, d.y) < segMinY || min(c.y, d.y) > segMaxY { continue }
                if segmentsCross(a, b, c, d) {
                    crossings += 1
                    if crossings >= requiredCrossings { return true }
                }
            }
        }
        return false
    }

    static func selectedIDs(in strokes: [InkStroke], polygon: [CGPoint],
                            mode: LassoMode, includePen: Bool) -> Set<UUID> {
        guard polygon.count >= 3 else { return [] }
        guard let first = polygon.first else { return [] }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for point in polygon.dropFirst() {
            minX = min(minX, point.x); maxX = max(maxX, point.x)
            minY = min(minY, point.y); maxY = max(maxY, point.y)
        }
        let aspect = InkGeometry.pageAspect
        let indexedPolygon = mode == .rectangle ? nil :
            SelectionCoverage.Polygon(points: polygon, aspect: aspect)
        return Set(strokes.compactMap { stroke -> UUID? in
            // V87 (#18): Locked images are permanently unselectable until unlocked in Settings.
            if stroke.isLocked { return nil }
            // V101 (#6d): Tables CAN be selected by Normal Lasso when the lasso encloses
            // the table or crosses any of its outer borders (never when circling strictly
            // inside an empty cell interior). `NotebookView.finishLasso` enforces that a
            // table is only kept when selected alone.
            if stroke.isTable, let td = stroke.tableData {
                let b = td.bounds
                let corners = [
                    CGPoint(x: b.minX, y: b.minY),
                    CGPoint(x: b.maxX, y: b.minY),
                    CGPoint(x: b.maxX, y: b.maxY),
                    CGPoint(x: b.minX, y: b.maxY)
                ]
                let allPolyInside = polygon.allSatisfy { b.contains($0) }
                if allPolyInside { return nil }
                let cornerInside: (CGPoint) -> Bool = { p in
                    if mode == .rectangle {
                        return p.x >= minX && p.x <= maxX && p.y >= minY && p.y <= maxY
                    }
                    return indexedPolygon?.containsRegion(p) == true
                }
                if corners.contains(where: cornerInside) {
                    return stroke.id
                }
                for i in 0..<4 {
                    let ea = corners[i], eb = corners[(i + 1) % 4]
                    for j in polygon.indices {
                        if segmentsCross(ea, eb, polygon[j], polygon[(j + 1) % polygon.count]) {
                            return stroke.id
                        }
                    }
                }
                return nil
            }
            guard includePen || stroke.tool != .fineliner else { return nil }
            let halfWidth = paintedHalfWidth(for: stroke)
            let expandedMinX = minX - halfWidth, expandedMaxX = maxX + halfWidth
            let expandedMinY = minY - halfWidth / aspect, expandedMaxY = maxY + halfWidth / aspect
            // Account for the stroke's actual rendered width/edge so thick
            // strokes (highlighter, brush, tape, wide pens) are selected when
            // circled on their visible ink edge, not only their centerline.
            func containsCenter(_ p: CGPoint) -> Bool {
                if mode == .rectangle {
                    return p.x >= expandedMinX && p.x <= expandedMaxX &&
                           p.y >= expandedMinY && p.y <= expandedMaxY
                }
                if indexedPolygon?.containsRegion(p) == true { return true }
                guard halfWidth > 0.001,
                      p.x >= expandedMinX && p.x <= expandedMaxX &&
                      p.y >= expandedMinY && p.y <= expandedMaxY else { return false }
                return isWithinPolygonBoundary(p, polygon: polygon,
                                               threshold: halfWidth, aspect: aspect)
            }
            if stroke.isNote {
                let box = StickyNoteGeometry.rect(stroke)
                if containsCenter(CGPoint(x: box.midX, y: box.midY)) { return stroke.id }
            }
            if stroke.isImage || stroke.isText {
                // Textboxen zählen NUR über ihre wirkliche Textfläche: Das Lasso
                // muss den gerenderten Text treffen (Text-Mitte/corner darin, ein
                // Lasso-Punkt auf dem Text oder eine kreuzende Kante) — das große
                // (unsichtbare) Feld der Box allein genügt nie. Visuell bleibt das
                // Feld unverändert. Bilder bleiben rahmenbasiert.
                let corners = stroke.isText
                    ? (TextBoxGeometry.glyphBoundsCornersNormalized(of: stroke)
                        ?? TextBoxGeometry.corners(of: stroke))
                    : ImageGeometry.corners(of: stroke)
                let center = CGPoint(
                    x: corners.reduce(0) { $0 + $1.x } / CGFloat(max(1, corners.count)),
                    y: corners.reduce(0) { $0 + $1.y } / CGFloat(max(1, corners.count))
                )
                if containsCenter(center) || corners.contains(where: containsCenter) ||
                   (stroke.isText
                        ? polygon.contains { contains($0, polygon: corners) }
                        : (polygon.first.map { contains($0, polygon: corners) } ?? false)) {
                    return stroke.id
                }
                // Also select image if the lasso crosses any edge of the image frame.
                if corners.count == 4 {
                    for i in 0..<4 {
                        let ea = corners[i], eb = corners[(i + 1) % 4]
                        for j in polygon.indices {
                            if segmentsCross(ea, eb, polygon[j], polygon[(j + 1) % polygon.count]) {
                                return stroke.id
                            }
                        }
                    }
                }
                return nil
            }
            // A contour wholly INSIDE a filled shape selects its fill; an
            // unfilled outline still requires contact with the actual painted ink.
            if stroke.appearance.fillOpacity >= 0.1, let center = polygon.first,
               containsShapeInterior(center, stroke: stroke) {
                return stroke.id
            }
            // V87 (#7): Reliable Lasso selection — geometric shapes/fragments
            // select reliably whenever the lasso catches any outline point or
            // crosses an edge (while still never selecting unfilled shapes from
            // their empty interior), and regular ink uses a responsive 0.04
            // coverage threshold or explicit boundary crossings.
            let isGeometric = stroke.shape != nil || stroke.wasShapeFragment
            if isGeometric {
                for sample in stroke.samples {
                    let p = sample.point
                    if p.x >= expandedMinX && p.x <= expandedMaxX &&
                       p.y >= expandedMinY && p.y <= expandedMaxY &&
                       containsCenter(p) {
                        return stroke.id
                    }
                }
                if strokeCrossesPolygon(stroke, polygon: polygon,
                                        minX: expandedMinX, maxX: expandedMaxX,
                                        minY: expandedMinY, maxY: expandedMaxY,
                                        requiredCrossings: 1) {
                    return stroke.id
                }
                return nil
            }
            if SelectionCoverage.meetsThreshold(sampleCount: stroke.samples.count,
                aspect: aspect, threshold: 0.04,
                pointAt: { stroke.samples[$0].point }, contains: containsCenter) {
                return stroke.id
            }
            if strokeCrossesPolygon(stroke, polygon: polygon,
                                    minX: expandedMinX, maxX: expandedMaxX,
                                    minY: expandedMinY, maxY: expandedMaxY,
                                    requiredCrossings: 2) {
                return stroke.id
            }
            return nil
        })
    }

    /// True when the lasso polygon crosses or touches any border edge of the
    /// note (as opposed to staying strictly inside or wholly outside).
    static func intersectsNoteBorder(_ polygon: [CGPoint], note: InkStroke) -> Bool {
        guard note.isNote, polygon.count >= 2 else { return false }
        let box = StickyNoteGeometry.rect(note)
        let corners = [
            CGPoint(x: box.minX, y: box.minY),
            CGPoint(x: box.maxX, y: box.minY),
            CGPoint(x: box.maxX, y: box.maxY),
            CGPoint(x: box.minX, y: box.maxY)
        ]
        var anyInside = false
        var anyOutside = false
        for p in polygon {
            if box.contains(p) { anyInside = true } else { anyOutside = true }
            if anyInside && anyOutside { return true }
        }
        if anyInside && !anyOutside { return false }
        // All polygon vertices are outside: check if any edge cuts a border or
        // if the polygon completely encloses the note.
        if polygon.count >= 3 && contains(CGPoint(x: box.midX, y: box.midY), polygon: polygon) {
            return true
        }
        for i in polygon.indices {
            let a = polygon[i]
            let b = polygon[(i + 1) % polygon.count]
            for j in 0..<4 {
                if segmentsCross(a, b, corners[j], corners[(j + 1) % 4]) { return true }
            }
        }
        return false
    }

    // A tap in any tool picks an editable geometric shape by exact painted ink
    // edge (exception: filled closed shapes also allow interior taps; unfilled
    // circles, ovals, and rectangles are never selected inside their empty interior).
    static func hitEditableShape(_ point: CGPoint, strokes: [InkStroke], radius: CGFloat) -> UUID? {
        for stroke in strokes.reversed() {
            guard !stroke.isLocked, !stroke.isNote, !stroke.isImage, !stroke.isText, stroke.tool != .tape,
                  stroke.shape != nil || stroke.wasShapeFragment else { continue }
            if stroke.appearance.fillOpacity >= 0.1 &&
               isClosedShape(stroke) && containsShapeInterior(point, stroke: stroke) {
                return stroke.id
            }
            if hitsPaintedStroke(point, stroke: stroke, radius: radius) {
                return stroke.id
            }
        }
        return nil
    }

    // A tap in any tool only picks an explicitly recognized/editable shape,
    // independent of the filter that controls freehand lasso contents.
    static func hitShape(_ point: CGPoint, strokes: [InkStroke], radius: CGFloat) -> UUID? {
        hitEditableShape(point, strokes: strokes, radius: radius)
    }

    static func hit(_ point: CGPoint, strokes: [InkStroke],
                    radius: CGFloat, includePen: Bool) -> UUID? {
        for stroke in strokes.reversed() where !stroke.isLocked && !stroke.isTable && (includePen || stroke.tool != .fineliner) {
            if stroke.isNote && StickyNoteGeometry.contains(point, note: stroke) {
                return stroke.id
            }
            if stroke.isImage && contains(point, polygon: ImageGeometry.corners(of: stroke)) {
                return stroke.id
            }
            // Anklicken zählt nur bei echtem Text-Treffer auf der Glyphenfläche
            // (Feldrand allein genügt nicht — das Feld bleibt visuell gleich).
            if stroke.isText && TextBoxGeometry.hitsActualText(at: point, stroke: stroke) {
                return stroke.id
            }
            if stroke.appearance.fillOpacity >= 0.1 && containsShapeInterior(point, stroke: stroke) {
                return stroke.id
            }
            if hitsPaintedStroke(point, stroke: stroke, radius: radius) {
                return stroke.id
            }
        }
        return nil
    }

    /// Analytically transforms a circle or ellipse under any affine map `f` in
    /// isotropic page-aspect space via 2×2 symmetric eigendecomposition so
    /// stretching/resizing never explodes an ellipse into dense polyline vertices!
    private static func transformedEllipse(_ shape: InkShape,
                                           by f: (CGPoint) -> CGPoint) -> InkShape {
        let aspect = InkGeometry.pageAspect
        let center = shape.start
        let rx = max(1e-5, abs(shape.end.x - center.x))
        let ry = shape.kind == .circle ? rx : max(1e-5, abs(shape.end.y - center.y) * aspect)
        let theta = shape.rotation
        let c = cos(theta), s = sin(theta)
        // Two conjugate semi-axis endpoints in normalized coordinates.
        let p1 = CGPoint(x: center.x + rx * c, y: center.y + (rx * s) / aspect)
        let p2 = CGPoint(x: center.x - ry * s, y: center.y + (ry * c) / aspect)
        let nc = f(center)
        let np1 = f(p1)
        let np2 = f(p2)
        // Mapped conjugate semi-axis vectors in isotropic coordinates.
        let e1x = np1.x - nc.x, e1y = (np1.y - nc.y) * aspect
        let e2x = np2.x - nc.x, e2y = (np2.y - nc.y) * aspect
        // Symmetric covariance matrix M = e1 e1^T + e2 e2^T; its eigenvalues are
        // the squared principal semi-axes (a^2, b^2) and its primary eigenvector
        // gives the exact new ellipse rotation angle!
        let m11 = e1x * e1x + e2x * e2x
        let m22 = e1y * e1y + e2y * e2y
        let m12 = e1x * e1y + e2x * e2y
        let trace = m11 + m22
        let diff = m11 - m22
        let disc = hypot(diff, 2 * m12)
        let lambda1 = max(1e-10, 0.5 * (trace + disc))
        let lambda2 = max(1e-10, 0.5 * (trace - disc))
        let newRx = sqrt(lambda1)
        let newRy = sqrt(lambda2)
        let newRot = 0.5 * atan2(2 * m12, diff)
        if abs(newRx - newRy) / max(1e-5, newRx) < 0.004 {
            return InkShape(kind: .circle, start: nc,
                            end: CGPoint(x: nc.x + newRx, y: nc.y),
                            rotation: 0)
        }
        return InkShape(kind: .ellipse, start: nc,
                        end: CGPoint(x: nc.x + newRx, y: nc.y + newRy / aspect),
                        rotation: newRot)
    }

    static func transformed(_ stroke: InkStroke, by f: (CGPoint) -> CGPoint,
                            keepShape: Bool = false) -> InkStroke {
        var copy = stroke
        if stroke.isTable, let td = stroke.tableData {
            let refY = td.rowPositions.first ?? 0
            let refX = td.columnPositions.first ?? 0
            let cols = td.columnPositions.map { f(CGPoint(x: $0, y: refY)).x }.sorted()
            let rows = td.rowPositions.map { f(CGPoint(x: refX, y: $0)).y }.sorted()
            copy.tableData = TableData(columnPositions: cols, rowPositions: rows,
                                       removedDividers: td.removedDividers)
            return copy
        }
        if let open = stroke.noteOpenShape {
            var shifted = open
            shifted.start = f(open.start); shifted.end = f(open.end)
            shifted.corners = open.corners.map(f)
            copy.noteOpenShape = shifted
        }
        if keepShape, var shape = stroke.shape {
            switch shape.kind {
            case .circle, .ellipse:
                let updated = transformedEllipse(shape, by: f)
                copy.setShape(updated)
                return copy
            case .rectangle:
                let mappedCorners = shape.normalizedCorners().map(f)
                let aspect = InkGeometry.pageAspect
                let u = CGPoint(x: mappedCorners[1].x - mappedCorners[0].x,
                                y: (mappedCorners[1].y - mappedCorners[0].y) * aspect)
                let v = CGPoint(x: mappedCorners[3].x - mappedCorners[0].x,
                                y: (mappedCorners[3].y - mappedCorners[0].y) * aspect)
                let uLen = hypot(u.x, u.y), vLen = hypot(v.x, v.y)
                let cosOrtho = (uLen > 1e-5 && vLen > 1e-5)
                    ? abs((u.x * v.x + u.y * v.y) / (uLen * vLen)) : 0
                if stroke.isImage || stroke.isNote || stroke.isText || cosOrtho < 0.04 {
                    shape.corners = mappedCorners
                    shape.start = mappedCorners[0]
                    shape.end = mappedCorners[2]
                    copy.setShape(shape)
                } else {
                    // Skewed geometric rectangle -> clean 4-vertex closed polyline
                    // (only 4 grips, never hundreds of polyline points!).
                    let poly = InkShape(kind: .polyline, start: mappedCorners[0],
                                        end: mappedCorners[0],
                                        vertices: mappedCorners + [mappedCorners[0]],
                                        cornerRounding: shape.cornerRounding)
                    copy.setShape(poly)
                }
                return copy
            case .line, .curve, .polyline, .dynamicCurve, .dynamicElbow:
                shape.start = f(shape.start)
                shape.end = f(shape.end)
                shape.middle = f(shape.middle)
                shape.corners = shape.corners.map(f)
                shape.vertices = shape.vertices.map(f)
                copy.setShape(shape)
                return copy
            }
        }
        copy.samples = stroke.samples.map { sample in
            var new = sample
            let p = f(sample.point)
            new.x = Double(p.x); new.y = Double(p.y)
            return new
        }
        if stroke.shape != nil {
            copy.shape = nil
            copy.wasPrecisionClipped = true
        }
        return copy
    }

    static func translated(_ stroke: InkStroke, dx: CGFloat, dy: CGFloat) -> InkStroke {
        if stroke.isTable, let td = stroke.tableData {
            var copy = stroke
            copy.tableData = td.translated(dx: dx, dy: dy)
            return copy
        }
        return transformed(stroke, by: { CGPoint(x: $0.x + dx, y: $0.y + dy) }, keepShape: true)
    }

    /// V153 (P4 fix): Scales every normalized coordinate of a stroke uniformly
    /// by `k` around the page origin (0,0) — this keeps content copied between
    /// pages of different formats at its exact PHYSICAL size and position
    /// (normalized coordinates are width-relative; thickness lives in mm and is
    /// deliberately NOT touched). Tables only carry grid positions, so the
    /// generic path scales them correctly as well.
    static func scaled(_ stroke: InkStroke, by k: CGFloat) -> InkStroke {
        guard k.isFinite, k > 0, abs(k - 1) > 0.0005 else { return stroke }
        return transformed(stroke, by: { CGPoint(x: $0.x * k, y: $0.y * k) },
                           keepShape: true)
    }

    static func rotated(_ stroke: InkStroke, around c: CGPoint, angle: CGFloat) -> InkStroke {
        let aspect = InkGeometry.pageAspect
        let cs = cos(angle), sn = sin(angle)
        func rot(_ p: CGPoint) -> CGPoint {
            let x = p.x - c.x, y = (p.y - c.y) * aspect
            return CGPoint(x: c.x + x * cs - y * sn,
                           y: c.y + (x * sn + y * cs) / aspect)
        }
        if var shape = stroke.shape {
            var copy = stroke
            switch shape.kind {
            case .line:
                shape.start = rot(shape.start)
                shape.end = rot(shape.end)
            case .curve:
                shape.start = rot(shape.start)
                shape.middle = rot(shape.middle)
                shape.end = rot(shape.end)
            case .rectangle:
                let rotatedCorners = shape.normalizedCorners().map(rot)
                shape.corners = rotatedCorners
                let handle = (0..<4).contains(shape.draggedCorner) ? shape.draggedCorner : 2
                shape.start = rotatedCorners[(handle + 2) % 4]
                shape.end = rotatedCorners[handle]
            case .circle:
                let r = hypot(shape.end.x - shape.start.x,
                              (shape.end.y - shape.start.y) * aspect)
                shape.start = rot(shape.start)
                shape.end = CGPoint(x: shape.start.x + r, y: shape.start.y)
                shape.rotation += angle
            case .ellipse:
                let (rx, ry) = shape.radialSemiAxes()
                shape.start = rot(shape.start)
                shape.end = CGPoint(x: shape.start.x + rx, y: shape.start.y + ry / aspect)
                shape.rotation += angle
            case .polyline, .dynamicCurve, .dynamicElbow:
                shape.vertices = shape.vertices.map(rot)
                if let first = shape.vertices.first, let last = shape.vertices.last {
                    shape.start = first
                    shape.end = last
                }
            }
            copy.setShape(shape)
            return copy
        }
        return transformed(stroke, by: rot)
    }
}
