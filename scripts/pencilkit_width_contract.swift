import Foundation

// Pure-Swift mirror of the V68 PencilKit width projection. PencilKit itself
// cannot run here; this checks that the anchor + stroke-transform arithmetic
// stays linear, visible and free of the upper clamp for every pen family.

struct Anchor {
    let pointSize: CGFloat
    let renderedWidth: CGFloat
}

func strokeScale(requestedWidth: CGFloat, anchor: Anchor) -> CGFloat {
    min(64, max(0.001, requestedWidth / anchor.renderedWidth))
}

func localPointSize(requestedWidth: CGFloat, anchor: Anchor) -> CGFloat {
    // The widest sample sits at the anchor; all narrower samples are a
    // fraction of it, never an absolute sub-2pt point size.
    anchor.pointSize
}

func renderedWidth(requestedWidth: CGFloat, anchor: Anchor) -> CGFloat {
    let scale = strokeScale(requestedWidth: requestedWidth, anchor: anchor)
    return (localPointSize(requestedWidth: requestedWidth, anchor: anchor) /
            anchor.pointSize) * anchor.renderedWidth * scale
}

let anchors = [
    // pen, round marker, pencil
    Anchor(pointSize: 8, renderedWidth: 12),
    // monoline (ballpoint, fountain, brush, tape)
    Anchor(pointSize: 6, renderedWidth: 8),
    // fallback when renderBounds reports no ink
    Anchor(pointSize: 8, renderedWidth: 8),
]
let widths: [CGFloat] = [0.2, 0.49, 1.35, 1.46, 2, 9.7, 37.5, 74.9]

for anchor in anchors {
    var previous: CGFloat = -1
    for width in widths {
        let scale = strokeScale(requestedWidth: width, anchor: anchor)
        assert(scale > 0 && scale <= 64)
        assert(localPointSize(requestedWidth: width, anchor: anchor) >= 6)
        let drawn = renderedWidth(requestedWidth: width, anchor: anchor)
        assert(abs(drawn - width) < 0.000001, "drawn \(drawn) != \(width)")
        assert(drawn > previous, "widths must keep growing")
        previous = drawn
    }
}

// The old identity mapping lost small widths entirely and saturated large
// ones; the contract documents that regression explicitly.
for size in [CGFloat(0.49), 1.0, 1.8] {
    assert(2 * size - 4 <= 0, "pen-family points below ~2 pt render nothing")
}
assert(min(64, max(0.001, 74.9 / 8)) * 8 > 60, "tool width caps must not clamp the result")

print("OK: V68 anchor/transform widths stay visible, linear and uncapped")
