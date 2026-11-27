import UIKit

// Pass-through overlay: all selection geometry is in normalized paper coordinates.
// It is clipped to the paper and lives below the toolbars and their popovers.
final class SelectionOverlay: UIView {
    var paper: CGRect = .zero { didSet { setNeedsDisplay() } }
    var clipRect: CGRect = .zero { didSet { setNeedsDisplay() } }
    var lasso: [CGPoint] = [] { didSet { setNeedsDisplay() } }
    var selectedPath: [CGPoint] = [] { didSet { setNeedsDisplay() } }
    var closeWhileDrawing = false { didSet { setNeedsDisplay() } }
    var shapeHandles: [CGPoint] = [] { didSet { setNeedsDisplay() } }
    var shapeFrameCorners: [CGPoint] = [] { didSet { setNeedsDisplay() } }
    var directShape = false { didSet { setNeedsDisplay() } }
    var resizeMode = false { didSet { setNeedsDisplay() } }
    /// V89: `.textEdit` mode — clean Lasso border around text box, NO handles, NO rotation.
    var textEditMode = false { didSet { setNeedsDisplay() } }
    /// V89: `.textBoxEdit` mode — clean Lasso border + ONLY left/right width handles + top rotation handle.
    var textBoxEditMode = false { didSet { setNeedsDisplay() } }
    var allowsRotation = true { didSet { setNeedsDisplay() } }
    var transferHighlight: CGRect? { didSet { setNeedsDisplay() } }
    var manipulating = false { didSet { setNeedsDisplay() } }
    var activeHandle: Int? { didSet { setNeedsDisplay() } }
    /// V97 (#15): Dynamic Curve & Dynamic Elbow Edit-Points visuals.
    var dynamicCurveMode = false { didSet { setNeedsDisplay() } }
    var dynamicElbowMode = false { didSet { setNeedsDisplay() } }
    var dynamicPlusHandles: [CGPoint] = [] { didSet { setNeedsDisplay() } }
    /// Maps elbow handle index -> segment orientation angle (`0` horizontal, `.pi/2` vertical)
    /// so intermediate elbow grips draw identically to Lasso Resize edge-midpoint pills.
    var dynamicElbowPillAngles: [Int: CGFloat] = [:] { didSet { setNeedsDisplay() } }
    /// Enlarged point index while the "Möchtest du diesen Punkt entfernen?" prompt is open.
    var tappedDynamicPointIndex: Int? {
        didSet { if oldValue != tappedDynamicPointIndex { setNeedsDisplay() } }
    }
    /// V97 (#16): Immediate (non-animated) hover enlargement for Resize & Edit Points handles.
    var hoveredHandleIndex: Int? {
        didSet { if oldValue != hoveredHandleIndex { setNeedsDisplay() } }
    }
    var hoveredPlusIndex: Int? {
        didSet { if oldValue != hoveredPlusIndex { setNeedsDisplay() } }
    }
    var hoveredRotationHandle = false {
        didSet { if oldValue != hoveredRotationHandle { setNeedsDisplay() } }
    }
    /// V99 (#4): Red filled semi-transparent circle on the endpoint currently being
    /// configured while the Arrowhead selector bar is open.
    var highlightedArrowEndpoint: CGPoint? {
        didSet { if oldValue != highlightedArrowEndpoint { setNeedsDisplay() } }
    }
    /// V99 (#10): Custom table Resize mode visuals — cell-edge pill grips only, no standard box.
    var tableMode = false { didSet { setNeedsDisplay() } }
    var tableGrips: [TableGrip] = [] { didSet { setNeedsDisplay() } }
    var hoveredTableGripIndex: Int? {
        didSet { if oldValue != hoveredTableGripIndex { setNeedsDisplay() } }
    }
    var activeTableGripIndex: Int? {
        didSet { if oldValue != activeTableGripIndex { setNeedsDisplay() } }
    }
    /// Subtle dashed outer-border guide drawn while a table is selected and outer border is hidden.
    var tableHiddenOuterRect: CGRect? { didSet { setNeedsDisplay() } }
    var inkColor: UIColor = UIColor(red: 0.10, green: 0.31, blue: 0.19, alpha: 1) {
        didSet { setNeedsDisplay() }
    }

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

