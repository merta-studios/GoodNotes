import UIKit

// All note geometry is in page fractions. The same helpers power rendering,
// selection, clipping and drag/drop; there is no duplicate pixel-only state.
enum StickyNoteGeometry {
    static func make(at point: CGPoint, color: String) -> InkStroke {
        let x = min(max(0, point.x), 1 - 0.29)
        let y = min(max(0, point.y), 1 - 0.20)
        var note = InkStroke(tool: .fineliner, samples: [])
        note.isNote = true
        note.appearance.color = color
        note.appearance.fillOpacity = 1
        note.setShape(InkShape(kind: .rectangle, start: CGPoint(x: x, y: y),
                              end: CGPoint(x: x + 0.29, y: y + 0.20)))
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
                end: CGPoint(x: shape.start.x + 0.055, y: shape.start.y + 0.039)))
        }
        return copy
    }
}
