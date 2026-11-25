import UIKit

// All note geometry is in page fractions. The same helpers power rendering,
// selection, clipping and drag/drop; there is no duplicate pixel-only state.
enum StickyNoteGeometry {
    /// Fixed folded-icon footprint in normalized page coordinates (portrait
    /// document proportions anchored strictly at the unfolded note's top-left).
    static let collapsedPageSize = CGSize(width: 0.032,
                                          height: 0.038 / InkGeometry.pageAspect)

    static func make(at point: CGPoint, color: String, size: CGSize) -> InkStroke {
        let w = max(0.025, min(0.92, size.width))
        let h = max(0.025 / InkGeometry.pageAspect, min(0.92, size.height))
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

    /// Fixed page-space corner fold size (never scales when the note is resized).
    /// V85: 70% of V84's 14pt unfolded fold (9.8pt at 720pt reference width).
    static func foldSizeInPage(_ note: InkStroke) -> CGSize {
        let bounds = rect(note)
        let nominal = (note.noteCollapsed ? CGFloat(7.5) : CGFloat(9.8)) / 720
        let width = min(nominal, bounds.width / 3,
                        bounds.height * InkGeometry.pageAspect / 3)
        return CGSize(width: width, height: width / InkGeometry.pageAspect)
    }

    /// Fixed-page-size corner radius (small enough to look crisp at max zoom).
    static func cornerRadius(in rect: CGRect, collapsed: Bool, frameWidth: CGFloat) -> CGFloat {
        let base: CGFloat = (collapsed ? 2.4 : 4.2) * frameWidth / 720
        return min(base, rect.width / 5, rect.height / 5)
    }

    /// Fixed-page-size diagonal bottom-right fold size in render coordinates.
    static func foldSize(in rect: CGRect, collapsed: Bool, frameWidth: CGFloat) -> CGFloat {
        let base: CGFloat = (collapsed ? 7.5 : 9.8) * frameWidth / 720
        return min(base, rect.width / 3, rect.height / 3)
    }

    /// Unfolded sticky-note silhouette: small fixed rounded corners on top-left,
    /// top-right, and bottom-left, with a clean 45° diagonal cut on bottom-right.
    static func unfoldedPath(in rect: CGRect, frameWidth: CGFloat) -> UIBezierPath {
        let r = cornerRadius(in: rect, collapsed: false, frameWidth: frameWidth)
        let fold = foldSize(in: rect, collapsed: false, frameWidth: frameWidth)
        let path = UIBezierPath()
        path.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + r),
                          controlPoint: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - fold))
        path.addLine(to: CGPoint(x: rect.maxX - fold, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - r),
                          controlPoint: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        path.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY),
                          controlPoint: CGPoint(x: rect.minX, y: rect.minY))
        path.close()
        return path
    }

    /// Inward-folded bottom-right darker triangle matching the 45° diagonal cut.
    static func foldTriangle(in rect: CGRect, size: CGFloat) -> [CGPoint] {
        let fold = min(max(0, size), min(rect.width, rect.height) / 2)
        return [CGPoint(x: rect.maxX - fold, y: rect.maxY - fold),
                CGPoint(x: rect.maxX, y: rect.maxY - fold),
                CGPoint(x: rect.maxX - fold, y: rect.maxY)]
    }

    /// Any non-note ink stroke (pen, highlighter, pencil, shape, tape) can attach.
    static func canAttach(_ stroke: InkStroke) -> Bool {
        !stroke.isNote
    }

    static func toggle(_ note: InkStroke) -> InkStroke {
        guard note.isNote, note.shape != nil else { return note }
        var copy = note
        let currentRect = rect(note)
        let topLeft = currentRect.origin
        if note.noteCollapsed {
            if let open = note.noteOpenShape {
                let openRect = CGRect(x: min(open.start.x, open.end.x),
                                      y: min(open.start.y, open.end.y),
                                      width: abs(open.end.x - open.start.x),
                                      height: abs(open.end.y - open.start.y))
                // Re-anchor unfolded note strictly at the folded icon's top-left
                // (in case the folded note was moved while collapsed).
                copy.setShape(InkShape(kind: .rectangle,
                    start: topLeft,
                    end: CGPoint(x: topLeft.x + openRect.width,
                                 y: topLeft.y + openRect.height)))
            }
            copy.noteOpenShape = nil
            copy.noteCollapsed = false
        } else {
            copy.noteOpenShape = InkShape(kind: .rectangle,
                start: topLeft,
                end: CGPoint(x: currentRect.maxX, y: currentRect.maxY))
            copy.noteCollapsed = true
            copy.setShape(InkShape(kind: .rectangle,
                start: topLeft,
                end: CGPoint(x: topLeft.x + collapsedPageSize.width,
                             y: topLeft.y + collapsedPageSize.height)))
        }
        return copy
    }
}
