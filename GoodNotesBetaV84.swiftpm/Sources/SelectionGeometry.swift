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

    static func bounds(of strokes: [InkStroke]) -> CGRect? {
        var foundPoint = false
        var minX: CGFloat = 0, maxX: CGFloat = 0
        var minY: CGFloat = 0, maxY: CGFloat = 0
        for stroke in strokes {
            for sample in stroke.samples {
                let point = sample.point
                if !foundPoint {
                    minX = point.x; maxX = point.x
                    minY = point.y; maxY = point.y
                    foundPoint = true
                } else {
                    minX = min(minX, point.x); maxX = max(maxX, point.x)
                    minY = min(minY, point.y); maxY = max(maxY, point.y)
                }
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
        let base = CGFloat(max(0.1, stroke.appearance.widthMM) / 148) * 0.5
        if stroke.tool == .tape { return max(base, 4.0 / 720.0) }
        return base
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
        case .line, .curve:
            return false
        }
    }

    private static func distanceToPolygonBoundary(_ point: CGPoint, polygon: [CGPoint]) -> CGFloat {
        let aspect = InkGeometry.pageAspect
        let target = CGPoint(x: point.x, y: point.y * aspect)
        var best = CGFloat.greatestFiniteMagnitude
        for i in polygon.indices {
            let a = polygon[i], b = polygon[(i + 1) % polygon.count]
            let pa = CGPoint(x: a.x, y: a.y * aspect)
            let pb = CGPoint(x: b.x, y: b.y * aspect)
            let d = InkGeometry.distance(target, to: pa, pb)
            if d < best { best = d }
        }
        return best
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
                if indexedPolygon?.contains(p) == true { return true }
                guard halfWidth > 0.001,
                      p.x >= expandedMinX && p.x <= expandedMaxX &&
                      p.y >= expandedMinY && p.y <= expandedMaxY else { return false }
                return distanceToPolygonBoundary(p, polygon: polygon) <= halfWidth
            }
            if stroke.isNote {
                let box = StickyNoteGeometry.rect(stroke)
                if containsCenter(CGPoint(x: box.midX, y: box.midY)) { return stroke.id }
            }
            // A contour wholly INSIDE a filled shape selects its fill; an
            // unfilled outline still requires contact with the actual painted ink.
            if stroke.appearance.fillOpacity >= 0.1, let center = polygon.first,
               containsShapeInterior(center, stroke: stroke) {
                return stroke.id
            }
            guard SelectionCoverage.meetsThreshold(sampleCount: stroke.samples.count,
                aspect: aspect, threshold: 0.08,
                pointAt: { stroke.samples[$0].point }, contains: containsCenter) else { return nil }
            return stroke.id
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
        let target = CGPoint(x: point.x, y: point.y * InkGeometry.pageAspect)
        for stroke in strokes.reversed() {
            guard !stroke.isNote, stroke.tool != .tape,
                  stroke.shape != nil || stroke.wasShapeFragment else { continue }
            if stroke.appearance.fillOpacity >= 0.1 &&
               isClosedShape(stroke) && containsShapeInterior(point, stroke: stroke) {
                return stroke.id
            }
            let paintedRadius = radius + paintedHalfWidth(for: stroke)
            if stroke.isClosedFragment, let first = stroke.samples.first?.point,
               let last = stroke.samples.last?.point,
               InkGeometry.distance(target,
                   to: CGPoint(x: last.x, y: last.y * InkGeometry.pageAspect),
                   CGPoint(x: first.x, y: first.y * InkGeometry.pageAspect)) <= paintedRadius {
                return stroke.id
            }
            for (i, sample) in stroke.samples.enumerated() {
                let p = CGPoint(x: CGFloat(sample.x), y: CGFloat(sample.y) * InkGeometry.pageAspect)
                if hypot(target.x - p.x, target.y - p.y) <= paintedRadius { return stroke.id }
                if i > 0 {
                    let q = stroke.samples[i - 1].point
                    let previous = CGPoint(x: q.x, y: q.y * InkGeometry.pageAspect)
                    if InkGeometry.distance(target, to: previous, p) <= paintedRadius {
                        return stroke.id
                    }
                }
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
        let target = CGPoint(x: point.x, y: point.y * InkGeometry.pageAspect)
        for stroke in strokes.reversed() where includePen || stroke.tool != .fineliner {
            if stroke.isNote && StickyNoteGeometry.contains(point, note: stroke) {
                return stroke.id
            }
            let paintedRadius = radius + paintedHalfWidth(for: stroke)
            if stroke.appearance.fillOpacity >= 0.1 && containsShapeInterior(point, stroke: stroke) {
                return stroke.id
            }
            if stroke.isClosedFragment, let first = stroke.samples.first?.point,
               let last = stroke.samples.last?.point,
               InkGeometry.distance(target, to: CGPoint(x: last.x, y: last.y * InkGeometry.pageAspect),
                                    CGPoint(x: first.x, y: first.y * InkGeometry.pageAspect)) <= paintedRadius {
                return stroke.id
            }
            for (i, sample) in stroke.samples.enumerated() {
                let p = CGPoint(x: CGFloat(sample.x), y: CGFloat(sample.y) * InkGeometry.pageAspect)
                if hypot(target.x - p.x, target.y - p.y) <= paintedRadius { return stroke.id }
                if i > 0 {
                    let q = stroke.samples[i - 1].point
                    let previous = CGPoint(x: q.x, y: q.y * InkGeometry.pageAspect)
                    if InkGeometry.distance(target, to: previous, p) <= paintedRadius { return stroke.id }
                }
            }
        }
        return nil
    }

    static func transformed(_ stroke: InkStroke, by f: (CGPoint) -> CGPoint,
                            keepShape: Bool = false) -> InkStroke {
        var copy = stroke
        copy.samples = stroke.samples.map { sample in
            var new = sample
            let p = f(sample.point)
            new.x = Double(p.x); new.y = Double(p.y)
            return new
        }
        if let open = stroke.noteOpenShape {
            var shifted = open
            shifted.start = f(open.start); shifted.end = f(open.end)
            shifted.corners = open.corners.map(f)
            copy.noteOpenShape = shifted
        }
        if keepShape, var shape = stroke.shape {
            shape.start = f(shape.start); shape.end = f(shape.end)
            shape.middle = f(shape.middle)
            shape.corners = shape.corners.map(f)
            shape.vertices = shape.vertices.map(f)
            copy.shape = shape
        } else if stroke.shape != nil {
            // Non-rigid transforms (e.g. nonuniform scaling of rotated shapes)
            // retain the transformed outline as ink when no primitive matches.
            copy.shape = nil
            copy.wasPrecisionClipped = true
        }
        return copy
    }

    static func translated(_ stroke: InkStroke, dx: CGFloat, dy: CGFloat) -> InkStroke {
        transformed(stroke, by: { CGPoint(x: $0.x + dx, y: $0.y + dy) }, keepShape: true)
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
            case .polyline:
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
