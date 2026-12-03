import CoreGraphics
import Foundation
import UIKit

/// V100 (#12): Normalized page-space grid geometry for an editable canvas table.
/// Minimum grid size is 1×1, maximum is 25×25. Outer corners are always softly rounded.
struct TableData: Codable, Equatable {
    var columnPositions: [CGFloat]
    var rowPositions: [CGFloat]

    var columnCount: Int { max(0, columnPositions.count - 1) }
    var rowCount: Int { max(0, rowPositions.count - 1) }

    var canAddColumn: Bool { columnCount < TableGeometry.maxGridCount }
    var canAddRow: Bool { rowCount < TableGeometry.maxGridCount }
    var canRemoveColumn: Bool { columnCount > TableGeometry.minGridCount }
    var canRemoveRow: Bool { rowCount > TableGeometry.minGridCount }

    var bounds: CGRect {
        guard let x0 = columnPositions.first, let x1 = columnPositions.last,
              let y0 = rowPositions.first, let y1 = rowPositions.last else {
            return .zero
        }
        return CGRect(x: x0, y: y0, width: max(0, x1 - x0), height: max(0, y1 - y0))
    }

    var averageColumnWidth: CGFloat {
        guard columnCount > 0, let x0 = columnPositions.first, let x1 = columnPositions.last else {
            return TableGeometry.minColumnWidthNorm * 2
        }
        return max(TableGeometry.minColumnWidthNorm, (x1 - x0) / CGFloat(columnCount))
    }

    var averageRowHeight: CGFloat {
        guard rowCount > 0, let y0 = rowPositions.first, let y1 = rowPositions.last else {
            return TableGeometry.minRowHeightNorm * 2
        }
        return max(TableGeometry.minRowHeightNorm, (y1 - y0) / CGFloat(rowCount))
    }

    func cellRect(row: Int, column: Int) -> CGRect {
        guard row >= 0, row < rowCount, column >= 0, column < columnCount else { return .zero }
        let x0 = columnPositions[column], x1 = columnPositions[column + 1]
        let y0 = rowPositions[row], y1 = rowPositions[row + 1]
        return CGRect(x: x0, y: y0, width: max(0, x1 - x0), height: max(0, y1 - y0))
    }

    func translated(dx: CGFloat, dy: CGFloat) -> TableData {
        TableData(
            columnPositions: columnPositions.map { $0 + dx },
            rowPositions: rowPositions.map { $0 + dy }
        )
    }
}

/// Identifies a green circular divider-dot grip in Table Resize Mode.
/// Every vertical line except the leftmost (`lineIndex in 1...columnCount`) gets a dot at the top edge;
/// every horizontal line except the topmost (`lineIndex in 1...rowCount`) gets a dot at the left edge.
struct TableDividerDot: Equatable {
    enum Axis: Equatable {
        case vertical   // Controls column (lineIndex - 1) width; sits on top border
        case horizontal // Controls row (lineIndex - 1) height; sits on left border
    }

    let axis: Axis
    /// Gridline index (`1...columnCount` for vertical, `1...rowCount` for horizontal).
    let lineIndex: Int
    /// Normalized page-space center of the green dot.
    let normPoint: CGPoint
}

/// Identifies which interactive handle/control inside Table Resize Mode is being dragged.
enum TableResizeDragTarget: Equatable {
    /// Outer resize bounding box corner (0: TL, 1: TR, 2: BR, 3: BL) — scales table + line thickness.
    case corner(Int)
    /// Outer resize bounding box edge (4: Top, 5: Bottom, 6: Left, 7: Right) — uniform scale, fixed thickness.
    case edge(Int)
    /// Green circular dot on a vertical or horizontal gridline (`lineIndex >= 1`).
    case dividerDot(TableDividerDot)
    /// Free gridline move (drag table + cell contents with collision & leapfrog).
    case moveLine
}

/// Captured snapshot at the start of any Table Resize or Table Move interaction so
/// every drag frame computes drift-free transforms against fixed cell content anchors
/// and fixed outside obstacle bounds.
struct TableDragSession {
    let tableID: UUID
    let target: TableResizeDragTarget
    let startNormPoint: CGPoint
    let initialTable: TableData
    let initialWidthMM: Double
    let initialStrokes: [InkStroke]
    /// Maps each cell-owned stroke ID -> `(row, col, initialNormBounds)`.
    let cellContents: [UUID: (row: Int, col: Int, bounds: CGRect)]
    /// Bounding boxes (normalized page coordinates) of all outside compatible obstacles
    /// (including other tables, excluding Sticky Notes and note children).
    let obstacleBounds: [CGRect]
    /// Last valid table rect reached during a move (used for smooth sliding against obstacles).
    var lastValidBounds: CGRect
}

/// Result of one frame of dragging a table corner, edge, divider dot, or free line.
struct TableDragOutcome {
    let updatedStrokes: [InkStroke]
    let updatedTable: TableData
    let updatedWidthMM: Double
    /// Non-nil when a green divider dot is dragged past its preceding line (column/row > 1),
    /// indicating releasing now will delete that column or row.
    let deleteHighlightRect: CGRect?
    let deleteAxis: TableDividerDot.Axis?
    let deleteCellIndex: Int?
}

enum TableGeometry {
    static let minGridCount = 1
    static let maxGridCount = 25
    static let minWidthMM: Double = 0.10
    static let maxWidthMM: Double = 2.00
    static let defaultColorHex = "000000"
    static let minColumnWidthNorm: CGFloat = 0.024
    static let minRowHeightNorm: CGFloat = 0.016
    static let contentCellPaddingNorm: CGFloat = 0.003
    static let obstacleGapNorm: CGFloat = 0.002
    static let pageMarginNorm: CGFloat = 0.004

    // Screen-space margins for the Table Resize outer bounding box (zoom-independent!).
    // V101 (#6e): Generous spacing around the table & grips + larger green `+` buttons.
    static let boxBaseMarginPt: CGFloat = 22
    static let boxExtraMarginPt: CGFloat = 52
    static let plusButtonDiameterPt: CGFloat = 30

    /// V101 (#6h): Returns true when `normPoint` falls inside (or flush against) any existing table.
    static func isPointInsideExistingTable(_ normPoint: CGPoint, existingTables: [TableData]) -> Bool {
        for table in existingTables {
            if table.bounds.insetBy(dx: -obstacleGapNorm, dy: -obstacleGapNorm).contains(normPoint) {
                return true
            }
        }
        return false
    }