    // The four corners remain ordered even after rotation; side grips follow
    // the actual edges, rather than the axis-aligned bounds of the ink.
    func resizeHandles() -> [CGPoint] {
        guard (resizeMode || textBoxEditMode), !textEditMode, selectedPath.count == 4 else { return [] }
        let c = selectedPath.map(screen)
        func middle(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
            CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        }
        return c + [middle(c[0], c[1]), middle(c[2], c[3]),
                    middle(c[3], c[0]), middle(c[1], c[2])]
    }

    private func resizeHandleAngle(_ index: Int) -> CGFloat {
        guard (4...7).contains(index), selectedPath.count == 4 else { return 0 }
        let c = selectedPath.map(screen)
        let edge: (CGPoint, CGPoint)
        switch index {
        case 4: edge = (c[0], c[1]) // top edge
        case 5: edge = (c[2], c[3]) // bottom edge
        case 6: edge = (c[3], c[0]) // left edge
        default: edge = (c[1], c[2]) // right edge
        }
        return atan2(edge.1.y - edge.0.y, edge.1.x - edge.0.x)
    }

    func visibleResizeHandleIndices() -> [Int] {
        if textEditMode { return [] }
        let p = resizeHandles()
        guard p.count == 8 else { return [] }
        // V89: In `.textBoxEdit`, show ONLY left & right edge width handles (indices 6 & 7).
        if textBoxEditMode { return [6, 7] }
        var indices = [0, 1, 2, 3]
        if hypot(p[1].x - p[0].x, p[1].y - p[0].y) > 86 { indices += [4, 5] }
        if hypot(p[3].x - p[0].x, p[3].y - p[0].y) > 86 { indices += [6, 7] }
        return indices
    }

