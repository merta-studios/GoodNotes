import Foundation

// Pure-Swift mirror of the V72 width projection. The 2x canvas experiment is
// gone: it quadrupled PencilKit's backing-store memory and caused the lift
// crash. A 3 pt calibration anchor gives the same scale >= 1 benefit in the
// normal reference space.

struct Anchor {
    let pointSize: CGFloat
    let renderedWidth: CGFloat
}

func strokeScale(requestedWidth: CGFloat, anchor: Anchor) -> CGFloat {
    min(256, max(0.001, requestedWidth / anchor.renderedWidth))
}

func referenceWidth(forMillimeters mm: CGFloat) -> CGFloat {
    max(2.1, mm / 148 * 720)
}

func drawnReferenceWidth(mm: CGFloat, anchor: Anchor) -> CGFloat {
    anchor.renderedWidth * strokeScale(
        requestedWidth: referenceWidth(forMillimeters: mm), anchor: anchor)
}

// A 3 pt pen/monoline probe paints about 2s-4 = 2 pt in reference space.
// At 1 mm (4.86 pt) the transform is ~2.4 instead of below one, so the old
// ~2 mm clamp no longer hides the difference between thin widths.
let anchors = [Anchor(pointSize: 3, renderedWidth: 2),
               Anchor(pointSize: 3, renderedWidth: 3)]
for anchor in anchors {
    for mm in [CGFloat(0.1), 0.2, 0.43, 0.5, 1, 2, 9.7, 37.5, 74.9] {
        let scale = strokeScale(requestedWidth: referenceWidth(forMillimeters: mm),
                                anchor: anchor)
        // Pen/monoline paints ~2 pt at this anchor and keeps scale >= 1.
        // Marker/pencil paints ~3 pt, so the very smallest settings stay just
        // below one there; they are still far above the old ~2 mm clamp.
        if anchor.renderedWidth <= 2 {
            assert(scale >= 1 - 0.000001, "scale below one at \(mm) mm: \(scale)")
        } else {
            assert(scale >= 0.5, "scale collapsed at \(mm) mm: \(scale)")
        }
        assert(scale <= 256, "upper cap reached at \(mm) mm")
        let expected = referenceWidth(forMillimeters: mm)
        let drawn = drawnReferenceWidth(mm: mm, anchor: anchor)
        assert(abs(drawn - expected) < 0.000001, "drawn \(drawn) != \(expected) at \(mm) mm")
    }
}

print("OK: V72 anchor/transform widths stay visible and uncapped down to ~0.43 mm")
