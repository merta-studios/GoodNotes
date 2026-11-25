import Foundation

// Pure-Swift mirror of the V77 width projection. Research correction: earlier
// versions assumed a stroke transform below 1 was clamped by PencilKit. Apple
// documents `PKDrawing.transformed(using: .init(scaleX: 0.5, ...))` as a normal
// way to scale a drawing down, so the app-side floor was the real clamp. The
// 3 pt anchor stays safely above the visibility threshold (size 1 is invisible,
// size 2 semi-transparent) while the transform handles tiny widths.

struct Anchor {
    let pointSize: CGFloat
    let renderedWidth: CGFloat
}

func strokeScale(requestedWidth: CGFloat, anchor: Anchor) -> CGFloat {
    min(256, max(0.001, requestedWidth / anchor.renderedWidth))
}

func referenceWidth(forMillimeters mm: CGFloat) -> CGFloat {
    max(0.05, mm / 148 * 720)
}

func drawnReferenceWidth(mm: CGFloat, anchor: Anchor) -> CGFloat {
    anchor.renderedWidth * strokeScale(
        requestedWidth: referenceWidth(forMillimeters: mm), anchor: anchor)
}

let anchors = [Anchor(pointSize: 3, renderedWidth: 2),
               Anchor(pointSize: 3, renderedWidth: 3),
               // Pencil uses a larger anchor for a legible grain; the mask
               // still carries the true pressure-shaped width.
               Anchor(pointSize: 6, renderedWidth: 6)]
for anchor in anchors {
    for mm in [CGFloat(0.1), 0.2, 0.3, 0.5, 1, 2, 9.7, 37.5, 74.9] {
        let scale = strokeScale(requestedWidth: referenceWidth(forMillimeters: mm),
                                anchor: anchor)
        assert(scale > 0 && scale <= 256, "invalid scale \(scale) at \(mm) mm")
        assert(anchor.pointSize >= 3, "anchor would be invisible")
        let expected = referenceWidth(forMillimeters: mm)
        let drawn = drawnReferenceWidth(mm: mm, anchor: anchor)
        assert(abs(drawn - expected) < 0.000001, "drawn \(drawn) != \(expected) at \(mm) mm")
    }
}

// The three render stages must agree: hover, live ink and committed ink all
// use the same 0.05 pt floor, so 0.1 and 0.2 mm differ everywhere.
assert(referenceWidth(forMillimeters: 0.1) < referenceWidth(forMillimeters: 0.2))

print("OK: V77 3 pt anchor + sub-one transforms reproduce 0.1 mm without an app-side clamp")