    func rotationHandle() -> CGPoint? {
        guard !textEditMode, (resizeMode || textBoxEditMode), allowsRotation, selectedPath.count == 4 else {
            return nil
        }
        let corners = selectedPath.map(screen)
        let mid = CGPoint(x: (corners[0].x + corners[1].x) / 2,
                          y: (corners[0].y + corners[1].y) / 2)
        let dx = corners[1].x - corners[0].x, dy = corners[1].y - corners[0].y
        let length = max(1, hypot(dx, dy))
        return CGPoint(x: mid.x + dy * 38 / length, y: mid.y - dx * 38 / length)
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), !paper.isEmpty else { return }
        ctx.saveGState()
        ctx.clip(to: clipRect)
        if let note = transferHighlight {
            let target = screen(note)
            ctx.setStrokeColor(UIColor.systemBlue.withAlphaComponent(0.55).cgColor)
            ctx.setLineWidth(6)
            ctx.setLineJoin(.round)
            ctx.addPath(StickyNoteGeometry.unfoldedPath(in: target, frameWidth: paper.width).cgPath)
            ctx.strokePath()
        }
        if tableMode {
            if let outer = tableHiddenOuterRect {
                let outerScreen = screen(outer)
                ctx.setStrokeColor(inkColor.withAlphaComponent(0.32).cgColor)
                ctx.setLineWidth(1.2)
                ctx.setLineDash(phase: 0, lengths: [5, 4])
                ctx.stroke(outerScreen)
                ctx.setLineDash(phase: 0, lengths: [])
            }
            for (idx, grip) in tableGrips.enumerated() where !manipulating || activeTableGripIndex == idx {
                let p = screen(grip.normPoint)
                let enlarged = (hoveredTableGripIndex == idx) || (activeTableGripIndex == idx)
                drawHandle(at: p,
                           middle: true,
                           angle: grip.isVertical ? (.pi * 0.5) : 0,
                           enlarged: enlarged,
                           in: ctx)
            }
            ctx.restoreGState()
            return
        }
        let route = lasso.isEmpty ? selectedPath : lasso
        let showsSolidBox = (resizeMode || textBoxEditMode || textEditMode) && selectedPath.count == 4
        if !showsSolidBox && !directShape && route.count >= 2 {
            ctx.setStrokeColor(inkColor.cgColor)
            ctx.setLineWidth(2.2)
            ctx.setLineDash(phase: 0, lengths: [7, 5])
            ctx.move(to: screen(route[0]))
            for p in route.dropFirst() { ctx.addLine(to: screen(p)) }
            if lasso.isEmpty || closeWhileDrawing { ctx.addLine(to: screen(route[0])) }
            ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
        }
        // V84: Circles and ovals in Edit Points mode show ONLY handles without
        // dashed frame lines (shapeFrameCorners stays empty for circles/ovals).
        if directShape && !showsSolidBox && shapeFrameCorners.count == 4 {
            let corners = shapeFrameCorners.map(screen)
            ctx.setStrokeColor(inkColor.withAlphaComponent(0.45).cgColor)
            ctx.setLineWidth(1.4)
            ctx.setLineDash(phase: 0, lengths: [5, 4])
            ctx.move(to: corners[0])
            for p in corners.dropFirst() { ctx.addLine(to: p) }
            ctx.closePath(); ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
        }
        if showsSolidBox {
            let corners = selectedPath.map(screen)
            ctx.setStrokeColor(inkColor.withAlphaComponent(textEditMode ? 0.72 : 0.55).cgColor)
            ctx.setLineWidth(1.6)
            ctx.move(to: corners[0])
            for p in corners.dropFirst() { ctx.addLine(to: p) }
            ctx.closePath(); ctx.strokePath()
            if !textEditMode && (!manipulating || activeHandle == -1), let rotate = rotationHandle() {
                let top = CGPoint(x: (corners[0].x + corners[1].x) / 2,
                                  y: (corners[0].y + corners[1].y) / 2)
                ctx.move(to: top); ctx.addLine(to: rotate); ctx.strokePath()
            }
        }
        // V97 (#15): Smaller, paler '+' insertion handles on Dynamic Curves between adjacent points.
        if dynamicCurveMode && !resizeMode && !manipulating && !dynamicPlusHandles.isEmpty {
            for (idx, normPt) in dynamicPlusHandles.enumerated() {
                let p = screen(normPt)
                let hovered = (hoveredPlusIndex == idx)
                drawPlusHandle(at: p, enlarged: hovered, in: ctx)
            }
        }
        let handles = (resizeMode || textBoxEditMode) ? resizeHandles() : shapeHandles.map(screen)
        let visibleIndices = (resizeMode || textBoxEditMode || textEditMode)
            ? visibleResizeHandleIndices() : Array(handles.indices)
        for index in visibleIndices where !manipulating || index == activeHandle {
            let resizeMiddle = (resizeMode || textBoxEditMode) && index >= 4
            let elbowAngle = (!resizeMode && !textBoxEditMode && dynamicElbowMode)
                ? dynamicElbowPillAngles[index] : nil
            let middle = resizeMiddle || elbowAngle != nil
            let angle = resizeMiddle ? resizeHandleAngle(index) : (elbowAngle ?? 0)
            let hovered = (hoveredHandleIndex == index)
            let tapped = (tappedDynamicPointIndex == index)
            let slightlyLargerBase = (!resizeMode && !textBoxEditMode && (dynamicCurveMode || dynamicElbowMode))
            drawHandle(at: handles[index], middle: middle, angle: angle,
                       slightlyLargerBase: slightlyLargerBase,
                       enlarged: hovered || tapped,
                       in: ctx)
        }
        if !textEditMode && (resizeMode || textBoxEditMode),
           let rotate = rotationHandle(), !manipulating || activeHandle == -1 {
            let radius: CGFloat = hoveredRotationHandle ? 14.5 : 12
            let circle = CGRect(x: rotate.x - radius, y: rotate.y - radius,
                                width: radius * 2, height: radius * 2)
            ctx.setFillColor(inkColor.cgColor)
            ctx.fillEllipse(in: circle)
            ctx.setStrokeColor(UIColor.white.cgColor)
            ctx.setLineWidth(1.7)
            ctx.strokeEllipse(in: circle)
            UIImage(systemName: "arrow.triangle.2.circlepath", withConfiguration:
                UIImage.SymbolConfiguration(pointSize: hoveredRotationHandle ? 16 : 14, weight: .semibold))?
                .withTintColor(.white, renderingMode: .alwaysOriginal)
                .draw(in: circle.insetBy(dx: 5, dy: 5))
        }
        if let normEndpoint = highlightedArrowEndpoint {
            let ep = screen(normEndpoint)
            let r: CGFloat = 15
            let circle = CGRect(x: ep.x - r, y: ep.y - r, width: r * 2, height: r * 2)
            ctx.saveGState()
            ctx.setFillColor(UIColor.systemRed.withAlphaComponent(0.45).cgColor)
            ctx.fillEllipse(in: circle)
            ctx.setStrokeColor(UIColor.systemRed.withAlphaComponent(0.85).cgColor)
            ctx.setLineWidth(1.5)
            ctx.strokeEllipse(in: circle)
            ctx.restoreGState()
        }
        ctx.restoreGState()
    }

    private func drawPlusHandle(at p: CGPoint, enlarged: Bool, in ctx: CGContext) {
        let r: CGFloat = enlarged ? 8.2 : 6.6
        let rect = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
        ctx.saveGState()
        ctx.setFillColor(inkColor.withAlphaComponent(0.55).cgColor)
        ctx.fillEllipse(in: rect)
        ctx.setStrokeColor(UIColor.white.withAlphaComponent(0.90).cgColor)
        ctx.setLineWidth(1.4)
        ctx.strokeEllipse(in: rect)
        // Crisp '+' glyph centered inside
        let arm: CGFloat = enlarged ? 3.8 : 3.0
        ctx.setStrokeColor(UIColor.white.cgColor)
        ctx.setLineWidth(1.6)
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: p.x - arm, y: p.y))
        ctx.addLine(to: CGPoint(x: p.x + arm, y: p.y))
        ctx.move(to: CGPoint(x: p.x, y: p.y - arm))
        ctx.addLine(to: CGPoint(x: p.x, y: p.y + arm))
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawHandle(at p: CGPoint, middle: Bool, angle: CGFloat,
                            slightlyLargerBase: Bool = false,
                            enlarged: Bool = false,
                            in ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: p.x, y: p.y)
        if middle { ctx.rotate(by: angle) }
        ctx.setFillColor(inkColor.cgColor)
        let box: CGRect
        let cornerRadius: CGFloat
        if middle {
            let halfW: CGFloat = enlarged ? 15.0 : 12.0
            let halfH: CGFloat = enlarged ? 7.5 : 6.0
            box = CGRect(x: -halfW, y: -halfH, width: halfW * 2, height: halfH * 2)
            cornerRadius = halfH
        } else {
            let baseR: CGFloat = slightlyLargerBase ? 8.4 : 7.0
            let r: CGFloat = enlarged ? (baseR + 2.4) : baseR
            box = CGRect(x: -r, y: -r, width: r * 2, height: r * 2)
            cornerRadius = r
        }
        let path = UIBezierPath(roundedRect: box, cornerRadius: cornerRadius)
        ctx.addPath(path.cgPath); ctx.fillPath()
        ctx.setStrokeColor(UIColor.white.cgColor)
        ctx.setLineWidth(1.7)
        ctx.addPath(path.cgPath); ctx.strokePath()
        ctx.restoreGState()
    }
}
