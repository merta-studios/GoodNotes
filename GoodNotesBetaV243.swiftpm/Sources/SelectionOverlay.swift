import UIKit

// Pass-through overlay: all selection geometry is in normalized paper coordinates.
// It is clipped to the paper and lives below the toolbars and their popovers.
final class SelectionOverlay: UIView {
    var paper: CGRect = .zero {
        didSet {
            if oldValue != paper {
                if isGPUOutlineDragActive { endGPUOutlineDrag() }
                setNeedsDisplay()
            }
        }
    }
    var clipRect: CGRect = .zero {
        didSet {
            if oldValue != clipRect {
                if isGPUOutlineDragActive {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    gpuOutlineClipLayer.frame = clipRect
                    CATransaction.commit()
                }
                setNeedsDisplay()
            }
        }
    }
    var lasso: [CGPoint] = [] {
        didSet {
            if oldValue != lasso {
                if isGPUOutlineDragActive && !lasso.isEmpty { endGPUOutlineDrag() }
                updateAnimatedOutlineState()
                setNeedsDisplay()
            }
        }
    }
    var selectedPath: [CGPoint] = [] {
        didSet {
            if oldValue != selectedPath && !isGPUOutlineDragActive {
                updateAnimatedOutlineState()
                setNeedsDisplay()
            }
        }
    }
    var closeWhileDrawing = false { didSet { if oldValue != closeWhileDrawing { setNeedsDisplay() } } }
    var shapeHandles: [CGPoint] = [] { didSet { if oldValue != shapeHandles { setNeedsDisplay() } } }
    var shapeFrameCorners: [CGPoint] = [] { didSet { if oldValue != shapeFrameCorners { setNeedsDisplay() } } }
    var directShape = false { didSet { if oldValue != directShape { setNeedsDisplay() } } }
    var resizeMode = false {
        didSet {
            if oldValue != resizeMode {
                if isGPUOutlineDragActive { endGPUOutlineDrag() }
                setNeedsDisplay()
            }
        }
    }
    /// V105 (#19): Locked Image/Text tap-selection preview — crisp green bounding box ONLY,
    /// NO resize handles, NO rotation handle, NO move/stretch.
    var lockedPreviewMode = false { didSet { if oldValue != lockedPreviewMode { setNeedsDisplay() } } }
    /// V89: `.textEdit` mode — clean Lasso border around text box, NO handles, NO rotation.
    var textEditMode = false { didSet { if oldValue != textEditMode { setNeedsDisplay() } } }
    /// V89: `.textBoxEdit` mode — clean Lasso border + ONLY left/right width handles + top rotation handle.
    var textBoxEditMode = false { didSet { if oldValue != textBoxEditMode { setNeedsDisplay() } } }
    /// V105 (#13): Visible canvas rect (below bars, right of sidebar) used to slide off-screen
    /// green table divider dots into view along their visible gridlines when deeply zoomed in!
    var visibleViewport: CGRect = .null { didSet { if oldValue != visibleViewport { setNeedsDisplay() } } }
    var allowsRotation = true { didSet { if oldValue != allowsRotation { setNeedsDisplay() } } }
    var transferHighlight: CGRect? { didSet { if oldValue != transferHighlight { setNeedsDisplay() } } }
    var manipulating = false {
        didSet {
            if oldValue != manipulating {
                updateAnimatedOutlineState()
                setNeedsDisplay()
            }
        }
    }
    var activeHandle: Int? { didSet { if oldValue != activeHandle { setNeedsDisplay() } } }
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
    /// V100 (#12): Overhauled Table Resize Mode visuals — outer bounding box with screen-fixed
    /// margin (extra right & bottom margin for two round green `+` buttons), 4 corner & 4 edge
    /// handles, green circular line-divider dots (`c >= 1` top, `r >= 1` left), and red
    /// drag-to-delete column/row highlight with shadow + red trash badge at the touch point.
    var tableMode = false { didSet { setNeedsDisplay() } }
    var activeTableData: TableData? { didSet { setNeedsDisplay() } }
    var tableDividerDots: [TableDividerDot] = [] { didSet { setNeedsDisplay() } }
    var hoveredTableBoxHandleIndex: Int? {
        didSet { if oldValue != hoveredTableBoxHandleIndex { setNeedsDisplay() } }
    }
    var activeTableBoxHandleIndex: Int? {
        didSet { if oldValue != activeTableBoxHandleIndex { setNeedsDisplay() } }
    }
    var hoveredTableDotIndex: Int? {
        didSet { if oldValue != hoveredTableDotIndex { setNeedsDisplay() } }
    }
    var activeTableDotIndex: Int? {
        didSet { if oldValue != activeTableDotIndex { setNeedsDisplay() } }
    }
    var hoveredTableAddColumn = false {
        didSet { if oldValue != hoveredTableAddColumn { setNeedsDisplay() } }
    }
    var hoveredTableAddRow = false {
        didSet { if oldValue != hoveredTableAddRow { setNeedsDisplay() } }
    }
    /// Non-nil while dragging a green divider dot past the preceding line: highlights the
    /// doomed column or row in translucent red with soft red shadow.
    var tableDeleteHighlightRect: CGRect? {
        didSet { if oldValue != tableDeleteHighlightRect { setNeedsDisplay() } }
    }
    /// Screen-space touch location for the red circular trash button during column/row drag-to-delete.
    var tableDeleteBadgeScreenPoint: CGPoint? {
        didSet { if oldValue != tableDeleteBadgeScreenPoint { setNeedsDisplay() } }
    }
    /// V225 (#3a): „vom Limit aus bis dahin soll … die rote Markierung umso weiter man da
    /// ist, immer mehr eingeblendet werden" — 0 am Limit … 1 an der vorherigen Linie.
    var tableDeleteProgress: CGFloat = 0 {
        didSet { if oldValue != tableDeleteProgress { setNeedsDisplay() } }
    }
    /// V235 (#3h): „Animierte Umrandung“ (Settings, Standard AUS) — die
    /// gestrichelte Lasso-Umrandung läuft nach dem Loslassen (Phase wandert),
    /// statt statisch zu stehen. Während des Ziehens bleibt sie ruhig.
    var animatedOutlineEnabled = false {
        didSet {
            if oldValue != animatedOutlineEnabled {
                updateAnimatedOutlineState()
                setNeedsDisplay()
            }
        }
    }
    private var outlineDisplayLink: CADisplayLink?
    private var outlinePhase: CGFloat = 0

