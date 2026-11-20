import UIKit

// Noninteractive and above both toolbars: all gestures stay in NotebookView.
final class SelectionOverlay: UIView {
    var paper: CGRect = .zero { didSet { setNeedsDisplay() } }
    var lasso: [CGPoint] = [] { didSet { setNeedsDisplay() } }
    var selectedPath: [CGPoint] = [] { didSet { setNeedsDisplay() } }
    var selectionBounds: CGRect? { didSet { setNeedsDisplay() } }
    var shapeHandles: [CGPoint] = [] { didSet { setNeedsDisplay() } }
    var resizeMode = false { didSet { setNeedsDisplay() } }
    var manipulating = false { didSet { setNeedsDisplay() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func screen(_ p: CGPoint) -> CGPoint {
        CGPoint(x: paper.minX + p.x * paper.width, y: paper.minY + p.y * paper.height)
    }
    func screen(_ r: CGRect) -> CGRect {
        CGRect(x: paper.minX + r.minX * paper.width,
               y: paper.minY + r.minY * paper.height,
               width: r.width * paper.width, height: r.height * paper.height)
    }

    func resizeHandles() -> [CGPoint] {
        guard resizeMode, let rect = selectionBounds else { return [] }
        let r = screen(rect.insetBy(dx: -12 / max(1, paper.width),
                                    dy: -12 / max(1, paper.height)))
        var points = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
                      CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
        if r.width > 86 {
            points += [CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.midX, y: r.maxY)]
        }
        if r.height > 86 {
            points += [CGPoint(x: r.minX, y: r.midY), CGPoint(x: r.maxX, y: r.midY)]
        }
        return points
    }

    func rotationHandle() -> CGPoint? {
        guard resizeMode, let rect = selectionBounds else { return nil }
        let r = screen(rect.insetBy(dx: -12 / max(1, paper.width),
                                    dy: -12 / max(1, paper.height)))
        return CGPoint(x: r.midX, y: r.minY - 38)
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let green = UIColor(red: 0.10, green: 0.31, blue: 0.19, alpha: 1)
        let route = lasso.isEmpty ? selectedPath : lasso
        if route.count >= 2 {
            ctx.setStrokeColor(green.cgColor)
            ctx.setLineWidth(2.2)
            ctx.setLineDash(phase: 0, lengths: [7, 5])
            ctx.move(to: screen(route[0]))
            for point in route.dropFirst() { ctx.addLine(to: screen(point)) }
            ctx.addLine(to: screen(route[0]))
            ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
        }
        guard !manipulating else { return }
        if resizeMode, let r = selectionBounds.map(screen) {
            let box = r.insetBy(dx: -12, dy: -12)
            ctx.setStrokeColor(green.cgColor)
            ctx.setLineDash(phase: 0, lengths: [7, 5])
            ctx.stroke(box)
            ctx.setLineDash(phase: 0, lengths: [])
            if let rotate = rotationHandle() {
                ctx.setStrokeColor(UIColor.systemBlue.cgColor)
                ctx.move(to: CGPoint(x: box.midX, y: box.minY))
                ctx.addLine(to: rotate)
                ctx.strokePath()
                UIColor.systemBlue.setFill()
                UIBezierPath(ovalIn: CGRect(x: rotate.x - 9, y: rotate.y - 9,
                                            width: 18, height: 18)).fill()
            }
        }
        let handles = resizeMode ? resizeHandles() : shapeHandles.map(screen)
        for p in handles {
            UIColor.systemBlue.setFill()
            UIBezierPath(ovalIn: CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14)).fill()
            UIColor.white.setStroke()
            let border = UIBezierPath(ovalIn: CGRect(x: p.x - 7, y: p.y - 7,
                                                    width: 14, height: 14))
            border.lineWidth = 1.5
            border.stroke()
        }
    }
}
