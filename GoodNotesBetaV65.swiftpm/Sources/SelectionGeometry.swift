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

    static func selectedIDs(in strokes: [InkStroke], polygon: [CGPoint],
                            mode: LassoMode, includePen: Bool) -> Set<UUID> {
        guard polygon.count >= 3 else { return [] }
        guard let first = polygon.first else { return [] }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for point in polygon.dropFirst() {
            minX = min(minX, point.x); maxX = max(maxX, point.x)
            minY = min(minY, point.y); maxY = max(maxY, point.y)
        }
        let indexedPolygon = mode == .rectangle ? nil :
            SelectionCoverage.Polygon(points: polygon, aspect: InkGeometry.pageAspect)
        return Set(strokes.compactMap { stroke -> UUID? in
            guard includePen || stroke.tool != .fineliner else { return nil }
            // A single contact between two ink strokes is NOT a group
            // selection. Measure how much of the actual centerline lies in
            // the contour, rather than accepting any one sample or edge hit.
            func containsCenter(_ p: CGPoint) -> Bool {
                if mode == .rectangle {
                    return p.x >= minX && p.x <= maxX && p.y >= minY && p.y <= maxY
                }
                return indexedPolygon?.contains(p) ?? false
            }
            if stroke.isNote {
                let box = StickyNoteGeometry.rect(stroke)
                if containsCenter(CGPoint(x: box.midX, y: box.midY)) { return stroke.id }
            }
            // A contour wholly INSIDE a filled shape selects its fill; an
            // unfilled outline still requires contact with the actual line.
            if stroke.appearance.fillOpacity >= 0.1, let center = polygon.first,
               hit(center, strokes: [stroke], radius: 0, includePen: true) == stroke.id {
                return stroke.id
            }
            guard SelectionCoverage.meetsThreshold(sampleCount: stroke.samples.count,
                aspect: InkGeometry.pageAspect, threshold: 0.08,
                pointAt: { stroke.samples[$0].point }, contains: containsCenter) else { return nil }
            return stroke.id
        })
    }

    // A tap in any tool only picks an explicitly recognized/editable shape,
    // independent of the filter that controls freehand lasso contents.
    static func hitShape(_ point: CGPoint, strokes: [InkStroke], radius: CGFloat) -> UUID? {
        hit(point, strokes: strokes.filter { $0.shape != nil || $0.wasPrecisionClipped },
            radius: radius, includePen: true)
    }

    static func hit(_ point: CGPoint, strokes: [InkStroke],
                    radius: CGFloat, includePen: Bool) -> UUID? {
        let target = CGPoint(x: point.x, y: point.y * InkGeometry.pageAspect)
        for stroke in strokes.reversed() where includePen || stroke.tool != .fineliner {
            if stroke.isNote && StickyNoteGeometry.contains(point, note: stroke) {
                return stroke.id
            }
            let paintedRadius = radius + CGFloat(stroke.appearance.widthMM) / 148 / 2
            if stroke.isClosedFragment && stroke.appearance.fillOpacity >= 0.1 &&
               contains(point, polygon: stroke.samples.map(\.point)) { return stroke.id }
            if stroke.appearance.fillOpacity >= 0.1, let shape = stroke.shape {
                let inside: Bool
                switch shape.kind {
                case .circle, .ellipse:
                    let dx = point.x - shape.start.x
                    let dy = (point.y - shape.start.y) * InkGeometry.pageAspect
                    let rx = shape.kind == .circle ?
                        hypot(shape.end.x - shape.start.x,
                              (shape.end.y - shape.start.y) * InkGeometry.pageAspect) :
                        abs(shape.end.x - shape.start.x)
                    let ry = shape.kind == .circle ? rx :
                        abs(shape.end.y - shape.start.y) * InkGeometry.pageAspect
                    inside = rx > 0 && ry > 0 &&
                        (dx / rx) * (dx / rx) + (dy / ry) * (dy / ry) <= 1
                case .rectangle, .polyline:
                    let outline = shape.kind == .rectangle ? shape.corners : shape.vertices
                    inside = outline.count >= 3 &&
                        (shape.kind == .rectangle ||
                         hypot(outline[0].x - outline.last!.x,
                               outline[0].y - outline.last!.y) < 0.02) &&
                        contains(point, polygon: outline)
                default: inside = false
                }
                if inside { return stroke.id }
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
            // A rotated ellipse or nonuniformly scaled circle has no equivalent
            // editable primitive; retain its transformed outline as ink.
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
        return transformed(stroke, by: { p in
            let x = p.x - c.x, y = (p.y - c.y) * aspect
            return CGPoint(x: c.x + x * cs - y * sn,
                           y: c.y + (x * sn + y * cs) / aspect)
        })
    }
}