    var inkColor: UIColor = UIColor(red: 0.10, green: 0.31, blue: 0.19, alpha: 1) {
        didSet {
            if isGPUOutlineDragActive {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                gpuOutlineShapeLayer.strokeColor = inkColor.cgColor
                CATransaction.commit()
            }
            setNeedsDisplay()
        }
    }

    // V115: GPU-composited dashed lasso outline during 120 FPS drag (zero CPU `draw(_:)` per frame!).
    private let gpuOutlineClipLayer = CALayer()
    private let gpuOutlineShapeLayer = CAShapeLayer()
    private(set) var isGPUOutlineDragActive: Bool = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false

        let noActions: [String: CAAction] = [
            "transform": NSNull(),
            "position": NSNull(),
            "bounds": NSNull(),
            "frame": NSNull(),
            "path": NSNull(),
            "hidden": NSNull(),
            "strokeColor": NSNull()
        ]
        gpuOutlineClipLayer.masksToBounds = true
        gpuOutlineClipLayer.isHidden = true
        gpuOutlineClipLayer.actions = noActions
        gpuOutlineShapeLayer.fillColor = nil
        gpuOutlineShapeLayer.lineWidth = 2.2
        gpuOutlineShapeLayer.lineDashPattern = [7, 5]
        gpuOutlineShapeLayer.lineJoin = .round
        gpuOutlineShapeLayer.lineCap = .round
        gpuOutlineShapeLayer.actions = noActions
        gpuOutlineClipLayer.addSublayer(gpuOutlineShapeLayer)
        layer.addSublayer(gpuOutlineClipLayer)
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    /// Activates GPU `CAShapeLayer` transform mode for normal Lasso outline drag so moving the
    /// selection triggers ZERO CPU `draw(_:)` rasterizations at 120 Hz.
    func beginGPUOutlineDrag() {
        let showsSolidBox = (resizeMode || textBoxEditMode || textEditMode || lockedPreviewMode) && selectedPath.count == 4
        guard !tableMode, !showsSolidBox, !directShape, lasso.isEmpty,
              selectedPath.count >= 2, !paper.isEmpty else {
            return
        }
        let origin = clipRect.origin
        let bez = UIBezierPath()
        let first = screen(selectedPath[0])
        bez.move(to: CGPoint(x: first.x - origin.x, y: first.y - origin.y))
        for p in selectedPath.dropFirst() {
            let sp = screen(p)
            bez.addLine(to: CGPoint(x: sp.x - origin.x, y: sp.y - origin.y))
        }
        bez.close()

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gpuOutlineClipLayer.frame = clipRect
        gpuOutlineShapeLayer.frame = CGRect(origin: .zero, size: clipRect.size)
        gpuOutlineShapeLayer.path = bez.cgPath
        gpuOutlineShapeLayer.strokeColor = inkColor.cgColor
        gpuOutlineShapeLayer.setAffineTransform(.identity)
        gpuOutlineClipLayer.isHidden = false
        CATransaction.commit()

        isGPUOutlineDragActive = true
        updateAnimatedOutlineState()
        setNeedsDisplay()
    }

