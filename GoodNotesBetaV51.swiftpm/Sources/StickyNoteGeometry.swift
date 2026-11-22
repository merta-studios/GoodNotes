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
        guard note.isNote else { return false }
        let bounds = rect(note)
        guard bounds.contains(point) else { return false }
        guard !note.noteCollapsed else { return true }
        let fold = foldSizeInPage(note)
        guard fold.width > 0, fold.height > 0 else { return true }
        let x = (point.x - (bounds.maxX - fold.width)) / fold.width
        let y = (point.y - (bounds.maxY - fold.height)) / fold.height
        // The lower-right triangle is visually absent on an open note. Keep
        // the diagonal boundary with the dark flap, but do not hit-test the
        // removed side as paper or let new ink become an invisible note child.
        return x + y <= 1
    }

    static func foldSizeInPage(_ note: InkStroke) -> CGSize {
        let bounds = rect(note)
        let nominal = (note.noteCollapsed ? CGFloat(9) : CGFloat(13)) / 720
        let width = min(nominal, bounds.width / 3,
                        bounds.height * InkGeometry.pageAspect / 3)
        return CGSize(width: width, height: width / InkGeometry.pageAspect)
    }

    static func clamp(_ point: CGPoint, to note: InkStroke) -> CGPoint {
        let bounds = rect(note)
        return CGPoint(x: min(bounds.maxX, max(bounds.minX, point.x)),
                       y: min(bounds.maxY, max(bounds.minY, point.y)))
    }

    static func constrained(_ source: InkShape, to note: InkStroke) -> InkShape {
        let bounds = rect(note)
        var shape = source
        switch shape.kind {
        case .line:
            shape.start = clamp(shape.start, to: note)
            shape.end = clamp(shape.end, to: note)
        case .curve:
            shape.start = clamp(shape.start, to: note)
            shape.middle = clamp(shape.middle, to: note)
            shape.end = clamp(shape.end, to: note)
        case .rectangle:
            if shape.corners.count == 4 {
                shape.corners = shape.corners.map { clamp($0, to: note) }
                shape.start = shape.corners[0]
                shape.end = shape.corners[2]
            } else {
                shape.start = clamp(shape.start, to: note)
                shape.end = clamp(shape.end, to: note)
            }
        case .polyline:
            shape.vertices = shape.vertices.map { clamp($0, to: note) }
            shape.start = shape.vertices.first ?? clamp(shape.start, to: note)
            shape.end = shape.vertices.last ?? clamp(shape.end, to: note)
        case .circle:
            let center = clamp(shape.start, to: note)
            let radius = hypot(shape.end.x - shape.start.x,
                               (shape.end.y - shape.start.y) * InkGeometry.pageAspect)
            let horizontalLimit = min(center.x - bounds.minX, bounds.maxX - center.x)
            let verticalLimit = min(center.y - bounds.minY, bounds.maxY - center.y) * InkGeometry.pageAspect
            let boundedRadius = max(0, min(radius, min(horizontalLimit, verticalLimit)))
            shape.start = center
            shape.end = CGPoint(x: center.x + boundedRadius, y: center.y)
        case .ellipse:
            let center = clamp(shape.start, to: note)
            let horizontalLimit = min(center.x - bounds.minX, bounds.maxX - center.x)
            let verticalLimit = min(center.y - bounds.minY, bounds.maxY - center.y)
            let radiusX = min(abs(shape.end.x - shape.start.x), horizontalLimit)
            let radiusY = min(abs(shape.end.y - shape.start.y), verticalLimit)
            shape.start = center
            shape.end = CGPoint(x: center.x + max(0, radiusX),
                                y: center.y + max(0, radiusY))
        }
        return shape
    }

    // Green-sketch orientation: top-left, top-right, bottom-left. The pale
    // complementary corner can be cut away without changing this dark flap.
    static func foldTriangle(in rect: CGRect, size: CGFloat) -> [CGPoint] {
        let fold = min(max(0, size), min(rect.width, rect.height) / 2)
        return [CGPoint(x: rect.maxX - fold, y: rect.maxY - fold),
                CGPoint(x: rect.maxX, y: rect.maxY - fold),
                CGPoint(x: rect.maxX - fold, y: rect.maxY)]
    }

    static func foldCutoutTriangle(in rect: CGRect, size: CGFloat) -> [CGPoint] {
        let fold = min(max(0, size), min(rect.width, rect.height) / 2)
        return [CGPoint(x: rect.maxX, y: rect.maxY - fold),
                CGPoint(x: rect.maxX, y: rect.maxY),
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