    /// V101 (#6h): Clamps a newly dragged table rectangle starting at `anchor` toward `current`
    /// so it NEVER grows into or overlaps any existing table (stops flush at `obstacleGapNorm`).
    /// Returns `nil` if even the minimum 1×1 size cannot fit without colliding with an existing table.
    static func clampedCreationRect(anchor: CGPoint,
                                    current: CGPoint,
                                    existingTables: [TableData]) -> CGRect? {
        let clampedAnchor = CGPoint(
            x: max(pageMarginNorm, min(1 - pageMarginNorm, anchor.x)),
            y: max(pageMarginNorm, min(1 - pageMarginNorm, anchor.y)))
        let clampedCurrent = CGPoint(
            x: max(pageMarginNorm, min(1 - pageMarginNorm, current.x)),
            y: max(pageMarginNorm, min(1 - pageMarginNorm, current.y)))
        let obstacles = existingTables.map(\.bounds)
        func rectFor(p1: CGPoint, p2: CGPoint) -> CGRect {
            CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y),
                   width: max(0.0001, abs(p2.x - p1.x)),
                   height: max(0.0001, abs(p2.y - p1.y)))
        }
        // Build candidate rect expanding X and Y independently from anchor so dragging diagonally
        // slides smoothly along the edge of an encountered table instead of freezing both axes!
        var targetX = clampedCurrent.x
        var targetY = clampedCurrent.y
        let fullRect = rectFor(p1: clampedAnchor, p2: CGPoint(x: targetX, y: targetY))
        if collides(fullRect, with: obstacles) {
            // 1. Binary search X against Y = anchor (check horizontal growth limit first) or slide Y then X.
            // Try scaling uniformly along ray first to preserve intent, then extend free axis.
            var lo: CGFloat = 0
            var hi: CGFloat = 1
            for _ in 0..<14 {
                let mid = (lo + hi) * 0.5
                let px = clampedAnchor.x + (clampedCurrent.x - clampedAnchor.x) * mid
                let py = clampedAnchor.y + (clampedCurrent.y - clampedAnchor.y) * mid
                if collides(rectFor(p1: clampedAnchor, p2: CGPoint(x: px, y: py)), with: obstacles) {
                    hi = mid
                } else {
                    lo = mid
                }
            }
            var bestX = clampedAnchor.x + (clampedCurrent.x - clampedAnchor.x) * lo
            var bestY = clampedAnchor.y + (clampedCurrent.y - clampedAnchor.y) * lo

            // Try extending X further at `bestY`
            var xLo: CGFloat = 0, xHi: CGFloat = 1
            for _ in 0..<12 {
                let mid = (xLo + xHi) * 0.5
                let candX = bestX + (clampedCurrent.x - bestX) * mid
                if collides(rectFor(p1: clampedAnchor, p2: CGPoint(x: candX, y: bestY)), with: obstacles) {
                    xHi = mid
                } else {
                    xLo = mid
                }
            }
            bestX = bestX + (clampedCurrent.x - bestX) * xLo

            // Try extending Y further at `bestX`
            var yLo: CGFloat = 0, yHi: CGFloat = 1
            for _ in 0..<12 {
                let mid = (yLo + yHi) * 0.5
                let candY = bestY + (clampedCurrent.y - bestY) * mid
                if collides(rectFor(p1: clampedAnchor, p2: CGPoint(x: bestX, y: candY)), with: obstacles) {
                    yHi = mid
                } else {
                    yLo = mid
                }
            }
            bestY = bestY + (clampedCurrent.y - bestY) * yLo

            targetX = bestX
            targetY = bestY
        }

        let finalRect = CGRect(
            x: min(clampedAnchor.x, targetX),
            y: min(clampedAnchor.y, targetY),
            width: abs(targetX - clampedAnchor.x),
            height: abs(targetY - clampedAnchor.y))
        let candidateTable = makeSingleCellTable(from: finalRect)
        // If clamping to minimum cell size would push into an existing table, reject!
        if collides(candidateTable.bounds, with: obstacles) {
            return nil
        }
        return candidateTable.bounds
    }

    /// Computes automatic border line thickness (`0.10...2.00 mm`) scaled smoothly
    /// to the drawn table's physical size (just like dragging a new Forms table).
    static func autoWidthMM(forNormalizedRect rect: CGRect, pageWidth: CGFloat) -> Double {
        let diagNorm = hypot(rect.width, rect.height * InkGeometry.pageAspect)
        // Map small boxes (~0.06 diag -> ~0.18 mm) up to full-page boxes (~1.2 diag -> ~1.60 mm).
        let raw = 0.14 + Double(diagNorm) * 1.15
        let quantized = (raw * 20.0).rounded() / 20.0
        return max(minWidthMM, min(maxWidthMM, quantized))
    }

    /// Creates a 1×1 table `TableData` from a dragged normalized page rectangle.
    static func makeSingleCellTable(from rect: CGRect) -> TableData {
        let clamped = rect.standardized
        let x0 = max(pageMarginNorm, min(1 - pageMarginNorm - minColumnWidthNorm, clamped.minX))
        let y0 = max(pageMarginNorm, min(1 - pageMarginNorm - minRowHeightNorm, clamped.minY))
        let x1 = max(x0 + minColumnWidthNorm, min(1 - pageMarginNorm, clamped.maxX))
        let y1 = max(y0 + minRowHeightNorm, min(1 - pageMarginNorm, clamped.maxY))
        return TableData(columnPositions: [x0, x1], rowPositions: [y0, y1])
    }

    /// Creates a table `InkStroke` ready to append to `page.strokes`.
    static func makeStroke(table: TableData,
                           colorHex: String = defaultColorHex,
                           widthMM: Double) -> InkStroke {
        let appearance = InkAppearance(
            color: colorHex,
            widthMM: max(minWidthMM, min(maxWidthMM, widthMM)),
            pattern: .solid,
            kind: "ballpoint",
            fillOpacity: 0
        )
        return InkStroke(tool: .drawShape,
                         samples: [],
                         shape: nil,
                         appearance: appearance,
                         isTable: true,
                         tableData: table)
    }

    /// Returns all green circular divider dots for `table`:
    /// - Vertical lines `c = 1...columnCount` along the top edge (`y = rowPositions[0]`)
    /// - Horizontal lines `r = 1...rowCount` along the left edge (`x = columnPositions[0]`)
    static func dividerDots(for table: TableData) -> [TableDividerDot] {
        guard table.rowCount >= 1, table.columnCount >= 1,
              let topY = table.rowPositions.first,
              let leftX = table.columnPositions.first else { return [] }
        var dots: [TableDividerDot] = []
        dots.reserveCapacity(table.columnCount + table.rowCount)
        for c in 1...table.columnCount {
            dots.append(TableDividerDot(
                axis: .vertical,
                lineIndex: c,
                normPoint: CGPoint(x: table.columnPositions[c], y: topY)))
        }
        for r in 1...table.rowCount {
            dots.append(TableDividerDot(
                axis: .horizontal,
                lineIndex: r,
                normPoint: CGPoint(x: leftX, y: table.rowPositions[r])))
        }
        return dots
    }

    /// Computes the screen-space outer bounding box, add-column `+` center, and add-row `+` center
    /// for Table Resize Mode (screen-dependent margins, NOT zoom-dependent!).
    static func resizeBoxGeometry(for table: TableData, pageFrame: CGRect) -> (
        boxRect: CGRect,
        addColumnCenter: CGPoint,
        addRowCenter: CGPoint
    ) {
        let b = table.bounds
        let screenTable = CGRect(
            x: pageFrame.minX + b.minX * pageFrame.width,
            y: pageFrame.minY + b.minY * pageFrame.height,
            width: b.width * pageFrame.width,
            height: b.height * pageFrame.height)
        let boxRect = CGRect(
            x: screenTable.minX - boxBaseMarginPt,
            y: screenTable.minY - boxBaseMarginPt,
            width: screenTable.width + boxBaseMarginPt + boxExtraMarginPt,
            height: screenTable.height + boxBaseMarginPt + boxExtraMarginPt)
        let addColCenter = CGPoint(
            x: screenTable.maxX + boxExtraMarginPt * 0.5,
            y: screenTable.midY)
        let addRowCenter = CGPoint(
            x: screenTable.midX,
            y: screenTable.maxY + boxExtraMarginPt * 0.5)
        return (boxRect, addColCenter, addRowCenter)
    }

    /// V105 (#13): Slightly subtler outer corner rounding for crisper table proportions
    /// while interior gridlines never poke outside the corners.
    static func outerCornerRadius(for table: TableData, in frame: CGRect) -> CGFloat {
        guard table.rowCount >= 1, table.columnCount >= 1 else { return 0 }
        let b = table.bounds
        let w = b.width * frame.width
        let h = b.height * frame.height
        let firstColW = (table.columnPositions[1] - table.columnPositions[0]) * frame.width
        let lastColW = (table.columnPositions[table.columnCount] - table.columnPositions[table.columnCount - 1]) * frame.width
        let firstRowH = (table.rowPositions[1] - table.rowPositions[0]) * frame.height
        let lastRowH = (table.rowPositions[table.rowCount] - table.rowPositions[table.rowCount - 1]) * frame.height
        let maxSafe = min(min(firstColW, lastColW), min(firstRowH, lastRowH)) * 0.30
        let proportional = min(frame.width * 0.0068, min(w, h) * 0.085)
        return max(0, min(proportional, maxSafe))
    }

    /// V105 (#21): Converts a table into individual Fineliner (`ballpoint`) strokes:
    /// - Straight `.line` strokes for all interior dividers and the 4 straight outer edges
    /// - Quadratic Bézier `.curve` strokes for the 4 rounded outer corners!
    static func convertToFinelinerStrokes(table: TableData,
                                          appearance: InkAppearance) -> [InkStroke] {
        guard table.rowCount >= 1, table.columnCount >= 1,
              let xMin = table.columnPositions.first, let xMax = table.columnPositions.last,
              let yMin = table.rowPositions.first, let yMax = table.rowPositions.last else {
            return []
        }
        var lineAppearance = InkAppearance()
        lineAppearance.kind = "ballpoint"
        lineAppearance.color = appearance.color
        lineAppearance.widthMM = max(minWidthMM, appearance.widthMM)
        lineAppearance.pattern = .solid
        lineAppearance.fillOpacity = 0
        lineAppearance.hideOutline = false

        // Compute normalized corner radii (rx in X, ry in Y respecting physical pageAspect)
        let refFrame = CGRect(x: 0, y: 0, width: 1000, height: 1000 * InkGeometry.pageAspect)
        let crPt = outerCornerRadius(for: table, in: refFrame)
        let rx = crPt / refFrame.width
        let ry = crPt / refFrame.height

        var result: [InkStroke] = []

        func strokeSamples(for shape: InkShape) -> [StrokeSample] {
            shape.points().enumerated().map { idx, p in
                StrokeSample(x: Double(p.x), y: Double(p.y),
                             time: Double(idx) * 0.002, force: 0.5,
                             altitude: .pi / 2, azimuth: 0)
            }
        }

        func appendLine(_ a: CGPoint, _ b: CGPoint) {
            guard hypot((b.x - a.x), (b.y - a.y) * InkGeometry.pageAspect) > 0.0002 else { return }
            let shape = InkShape(kind: .line, start: a, end: b)
            let samples = strokeSamples(for: shape)
            result.append(InkStroke(tool: .fineliner, samples: samples, shape: shape,
                                    appearance: lineAppearance))
        }

        func appendCornerCurve(start: CGPoint, corner: CGPoint, end: CGPoint) {
            guard rx > 0.0002 && ry > 0.0002 else { return }
            // `InkShape.curve` passes through `middle` at t=0.5 where control = corner =>
            // middle = 0.25*start + 0.5*corner + 0.25*end.
            let mid = CGPoint(
                x: 0.25 * start.x + 0.50 * corner.x + 0.25 * end.x,
                y: 0.25 * start.y + 0.50 * corner.y + 0.25 * end.y)
            let shape = InkShape(kind: .curve, start: start, end: end, middle: mid)
            let samples = strokeSamples(for: shape)
            result.append(InkStroke(tool: .fineliner, samples: samples, shape: shape,
                                    appearance: lineAppearance))
        }

        // 1. 4 Straight Outer Edges (shortened by corner radii)
        appendLine(CGPoint(x: xMin + rx, y: yMin), CGPoint(x: xMax - rx, y: yMin)) // Top
        appendLine(CGPoint(x: xMin + rx, y: yMax), CGPoint(x: xMax - rx, y: yMax)) // Bottom
        appendLine(CGPoint(x: xMin, y: yMin + ry), CGPoint(x: xMin, y: yMax - ry)) // Left
        appendLine(CGPoint(x: xMax, y: yMin + ry), CGPoint(x: xMax, y: yMax - ry)) // Right

        // 2. 4 Rounded Outer Corners as Quadratic Bézier Curves
        appendCornerCurve(start: CGPoint(x: xMin, y: yMin + ry),
                          corner: CGPoint(x: xMin, y: yMin),
                          end: CGPoint(x: xMin + rx, y: yMin)) // Top-Left
        appendCornerCurve(start: CGPoint(x: xMax - rx, y: yMin),
                          corner: CGPoint(x: xMax, y: yMin),
                          end: CGPoint(x: xMax, y: yMin + ry)) // Top-Right
        appendCornerCurve(start: CGPoint(x: xMax, y: yMax - ry),
                          corner: CGPoint(x: xMax, y: yMax),
                          end: CGPoint(x: xMax - rx, y: yMax)) // Bottom-Right
        appendCornerCurve(start: CGPoint(x: xMin + rx, y: yMax),
                          corner: CGPoint(x: xMin, y: yMax),
                          end: CGPoint(x: xMin, y: yMax - ry)) // Bottom-Left

        // 3. All Interior Horizontal Dividers
        if table.rowCount > 1 {
            for r in 1..<table.rowCount {
                let y = table.rowPositions[r]
                appendLine(CGPoint(x: xMin, y: y), CGPoint(x: xMax, y: y))
            }
        }
        // 4. All Interior Vertical Dividers
        if table.columnCount > 1 {
            for c in 1..<table.columnCount {
                let x = table.columnPositions[c]
                appendLine(CGPoint(x: x, y: yMin), CGPoint(x: x, y: yMax))
            }
        }
        return result
    }

    /// Builds the vector `CGPath` of a table with softly rounded 4 outer corners and crisp interior dividers.
    static func gridPath(for table: TableData, in frame: CGRect) -> CGPath {
        let path = CGMutablePath()
        guard table.rowCount >= 1, table.columnCount >= 1,
              let xMinN = table.columnPositions.first, let xMaxN = table.columnPositions.last,
              let yMinN = table.rowPositions.first, let yMaxN = table.rowPositions.last else {
            return path
        }
        let xMin = frame.minX + xMinN * frame.width
        let xMax = frame.minX + xMaxN * frame.width
        let yMin = frame.minY + yMinN * frame.height
        let yMax = frame.minY + yMaxN * frame.height
        let outerRect = CGRect(x: xMin, y: yMin, width: max(0.5, xMax - xMin), height: max(0.5, yMax - yMin))
        let cr = outerCornerRadius(for: table, in: frame)

        // 1. Rounded outer border rectangle
        let rounded = UIBezierPath(roundedRect: outerRect, cornerRadius: cr)
        path.addPath(rounded.cgPath)

        // 2. Interior horizontal dividers (1 ..< rowCount)
        if table.rowCount > 1 {
            for r in 1..<table.rowCount {
                let y = frame.minY + table.rowPositions[r] * frame.height
                path.move(to: CGPoint(x: xMin, y: y))
                path.addLine(to: CGPoint(x: xMax, y: y))
            }
        }
        // 3. Interior vertical dividers (1 ..< columnCount)
        if table.columnCount > 1 {
            for c in 1..<table.columnCount {
                let x = frame.minX + table.columnPositions[c] * frame.width
                path.move(to: CGPoint(x: x, y: yMin))
                path.addLine(to: CGPoint(x: x, y: yMax))
            }
        }
        return path
    }

    /// Draws a table crisply into a Core Graphics context (live preview, eraser-overdraw, exports, screenshots).
    static func drawTable(_ table: TableData,
                          appearance: InkAppearance,
                          in ctx: CGContext,
                          frame: CGRect,
                          widthMM: CGFloat = InkGeometry.pageWidthMM) {
        let path = gridPath(for: table, in: frame)
        // V151 (#4): grid line width follows the ACTIVE page's physical width,
        // not the fixed 148 mm A5 constant — identical physical line on A4/Letter.
        let width = max(0.5, frame.width * CGFloat(max(minWidthMM, appearance.widthMM)) / max(1.0, widthMM))
        ctx.saveGState()
        ctx.setStrokeColor(PenPalette.color(appearance.color).cgColor)
        ctx.setLineWidth(width)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setLineDash(phase: 0, lengths: [])
        ctx.addPath(path)
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// Hit-tests whether a screen point lies directly on any outer or interior line of `table`.
    static func hitTestLine(screenPoint: CGPoint,
                            table: TableData,
                            pageFrame: CGRect,
                            tolerancePt: CGFloat = 13.0) -> Bool {
        guard table.rowCount >= 1, table.columnCount >= 1,
              let xMinN = table.columnPositions.first, let xMaxN = table.columnPositions.last,
              let yMinN = table.rowPositions.first, let yMaxN = table.rowPositions.last else {
            return false
        }
        let xMin = pageFrame.minX + xMinN * pageFrame.width
        let xMax = pageFrame.minX + xMaxN * pageFrame.width
        let yMin = pageFrame.minY + yMinN * pageFrame.height
        let yMax = pageFrame.minY + yMaxN * pageFrame.height
        guard screenPoint.x >= xMin - tolerancePt, screenPoint.x <= xMax + tolerancePt,
              screenPoint.y >= yMin - tolerancePt, screenPoint.y <= yMax + tolerancePt else {
            return false
        }
        for r in 0...table.rowCount {
            let y = pageFrame.minY + table.rowPositions[r] * pageFrame.height
            if abs(screenPoint.y - y) <= tolerancePt &&
               screenPoint.x >= xMin - tolerancePt && screenPoint.x <= xMax + tolerancePt {
                return true
            }
        }
        for c in 0...table.columnCount {
            let x = pageFrame.minX + table.columnPositions[c] * pageFrame.width
            if abs(screenPoint.x - x) <= tolerancePt &&
               screenPoint.y >= yMin - tolerancePt && screenPoint.y <= yMax + tolerancePt {
                return true
            }
        }
        return false
    }

    // MARK: - Compatible Content, Obstacles & Cell Ownership

    /// Returns whether `stroke` interacts with tables (either as cell content or outside obstacle).
    /// Sticky Notes and note children are excluded; OTHER tables ARE obstacles!
    static func isTableCompatible(_ stroke: InkStroke, excludingTableID: UUID) -> Bool {
        if stroke.id == excludingTableID { return false }
        if stroke.isNote || stroke.noteParent != nil { return false }
        return true
    }

    /// Normalized page-space bounding box of any stroke (including tables, images, text, shapes, ink).
    static func strokeBounds(_ stroke: InkStroke) -> CGRect? {
        if stroke.isTable, let td = stroke.tableData {
            let b = td.bounds
            return b.isEmpty ? nil : b
        }
        return SelectionGeometry.bounds(of: [stroke], visualTextBounds: true)
    }

    /// Determines if `stroke` belongs inside a specific cell `(row, col)` of `table`
    /// using a strict majority-inside rule (other tables are NEVER owned as cell contents —
    /// tables always act as solid outside obstacles to one another).
    static func ownedCell(of stroke: InkStroke, in table: TableData) -> (row: Int, col: Int)? {
        if stroke.isTable { return nil }
        let tBounds = table.bounds
        guard tBounds.width > 1e-6, tBounds.height > 1e-6 else { return nil }

        if stroke.isImage || stroke.isText {
            guard let sBounds = strokeBounds(stroke), sBounds.intersects(tBounds) else { return nil }
            let totalArea = max(1e-7, sBounds.width * sBounds.height)
            var bestCell: (Int, Int)?
            var bestArea: CGFloat = 0
            var insideArea: CGFloat = 0
            for r in 0..<table.rowCount {
                for c in 0..<table.columnCount {
                    let inter = sBounds.intersection(table.cellRect(row: r, column: c))
                    if !inter.isNull && !inter.isEmpty {
                        let a = inter.width * inter.height
                        insideArea += a
                        if a > bestArea { bestArea = a; bestCell = (r, c) }
                    }
                }
            }
            if insideArea >= totalArea * 0.50, let best = bestCell {
                return best
            }
            return nil
        }

        let pts: [CGPoint]
        if let shape = stroke.shape {
            pts = shape.points()
        } else {
            pts = stroke.samples.map(\.point)
        }
        guard !pts.isEmpty else { return nil }
        var cellCounts: [Int: Int] = [:]
        var insideCount = 0
        for p in pts {
            guard tBounds.contains(p) else { continue }
            var cIdx = table.columnCount - 1
            for c in 0..<table.columnCount {
                if p.x <= table.columnPositions[c + 1] { cIdx = c; break }
            }
            var rIdx = table.rowCount - 1
            for r in 0..<table.rowCount {
                if p.y <= table.rowPositions[r + 1] { rIdx = r; break }
            }
            insideCount += 1
            cellCounts[rIdx * 64 + cIdx, default: 0] += 1
        }
        guard insideCount * 2 >= pts.count,
              let best = cellCounts.max(by: { $0.value < $1.value }) else {
            return nil
        }
        return (best.key / 64, best.key % 64)
    }

    /// Captures a drag session snapshot for resizing or moving a table.
    static func beginDragSession(tableID: UUID,
                                 target: TableResizeDragTarget,
                                 startNormPoint: CGPoint,
                                 strokes: [InkStroke]) -> TableDragSession? {
        guard let tableStroke = strokes.first(where: { $0.id == tableID }),
              let table = tableStroke.tableData else { return nil }
        var cellContents: [UUID: (row: Int, col: Int, bounds: CGRect)] = [:]
        var obstacles: [CGRect] = []
        for s in strokes where isTableCompatible(s, excludingTableID: tableID) {
            guard let b = strokeBounds(s) else { continue }
            if let cell = ownedCell(of: s, in: table) {
                cellContents[s.id] = (cell.row, cell.col, b)
            } else {
                obstacles.append(b)
            }
        }
        return TableDragSession(
            tableID: tableID,
            target: target,
            startNormPoint: startNormPoint,
            initialTable: table,
            initialWidthMM: tableStroke.appearance.widthMM,
            initialStrokes: strokes,
            cellContents: cellContents,
            obstacleBounds: obstacles,
            lastValidBounds: table.bounds)
    }

    /// Collects all compatible outside obstacle bounds (including other tables) relative to `tableID`.
    static func outsideObstacleBounds(forTableID tableID: UUID?,
                                      table: TableData?,
                                      in strokes: [InkStroke]) -> [CGRect] {
        var result: [CGRect] = []
        for s in strokes {
            if let tid = tableID, !isTableCompatible(s, excludingTableID: tid) { continue }
            if tableID == nil && (s.isNote || s.noteParent != nil) { continue }
            if let table, ownedCell(of: s, in: table) != nil { continue }
            if let b = strokeBounds(s) { result.append(b) }
        }
        return result
    }

    private static func collides(_ rect: CGRect, with obstacles: [CGRect]) -> Bool {
        let padded = rect.insetBy(dx: -obstacleGapNorm, dy: -obstacleGapNorm)
        for obs in obstacles {
            if padded.intersects(obs) { return true }
        }
        return false
    }

    /// Minimum required width for column `c` so none of its cell contents exceed the right cell edge
    /// when cell contents remain rigidly top-left anchored.
    /// V101 (#6f): NEVER exceed the drag-start column width (`initColW`) so starting a drag on an
    /// already over-tight table (e.g. a stroke crossing a table line) NEVER jumps larger!
    private static func minimumWidthForColumn(_ c: Int, session: TableDragSession) -> CGFloat {
        let initColLeft = session.initialTable.columnPositions[c]
        let initColWidth = max(1e-5, session.initialTable.columnPositions[c + 1] - initColLeft)
        var req = minColumnWidthNorm
        for (_, info) in session.cellContents where info.col == c {
            let rightExtent = (info.bounds.maxX - initColLeft) + contentCellPaddingNorm
            if rightExtent > req { req = rightExtent }
        }
        return min(req, initColWidth)
    }

    /// Minimum required height for row `r` so none of its cell contents exceed the bottom cell edge
    /// when cell contents remain rigidly top-left anchored.
    /// V101 (#6f): NEVER exceed the drag-start row height (`initRowH`) so an already over-tight
    /// table NEVER jumps larger on drag start!
    private static func minimumHeightForRow(_ r: Int, session: TableDragSession) -> CGFloat {
        let initRowTop = session.initialTable.rowPositions[r]
        let initRowHeight = max(1e-5, session.initialTable.rowPositions[r + 1] - initRowTop)
        var req = minRowHeightNorm
        for (_, info) in session.cellContents where info.row == r {
            let bottomExtent = (info.bounds.maxY - initRowTop) + contentCellPaddingNorm
            if bottomExtent > req { req = bottomExtent }
        }
        return min(req, initRowHeight)
    }

    /// Translates every owned cell stroke rigidly by its cell's top-left delta (ZERO scaling of contents!)
    /// and writes the updated `TableData` + `widthMM` onto the table stroke.
    private static func applyTableAndCellShifts(newTable: TableData,
                                                newWidthMM: Double,
                                                session: TableDragSession) -> [InkStroke] {
        var strokes = session.initialStrokes
        for i in strokes.indices {
            if strokes[i].id == session.tableID {
                strokes[i].tableData = newTable
                strokes[i].appearance.widthMM = max(minWidthMM, min(maxWidthMM, newWidthMM))
            } else if let info = session.cellContents[strokes[i].id],
                      info.col < newTable.columnCount, info.row < newTable.rowCount {
                let dx = newTable.columnPositions[info.col] - session.initialTable.columnPositions[info.col]
                let dy = newTable.rowPositions[info.row] - session.initialTable.rowPositions[info.row]
                if abs(dx) > 1e-6 || abs(dy) > 1e-6 {
                    strokes[i] = SelectionGeometry.translated(strokes[i], dx: dx, dy: dy)
                }
            }
        }
        return strokes
    }

    // MARK: - Live Drag Evaluation (Corners, Edges, Green Dots, Move + Leapfrog)

    static func evaluateDrag(session: inout TableDragSession,
                             currentNormPoint: CGPoint) -> TableDragOutcome {
        switch session.target {
        case .corner(let cornerIdx):
            return evaluateOuterBoxResize(session: session, handleIndex: cornerIdx,
                                          scalesThickness: true, currentNormPoint: currentNormPoint)
        case .edge(let edgeIdx):
            return evaluateOuterBoxResize(session: session, handleIndex: edgeIdx,
                                          scalesThickness: false, currentNormPoint: currentNormPoint)
        case .dividerDot(let dot):
            return evaluateDividerDotDrag(session: session, dot: dot,
                                          currentNormPoint: currentNormPoint)
        case .moveLine:
            return evaluateTableMove(session: &session, currentNormPoint: currentNormPoint)
        }
    }

    /// Evaluates outer resize bounding box corner (0..3, proportional thickness scaling)
    /// or edge (4..7, uniform column/row scaling, fixed thickness).
    /// Respects BOTH inside cell-content shrinking limits AND outside obstacle + page limits!
    private static func evaluateOuterBoxResize(session: TableDragSession,
                                               handleIndex: Int,
                                               scalesThickness: Bool,
                                               currentNormPoint: CGPoint) -> TableDragOutcome {
        let initT = session.initialTable
        let initB = initT.bounds
        let dx = currentNormPoint.x - session.startNormPoint.x
        let dy = currentNormPoint.y - session.startNormPoint.y

        // Determine which sides move for this handle:
        // Corners: 0=TL, 1=TR, 2=BR, 3=BL; Edges: 4=Top, 5=Bottom, 6=Left, 7=Right.
        let movesLeft = (handleIndex == 0 || handleIndex == 3 || handleIndex == 6)
        let movesRight = (handleIndex == 1 || handleIndex == 2 || handleIndex == 7)
        let movesTop = (handleIndex == 0 || handleIndex == 1 || handleIndex == 4)
        let movesBottom = (handleIndex == 2 || handleIndex == 3 || handleIndex == 5)

        // Compute minimum uniform scaleX & scaleY allowed by cell contents (no cell content may overflow).
        var minScaleX: CGFloat = 0.01
        for c in 0..<initT.columnCount {
            let initW = max(1e-5, initT.columnPositions[c + 1] - initT.columnPositions[c])
            let reqW = minimumWidthForColumn(c, session: session)
            minScaleX = max(minScaleX, reqW / initW)
        }
        var minScaleY: CGFloat = 0.01
        for r in 0..<initT.rowCount {
            let initH = max(1e-5, initT.rowPositions[r + 1] - initT.rowPositions[r])
            let reqH = minimumHeightForRow(r, session: session)
            minScaleY = max(minScaleY, reqH / initH)
        }

        // Compute raw desired target bounds clamped to page & inside-content limits.
        var desiredMinX = initB.minX + (movesLeft ? dx : 0)
        var desiredMaxX = initB.maxX + (movesRight ? dx : 0)
        var desiredMinY = initB.minY + (movesTop ? dy : 0)
        var desiredMaxY = initB.maxY + (movesBottom ? dy : 0)

        let minTotalW = initB.width * minScaleX
        let minTotalH = initB.height * minScaleY

        if movesLeft {
            desiredMinX = max(pageMarginNorm, min(initB.maxX - minTotalW, desiredMinX))
        }
        if movesRight {
            desiredMaxX = min(1 - pageMarginNorm, max(initB.minX + minTotalW, desiredMaxX))
        }
        if movesTop {
            desiredMinY = max(pageMarginNorm, min(initB.maxY - minTotalH, desiredMinY))
        }
        if movesBottom {
            desiredMaxY = min(1 - pageMarginNorm, max(initB.minY + minTotalH, desiredMaxY))
        }

        // For corner handles, keep aspect-proportional scaling when dragging diagonally,
        // or allow free corner resizing? Wait: standard Lasso corner resize in GoodNotes
        // scales proportionally! Wait: check whether corner resize keeps aspect ratio:
        // "an den 4 ecken kann man die gesamte Tabelle proportional inklusive Strichstärke
        // vergrößern oder verkleinern"! YES — strictly proportional aspect ratio!
        if scalesThickness {
            let rawSX = max(minScaleX, (desiredMaxX - desiredMinX) / max(1e-5, initB.width))
            let rawSY = max(minScaleY, (desiredMaxY - desiredMinY) / max(1e-5, initB.height))
            // Pick the axis with larger visual pull while clamping >= max(minScaleX, minScaleY)
            // and inside page bounds!
            var maxPageScale = CGFloat.greatestFiniteMagnitude
            if movesLeft { maxPageScale = min(maxPageScale, (initB.maxX - pageMarginNorm) / max(1e-5, initB.width)) }
            if movesRight { maxPageScale = min(maxPageScale, (1 - pageMarginNorm - initB.minX) / max(1e-5, initB.width)) }
            if movesTop { maxPageScale = min(maxPageScale, (initB.maxY - pageMarginNorm) / max(1e-5, initB.height)) }
            if movesBottom { maxPageScale = min(maxPageScale, (1 - pageMarginNorm - initB.minY) / max(1e-5, initB.height)) }

            let minPropScale = max(minScaleX, minScaleY)
            let chosen = max(minPropScale, min(maxPageScale, (rawSX + rawSY) * 0.5))
            let targetW = initB.width * chosen
            let targetH = initB.height * chosen
            if movesLeft { desiredMinX = initB.maxX - targetW } else { desiredMaxX = initB.minX + targetW }
            if movesTop { desiredMinY = initB.maxY - targetH } else { desiredMaxY = initB.minY + targetH }
        }

        func rectAt(t: CGFloat) -> CGRect {
            let x0 = initB.minX + (desiredMinX - initB.minX) * t
            let x1 = initB.maxX + (desiredMaxX - initB.maxX) * t
            let y0 = initB.minY + (desiredMinY - initB.minY) * t
            let y1 = initB.maxY + (desiredMaxY - initB.maxY) * t
            return CGRect(x: x0, y: y0, width: max(1e-5, x1 - x0), height: max(1e-5, y1 - y0))
        }

        // Stop cleanly at any colliding outside obstacle (binary search exact contact fraction t in [0, 1]).
        var validRect = rectAt(t: 1.0)
        if collides(validRect, with: session.obstacleBounds) {
            var lo: CGFloat = 0
            var hi: CGFloat = 1
            for _ in 0..<14 {
                let mid = (lo + hi) * 0.5
                if collides(rectAt(t: mid), with: session.obstacleBounds) {
                    hi = mid
                } else {
                    lo = mid
                }
            }
            validRect = rectAt(t: lo)
        }

        // Build uniformly scaled column & row positions inside `validRect`.
        let scaleX = validRect.width / max(1e-5, initB.width)
        let scaleY = validRect.height / max(1e-5, initB.height)
        let newCols = initT.columnPositions.map { validRect.minX + ($0 - initB.minX) * scaleX }
        let newRows = initT.rowPositions.map { validRect.minY + ($0 - initB.minY) * scaleY }
        let newTable = TableData(columnPositions: newCols, rowPositions: newRows)
        let newWidthMM: Double
        if scalesThickness {
            let uniformScale = Double(sqrt(max(0.01, scaleX * scaleY)))
            newWidthMM = max(minWidthMM, min(maxWidthMM, session.initialWidthMM * uniformScale))
        } else {
            newWidthMM = session.initialWidthMM
        }
        let updated = applyTableAndCellShifts(newTable: newTable, newWidthMM: newWidthMM, session: session)
        return TableDragOutcome(
            updatedStrokes: updated,
            updatedTable: newTable,
            updatedWidthMM: newWidthMM,
            deleteHighlightRect: nil,
            deleteAxis: nil,
            deleteCellIndex: nil)
    }

    /// Evaluates dragging one green circular divider dot (`lineIndex >= 1`).
    /// - Adjusts column `lineIndex - 1` (or row `lineIndex - 1`), shifting subsequent columns/rows rigidly.
    /// - Clamps against inside cell contents AND outside obstacles / page bounds.
    /// - If dragged past the preceding column/row line (and count > 1), triggers red Drag-to-Delete state!
    private static func evaluateDividerDotDrag(session: TableDragSession,
                                               dot: TableDividerDot,
                                               currentNormPoint: CGPoint) -> TableDragOutcome {
        let initT = session.initialTable
        let initB = initT.bounds

        switch dot.axis {
        case .vertical:
            let c = dot.lineIndex // 1...columnCount
            guard c >= 1, c <= initT.columnCount else {
                return TableDragOutcome(updatedStrokes: session.initialStrokes, updatedTable: initT,
                                        updatedWidthMM: session.initialWidthMM,
                                        deleteHighlightRect: nil, deleteAxis: nil, deleteCellIndex: nil)
            }
            let prevX = initT.columnPositions[c - 1]
            let initLineX = initT.columnPositions[c]
            let rawX = initLineX + (currentNormPoint.x - session.startNormPoint.x)

            // Drag-to-Delete trigger: dragging past the previous vertical line when > 1 column!
            if initT.canRemoveColumn && rawX < prevX {
                let colRect = CGRect(x: prevX, y: initB.minY,
                                     width: initLineX - prevX, height: initB.height)
                return TableDragOutcome(
                    updatedStrokes: session.initialStrokes,
                    updatedTable: initT,
                    updatedWidthMM: session.initialWidthMM,
                    deleteHighlightRect: colRect,
                    deleteAxis: .vertical,
                    deleteCellIndex: c - 1)
            }

            let minW = minimumWidthForColumn(c - 1, session: session)
            let minTargetX = prevX + minW
            let maxDeltaByPage = (1 - pageMarginNorm) - initB.maxX
            let desiredDelta = max(minTargetX - initLineX, min(maxDeltaByPage, rawX - initLineX))

            func buildTable(delta: CGFloat) -> TableData {
                var cols = initT.columnPositions
                for i in c...initT.columnCount { cols[i] += delta }
                return TableData(columnPositions: cols, rowPositions: initT.rowPositions)
            }

            // Clamp expansion cleanly against outside obstacles!
            var finalDelta = desiredDelta
            if finalDelta > 0 && collides(buildTable(delta: finalDelta).bounds, with: session.obstacleBounds) {
                var lo: CGFloat = 0
                var hi: CGFloat = finalDelta
                for _ in 0..<14 {
                    let mid = (lo + hi) * 0.5
                    if collides(buildTable(delta: mid).bounds, with: session.obstacleBounds) {
                        hi = mid
                    } else {
                        lo = mid
                    }
                }
                finalDelta = lo
            }

            let newTable = buildTable(delta: finalDelta)
            let updated = applyTableAndCellShifts(newTable: newTable,
                                                  newWidthMM: session.initialWidthMM,
                                                  session: session)
            return TableDragOutcome(
                updatedStrokes: updated,
                updatedTable: newTable,
                updatedWidthMM: session.initialWidthMM,
                deleteHighlightRect: nil,
                deleteAxis: nil,
                deleteCellIndex: nil)

        case .horizontal:
            let r = dot.lineIndex // 1...rowCount
            guard r >= 1, r <= initT.rowCount else {
                return TableDragOutcome(updatedStrokes: session.initialStrokes, updatedTable: initT,
                                        updatedWidthMM: session.initialWidthMM,
                                        deleteHighlightRect: nil, deleteAxis: nil, deleteCellIndex: nil)
            }
            let prevY = initT.rowPositions[r - 1]
            let initLineY = initT.rowPositions[r]
            let rawY = initLineY + (currentNormPoint.y - session.startNormPoint.y)

            // Drag-to-Delete trigger: dragging past the previous horizontal line when > 1 row!
            if initT.canRemoveRow && rawY < prevY {
                let rowRect = CGRect(x: initB.minX, y: prevY,
                                     width: initB.width, height: initLineY - prevY)
                return TableDragOutcome(
                    updatedStrokes: session.initialStrokes,
                    updatedTable: initT,
                    updatedWidthMM: session.initialWidthMM,
                    deleteHighlightRect: rowRect,
                    deleteAxis: .horizontal,
                    deleteCellIndex: r - 1)
            }

            let minH = minimumHeightForRow(r - 1, session: session)
            let minTargetY = prevY + minH
            let maxDeltaByPage = (1 - pageMarginNorm) - initB.maxY
            let desiredDelta = max(minTargetY - initLineY, min(maxDeltaByPage, rawY - initLineY))

            func buildTable(delta: CGFloat) -> TableData {
                var rows = initT.rowPositions
                for i in r...initT.rowCount { rows[i] += delta }
                return TableData(columnPositions: initT.columnPositions, rowPositions: rows)
            }

            var finalDelta = desiredDelta
            if finalDelta > 0 && collides(buildTable(delta: finalDelta).bounds, with: session.obstacleBounds) {
                var lo: CGFloat = 0
                var hi: CGFloat = finalDelta
                for _ in 0..<14 {
                    let mid = (lo + hi) * 0.5
                    if collides(buildTable(delta: mid).bounds, with: session.obstacleBounds) {
                        hi = mid
                    } else {
                        lo = mid
                    }
                }
                finalDelta = lo
            }

            let newTable = buildTable(delta: finalDelta)
            let updated = applyTableAndCellShifts(newTable: newTable,
                                                  newWidthMM: session.initialWidthMM,
                                                  session: session)
            return TableDragOutcome(
                updatedStrokes: updated,
                updatedTable: newTable,
                updatedWidthMM: session.initialWidthMM,
                deleteHighlightRect: nil,
                deleteAxis: nil,
                deleteCellIndex: nil)
        }
    }

    /// Evaluates moving a table (in Resize Mode via free line OR in Normal Lasso Mode):
    /// - Moves the table & its cell contents together.
    /// - Stops smoothly at outside compatible obstacles & other tables (sliding along edges).
    /// - **Leapfrog exception:** if dragged far enough past an obstacle that the raw target rect
    ///   has ZERO collisions on the far side, jumps directly across the obstacle to that free spot!
    static func evaluateTableMove(session: inout TableDragSession,
                                  currentNormPoint: CGPoint) -> TableDragOutcome {
        let initT = session.initialTable
        let initB = initT.bounds
        let rawDx = currentNormPoint.x - session.startNormPoint.x
        let rawDy = currentNormPoint.y - session.startNormPoint.y

        let clampedMinX = max(pageMarginNorm, min(1 - pageMarginNorm - initB.width, initB.minX + rawDx))
        let clampedMinY = max(pageMarginNorm, min(1 - pageMarginNorm - initB.height, initB.minY + rawDy))
        let targetRect = CGRect(x: clampedMinX, y: clampedMinY, width: initB.width, height: initB.height)

        let chosenRect: CGRect
        if !collides(targetRect, with: session.obstacleBounds) {
            // Free target (includes Leapfrog cleanly past an obstacle!)
            chosenRect = targetRect
        } else {
            // Slide smoothly from `lastValidBounds` toward `targetRect`, stopping flush at obstacle!
            let startRect = session.lastValidBounds
            func lerpRect(_ t: CGFloat) -> CGRect {
                CGRect(x: startRect.minX + (targetRect.minX - startRect.minX) * t,
                       y: startRect.minY + (targetRect.minY - startRect.minY) * t,
                       width: initB.width, height: initB.height)
            }
            var lo: CGFloat = 0
            var hi: CGFloat = 1
            for _ in 0..<14 {
                let mid = (lo + hi) * 0.5
                if collides(lerpRect(mid), with: session.obstacleBounds) {
                    hi = mid
                } else {
                    lo = mid
                }
            }
            var best = lerpRect(lo)
            // Allow smooth axis-aligned sliding along the obstacle's edge!
            let slideX = CGRect(x: targetRect.minX, y: best.minY, width: initB.width, height: initB.height)
            if !collides(slideX, with: session.obstacleBounds) {
                best = slideX
            } else {
                var xLo: CGFloat = 0, xHi: CGFloat = 1
                for _ in 0..<10 {
                    let mid = (xLo + xHi) * 0.5
                    let r = CGRect(x: best.minX + (targetRect.minX - best.minX) * mid,
                                   y: best.minY, width: initB.width, height: initB.height)
                    if collides(r, with: session.obstacleBounds) { xHi = mid } else { xLo = mid }
                }
                best = CGRect(x: best.minX + (targetRect.minX - best.minX) * xLo,
                              y: best.minY, width: initB.width, height: initB.height)
            }
            let slideY = CGRect(x: best.minX, y: targetRect.minY, width: initB.width, height: initB.height)
            if !collides(slideY, with: session.obstacleBounds) {
                best = slideY
            } else {
                var yLo: CGFloat = 0, yHi: CGFloat = 1
                for _ in 0..<10 {
                    let mid = (yLo + yHi) * 0.5
                    let r = CGRect(x: best.minX,
                                   y: best.minY + (targetRect.minY - best.minY) * mid,
                                   width: initB.width, height: initB.height)
                    if collides(r, with: session.obstacleBounds) { yHi = mid } else { yLo = mid }
                }
                best = CGRect(x: best.minX,
                              y: best.minY + (targetRect.minY - best.minY) * yLo,
                              width: initB.width, height: initB.height)
            }
            chosenRect = best
        }

        session.lastValidBounds = chosenRect
        let finalDx = chosenRect.minX - initB.minX
        let finalDy = chosenRect.minY - initB.minY
        let newTable = initT.translated(dx: finalDx, dy: finalDy)
        let updated = applyTableAndCellShifts(newTable: newTable,
                                              newWidthMM: session.initialWidthMM,
                                              session: session)
        return TableDragOutcome(
            updatedStrokes: updated,
            updatedTable: newTable,
            updatedWidthMM: session.initialWidthMM,
            deleteHighlightRect: nil,
            deleteAxis: nil,
            deleteCellIndex: nil)
    }

    // MARK: - Add & Delete Column / Row Actions

    /// Appends 1 column on the right edge if `columnCount < 25` and there is obstacle-free page space.
    static func appendColumn(tableID: UUID, in strokes: [InkStroke]) -> [InkStroke]? {
        guard let idx = strokes.firstIndex(where: { $0.id == tableID }),
              let table = strokes[idx].tableData,
              table.canAddColumn else { return nil }
        let obstacles = outsideObstacleBounds(forTableID: tableID, table: table, in: strokes)
        let curB = table.bounds
        let maxAvailW = (1 - pageMarginNorm) - curB.maxX
        guard maxAvailW >= minColumnWidthNorm else { return nil }
        let desiredAdd = min(table.averageColumnWidth, maxAvailW)

        // Binary-search max non-colliding added width up to `desiredAdd`.
        func candidateRect(addW: CGFloat) -> CGRect {
            CGRect(x: curB.minX, y: curB.minY, width: curB.width + addW, height: curB.height)
        }
        var addW = desiredAdd
        if collides(candidateRect(addW: addW), with: obstacles) {
            var lo: CGFloat = 0, hi: CGFloat = desiredAdd
            for _ in 0..<14 {
                let mid = (lo + hi) * 0.5
                if collides(candidateRect(addW: mid), with: obstacles) { hi = mid } else { lo = mid }
            }
            addW = lo
        }
        guard addW >= minColumnWidthNorm else { return nil }

        var newCols = table.columnPositions
        newCols.append(curB.maxX + addW)
        var updated = strokes
        updated[idx].tableData = TableData(columnPositions: newCols, rowPositions: table.rowPositions)
        return updated
    }

    /// Appends 1 row on the bottom edge if `rowCount < 25` and there is obstacle-free page space.
    static func appendRow(tableID: UUID, in strokes: [InkStroke]) -> [InkStroke]? {
        guard let idx = strokes.firstIndex(where: { $0.id == tableID }),
              let table = strokes[idx].tableData,
              table.canAddRow else { return nil }
        let obstacles = outsideObstacleBounds(forTableID: tableID, table: table, in: strokes)
        let curB = table.bounds
        let maxAvailH = (1 - pageMarginNorm) - curB.maxY
        guard maxAvailH >= minRowHeightNorm else { return nil }
        let desiredAdd = min(table.averageRowHeight, maxAvailH)

        func candidateRect(addH: CGFloat) -> CGRect {
            CGRect(x: curB.minX, y: curB.minY, width: curB.width, height: curB.height + addH)
        }
        var addH = desiredAdd
        if collides(candidateRect(addH: addH), with: obstacles) {
            var lo: CGFloat = 0, hi: CGFloat = desiredAdd
            for _ in 0..<14 {
                let mid = (lo + hi) * 0.5
                if collides(candidateRect(addH: mid), with: obstacles) { hi = mid } else { lo = mid }
            }
            addH = lo
        }
        guard addH >= minRowHeightNorm else { return nil }

        var newRows = table.rowPositions
        newRows.append(curB.maxY + addH)
        var updated = strokes
        updated[idx].tableData = TableData(columnPositions: table.columnPositions, rowPositions: newRows)
        return updated
    }

    /// Deletes column `colIndex` (when `columnCount > 1`), removing strokes owned by that column
    /// and shifting subsequent columns & their contents left by the deleted column's width.
    static func deleteColumn(at colIndex: Int, session: TableDragSession) -> [InkStroke]? {
        let initT = session.initialTable
        guard initT.canRemoveColumn, colIndex >= 0, colIndex < initT.columnCount else { return nil }
        let removedW = initT.columnPositions[colIndex + 1] - initT.columnPositions[colIndex]
        var newCols: [CGFloat] = []
        for i in 0...initT.columnCount {
            if i == colIndex + 1 { continue }
            newCols.append(i > colIndex + 1 ? initT.columnPositions[i] - removedW : initT.columnPositions[i])
        }
        let newTable = TableData(columnPositions: newCols, rowPositions: initT.rowPositions)

        var result: [InkStroke] = []
        result.reserveCapacity(session.initialStrokes.count)
        for s in session.initialStrokes {
            if s.id == session.tableID {
                var copy = s
                copy.tableData = newTable
                result.append(copy)
            } else if let info = session.cellContents[s.id] {
                if info.col == colIndex {
                    continue // Delete contents inside the removed column
                } else if info.col > colIndex {
                    result.append(SelectionGeometry.translated(s, dx: -removedW, dy: 0))
                } else {
                    result.append(s)
                }
            } else {
                result.append(s)
            }
        }
        return result
    }

    /// Deletes row `rowIndex` (when `rowCount > 1`), removing strokes owned by that row
    /// and shifting subsequent rows & their contents up by the deleted row's height.
    static func deleteRow(at rowIndex: Int, session: TableDragSession) -> [InkStroke]? {
        let initT = session.initialTable
        guard initT.canRemoveRow, rowIndex >= 0, rowIndex < initT.rowCount else { return nil }
        let removedH = initT.rowPositions[rowIndex + 1] - initT.rowPositions[rowIndex]
        var newRows: [CGFloat] = []
        for i in 0...initT.rowCount {
            if i == rowIndex + 1 { continue }
            newRows.append(i > rowIndex + 1 ? initT.rowPositions[i] - removedH : initT.rowPositions[i])
        }
        let newTable = TableData(columnPositions: initT.columnPositions, rowPositions: newRows)

        var result: [InkStroke] = []
        result.reserveCapacity(session.initialStrokes.count)
        for s in session.initialStrokes {
            if s.id == session.tableID {
                var copy = s
                copy.tableData = newTable
                result.append(copy)
            } else if let info = session.cellContents[s.id] {
                if info.row == rowIndex {
                    continue // Delete contents inside the removed row
                } else if info.row > rowIndex {
                    result.append(SelectionGeometry.translated(s, dx: 0, dy: -removedH))
                } else {
                    result.append(s)
                }
            } else {
                result.append(s)
            }
        }
        return result
    }

    // MARK: - Smart Copy/Paste Placement Search

    /// Finds the minimum-displacement non-colliding position on the page for pasting a table
    /// of size `tableSize` near `preferredCenter`. Returns the exact origin `(x, y)` or `nil`
    /// if no collision-free placement exists anywhere on the page.
    static func findFreePasteOrigin(tableSize: CGSize,
                                    preferredCenter: CGPoint,
                                    existingStrokes: [InkStroke]) -> CGPoint? {
        let maxW = 1 - 2 * pageMarginNorm
        let maxH = 1 - 2 * pageMarginNorm
        guard tableSize.width <= maxW, tableSize.height <= maxH else { return nil }

        let obstacles = outsideObstacleBounds(forTableID: nil, table: nil, in: existingStrokes)
        let minX = pageMarginNorm
        let maxX = 1 - pageMarginNorm - tableSize.width
        let minY = pageMarginNorm
        let maxY = 1 - pageMarginNorm - tableSize.height

        let desiredX = max(minX, min(maxX, preferredCenter.x - tableSize.width * 0.5))
        let desiredY = max(minY, min(maxY, preferredCenter.y - tableSize.height * 0.5))
        let desiredRect = CGRect(x: desiredX, y: desiredY, width: tableSize.width, height: tableSize.height)
        if !collides(desiredRect, with: obstacles) {
            return CGPoint(x: desiredX, y: desiredY)
        }

        // Dense coarse-to-fine grid search over the entire page sorted by physical distance
        // from `(desiredX, desiredY)` so the closest non-colliding spot always wins!
        let stepX: CGFloat = 0.015
        let stepY: CGFloat = 0.012
        var bestOrigin: CGPoint?
        var bestDistSq = CGFloat.greatestFiniteMagnitude
        let aspect = InkGeometry.pageAspect

        var y = minY
        while y <= maxY + 1e-5 {
            let cy = min(maxY, y)
            let dy = (cy - desiredY) * aspect
            let dySq = dy * dy
            if dySq < bestDistSq {
                var x = minX
                while x <= maxX + 1e-5 {
                    let cx = min(maxX, x)
                    let dx = cx - desiredX
                    let dSq = dx * dx + dySq
                    if dSq < bestDistSq {
                        let cand = CGRect(x: cx, y: cy, width: tableSize.width, height: tableSize.height)
                        if !collides(cand, with: obstacles) {
                            bestDistSq = dSq
                            bestOrigin = CGPoint(x: cx, y: cy)
                        }
                    }
                    x += stepX
                }
            }
            y += stepY
        }
        return bestOrigin
    }
}
