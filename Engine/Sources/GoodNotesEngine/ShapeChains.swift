import CoreGraphics

// Connect independent Draw Shape line/polyline gestures at their real ends.
// Pixel thresholds are converted through pageWidth, not through zoomed ink.
public enum ShapeChains {
    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, (a.y - b.y) * InkGeometry.pageAspect)
    }

    public static func strongCorners(_ points: [CGPoint], pageWidth: CGFloat) -> [CGPoint] {
        guard points.count > 2 else { return points }
        var result: [CGPoint] = [points[0]]
        for i in 1..<(points.count - 1) {
            let a = result[result.count - 1], b = points[i], c = points[i + 1]
            let ux = (b.x - a.x) * pageWidth
            let uy = (b.y - a.y) * InkGeometry.pageAspect * pageWidth
            let vx = (c.x - b.x) * pageWidth
            let vy = (c.y - b.y) * InkGeometry.pageAspect * pageWidth
            let turn = abs(atan2(ux * vy - uy * vx, ux * vx + uy * vy))
            if turn >= 0.48 && min(hypot(ux, uy), hypot(vx, vy)) >= 3 {
                result.append(b)
            }
        }
        result.append(points[points.count - 1])
        return result
    }

    private static func hasArea(_ vertices: [CGPoint], pageWidth: CGFloat) -> Bool {
        guard vertices.count >= 4 else { return false }
        var area: CGFloat = 0
        for i in 0..<(vertices.count - 1) {
            let a = vertices[i], b = vertices[i + 1]
            area += a.x * b.y - b.x * a.y
        }
        return abs(area) * InkGeometry.pageAspect * pageWidth * pageWidth > 300
    }

    public static func contour(_ points: [CGPoint], pageWidth: CGFloat) -> InkShape? {
        guard points.count >= 3, pageWidth > 0 else { return nil }
        // RDP drops tremor while retaining genuine direction changes. Angle
        // filtering then discards weak turns; unlike fitting a preset shape,
        // this accepts arbitrary polygons drawn in a single gesture.
        let physical = points.map { CGPoint(x: $0.x,
                                             y: $0.y * InkGeometry.pageAspect) }
        var vertices = ShapeRecognition.simplify(physical, tolerance: 3 / pageWidth)
            .map { CGPoint(x: $0.x, y: $0.y / InkGeometry.pageAspect) }
        guard vertices.count >= 3 else { return nil }
        vertices = strongCorners(vertices, pageWidth: pageWidth)
        guard vertices.count >= 3 else { return nil }
        let reach = 12 / pageWidth
        if distance(vertices[0], vertices[vertices.count - 1]) < reach {
            vertices[vertices.count - 1] = vertices[0]
        }
        guard vertices.count >= 4 &&
              distance(vertices[0], vertices[vertices.count - 1]) < 0.001 &&
              hasArea(vertices, pageWidth: pageWidth) else { return nil }
        return InkShape(kind: .polyline, start: vertices[0],
                        end: vertices[vertices.count - 1], vertices: vertices)
    }

    public static func snappingEndpoints(_ shape: InkShape, to anchors: [CGPoint],
                                  pageWidth: CGFloat,
                                  connectedLinePairs: [(CGPoint, CGPoint)] = []) -> InkShape {
        guard pageWidth > 0 else { return shape }
        let reach = 15 / pageWidth
        func snap(_ point: CGPoint, forbidden: [CGPoint] = []) -> CGPoint {
            let eligible = anchors.filter { candidate in
                !forbidden.contains { distance(candidate, $0) < reach }
            }
            return eligible.min(by: { distance($0, point) < distance($1, point) }).flatMap {
                distance($0, point) < reach ? $0 : nil
            } ?? point
        }
        switch shape.kind {
        case .line:
            var result = shape
            if !anchors.isEmpty {
                let snappedStart = snap(shape.start)
                // If two straight lines are already connected at one endpoint,
                // forbid snapping the free end onto the other endpoint of that same line.
                var forbiddenForEnd: [CGPoint] = [snappedStart]
                for (p0, p1) in connectedLinePairs {
                    if distance(snappedStart, p0) < reach {
                        forbiddenForEnd.append(p1)
                    } else if distance(snappedStart, p1) < reach {
                        forbiddenForEnd.append(p0)
                    }
                }
                let snappedEnd = snap(shape.end, forbidden: forbiddenForEnd)
                result.start = snappedStart
                result.end = snappedEnd
            }
            return result
        case .curve:
            var result = shape
            if !anchors.isEmpty {
                result.start = snap(shape.start)
                result.end = snap(shape.end)
            }
            return result
        case .polyline:
            var result = shape
            guard result.vertices.count >= 2 else { return shape }
            let start = anchors.isEmpty ? shape.start : snap(shape.start)
            var forbiddenForEnd: [CGPoint] = []
            if result.vertices.count <= 3 {
                forbiddenForEnd.append(start)
                for (p0, p1) in connectedLinePairs {
                    if distance(start, p0) < reach {
                        forbiddenForEnd.append(p1)
                    } else if distance(start, p1) < reach {
                        forbiddenForEnd.append(p0)
                    }
                }
            }
            let end = anchors.isEmpty ? shape.end : snap(shape.end, forbidden: forbiddenForEnd)
            result.vertices[0] = start
            result.vertices[result.vertices.count - 1] = end
            if result.vertices.count >= 4 && distance(start, end) < reach &&
               hasArea(result.vertices, pageWidth: pageWidth) {
                result.vertices[result.vertices.count - 1] = start
            }
            result.start = result.vertices[0]
            result.end = result.vertices[result.vertices.count - 1]
            return result
        case .rectangle, .circle, .ellipse, .dynamicCurve, .dynamicElbow:
            return shape
        }
    }

    private static func openVertices(_ shape: InkShape) -> [CGPoint]? {
        switch shape.kind {
        case .line: return [shape.start, shape.end]
        case .polyline:
            guard shape.vertices.count >= 2, let first = shape.vertices.first,
                  let last = shape.vertices.last,
                  distance(first, last) > 0.001 else { return nil }
            return shape.vertices
        default: return nil
        }
    }

    public static func joining(_ old: InkShape, with new: InkShape,
                        pageWidth: CGFloat) -> InkShape? {
        guard let a = openVertices(old), let b = openVertices(new), pageWidth > 0 else { return nil }
        let reach = 15 / pageWidth
        // Two straight lines that already share one endpoint must never connect
        // at their other endpoints too.
        if a.count == 2 && b.count == 2 {
            let directBoth = distance(a[0], b[0]) < reach && distance(a[1], b[1]) < reach
            let crossBoth = distance(a[0], b[1]) < reach && distance(a[1], b[0]) < reach
            if directBoth || crossBoth { return nil }
        }
        let combined: [CGPoint]
        if distance(a[a.count - 1], b[0]) < reach {
            combined = a + Array(b.dropFirst())
        } else if distance(a[0], b[0]) < reach {
            combined = Array(a.reversed()) + Array(b.dropFirst())
        } else if distance(a[a.count - 1], b[b.count - 1]) < reach {
            combined = a + Array(b.reversed().dropFirst())
        } else if distance(a[0], b[b.count - 1]) < reach {
            combined = Array(a.reversed()) + Array(b.reversed().dropFirst())
        } else { return nil }
        // Preserve the join point at the start of a near-closed chain.
        // strongCorners can remove the short final segment and erase the
        // end-to-start snap before closure is evaluated.
        let rawClosing = combined.count >= 4 &&
            distance(combined[0], combined[combined.count - 1]) < reach
        var vertices = strongCorners(combined, pageWidth: pageWidth)
        if rawClosing, let first = vertices.first, let last = vertices.last,
           distance(first, last) >= reach { vertices.append(first) }
        let closing = vertices.count >= 4 &&
            distance(vertices[0], vertices[vertices.count - 1]) < reach
        if closing {
            // A loop needs real area; two overlapping opposite lines must
            // never become a filled but invisible degenerate "shape".
            var twiceArea: CGFloat = 0
            for i in 0..<(vertices.count - 1) {
                let a = vertices[i], b = vertices[i + 1]
                twiceArea += a.x * b.y - b.x * a.y
            }
            if abs(twiceArea) * InkGeometry.pageAspect * pageWidth * pageWidth > 300 {
                vertices[vertices.count - 1] = vertices[0]
            }
        }
        return InkShape(kind: .polyline, start: vertices[0],
                        end: vertices[vertices.count - 1], vertices: vertices,
                        cornerRounding: max(old.cornerRounding, new.cornerRounding))
    }
}