    /// Translates the GPU dashed lasso outline in ~0.002 ms with zero CPU redraws.
    func updateGPUOutlineDrag(screenTranslation: CGPoint) {
        guard isGPUOutlineDragActive else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gpuOutlineShapeLayer.setAffineTransform(
            CGAffineTransform(translationX: screenTranslation.x, y: screenTranslation.y)
        )
        CATransaction.commit()
    }

    /// Ends GPU outline drag mode and restores normal Core Graphics overlay rendering.
    func endGPUOutlineDrag() {
        guard isGPUOutlineDragActive else { return }
        isGPUOutlineDragActive = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gpuOutlineClipLayer.isHidden = true
        gpuOutlineShapeLayer.setAffineTransform(.identity)
        CATransaction.commit()
        updateAnimatedOutlineState()
        setNeedsDisplay()
    }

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
        guard (resizeMode || textBoxEditMode), !textEditMode, !lockedPreviewMode,
              selectedPath.count == 4 else { return [] }
        let c = selectedPath.map(screen)
        func middle(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
            CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        }
        return c + [middle(c[0], c[1]), middle(c[2], c[3]),
                    middle(c[3], c[0]), middle(c[1], c[2])]
    }

    /// V105 (#13) / V106 (#7): Screen-space center for a table's green divider dot,
    /// plus whether the dot was slid inward from the off-screen table border.
    /// Uses clean safe insets below any top bars and away from iPad screen bezel edges so
    /// slid dots are always unobstructed and effortless to grab!
    func screenPointInfo(for dot: TableDividerDot, table: TableData) -> (point: CGPoint, isSlid: Bool) {
        var pt = screen(dot.normPoint)
        guard !visibleViewport.isNull, !visibleViewport.isEmpty else { return (pt, false) }
        let b = table.bounds
        let tMaxX = paper.minX + b.maxX * paper.width
        let tMaxY = paper.minY + b.maxY * paper.height
        var slid = false
        switch dot.axis {
        case .vertical:
            // Slide downward along the vertical gridline if top border is above safe visible area
            let desiredY = visibleViewport.minY + 24
            if pt.y < desiredY && tMaxY > desiredY + 12 {
                pt.y = min(tMaxY - 14, desiredY)
                slid = true
            }
        case .horizontal:
            // Slide rightward along the horizontal gridline if left border is left of safe visible area
            let desiredX = visibleViewport.minX + 28
            if pt.x < desiredX && tMaxX > desiredX + 12 {
                pt.x = min(tMaxX - 14, desiredX)
                slid = true
            }
        }
        return (pt, slid)
    }

    func screenPoint(for dot: TableDividerDot, table: TableData) -> CGPoint {
        screenPointInfo(for: dot, table: table).point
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
        if textEditMode || lockedPreviewMode { return [] }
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
        guard !textEditMode, !lockedPreviewMode, (resizeMode || textBoxEditMode),
              allowsRotation, selectedPath.count == 4 else {
            return nil
        }
        let corners = selectedPath.map(screen)
        let mid = CGPoint(x: (corners[0].x + corners[1].x) / 2,
                          y: (corners[0].y + corners[1].y) / 2)
        let dx = corners[1].x - corners[0].x, dy = corners[1].y - corners[0].y
        let length = max(1, hypot(dx, dy))
        return CGPoint(x: mid.x + dy * 38 / length, y: mid.y - dx * 38 / length)
    }

    // V235 (#3h): Laufende Umrandung nur im Ruhezustand der Auswahl —
    // nach dem Loslassen (`manipulating == false`, kein aktive Lasso-Linie,
    // kein GPU-Drag, keine Solid-Box/Table/DirectShape).
    private func updateAnimatedOutlineState() {
        let showsSolidBox = (resizeMode || textBoxEditMode || textEditMode || lockedPreviewMode) && selectedPath.count == 4
        let shouldAnimate = animatedOutlineEnabled
            && !isGPUOutlineDragActive && !manipulating
            && lasso.isEmpty && !selectedPath.isEmpty
            && !tableMode && !directShape && !showsSolidBox
        if shouldAnimate {
            if outlineDisplayLink == nil {
                let link = CADisplayLink(target: self, selector: #selector(tickAnimatedOutline(_:)))
                link.add(to: .main, forMode: .common)
                outlineDisplayLink = link
            }
        } else if let link = outlineDisplayLink {
            link.invalidate()
            outlineDisplayLink = nil
            if outlinePhase != 0 {
                outlinePhase = 0
                setNeedsDisplay()
            }
        }
    }

    @objc private func tickAnimatedOutline(_ link: CADisplayLink) {
        // Strichphasen-Wanderung: 16 pt/s über die 12-pt-Periode [7, 5].
        outlinePhase = (outlinePhase + CGFloat(link.duration * 16)).truncatingRemainder(dividingBy: 12)
        setNeedsDisplay()
    }

    deinit { outlineDisplayLink?.invalidate() }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), !paper.isEmpty else { return }
        ctx.saveGState()
        ctx.clip(to: clipRect)
        if let note = transferHighlight {
            let target = screen(note)
            ctx.setStrokeColor(UIColor.systemBlue.withAlphaComponent(0.55).cgColor)
            ctx.setLineWidth(6)
            ctx.setLineJoin(.round)
            ctx.beginPath()
            ctx.addPath(StickyNoteGeometry.unfoldedPath(in: target, frameWidth: paper.width).cgPath)
            ctx.strokePath()
        }
        if tableMode, let table = activeTableData {
            let geom = TableGeometry.resizeBoxGeometry(for: table, pageFrame: paper)
            let box = geom.boxRect
            let corners = [
                CGPoint(x: box.minX, y: box.minY),
                CGPoint(x: box.maxX, y: box.minY),
                CGPoint(x: box.maxX, y: box.maxY),
                CGPoint(x: box.minX, y: box.maxY)
            ]
            let boxHandles = corners + [
                CGPoint(x: box.midX, y: box.minY), // 4: Top
                CGPoint(x: box.midX, y: box.maxY), // 5: Bottom
                CGPoint(x: box.minX, y: box.midY), // 6: Left
                CGPoint(x: box.maxX, y: box.midY)  // 7: Right
            ]

            // 1. Red drag-to-delete column/row highlight with soft shadow (when active),
            // V225 (#3a): progressiv eingeblendet (Alpha = Basis × deleteProgress).
            if let delNorm = tableDeleteHighlightRect {
                let p = max(0, min(1, tableDeleteProgress))
                let delScreen = screen(delNorm)
                ctx.saveGState()
                ctx.setShadow(offset: CGSize(width: 0, height: 2),
                              blur: 10,
                              color: UIColor.systemRed.withAlphaComponent(0.45 * p).cgColor)
                let delPath = UIBezierPath(roundedRect: delScreen, cornerRadius: 4)
                ctx.setFillColor(UIColor.systemRed.withAlphaComponent(0.24 * p).cgColor)
                ctx.addPath(delPath.cgPath)
                ctx.fillPath()
                ctx.setStrokeColor(UIColor.systemRed.withAlphaComponent(0.88 * p).cgColor)
                ctx.setLineWidth(1.8)
                ctx.addPath(delPath.cgPath)
                ctx.strokePath()
                ctx.restoreGState()
            }

            // 2. Outer resize bounding box (screen-fixed margin around table + extra right/bottom for `+`)
            if !manipulating || activeTableBoxHandleIndex != nil {
                ctx.setStrokeColor(inkColor.withAlphaComponent(0.55).cgColor)
                ctx.setLineWidth(1.6)
                ctx.stroke(box)
            }

            // 3. Two round green `+` buttons (right = add column, bottom = add row)
            if !manipulating {
                if table.canAddColumn {
                    drawTableAddButton(at: geom.addColumnCenter,
                                       enlarged: hoveredTableAddColumn,
                                       in: ctx)
                }
                if table.canAddRow {
                    drawTableAddButton(at: geom.addRowCenter,
                                       enlarged: hoveredTableAddRow,
                                       in: ctx)
                }
            }

            // 4. Outer box 4 corners + 4 edges (hide non-active handles while manipulating)
            let showTopBottom = box.width > 86
            let showLeftRight = box.height > 86
            var visibleBoxIndices = [0, 1, 2, 3]
            if showTopBottom { visibleBoxIndices += [4, 5] }
            if showLeftRight { visibleBoxIndices += [6, 7] }
            for idx in visibleBoxIndices {
                if manipulating && activeTableBoxHandleIndex != idx { continue }
                let isEdge = idx >= 4
                let angle: CGFloat = (idx == 6 || idx == 7) ? (.pi * 0.5) : 0
                let enlarged = (hoveredTableBoxHandleIndex == idx) || (activeTableBoxHandleIndex == idx)
                drawHandle(at: boxHandles[idx], middle: isEdge, angle: angle,
                           enlarged: enlarged, in: ctx)
            }

            // 5. Green circular divider-dot grips on lines c >= 1 (top) and r >= 1 (left),
            // V105 (#13): slid smoothly into the visible viewport when deeply zoomed in!
            for (idx, dot) in tableDividerDots.enumerated() {
                if manipulating && activeTableDotIndex != idx { continue }
                let p = screenPoint(for: dot, table: table)
                let enlarged = (hoveredTableDotIndex == idx) || (activeTableDotIndex == idx)
                drawTableDividerDot(at: p, enlarged: enlarged, in: ctx)
            }

            // 6. Red circular trash badge at the touch point when dragging past previous line
            // V226 (#4a): Badge nur beim WIRKLICHEN Löschen — der Punkt wird nur
            // noch bei `deleteAxis != nil` gesetzt (nicht schon in der Fade-Zone)
            // und dann VOLL sichtbar gezeichnet („erst einblenden, wenn wirklich
            // gelöscht wird"). Die rote Markierung der Fade-Zone bleibt progressiv.
            if let badgePt = tableDeleteBadgeScreenPoint {
                drawTableDeleteBadge(at: badgePt, in: ctx)
            }
            ctx.restoreGState()
            return
        }
        let route = lasso.isEmpty ? selectedPath : lasso
        let showsSolidBox = (resizeMode || textBoxEditMode || textEditMode || lockedPreviewMode) && selectedPath.count == 4
        if !isGPUOutlineDragActive && !showsSolidBox && !directShape && route.count >= 2 {
            ctx.setStrokeColor(inkColor.cgColor)
            ctx.setLineWidth(2.2)
            // V235 (#3h): Im Ruhezustand wandert die Phase (s. o.);
            // beim Zeichnen/Ziehen bleibt die Umrandung ruhig bei Phase 0.
            let dashPhase = (animatedOutlineEnabled && lasso.isEmpty && !manipulating) ? outlinePhase : 0
            ctx.setLineDash(phase: dashPhase, lengths: [7, 5])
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
            let boxColor = lockedPreviewMode
                ? AppTheme.penSelection.withAlphaComponent(0.92).cgColor
                : inkColor.withAlphaComponent(textEditMode ? 0.72 : 0.55).cgColor
            ctx.setStrokeColor(boxColor)
            ctx.setLineWidth(lockedPreviewMode ? 2.2 : 1.6)
            ctx.move(to: corners[0])
            for p in corners.dropFirst() { ctx.addLine(to: p) }
            ctx.closePath(); ctx.strokePath()
            if !textEditMode && !lockedPreviewMode && (!manipulating || activeHandle == -1),
               let rotate = rotationHandle() {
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
            // V100 (#3): Slightly larger, screen-sized (zoom-independent) glowing red radial
            // highlight — stronger red core fading smoothly outward like a soft luminous shadow.
            let ep = screen(normEndpoint)
            let outerR: CGFloat = 22
            ctx.saveGState()
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let colors = [
                UIColor.systemRed.withAlphaComponent(0.72).cgColor,
                UIColor.systemRed.withAlphaComponent(0.36).cgColor,
                UIColor.systemRed.withAlphaComponent(0.0).cgColor
            ] as CFArray
            let locations: [CGFloat] = [0.0, 0.45, 1.0]
            if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: locations) {
                ctx.drawRadialGradient(
                    gradient,
                    startCenter: ep, startRadius: 0,
                    endCenter: ep, endRadius: outerR,
                    options: [.drawsBeforeStartLocation])
            }
            ctx.restoreGState()
        }
        ctx.restoreGState()
    }

    private func drawTableDividerDot(at p: CGPoint, enlarged: Bool, in ctx: CGContext) {
        let r: CGFloat = enlarged ? 8.2 : 6.4
        let rect = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
        ctx.saveGState()
        ctx.setFillColor(AppTheme.penSelection.cgColor)
        ctx.fillEllipse(in: rect)
        ctx.setStrokeColor(UIColor.white.cgColor)
        ctx.setLineWidth(1.6)
        ctx.strokeEllipse(in: rect)
        ctx.restoreGState()
    }

    private func drawTableAddButton(at p: CGPoint, enlarged: Bool, in ctx: CGContext) {
        let baseR = TableGeometry.plusButtonDiameterPt * 0.5
        let r: CGFloat = enlarged ? (baseR + 2.5) : baseR
        let rect = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 1.5), blur: 4,
                      color: UIColor.black.withAlphaComponent(0.20).cgColor)
        ctx.setFillColor(AppTheme.penSelection.cgColor)
        ctx.fillEllipse(in: rect)
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        ctx.setStrokeColor(UIColor.white.cgColor)
        ctx.setLineWidth(1.8)
        ctx.strokeEllipse(in: rect)
        let arm: CGFloat = enlarged ? 6.6 : 5.6
        ctx.setStrokeColor(UIColor.white.cgColor)
        ctx.setLineWidth(2.4)
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: p.x - arm, y: p.y))
        ctx.addLine(to: CGPoint(x: p.x + arm, y: p.y))
        ctx.move(to: CGPoint(x: p.x, y: p.y - arm))
        ctx.addLine(to: CGPoint(x: p.x, y: p.y + arm))
        ctx.strokePath()
        ctx.restoreGState()
    }

    private func drawTableDeleteBadge(at p: CGPoint, in ctx: CGContext) {
        let r: CGFloat = 17
        let rect = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 3), blur: 8,
                      color: UIColor.systemRed.withAlphaComponent(0.45).cgColor)
        ctx.setFillColor(UIColor.systemRed.cgColor)
        ctx.fillEllipse(in: rect)
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        ctx.setStrokeColor(UIColor.white.cgColor)
        ctx.setLineWidth(1.8)
        ctx.strokeEllipse(in: rect)
        if let trash = UIImage(systemName: "trash.fill", withConfiguration:
            UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold))?
            .withTintColor(.white, renderingMode: .alwaysOriginal) {
            let iconSize = trash.size
            let drawRect = CGRect(x: p.x - iconSize.width * 0.5,
                                  y: p.y - iconSize.height * 0.5,
                                  width: iconSize.width, height: iconSize.height)
            trash.draw(in: drawRect)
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
