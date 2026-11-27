import CoreGraphics
import Foundation
import UIKit

/// V99 (#10): Persistent preferences for the Table tool ("Tabelle").
final class TablePreferences {
    static let shared = TablePreferences()
    static let didChangeNotification = Notification.Name("GoodNotesTablePreferencesDidChange")

    private enum Key {
        static let showOuterBorder = "goodnotes.table.showOuterBorder"
        static let autoShiftBehindContent = "goodnotes.table.autoShiftBehindContent"
        static let defaultColorHex = "goodnotes.table.defaultColorHex"
        static let autoThickness = "goodnotes.table.autoThickness"
        static let manualWidthMM = "goodnotes.table.manualWidthMM"
    }

    static let defaultShowOuterBorder = true
    static let defaultAutoShiftBehindContent = true
    static let defaultColor = "000000"
    static let defaultAutoThickness = true
    static let defaultManualWidthMM: Double = 0.45
    static let minWidthMM: Double = 0.10
    static let maxWidthMM: Double = 2.00

    private let defaults = UserDefaults.standard

    var showOuterBorder: Bool {
        didSet {
            guard showOuterBorder != oldValue else { return }
            defaults.set(showOuterBorder, forKey: Key.showOuterBorder)
            postChange()
        }
    }

    var autoShiftBehindContent: Bool {
        didSet {
            guard autoShiftBehindContent != oldValue else { return }
            defaults.set(autoShiftBehindContent, forKey: Key.autoShiftBehindContent)
            postChange()
        }
    }

    var defaultColorHex: String {
        didSet {
            guard defaultColorHex != oldValue else { return }
            defaults.set(defaultColorHex, forKey: Key.defaultColorHex)
            postChange()
        }
    }

    var autoThickness: Bool {
        didSet {
            guard autoThickness != oldValue else { return }
            defaults.set(autoThickness, forKey: Key.autoThickness)
            postChange()
        }
    }

    var manualWidthMM: Double {
        didSet {
            let clamped = max(Self.minWidthMM, min(Self.maxWidthMM, (manualWidthMM * 20).rounded() / 20))
            if abs(clamped - manualWidthMM) > 0.0001 {
                manualWidthMM = clamped
                return
            }
            guard abs(clamped - oldValue) > 0.0001 else { return }
            defaults.set(clamped, forKey: Key.manualWidthMM)
            postChange()
        }
    }

    var isDefault: Bool {
        showOuterBorder == Self.defaultShowOuterBorder &&
        autoShiftBehindContent == Self.defaultAutoShiftBehindContent &&
        defaultColorHex.uppercased() == Self.defaultColor &&
        autoThickness == Self.defaultAutoThickness &&
        abs(manualWidthMM - Self.defaultManualWidthMM) < 0.005
    }

    private init() {
        showOuterBorder = defaults.object(forKey: Key.showOuterBorder) as? Bool ?? Self.defaultShowOuterBorder
        autoShiftBehindContent = defaults.object(forKey: Key.autoShiftBehindContent) as? Bool ?? Self.defaultAutoShiftBehindContent
        defaultColorHex = defaults.string(forKey: Key.defaultColorHex) ?? Self.defaultColor
        autoThickness = defaults.object(forKey: Key.autoThickness) as? Bool ?? Self.defaultAutoThickness
        let savedWidth = defaults.object(forKey: Key.manualWidthMM) as? Double ?? Self.defaultManualWidthMM
        manualWidthMM = max(Self.minWidthMM, min(Self.maxWidthMM, (savedWidth * 20).rounded() / 20))
    }

    func reset() {
        showOuterBorder = Self.defaultShowOuterBorder
        autoShiftBehindContent = Self.defaultAutoShiftBehindContent
        defaultColorHex = Self.defaultColor
        autoThickness = Self.defaultAutoThickness
        manualWidthMM = Self.defaultManualWidthMM
        defaults.set(showOuterBorder, forKey: Key.showOuterBorder)
        defaults.set(autoShiftBehindContent, forKey: Key.autoShiftBehindContent)
        defaults.set(defaultColorHex, forKey: Key.defaultColorHex)
        defaults.set(autoThickness, forKey: Key.autoThickness)
        defaults.set(manualWidthMM, forKey: Key.manualWidthMM)
        postChange()
    }

