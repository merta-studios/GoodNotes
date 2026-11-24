import Foundation

// Pure-Swift mirror of the V71 2x PencilKit width projection. PencilKit itself
// cannot run here; this checks that the smaller anchor and enlarged internal
// geometry keep every selectable width above the engine's visibility floor
// while preserving linear widths and a useful upper range.

struct Anchor {
    let pointSize: CGFloat
    let renderedWidth: CGFloat
}

func strokeScale(requestedWidth: CGFloat, anchor: Anchor) -> CGFloat {
    min(256, max(0.001, requestedWidth / anchor.renderedWidth))
}

func referenceWidth(forMillimeters mm: CGFloat) -> CGFloat {
    max(3, mm / 148 * 720)
}

func drawnReferenceWidth(mm: CGFloat, anchor: Anchor) -> CGFloat {
    let target = referenceWidth(forMillimeters: mm) * 2
    return anchor.renderedWidth * strokeScale(requestedWidth: target, anchor: anchor) / 2
}

// At the 5 pt anchor a pen/monoline probe paints about 2s-4 = 6 pt in the
// enlarged space. The 2x canvas therefore keeps the stroke transform >= 1
// down to the 3 pt (~0.62 mm) floor instead of clamping everything near 2 mm.
let anchor = Anchor(pointSize: 5, renderedWidth: 6)
for mm in [CGFloat(0.1), 0.5, 0.62, 1, 1.5, 2, 9.7, 37.5, 74.9] {
    let scale = strokeScale(requestedWidth: referenceWidth(forMillimeters: mm) * 2,
                            anchor: anchor)
    assert(scale >= 1 - 0.000001, "scale below one at \(mm) mm: \(scale)")
    assert(scale <= 256, "upper cap reached at \(mm) mm")
    let expected = referenceWidth(forMillimeters: mm)
    let drawn = drawnReferenceWidth(mm: mm, anchor: anchor)
    assert(abs(drawn - expected) < 0.000001, "drawn \(drawn) != \(expected) at \(mm) mm")
}

// Marker/pencil anchors paint roughly their point size; the same floor holds.
for anchor in [Anchor(pointSize: 5, renderedWidth: 5),
               Anchor(pointSize: 5, renderedWidth: 6)] {
    let target = referenceWidth(forMillimeters: 1) * 2
    assert(strokeScale(requestedWidth: target, anchor: anchor) >= 1)
}

print("OK: V71 2x anchor/transform widths stay visible, linear and uncapped down to ~0.62 mm")
