import CoreGraphics

// Centerline coverage, not a one-pixel boundary collision. Uses physical page
// aspect so horizontal and vertical strokes count equal physical lengths.
public enum SelectionCoverage {
    /// A ray-cast polygon with a vertical edge index. Lasso points are sampled
    /// every few screen points, so most edges occupy only one or two bands;
    /// point tests inspect the nearby contour instead of every lasso vertex.
    public struct Polygon {
        private static let bandHeight: CGFloat = 0.025
        private static let maximumBandsPerEdge = 32

        private struct Edge {
            let startX: CGFloat
            let startY: CGFloat
            let endX: CGFloat
            let endY: CGFloat
        }

        private let aspect: CGFloat
        private let minimumX: CGFloat
        private let maximumX: CGFloat
        private let minimumY: CGFloat
        private let maximumY: CGFloat
        private let edgesByBand: [Int: [Edge]]
        private let spanningEdges: [Edge]
        private let isValid: Bool

        public init(points: [CGPoint], aspect: CGFloat) {
            let resolvedAspect = max(0.0001, aspect)
            self.aspect = resolvedAspect
            isValid = points.count >= 3
            guard points.count >= 3, let first = points.first else {
                minimumX = 0
                maximumX = 0
                minimumY = 0
                maximumY = 0
                edgesByBand = [:]
                spanningEdges = []
                return
            }

            var minX = first.x, maxX = first.x
            var minY = first.y * resolvedAspect, maxY = first.y * resolvedAspect
            for point in points.dropFirst() {
                minX = min(minX, point.x)
                maxX = max(maxX, point.x)
                let physicalY = point.y * resolvedAspect
                minY = min(minY, physicalY)
                maxY = max(maxY, physicalY)
            }
            minimumX = minX
            maximumX = maxX
            minimumY = minY
            maximumY = maxY

            var bands: [Int: [Edge]] = [:]
            var longEdges: [Edge] = []
            bands.reserveCapacity(min(128, points.count))
            for index in points.indices {
                let start = points[index]
                let end = points[(index + 1) % points.count]
                let startY = start.y * resolvedAspect
                let endY = end.y * resolvedAspect
                let edge = Edge(startX: start.x, startY: startY,
                                endX: end.x, endY: endY)
                let low = Int(floor(min(startY, endY) / Self.bandHeight))
                let high = Int(floor(max(startY, endY) / Self.bandHeight))
                if high - low > Self.maximumBandsPerEdge {
                    longEdges.append(edge)
                } else {
                    for band in low...high { bands[band, default: []].append(edge) }
                }
            }
            edgesByBand = bands
            spanningEdges = longEdges
        }

        public func contains(_ point: CGPoint) -> Bool {
            guard isValid else { return false }
            let y = point.y * aspect
            guard point.x >= minimumX, point.x <= maximumX,
                  y >= minimumY, y <= maximumY else { return false }
            var inside = false
            let band = Int(floor(y / Self.bandHeight))
            if let edges = edgesByBand[band] {
                for edge in edges where (edge.startY > y) != (edge.endY > y) {
                    let crossing = edge.startX + (y - edge.startY) *
                        (edge.endX - edge.startX) / (edge.endY - edge.startY)
                    if point.x < crossing { inside.toggle() }
                }
            }
            for edge in spanningEdges where (edge.startY > y) != (edge.endY > y) {
                let crossing = edge.startX + (y - edge.startY) *
                    (edge.endX - edge.startX) / (edge.endY - edge.startY)
                if point.x < crossing { inside.toggle() }
            }
            return inside
        }

        /// Non-zero winding test on the same indexed edges so self-overlapping
        /// freehand lasso loops (>360° or double-circled) never cancel out
        /// their enclosed interior.
        public func containsNonZero(_ point: CGPoint) -> Bool {
            guard isValid else { return false }
            let y = point.y * aspect
            guard point.x >= minimumX, point.x <= maximumX,
                  y >= minimumY, y <= maximumY else { return false }
            var winding = 0
            let band = Int(floor(y / Self.bandHeight))
            if let edges = edgesByBand[band] {
                for edge in edges where (edge.startY > y) != (edge.endY > y) {
                    let crossing = edge.startX + (y - edge.startY) *
                        (edge.endX - edge.startX) / (edge.endY - edge.startY)
                    if point.x < crossing {
                        winding += edge.endY > edge.startY ? 1 : -1
                    }
                }
            }
            for edge in spanningEdges where (edge.startY > y) != (edge.endY > y) {
                let crossing = edge.startX + (y - edge.startY) *
                    (edge.endX - edge.startX) / (edge.endY - edge.startY)
                if point.x < crossing {
                    winding += edge.endY > edge.startY ? 1 : -1
                }
            }
            return winding != 0
        }

        /// Union of even-odd and non-zero winding: identical to `contains` on
        /// every simple or figure-8 polygon while preserving enclosed regions
        /// on overlapping freehand loops.
        public func containsRegion(_ point: CGPoint) -> Bool {
            contains(point) || containsNonZero(point)
        }
    }

    public static func fraction(points: [CGPoint], aspect: CGFloat,
                         contains: (CGPoint) -> Bool) -> CGFloat {
        if points.count == 1 { return contains(points[0]) ? 1 : 0 }
        var total: CGFloat = 0
        var inside: CGFloat = 0
        for (a, b) in zip(points, points.dropFirst()) {
            let length = hypot(b.x - a.x, (b.y - a.y) * aspect)
            guard length > 0 else { continue }
            total += length
            for part in 0..<8 {
                let t = (CGFloat(part) + 0.5) / 8
                let sample = CGPoint(x: a.x + (b.x - a.x) * t,
                                     y: a.y + (b.y - a.y) * t)
                if contains(sample) { inside += length / 8 }
            }
        }
        return total > 0 ? inside / total : 0
    }

    /// Tests the same eight segment midpoints as `fraction`, but avoids
    /// materializing a second `[CGPoint]` for every candidate InkStroke. The
    /// total is measured first so fully enclosed strokes can stop as soon as
    /// the existing 8% centerline threshold is reached.
    public static func meetsThreshold(sampleCount: Int, aspect: CGFloat, threshold: CGFloat,
                               pointAt: (Int) -> CGPoint,
                               contains: (CGPoint) -> Bool) -> Bool {
        guard sampleCount > 0 else { return false }
        if sampleCount == 1 { return contains(pointAt(0)) }
        guard threshold <= 1 else { return false }
        if threshold <= 0 { return true }

        var total: CGFloat = 0
        for index in 1..<sampleCount {
            let start = pointAt(index - 1)
            let end = pointAt(index)
            total += hypot(end.x - start.x, (end.y - start.y) * aspect)
        }
        guard total > 0 else { return contains(pointAt(0)) }
        var inside: CGFloat = 0
        for index in 1..<sampleCount {
            let start = pointAt(index - 1)
            let end = pointAt(index)
            let length = hypot(end.x - start.x, (end.y - start.y) * aspect)
            guard length > 0 else { continue }
            for part in 0..<8 {
                let t = (CGFloat(part) + 0.5) / 8
                let sample = CGPoint(x: start.x + (end.x - start.x) * t,
                                     y: start.y + (end.y - start.y) * t)
                if contains(sample) {
                    inside += length / 8
                    if inside / total >= threshold { return true }
                }
            }
        }
        return inside / total >= threshold
    }
}