    private func postChange() {
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }
}

/// V99 (#10): Normalized page-space grid geometry for an editable canvas table.
/// `columnPositions` has `columnCount + 1` strictly increasing X coordinates in page space;
/// `rowPositions` has `rowCount + 1` strictly increasing Y coordinates in page space.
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

/// Identifies one centered cell-edge pill grip on a selected table.
struct TableGrip: Equatable {
    enum Axis: Equatable {
        /// Horizontal cell border (controls row height & add/remove rows).
        case horizontal
        /// Vertical cell border (controls column width & add/remove columns).
        case vertical
    }

    let axis: Axis
    /// Gridline index: `0...rowCount` for `.horizontal`, `0...columnCount` for `.vertical`.
    let lineIndex: Int
    /// Cell index along the line: `0..<columnCount` for `.horizontal`, `0..<rowCount` for `.vertical`.
    let cellSpanIndex: Int
    /// Exact normalized page-space midpoint of this cell border segment.
    let normPoint: CGPoint

    var isVertical: Bool { axis == .vertical }
}

/// Classifies where an eligible page stroke lives relative to a specific table.
enum StrokeTableRelation: Equatable {
    case insideCell(row: Int, col: Int)
    case rightOfTable
    case belowTable
    case belowRightOfTable
    case outside
}

/// Snapshot captured at the start of a table grip drag so every frame computes exact
/// drift-free transforms and never re-classifies strokes mid-drag.
struct TableGripDragSession {
    let tableID: UUID
    let grip: TableGrip
    let startNormPoint: CGPoint
    let initialTable: TableData
    let initialStrokes: [InkStroke]
    let relations: [UUID: StrokeTableRelation]
}

enum TableGeometry {
    static let minGridCount = 2
    static let maxGridCount = 25
    static let minColumnWidthNorm: CGFloat = 0.022
    static let minRowHeightNorm: CGFloat = 0.014

