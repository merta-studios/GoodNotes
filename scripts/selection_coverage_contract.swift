import CoreGraphics
func inBox(_ p: CGPoint) -> Bool { p.x >= 0.15 && p.x <= 0.85 && p.y >= 0.39 && p.y <= 0.61 }
let black = (0...80).map { CGPoint(x: CGFloat($0) / 100, y: 0.50) }
let marker = (0...80).map { CGPoint(x: 0.50, y: CGFloat($0) / 100) }
let mostlyInside = SelectionCoverage.fraction(points: black, aspect: 210 / 148, contains: inBox)
let touching = SelectionCoverage.fraction(points: marker, aspect: 210 / 148, contains: {
    $0.x >= 0.15 && $0.x <= 0.85 && $0.y >= 0.49 && $0.y <= 0.51
})
assert(mostlyInside > 0.8)
assert(touching < 0.23)
assert(SelectionCoverage.fraction(points: [CGPoint(x: 0.5, y: 0.5)],
    aspect: 1, contains: inBox) == 1)
print("OK: enclosed black line selected, touching marker rejected")
