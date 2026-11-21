import CoreGraphics

// Minimal model stubs: execute the actual app's ShapeChains.swift on macOS.
enum InkGeometry { static let pageAspect: CGFloat = 210 / 148 }
enum InkShapeKind { case line, curve, rectangle, circle, ellipse, polyline }
struct InkShape: Equatable {
    var kind: InkShapeKind
    var start: CGPoint
    var end: CGPoint
    var vertices: [CGPoint] = []
}
func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
func line(_ start: CGPoint, _ end: CGPoint) -> InkShape {
    InkShape(kind: .line, start: start, end: end)
}
let a = p(0.1, 0.1), b = p(0.5, 0.1), c = p(0.3, 0.4)
let ab = line(a, b), bc = line(b, c), ca = line(c, a)
let open = ShapeChains.joining(ab, with: bc, pageWidth: 800)!
assert(open.kind == .polyline && open.vertices.count == 3)
let closed = ShapeChains.joining(open, with: ca, pageWidth: 800)!
assert(closed.vertices.count == 4 && closed.vertices.first == closed.vertices.last)
assert(ShapeChains.joining(closed, with: line(a, p(0.2, 0.7)), pageWidth: 800) == nil)
let reversed = ShapeChains.joining(line(b, a), with: bc, pageWidth: 800)!
assert(reversed.vertices.first == a && reversed.vertices.last == c)
let collinear = ShapeChains.joining(line(a, b), with: line(b, p(0.8, 0.1)), pageWidth: 800)!
assert(collinear.vertices.count == 2)
assert(ShapeChains.joining(ab, with: line(p(0.8, 0.8), p(0.9, 0.8)), pageWidth: 800) == nil)
print("OK: multi-segment closure, reversed ends, weak corners and non-neighbors")