    /// Builds a zoom-adapted table centered near `centerScreen` where every cell is 3× wider
    /// than tall (`cellWidthPt = 3 * cellHeightPt`) and border width stays within `0.10...2.00 mm`.
    static func makeTable(rows: Int,
                          columns: Int,
                          centerScreen: CGPoint,
                          pageFrame: CGRect,
                          visibleRect: CGRect) -> (table: TableData, widthMM: Double) {
        let r = max(minGridCount, min(maxGridCount, rows))
        let c = max(minGridCount, min(maxGridCount, columns))
        let pageW = max(1, pageFrame.width)
        let pageH = max(1, pageFrame.height)

        // Base on-screen cell height ~30 pt (so cell width ~90 pt at 3:1), gently scaled down
        // so large grids (e.g. 10x10) still fit comfortably inside the visible viewport & page.
        let maxScreenW = min(max(120, visibleRect.width * 0.72), pageW * 0.88)
        let maxScreenH = min(max(80, visibleRect.height * 0.58), pageH * 0.82)
        let desiredCellH: CGFloat = 30.0
        let cellHByW = maxScreenW / (CGFloat(c) * 3.0)
        let cellHByH = maxScreenH / CGFloat(r)
        let cellHeightPt = max(10.0, min(desiredCellH, min(cellHByW, cellHByH)))
        let cellWidthPt = cellHeightPt * 3.0

        var cellWNorm = cellWidthPt / pageW
        var cellHNorm = cellHeightPt / pageH

        // Clamp total normalized size inside the page with comfortable margins.
        let marginX: CGFloat = 0.03
        let marginY: CGFloat = 0.025
        let maxNormW = 1.0 - 2.0 * marginX
        let maxNormH = 1.0 - 2.0 * marginY
        let totalW = cellWNorm * CGFloat(c)
        let totalH = cellHNorm * CGFloat(r)
        if totalW > maxNormW || totalH > maxNormH {
            let fit = min(maxNormW / max(1e-4, totalW), maxNormH / max(1e-4, totalH))
            cellWNorm *= fit
            cellHNorm *= fit
        }

        let finalW = cellWNorm * CGFloat(c)
        let finalH = cellHNorm * CGFloat(r)
        let centerNormX = (centerScreen.x - pageFrame.minX) / pageW
        let centerNormY = (centerScreen.y - pageFrame.minY) / pageH
        let minX = max(marginX, min(1.0 - marginX - finalW, centerNormX - finalW * 0.5))
        let minY = max(marginY, min(1.0 - marginY - finalH, centerNormY - finalH * 0.5))

        let cols = (0...c).map { minX + CGFloat($0) * cellWNorm }
        let rowsArr = (0...r).map { minY + CGFloat($0) * cellHNorm }

        let prefs = TablePreferences.shared
        let widthMM: Double
        if prefs.autoThickness {
            // Adapt border thickness cleanly to current zoom (target ~1.45 screen pt),
            // strictly clamped to [0.10 mm, 2.00 mm] matching the pen width bounds.
            let desiredScreenLinePt = max(1.0, min(2.0, cellHeightPt * 0.055))
            let rawMM = Double(desiredScreenLinePt / pageW * 148.0)
            let quantized = (rawMM * 20.0).rounded() / 20.0
            widthMM = max(TablePreferences.minWidthMM, min(TablePreferences.maxWidthMM, quantized))
        } else {
            widthMM = max(TablePreferences.minWidthMM, min(TablePreferences.maxWidthMM, prefs.manualWidthMM))
        }
        return (TableData(columnPositions: cols, rowPositions: rowsArr), widthMM)
    }

