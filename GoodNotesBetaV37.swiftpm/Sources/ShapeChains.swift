import CoreGraphics

// Connect independent Draw Shape line/polyline gestures at their real ends.
// Pixel thresholds are converted through pageWidth, not through zoomed ink.
enum ShapeChains {
    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, (a.y - b.y) * InkGeometry.pageAspect)
    }

    static func strongCorners(_ points: [CGPoint], pageWidth: CGFloat) -> [CGPoint] {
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

    private static func openVertices(_ shape: InkShape) -> [CGPoint]? {
        switch shape.kind {
        case .line: return [shape.start, shape.end]
        case .polyline:
            guard shape.vertices.count >= 2, let first = shape.vertices.first,
                  let last = shape.vertices.last,
                  distance(first, last) > 0.02 else { return nil }
            return shape.vertices
        default: return nil
        }
    }

    static func joining(_ old: InkShape, with new: InkShape,
                        pageWidth: CGFloat) -> InkShape? {
        guard let a = openVertices(old), let b = openVertices(new), pageWidth > 0 else { return nil }
        let reach = 25 / pageWidth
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
        var vertices = strongCorners(combined, pageWidth: pageWidth)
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
                        end: vertices[vertices.count - 1], vertices: vertices)
    }
}
