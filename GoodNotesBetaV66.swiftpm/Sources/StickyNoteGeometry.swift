import UIKit

// All note geometry is in page fractions. The same helpers power rendering,
// selection, clipping and drag/drop; there is no duplicate pixel-only state.
enum StickyNoteGeometry {
    static func make(at point: CGPoint, color: String, size: CGSize) -> InkStroke {
        let w = max(0.015, size.width), h = max(0.015, size.height)
        let x = min(max(0, point.x - w / 2), max(0, 1 - w))
        let y = min(max(0, point.y - h / 2), max(0, 1 - h))
        var note = InkStroke(tool: .fineliner, samples: [])
        note.isNote = true
        note.appearance.color = color
        note.appearance.fillOpacity = 1
        note.setShape(InkShape(kind: .rectangle, start: CGPoint(x: x, y: y),
                              end: CGPoint(x: x + w, y: y + h)))
        return note
    }

    static func rect(_ note: InkStroke) -> CGRect {
        guard let shape = note.shape else { return .zero }
        return CGRect(x: min(shape.start.x, shape.end.x),
                      y: min(shape.start.y, shape.end.y),
                      width: abs(shape.end.x - shape.start.x),
                      height: abs(shape.end.y - shape.start.y))
    }

    static func contains(_ point: CGPoint, note: InkStroke) -> Bool {
        note.isNote && rect(note).contains(point)
    }

    static func foldSizeInPage(_ note: InkStroke) -> CGSize {
        let bounds = rect(note)
        let nominal = (note.noteCollapsed ? CGFloat(9) : CGFloat(13)) / 720
        let width = min(nominal, bounds.width / 3,
                        bounds.height * InkGeometry.pageAspect / 3)
        return CGSize(width: width, height: width / InkGeometry.pageAspect)
    }

    // Keep the paper body continuous and draw only this shaded flap over it;
    // the inverse lower-right cutout is not part of the note geometry.
    static func foldTriangle(in rect: CGRect, size: CGFloat) -> [CGPoint] {
        let fold = min(max(0, size), min(rect.width, rect.height) / 2)
        return [CGPoint(x: rect.maxX - fold, y: rect.maxY - fold),
                CGPoint(x: rect.maxX, y: rect.maxY - fold),
                CGPoint(x: rect.maxX - fold, y: rect.maxY)]
    }

    static func canAttach(_ stroke: InkStroke) -> Bool {
        !stroke.isNote && (stroke.tool == .pencil || stroke.tool == .drawShape ||
                            stroke.tool == .fineliner)
    }

    static func toggle(_ note: InkStroke) -> InkStroke {
        guard note.isNote, let shape = note.shape else { return note }
        var copy = note
        if note.noteCollapsed {
            if let open = note.noteOpenShape { copy.setShape(open) }
            copy.noteOpenShape = nil
            copy.noteCollapsed = false
        } else {
            copy.noteOpenShape = shape
            copy.noteCollapsed = true
            copy.setShape(InkShape(kind: .rectangle, start: shape.start,
                end: CGPoint(x: shape.start.x + 0.0275, y: shape.start.y + 0.0195)))
        }
        return copy
    }
}