    /// Creates a table `InkStroke` ready to append to `page.strokes`.
    static func makeStroke(table: TableData, colorHex: String, widthMM: Double) -> InkStroke {
        let appearance = InkAppearance(
            color: colorHex,
            widthMM: max(TablePreferences.minWidthMM, min(TablePreferences.maxWidthMM, widthMM)),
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

    /// Returns one centered pill grip on EVERY border segment of EVERY cell
    /// (deduplicated across shared interior borders).
    static func allGrips(for table: TableData) -> [TableGrip] {
        guard table.rowCount >= 1, table.columnCount >= 1 else { return [] }
        var grips: [TableGrip] = []
        grips.reserveCapacity((table.rowCount + 1) * table.columnCount +
                              (table.columnCount + 1) * table.rowCount)
        // Horizontal borders (control rows)
        for r in 0...table.rowCount {
            let y = table.rowPositions[r]
            for c in 0..<table.columnCount {
                let midX = (table.columnPositions[c] + table.columnPositions[c + 1]) * 0.5
                grips.append(TableGrip(axis: .horizontal, lineIndex: r, cellSpanIndex: c,
                                       normPoint: CGPoint(x: midX, y: y)))
            }
        }
        // Vertical borders (control columns)
        for c in 0...table.columnCount {
            let x = table.columnPositions[c]
            for r in 0..<table.rowCount {
                let midY = (table.rowPositions[r] + table.rowPositions[r + 1]) * 0.5
                grips.append(TableGrip(axis: .vertical, lineIndex: c, cellSpanIndex: r,
                                       normPoint: CGPoint(x: x, y: midY)))
            }
        }
        return grips
    }

    /// Builds the vector `CGPath` of all rendered gridlines in `frame`.
    static func gridPath(for table: TableData, showOuterBorder: Bool, in frame: CGRect) -> CGPath {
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

        let rowRange = showOuterBorder ? (0...table.rowCount) : (1...(max(1, table.rowCount - 1)))
        if showOuterBorder || table.rowCount > 1 {
            for r in rowRange {
                let y = frame.minY + table.rowPositions[r] * frame.height
                path.move(to: CGPoint(x: xMin, y: y))
                path.addLine(to: CGPoint(x: xMax, y: y))
            }
        }
        let colRange = showOuterBorder ? (0...table.columnCount) : (1...(max(1, table.columnCount - 1)))
        if showOuterBorder || table.columnCount > 1 {
            for c in colRange {
                let x = frame.minX + table.columnPositions[c] * frame.width
                path.move(to: CGPoint(x: x, y: yMin))
                path.addLine(to: CGPoint(x: x, y: yMax))
            }
        }
        return path
    }

    /// Draws a table crisply into a Core Graphics context (exports, screenshots, non-PK fallback).
    static func drawTable(_ table: TableData,
                          appearance: InkAppearance,
                          showOuterBorder: Bool,
                          in ctx: CGContext,
                          frame: CGRect) {
        let path = gridPath(for: table, showOuterBorder: showOuterBorder, in: frame)
        let width = max(0.5, frame.width * CGFloat(max(TablePreferences.minWidthMM, appearance.widthMM)) / 148.0)
        ctx.saveGState()
        ctx.setStrokeColor(PenPalette.color(appearance.color).cgColor)
        ctx.setLineWidth(width)
        ctx.setLineCap(.square)
        ctx.setLineJoin(.miter)
        ctx.setLineDash(phase: 0, lengths: [])
        ctx.addPath(path)
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// Hit-tests whether a screen point lies directly on a line of `table`.
    /// When `includeHiddenOuter` is false and `showOuterBorder` is false, only visible interior
    /// lines respond to tap-to-select; while already selected, all lines respond to drag-move.
    static func hitTestLine(screenPoint: CGPoint,
                            table: TableData,
                            pageFrame: CGRect,
                            showOuterBorder: Bool,
                            includeHiddenOuter: Bool = false,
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
        let includeOuter = showOuterBorder || includeHiddenOuter
        if includeOuter || table.rowCount > 1 {
            let rStart = includeOuter ? 0 : 1
            let rEnd = includeOuter ? table.rowCount : (table.rowCount - 1)
            for r in rStart...rEnd {
                let y = pageFrame.minY + table.rowPositions[r] * pageFrame.height
                if abs(screenPoint.y - y) <= tolerancePt &&
                   screenPoint.x >= xMin - tolerancePt && screenPoint.x <= xMax + tolerancePt {
                    return true
                }
            }
        }
        if includeOuter || table.columnCount > 1 {
            let cStart = includeOuter ? 0 : 1
            let cEnd = includeOuter ? table.columnCount : (table.columnCount - 1)
            for c in cStart...cEnd {
                let x = pageFrame.minX + table.columnPositions[c] * pageFrame.width
                if abs(screenPoint.x - x) <= tolerancePt &&
                   screenPoint.y >= yMin - tolerancePt && screenPoint.y <= yMax + tolerancePt {
                    return true
                }
            }
        }
        return false
    }

    // MARK: - Content Ownership & Smart Auto-Shift Engine

    /// Only Main Pen, Highlighter, Pencil, Tape, Draw Shape, Forms, Text, and Images are shifted
    /// by tables — Sticky Notes (and note children) and other tables are strictly excluded.
    static func isShiftEligible(_ stroke: InkStroke, tableID: UUID) -> Bool {
        if stroke.id == tableID { return false }
        if stroke.isNote || stroke.noteParent != nil { return false }
        if stroke.isTable { return false }
        return true
    }

    /// Classifies a single eligible stroke against `table` using a strict majority-in-cell rule
    /// whenever a stroke crosses cell borders.
    static func classifyStroke(_ stroke: InkStroke, relativeTo table: TableData) -> StrokeTableRelation {
        let tBounds = table.bounds
        guard tBounds.width > 1e-6, tBounds.height > 1e-6 else { return .outside }

        // Rectangular objects (images & text boxes): compute exact overlap area with each cell.
        if stroke.isImage || stroke.isText {
            guard let sBounds = SelectionGeometry.bounds(of: [stroke], visualTextBounds: true) else {
                return .outside
            }
            let totalArea = max(1e-7, sBounds.width * sBounds.height)
            var bestCell: (r: Int, c: Int)?
            var bestArea: CGFloat = 0
            var totalInsideArea: CGFloat = 0
            if sBounds.intersects(tBounds) {
                for r in 0..<table.rowCount {
                    for c in 0..<table.columnCount {
                        let inter = sBounds.intersection(table.cellRect(row: r, column: c))
                        if !inter.isNull && !inter.isEmpty {
                            let a = inter.width * inter.height
                            totalInsideArea += a
                            if a > bestArea {
                                bestArea = a
                                bestCell = (r, c)
                            }
                        }
                    }
                }
            }
            if let best = bestCell, totalInsideArea >= totalArea * 0.45 {
                return .insideCell(row: best.r, col: best.c)
            }
            return classifyOutside(bounds: sBounds, tableBounds: tBounds)
        }

        // Ink, highlighter, pencil, tape, shapes, curves: sample points along the stroke.
        let pts: [CGPoint]
        if !stroke.samples.isEmpty {
            let strideStep = max(1, stroke.samples.count / 64)
            var sampled: [CGPoint] = []
            sampled.reserveCapacity(min(66, stroke.samples.count))
            for i in stride(from: 0, to: stroke.samples.count, by: strideStep) {
                sampled.append(stroke.samples[i].point)
            }
            if let last = stroke.samples.last?.point { sampled.append(last) }
            pts = sampled
        } else if let shape = stroke.shape {
            pts = shape.points()
        } else {
            return .outside
        }
        guard !pts.isEmpty else { return .outside }

        var cellCounts: [Int: Int] = [:]
        var insideCount = 0
        let cols = table.columnCount
        for pt in pts {
            if tBounds.contains(pt),
               let r = cellIndex(for: pt.y, positions: table.rowPositions),
               let c = cellIndex(for: pt.x, positions: table.columnPositions) {
                insideCount += 1
                cellCounts[r * cols + c, default: 0] += 1
            }
        }

        // Majority rule: if predominantly inside the table (or majority of points land in one cell
        // vs outside), assign to whichever cell contains the greatest share of the stroke.
        let outsideCount = pts.count - insideCount
        if insideCount > 0, let (bestKey, bestCount) = cellCounts.max(by: { $0.value < $1.value }) {
            if insideCount >= outsideCount || bestCount > outsideCount {
                return .insideCell(row: bestKey / cols, col: bestKey % cols)
            }
        }

        guard let sBounds = SelectionGeometry.bounds(of: [stroke]) else { return .outside }
        return classifyOutside(bounds: sBounds, tableBounds: tBounds)
    }

    private static func cellIndex(for value: CGFloat, positions: [CGFloat]) -> Int? {
        guard positions.count >= 2 else { return nil }
        for i in 0..<(positions.count - 1) {
            let isLast = (i == positions.count - 2)
            if value >= positions[i] && (value < positions[i + 1] || (isLast && value <= positions[i + 1])) {
                return i
            }
        }
        return nil
    }

    private static func classifyOutside(bounds sBounds: CGRect, tableBounds tBounds: CGRect) -> StrokeTableRelation {
        let cx = sBounds.midX
        let cy = sBounds.midY
        let tol: CGFloat = 0.002
        let isRight = cx >= tBounds.maxX - tol
        let isBelow = cy >= tBounds.maxY - tol
        if isRight && isBelow { return .belowRightOfTable }
        if isRight && sBounds.maxY > tBounds.minY - tol { return .rightOfTable }
        if isBelow && sBounds.maxX > tBounds.minX - tol { return .belowTable }
        return .outside
    }

    static func buildRelations(for strokes: [InkStroke], tableID: UUID, table: TableData) -> [UUID: StrokeTableRelation] {
        var map: [UUID: StrokeTableRelation] = [:]
        map.reserveCapacity(strokes.count)
        for stroke in strokes where isShiftEligible(stroke, tableID: tableID) {
            let rel = classifyStroke(stroke, relativeTo: table)
            if rel != .outside {
                map[stroke.id] = rel
            }
        }
        return map
    }

    /// Applies a live grip drag delta from a captured `TableGripDragSession`.
    /// Returns updated strokes array AND whether any shifted content crossed past the right/bottom page edge.
    static func applyGripDrag(session: TableGripDragSession,
                              currentNormPoint: CGPoint,
                              autoShiftBehind: Bool) -> (strokes: [InkStroke], didOverflowPageEdge: Bool) {
        var updatedTable = session.initialTable
        var shiftColThreshold: Int? = nil
        var shiftRowThreshold: Int? = nil
        var dx: CGFloat = 0
        var dy: CGFloat = 0

        switch session.grip.axis {
        case .vertical:
            let idx = session.grip.lineIndex
            guard updatedTable.columnPositions.indices.contains(idx) else {
                return (session.initialStrokes, false)
            }
            let rawDx = currentNormPoint.x - session.startNormPoint.x
            if idx == 0 {
                // Dragging leftmost border resizes column 0 from the left without shifting right columns.
                let maxX = updatedTable.columnPositions[1] - minColumnWidthNorm
                let targetX = max(0.005, min(maxX, updatedTable.columnPositions[0] + rawDx))
                updatedTable.columnPositions[0] = targetX
            } else {
                // Dragging border `idx >= 1` resizes column `idx - 1` and shifts all columns >= `idx` + right content.
                let minAllowed = updatedTable.columnPositions[idx - 1] + minColumnWidthNorm
                let targetX = max(minAllowed, updatedTable.columnPositions[idx] + rawDx)
                dx = targetX - updatedTable.columnPositions[idx]
                for i in idx..<updatedTable.columnPositions.count {
                    updatedTable.columnPositions[i] += dx
                }
                shiftColThreshold = idx
            }

        case .horizontal:
            let idx = session.grip.lineIndex
            guard updatedTable.rowPositions.indices.contains(idx) else {
                return (session.initialStrokes, false)
            }
            let rawDy = currentNormPoint.y - session.startNormPoint.y
            if idx == 0 {
                // Dragging topmost border resizes row 0 from the top without shifting lower rows.
                let maxY = updatedTable.rowPositions[1] - minRowHeightNorm
                let targetY = max(0.005, min(maxY, updatedTable.rowPositions[0] + rawDy))
                updatedTable.rowPositions[0] = targetY
            } else {
                // Dragging border `idx >= 1` resizes row `idx - 1` and shifts all rows >= `idx` + below content.
                let minAllowed = updatedTable.rowPositions[idx - 1] + minRowHeightNorm
                let targetY = max(minAllowed, updatedTable.rowPositions[idx] + rawDy)
                dy = targetY - updatedTable.rowPositions[idx]
                for i in idx..<updatedTable.rowPositions.count {
                    updatedTable.rowPositions[i] += dy
                }
                shiftRowThreshold = idx
            }
        }

        var out = session.initialStrokes
        var overflowed = false

        for i in out.indices {
            if out[i].id == session.tableID {
                out[i].tableData = updatedTable
                continue
            }
            guard let rel = session.relations[out[i].id] else { continue }
            var moveX: CGFloat = 0
            var moveY: CGFloat = 0
            if let colThresh = shiftColThreshold, abs(dx) > 1e-6 {
                switch rel {
                case .insideCell(_, let c) where c >= colThresh:
                    moveX = dx
                case .rightOfTable, .belowRightOfTable:
                    if autoShiftBehind { moveX = dx }
                default:
                    break
                }
            }
            if let rowThresh = shiftRowThreshold, abs(dy) > 1e-6 {
                switch rel {
                case .insideCell(let r, _) where r >= rowThresh:
                    moveY = dy
                case .belowTable, .belowRightOfTable:
                    if autoShiftBehind { moveY = dy }
                default:
                    break
                }
            }
            if abs(moveX) > 1e-6 || abs(moveY) > 1e-6 {
                let moved = SelectionGeometry.translated(out[i], dx: moveX, dy: moveY)
                if didStrokeOverflowRightOrBottom(before: out[i], after: moved) {
                    overflowed = true
                }
                out[i] = moved
            }
        }
        return (out, overflowed)
    }

    /// Inserts a new column at `lineIndex` (`0...columnCount`) using the table's average column width.
    static func insertColumn(in strokes: [InkStroke],
                             tableID: UUID,
                             at lineIndex: Int,
                             autoShiftBehind: Bool) -> (strokes: [InkStroke], didOverflowPageEdge: Bool)? {
        guard let tIdx = strokes.firstIndex(where: { $0.id == tableID }),
              var table = strokes[tIdx].tableData,
              table.canAddColumn,
              lineIndex >= 0, lineIndex <= table.columnCount else { return nil }

        let relations = buildRelations(for: strokes, tableID: tableID, table: table)
        let newW = table.averageColumnWidth
        let insertX = table.columnPositions[lineIndex]
        for i in lineIndex..<table.columnPositions.count {
            table.columnPositions[i] += newW
        }
        table.columnPositions.insert(insertX, at: lineIndex)

        var out = strokes
        var overflowed = false
        for i in out.indices {
            if out[i].id == tableID {
                out[i].tableData = table
                continue
            }
            guard let rel = relations[out[i].id] else { continue }
            var shouldShift = false
            switch rel {
            case .insideCell(_, let c) where c >= lineIndex:
                shouldShift = true
            case .rightOfTable, .belowRightOfTable:
                shouldShift = autoShiftBehind
            default:
                break
            }
            if shouldShift {
                let moved = SelectionGeometry.translated(out[i], dx: newW, dy: 0)
                if didStrokeOverflowRightOrBottom(before: out[i], after: moved) {
                    overflowed = true
                }
                out[i] = moved
            }
        }
        return (out, overflowed)
    }

    /// Removes column `colIndex` (`0..<columnCount`) when `columnCount > 2`.
    static func removeColumn(in strokes: [InkStroke],
                             tableID: UUID,
                             at colIndex: Int,
                             autoShiftBehind: Bool) -> [InkStroke]? {
        guard let tIdx = strokes.firstIndex(where: { $0.id == tableID }),
              var table = strokes[tIdx].tableData,
              table.canRemoveColumn,
              colIndex >= 0, colIndex < table.columnCount else { return nil }

        let relations = buildRelations(for: strokes, tableID: tableID, table: table)
        let removedW = table.columnPositions[colIndex + 1] - table.columnPositions[colIndex]
        table.columnPositions.remove(at: colIndex + 1)
        for i in (colIndex + 1)..<table.columnPositions.count {
            table.columnPositions[i] -= removedW
        }

        var out: [InkStroke] = []
        out.reserveCapacity(strokes.count)
        for var stroke in strokes {
            if stroke.id == tableID {
                stroke.tableData = table
                out.append(stroke)
                continue
            }
            guard let rel = relations[stroke.id] else {
                out.append(stroke)
                continue
            }
            switch rel {
            case .insideCell(_, let c) where c == colIndex:
                // Drop contents belonging exclusively to the deleted column (full undo restores them).
                continue
            case .insideCell(_, let c) where c > colIndex:
                out.append(SelectionGeometry.translated(stroke, dx: -removedW, dy: 0))
            case .rightOfTable, .belowRightOfTable:
                if autoShiftBehind {
                    out.append(SelectionGeometry.translated(stroke, dx: -removedW, dy: 0))
                } else {
                    out.append(stroke)
                }
            default:
                out.append(stroke)
            }
        }
        return out
    }

    /// Inserts a new row at `lineIndex` (`0...rowCount`) using the table's average row height.
    static func insertRow(in strokes: [InkStroke],
                          tableID: UUID,
                          at lineIndex: Int,
                          autoShiftBehind: Bool) -> (strokes: [InkStroke], didOverflowPageEdge: Bool)? {
        guard let tIdx = strokes.firstIndex(where: { $0.id == tableID }),
              var table = strokes[tIdx].tableData,
              table.canAddRow,
              lineIndex >= 0, lineIndex <= table.rowCount else { return nil }

        let relations = buildRelations(for: strokes, tableID: tableID, table: table)
        let newH = table.averageRowHeight
        let insertY = table.rowPositions[lineIndex]
        for i in lineIndex..<table.rowPositions.count {
            table.rowPositions[i] += newH
        }
        table.rowPositions.insert(insertY, at: lineIndex)

        var out = strokes
        var overflowed = false
        for i in out.indices {
            if out[i].id == tableID {
                out[i].tableData = table
                continue
            }
            guard let rel = relations[out[i].id] else { continue }
            var shouldShift = false
            switch rel {
            case .insideCell(let r, _) where r >= lineIndex:
                shouldShift = true
            case .belowTable, .belowRightOfTable:
                shouldShift = autoShiftBehind
            default:
                break
            }
            if shouldShift {
                let moved = SelectionGeometry.translated(out[i], dx: 0, dy: newH)
                if didStrokeOverflowRightOrBottom(before: out[i], after: moved) {
                    overflowed = true
                }
                out[i] = moved
            }
        }
        return (out, overflowed)
    }

    /// Removes row `rowIndex` (`0..<rowCount`) when `rowCount > 2`.
    static func removeRow(in strokes: [InkStroke],
                          tableID: UUID,
                          at rowIndex: Int,
                          autoShiftBehind: Bool) -> [InkStroke]? {
        guard let tIdx = strokes.firstIndex(where: { $0.id == tableID }),
              var table = strokes[tIdx].tableData,
              table.canRemoveRow,
              rowIndex >= 0, rowIndex < table.rowCount else { return nil }

        let relations = buildRelations(for: strokes, tableID: tableID, table: table)
        let removedH = table.rowPositions[rowIndex + 1] - table.rowPositions[rowIndex]
        table.rowPositions.remove(at: rowIndex + 1)
        for i in (rowIndex + 1)..<table.rowPositions.count {
            table.rowPositions[i] -= removedH
        }

        var out: [InkStroke] = []
        out.reserveCapacity(strokes.count)
        for var stroke in strokes {
            if stroke.id == tableID {
                stroke.tableData = table
                out.append(stroke)
                continue
            }
            guard let rel = relations[stroke.id] else {
                out.append(stroke)
                continue
            }
            switch rel {
            case .insideCell(let r, _) where r == rowIndex:
                continue
            case .insideCell(let r, _) where r > rowIndex:
                out.append(SelectionGeometry.translated(stroke, dx: 0, dy: -removedH))
            case .belowTable, .belowRightOfTable:
                if autoShiftBehind {
                    out.append(SelectionGeometry.translated(stroke, dx: 0, dy: -removedH))
                } else {
                    out.append(stroke)
                }
            default:
                out.append(stroke)
            }
        }
        return out
    }

    private static func didStrokeOverflowRightOrBottom(before: InkStroke, after: InkStroke) -> Bool {
        guard let afterBox = SelectionGeometry.bounds(of: [after], visualTextBounds: true) else {
            return false
        }
        let pushedPastRight = afterBox.maxX > 1.001
        let pushedPastBottom = afterBox.maxY > 1.001
        guard pushedPastRight || pushedPastBottom else { return false }
        if let beforeBox = SelectionGeometry.bounds(of: [before], visualTextBounds: true) {
            if pushedPastRight && afterBox.maxX > beforeBox.maxX + 0.0005 { return true }
            if pushedPastBottom && afterBox.maxY > beforeBox.maxY + 0.0005 { return true }
            return false
        }
        return true
    }
}
