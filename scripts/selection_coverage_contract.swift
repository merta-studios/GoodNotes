import CoreGraphics
import Foundation

func inBox(_ p: CGPoint) -> Bool {
    p.x >= 0.15 && p.x <= 0.85 && p.y >= 0.39 && p.y <= 0.61
}

func rayCast(_ point: CGPoint, polygon: [CGPoint]) -> Bool {
    guard polygon.count >= 3 else { return false }
    var inside = false
    for index in polygon.indices {
        let a = polygon[index]
        let b = polygon[(index + 1) % polygon.count]
        if (a.y > point.y) != (b.y > point.y) {
            let crossing = a.x + (point.y - a.y) * (b.x - a.x) / (b.y - a.y)
            if point.x < crossing { inside.toggle() }
        }
    }
    return inside
}

let black = (0...80).map { CGPoint(x: CGFloat($0) / 100, y: 0.50) }
let marker = (0...80).map { CGPoint(x: 0.50, y: CGFloat($0) / 100) }
let aspect = CGFloat(210) / 148
let mostlyInside = SelectionCoverage.fraction(points: black, aspect: aspect, contains: inBox)
let touching = SelectionCoverage.fraction(points: marker, aspect: aspect, contains: {
    $0.x >= 0.15 && $0.x <= 0.85 && $0.y >= 0.49 && $0.y <= 0.51
})
assert(mostlyInside > 0.8)
assert(touching < 0.23)
assert(SelectionCoverage.fraction(points: [CGPoint(x: 0.5, y: 0.5)],
    aspect: 1, contains: inBox) == 1)

let contours: [[CGPoint]] = [
    [CGPoint(x: 0.1, y: 0.1), CGPoint(x: 0.9, y: 0.1),
     CGPoint(x: 0.9, y: 0.9), CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0.1, y: 0.9)],
    [CGPoint(x: 0.1, y: 0.1), CGPoint(x: 0.9, y: 0.9),
     CGPoint(x: 0.1, y: 0.9), CGPoint(x: 0.9, y: 0.1)],
    [CGPoint(x: 0.2, y: -0.2), CGPoint(x: 0.8, y: -0.2),
     CGPoint(x: 0.8, y: 1.2), CGPoint(x: 0.2, y: 1.2)]
]
for contour in contours {
    let prepared = SelectionCoverage.Polygon(points: contour, aspect: aspect)
    for row in 0...40 {
        for column in 0...40 {
            let point = CGPoint(x: CGFloat(column) / 40 + 0.00037,
                                y: CGFloat(row) / 40 + 0.00019)
            assert(prepared.contains(point) == rayCast(point, polygon: contour))
        }
    }
}

let paths = [black, marker,
    (0...120).map { index in
        CGPoint(x: CGFloat(index) / 140,
                y: 0.25 + 0.2 * sin(CGFloat(index) * 0.09))
    }
]
for points in paths {
    let expected = SelectionCoverage.fraction(points: points, aspect: aspect,
                                               contains: inBox) >= 0.08
    let actual = SelectionCoverage.meetsThreshold(sampleCount: points.count,
        aspect: aspect, threshold: 0.08, pointAt: { points[$0] }, contains: inBox)
    assert(actual == expected)
}

print("OK: lasso coverage threshold and indexed polygon match the original ray-cast cases")
