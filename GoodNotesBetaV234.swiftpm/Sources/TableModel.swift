import CoreGraphics
import Foundation
import UIKit

/// Identifies one removed (or dimmed) interior gridline segment between two adjacent cells.
struct TableRemovedDivider: Codable, Equatable, Hashable {
    enum Axis: String, Codable, Equatable, Hashable {
        case vertical
        case horizontal
    }

    var axis: Axis
    /// Interior line index (`1..<columnCount` for vertical, `1..<rowCount` for horizontal).
    var lineIndex: Int
    /// Segment span index (`0..<rowCount` for vertical, `0..<columnCount` for horizontal).
    var spanIndex: Int
}

/// Effective cell region (1×1, multi-cell horizontal/vertical strip, or block).
struct TableCellGroup: Equatable {
    struct CellCoord: Hashable {
        let row: Int
        let col: Int
    }

    let rowRange: Range<Int>
    let colRange: Range<Int>
    let rect: CGRect
    let cells: Set<CellCoord>

    init(rowRange: Range<Int>, colRange: Range<Int>, rect: CGRect, cells: Set<CellCoord>? = nil) {
        self.rowRange = rowRange
        self.colRange = colRange
        self.rect = rect
        if let cells {
            self.cells = cells
        } else {
            var all: Set<CellCoord> = []
            for r in rowRange {
                for c in colRange { all.insert(CellCoord(row: r, col: c)) }
            }
            self.cells = all
        }
    }

    var isMerged: Bool { cells.count > 1 || rowRange.count > 1 || colRange.count > 1 }

    func contains(row: Int, col: Int) -> Bool {
        cells.contains(CellCoord(row: row, col: col))
    }
}

/// V100 (#12): Normalized page-space grid geometry for an editable canvas table.
/// Minimum grid size is 1×1, maximum is 25×25. Outer corners are always softly rounded.
struct TableData: Codable, Equatable {
    var columnPositions: [CGFloat]
    var rowPositions: [CGFloat]
    var removedDividers: [TableRemovedDivider] = []
    /// Tabellenkopf entfernt: Die obere und die linke Linie des ersten Feldes
    /// (oben links) sind nicht gezeichnet; die Ecken rechts neben der oberen
    /// Linie und unter der linken Linie sind abgerundet. Nur bei ≥2 Zeilen und
    /// ≥2 Spalten sinnvoll — entfernt automatisch, sobald eine Dimension auf 1
    /// schrumpft (der Kopf wird dann wieder sichtbar „eingehängt").
    var headerRemoved: Bool = false
    /// Transient UI preview divider dimmed while a combine-cell popover is open (never persisted).
    var dimmedDivider: TableRemovedDivider? = nil
    /// Transient: Tabellenkopf-Linien während der Entfernen-Bestätigung gedimmt (nie persistiert).
    var dimmedHeaderLines: Bool = false

    private enum CodingKeys: String, CodingKey {
        case columnPositions, rowPositions, removedDividers, headerRemoved
    }

    init(columnPositions: [CGFloat],
         rowPositions: [CGFloat],
         removedDividers: [TableRemovedDivider] = [],
         headerRemoved: Bool = false,
         dimmedDivider: TableRemovedDivider? = nil,
         dimmedHeaderLines: Bool = false) {
        self.columnPositions = columnPositions
        self.rowPositions = rowPositions
        self.removedDividers = removedDividers
        self.headerRemoved = headerRemoved
        self.dimmedDivider = dimmedDivider
        self.dimmedHeaderLines = dimmedHeaderLines
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        columnPositions = (try? c.decode([CGFloat].self, forKey: .columnPositions)) ?? [0, 1]
        rowPositions = (try? c.decode([CGFloat].self, forKey: .rowPositions)) ?? [0, 1]
        removedDividers = (try? c.decodeIfPresent([TableRemovedDivider].self, forKey: .removedDividers)) ?? []
        headerRemoved = (try? c.decodeIfPresent(Bool.self, forKey: .headerRemoved)) ?? false
        dimmedDivider = nil
        dimmedHeaderLines = false
    }

    /// Effektiver Kopf-Zustand: nur bei mindestens 2 Zeilen UND 2 Spalten aktiv.
    var isHeaderRemoved: Bool {
        headerRemoved && rowCount >= 2 && columnCount >= 2
    }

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

    /// V224 (#5): „Die neue Zeile/Spalte soll auch so groß sein wie die letzte
    /// Zeile/Spalte" — die LEEREN Maße der letzten Spalte/Zeile (nicht der Durchschnitt).
    var lastColumnWidth: CGFloat {
        guard columnCount > 0 else { return TableGeometry.minColumnWidthNorm * 2 }
        return max(TableGeometry.minColumnWidthNorm,
                   columnPositions[columnCount] - columnPositions[columnCount - 1])
    }

    var lastRowHeight: CGFloat {
        guard rowCount > 0 else { return TableGeometry.minRowHeightNorm * 2 }
        return max(TableGeometry.minRowHeightNorm,
                   rowPositions[rowCount] - rowPositions[rowCount - 1])
    }

    func cellRect(row: Int, column: Int) -> CGRect {
        guard row >= 0, row < rowCount, column >= 0, column < columnCount else { return .zero }
        let x0 = columnPositions[column], x1 = columnPositions[column + 1]
        let y0 = rowPositions[row], y1 = rowPositions[row + 1]
        return CGRect(x: x0, y: y0, width: max(0, x1 - x0), height: max(0, y1 - y0))
    }

    func isDividerRemoved(_ divider: TableRemovedDivider) -> Bool {
        removedDividers.contains(divider)
    }

    /// True if `(row, column)` participates in any merged cell (has at least one removed border).
    func isCellMerged(row: Int, column: Int) -> Bool {
        for d in removedDividers {
            switch d.axis {
            case .vertical:
                if d.spanIndex == row && (d.lineIndex == column || d.lineIndex == column + 1) {
                    return true
                }
            case .horizontal:
                if d.spanIndex == column && (d.lineIndex == row || d.lineIndex == row + 1) {
                    return true
                }
            }
        }
        return false
    }

    /// Only allow linear combinations along width (single-row span) OR along height
    /// (single-column span) — never free-form L-shapes or 2D multi-row×multi-column merges.
    func canCombineDivider(_ divider: TableRemovedDivider) -> Bool {
        guard !isDividerRemoved(divider) else { return false }
        let targetCell: TableCellGroup.CellCoord
        switch divider.axis {
        case .vertical:
            let c = divider.lineIndex, r = divider.spanIndex
            guard c >= 1 && c < columnCount && r >= 0 && r < rowCount else { return false }
            targetCell = TableCellGroup.CellCoord(row: r, col: c)
        case .horizontal:
            let r = divider.lineIndex, c = divider.spanIndex
            guard r >= 1 && r < rowCount && c >= 0 && c < columnCount else { return false }
            targetCell = TableCellGroup.CellCoord(row: r, col: c)
        }
        // V232 (#2): Der V231-Guard war zu breit (blockierte z. B. auch das
        // Kombinieren von (1,0)+(1,1) bzw. (0,1)+(1,1), deren Verbund klar
        // innerhalb der Tabelle bleibt). Jetzt gilt: blockiert nur, was den
        // entfernten Kopf selbst einbeziehen würde — die beiden Divider
        // direkt an Zelle (0,0) plus (via Simulation unten) jeder Verbund,
        // der (0,0) enthielte. Alles andere kombiniert normal und bleibt
        // innerhalb der Tabellenkontur. Wiederherstellen bereits
        // entfernter Linien bleibt über den isRemoved-Pfad erlaubt.
        if isHeaderRemoved {
            let touchesHeaderCell: Bool
            switch divider.axis {
            case .vertical:
                touchesHeaderCell = divider.lineIndex == 1 && divider.spanIndex == 0
            case .horizontal:
                touchesHeaderCell = divider.lineIndex == 1 && divider.spanIndex == 0
            }
            if touchesHeaderCell { return false }
        }
        var simulated = self
        simulated.removedDividers.append(divider)
        let groups = simulated.effectiveCellGroups()
        guard let merged = groups.first(where: { $0.cells.contains(targetCell) }) else {
            return false
        }
        // V232 (#2): Kein Verbund darf das entfernte Kopf-Feld (0,0) umfassen
        // (läge über der Aussparung / außerhalb der Tabellenkontur).
        if isHeaderRemoved,
           merged.cells.contains(TableCellGroup.CellCoord(row: 0, col: 0)) { return false }
        let isFullRect = merged.cells.count == merged.rowRange.count * merged.colRange.count
        let isLinearStrip = (merged.rowRange.count == 1) || (merged.colRange.count == 1)
        return isFullRect && isLinearStrip
    }

    func effectiveCellGroups() -> [TableCellGroup] {
        guard rowCount > 0, columnCount > 0 else { return [] }
        if removedDividers.isEmpty {
            var groups: [TableCellGroup] = []
            groups.reserveCapacity(rowCount * columnCount)
            for r in 0..<rowCount {
                for c in 0..<columnCount {
                    groups.append(TableCellGroup(
                        rowRange: r..<(r + 1),
                        colRange: c..<(c + 1),
                        rect: cellRect(row: r, column: c)))
                }
            }
            return groups
        }
        let removedSet = Set(removedDividers)
        var visited = [[Bool]](repeating: [Bool](repeating: false, count: columnCount), count: rowCount)
        var groups: [TableCellGroup] = []
        for r in 0..<rowCount {
            for c in 0..<columnCount where !visited[r][c] {
                var queue: [(Int, Int)] = [(r, c)]
                visited[r][c] = true
                var minR = r, maxR = r, minC = c, maxC = c
                var cellSet: Set<TableCellGroup.CellCoord> = []
                var head = 0
                while head < queue.count {
                    let (cr, cc) = queue[head]
                    head += 1
                    cellSet.insert(TableCellGroup.CellCoord(row: cr, col: cc))
                    minR = min(minR, cr); maxR = max(maxR, cr)
                    minC = min(minC, cc); maxC = max(maxC, cc)
                    if cc + 1 < columnCount && !visited[cr][cc + 1],
                       removedSet.contains(TableRemovedDivider(axis: .vertical, lineIndex: cc + 1, spanIndex: cr)) {
                        visited[cr][cc + 1] = true; queue.append((cr, cc + 1))
                    }
                    if cc > 0 && !visited[cr][cc - 1],
                       removedSet.contains(TableRemovedDivider(axis: .vertical, lineIndex: cc, spanIndex: cr)) {
                        visited[cr][cc - 1] = true; queue.append((cr, cc - 1))
                    }
                    if cr + 1 < rowCount && !visited[cr + 1][cc],
                       removedSet.contains(TableRemovedDivider(axis: .horizontal, lineIndex: cr + 1, spanIndex: cc)) {
                        visited[cr + 1][cc] = true; queue.append((cr + 1, cc))
                    }
                    if cr > 0 && !visited[cr - 1][cc],
                       removedSet.contains(TableRemovedDivider(axis: .horizontal, lineIndex: cr, spanIndex: cc)) {
                        visited[cr - 1][cc] = true; queue.append((cr - 1, cc))
                    }
                }
                let rect = CGRect(
                    x: columnPositions[minC],
                    y: rowPositions[minR],
                    width: max(0, columnPositions[maxC + 1] - columnPositions[minC]),
                    height: max(0, rowPositions[maxR + 1] - rowPositions[minR]))
                groups.append(TableCellGroup(
                    rowRange: minR..<(maxR + 1),
                    colRange: minC..<(maxC + 1),
                    rect: rect,
                    cells: cellSet))
            }
        }
        return groups
    }

    func removingColumn(at colIndex: Int) -> [TableRemovedDivider] {
        removedDividers.compactMap { d in
            switch d.axis {
            case .vertical:
                if d.lineIndex == colIndex || d.lineIndex == colIndex + 1 { return nil }
                let shiftedLine = d.lineIndex > colIndex + 1 ? d.lineIndex - 1 : d.lineIndex
                return TableRemovedDivider(axis: .vertical, lineIndex: shiftedLine, spanIndex: d.spanIndex)
            case .horizontal:
                if d.spanIndex == colIndex { return nil }
                let shiftedSpan = d.spanIndex > colIndex ? d.spanIndex - 1 : d.spanIndex
                return TableRemovedDivider(axis: .horizontal, lineIndex: d.lineIndex, spanIndex: shiftedSpan)
            }
        }
    }

    func removingRow(at rowIndex: Int) -> [TableRemovedDivider] {
        removedDividers.compactMap { d in
            switch d.axis {
            case .horizontal:
                if d.lineIndex == rowIndex || d.lineIndex == rowIndex + 1 { return nil }
                let shiftedLine = d.lineIndex > rowIndex + 1 ? d.lineIndex - 1 : d.lineIndex
                return TableRemovedDivider(axis: .horizontal, lineIndex: shiftedLine, spanIndex: d.spanIndex)
            case .vertical:
                if d.spanIndex == rowIndex { return nil }
                let shiftedSpan = d.spanIndex > rowIndex ? d.spanIndex - 1 : d.spanIndex
                return TableRemovedDivider(axis: .vertical, lineIndex: d.lineIndex, spanIndex: shiftedSpan)
            }
        }
    }

    func rotatedDividers(by direction: PageRotationDirection) -> [TableRemovedDivider] {
        let R = rowCount, C = columnCount
        return removedDividers.map { d in
            switch (direction, d.axis) {
            case (.clockwise90, .vertical):
                return TableRemovedDivider(axis: .horizontal, lineIndex: d.lineIndex, spanIndex: R - 1 - d.spanIndex)
            case (.clockwise90, .horizontal):
                return TableRemovedDivider(axis: .vertical, lineIndex: R - d.lineIndex, spanIndex: d.spanIndex)
            case (.counterClockwise90, .vertical):
                return TableRemovedDivider(axis: .horizontal, lineIndex: C - d.lineIndex, spanIndex: d.spanIndex)
            case (.counterClockwise90, .horizontal):
                return TableRemovedDivider(axis: .vertical, lineIndex: d.lineIndex, spanIndex: C - 1 - d.spanIndex)
            case (.rotate180, .vertical):
                return TableRemovedDivider(axis: .vertical, lineIndex: C - d.lineIndex, spanIndex: R - 1 - d.spanIndex)
            case (.rotate180, .horizontal):
                return TableRemovedDivider(axis: .horizontal, lineIndex: R - d.lineIndex, spanIndex: C - 1 - d.spanIndex)
            }
        }
    }

    func translated(dx: CGFloat, dy: CGFloat) -> TableData {
        TableData(
            columnPositions: columnPositions.map { $0 + dx },
            rowPositions: rowPositions.map { $0 + dy },
            removedDividers: removedDividers,
            headerRemoved: headerRemoved,
            dimmedDivider: dimmedDivider,
            dimmedHeaderLines: dimmedHeaderLines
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
    /// Maps each cell-owned stroke ID -> `(rowRange, colRange, initialNormBounds)`.
    let cellContents: [UUID: (rowRange: Range<Int>, colRange: Range<Int>, bounds: CGRect)]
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
    /// Non-nil while a green divider dot is dragged INTO the red fade zone (from the
    /// minimum-size limit toward the preceding line) — V225 (#3a).
    let deleteHighlightRect: CGRect?
    /// Non-nil only when the drag has crossed the PRECEDING line (V225 (#3a): „erst wenn
    /// man die vorherige Spalte oder Zeile überschreitet") — releasing now deletes.
    let deleteAxis: TableDividerDot.Axis?
    let deleteCellIndex: Int?
    /// V225 (#3a): „vom Limit aus bis dahin soll … die rote Markierung umso weiter man da
    /// ist, immer mehr eingeblendet werden" — 0 am Limit … 1 an der vorherigen Linie.
    var deleteProgress: CGFloat = 0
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
        if table.isHeaderRemoved {
            // Kopf entfernt: oberer/Linker Rand des ersten Feldes fehlen; die
            // Innenkanten der Aussparung (rechts neben der oberen Linie und
            // unter der linken Linie) werden als Linien + Kurven ergänzt.
            let xC1 = table.columnPositions[1]
            let yR1 = table.rowPositions[1]
            appendLine(CGPoint(x: xC1 + rx, y: yMin), CGPoint(x: xMax - rx, y: yMin)) // Top (ab 2. Spalte)
            appendLine(CGPoint(x: xMin + rx, y: yMax), CGPoint(x: xMax - rx, y: yMax)) // Bottom
            appendLine(CGPoint(x: xMin, y: yR1 + ry), CGPoint(x: xMin, y: yMax - ry)) // Left (ab 2. Zeile)
            appendLine(CGPoint(x: xMax, y: yMin + ry), CGPoint(x: xMax, y: yMax - ry)) // Right
            appendLine(CGPoint(x: xMin + rx, y: yR1), CGPoint(x: xC1 - rx, y: yR1)) // Innenkante unter linker Linie
            appendLine(CGPoint(x: xC1, y: yMin + ry), CGPoint(x: xC1, y: yR1 - ry)) // Innenkante rechts neben oberer Linie
            appendCornerCurve(start: CGPoint(x: xC1, y: yMin + ry),
                              corner: CGPoint(x: xC1, y: yMin),
                              end: CGPoint(x: xC1 + rx, y: yMin)) // Ecke rechts neben oberer Linie
            appendCornerCurve(start: CGPoint(x: xC1 - rx, y: yR1),
                              corner: CGPoint(x: xC1, y: yR1),
                              end: CGPoint(x: xC1, y: yR1 - ry)) // Innenecke der Aussparung
            appendCornerCurve(start: CGPoint(x: xMin, y: yR1 + ry),
                              corner: CGPoint(x: xMin, y: yR1),
                              end: CGPoint(x: xMin + rx, y: yR1)) // Ecke unter linker Linie
        } else {
            appendLine(CGPoint(x: xMin + rx, y: yMin), CGPoint(x: xMax - rx, y: yMin)) // Top
            appendLine(CGPoint(x: xMin + rx, y: yMax), CGPoint(x: xMax - rx, y: yMax)) // Bottom
            appendLine(CGPoint(x: xMin, y: yMin + ry), CGPoint(x: xMin, y: yMax - ry)) // Left
            appendLine(CGPoint(x: xMax, y: yMin + ry), CGPoint(x: xMax, y: yMax - ry)) // Right
        }

        // 2. 4 Rounded Outer Corners as Quadratic Bézier Curves
        appendCornerCurve(start: CGPoint(x: xMax - rx, y: yMin),
                          corner: CGPoint(x: xMax, y: yMin),
                          end: CGPoint(x: xMax, y: yMin + ry)) // Top-Right
        appendCornerCurve(start: CGPoint(x: xMax, y: yMax - ry),
                          corner: CGPoint(x: xMax, y: yMax),
                          end: CGPoint(x: xMax - rx, y: yMax)) // Bottom-Right
        appendCornerCurve(start: CGPoint(x: xMin + rx, y: yMax),
                          corner: CGPoint(x: xMin, y: yMax),
                          end: CGPoint(x: xMin, y: yMax - ry)) // Bottom-Left
        if !table.isHeaderRemoved {
            appendCornerCurve(start: CGPoint(x: xMin, y: yMin + ry),
                              corner: CGPoint(x: xMin, y: yMin),
                              end: CGPoint(x: xMin + rx, y: yMin)) // Top-Left
        }

        // 3. All Visible Interior Horizontal Dividers
        if table.rowCount > 1 {
            for r in 1..<table.rowCount {
                let y = table.rowPositions[r]
                var cStart: Int? = nil
                for c in 0..<table.columnCount {
                    // V232 (#2): Segment unter (0,0) ist bei entferntem Kopf Teil
                    // der Aussparungs-Border (Abschnitt 1) — hier überspringen,
                    // sonst durchschneidet die Volllinie die gerundeten Ecken.
                    let removed = table.isDividerRemoved(
                        TableRemovedDivider(axis: .horizontal, lineIndex: r, spanIndex: c))
                        || (table.isHeaderRemoved && r == 1 && c == 0)
                    if !removed {
                        if cStart == nil { cStart = c }
                    } else if let s = cStart {
                        appendLine(CGPoint(x: table.columnPositions[s], y: y),
                                   CGPoint(x: table.columnPositions[c], y: y))
                        cStart = nil
                    }
                }
                if let s = cStart {
                    appendLine(CGPoint(x: table.columnPositions[s], y: y),
                               CGPoint(x: xMax, y: y))
                }
            }
        }
        // 4. All Visible Interior Vertical Dividers
        if table.columnCount > 1 {
            for c in 1..<table.columnCount {
                let x = table.columnPositions[c]
                var rStart: Int? = nil
                for r in 0..<table.rowCount {
                    // V232 (#2): s. o. — Segment rechts von (0,0) gehört zur
                    // Aussparungs-Border und wird hier übersprungen.
                    let removed = table.isDividerRemoved(
                        TableRemovedDivider(axis: .vertical, lineIndex: c, spanIndex: r))
                        || (table.isHeaderRemoved && c == 1 && r == 0)
                    if !removed {
                        if rStart == nil { rStart = r }
                    } else if let s = rStart {
                        appendLine(CGPoint(x: x, y: table.rowPositions[s]),
                                   CGPoint(x: x, y: table.rowPositions[r]))
                        rStart = nil
                    }
                }
                if let s = rStart {
                    appendLine(CGPoint(x: x, y: table.rowPositions[s]),
                               CGPoint(x: x, y: yMax))
                }
            }
        }
        return result
    }

    /// Builds the vector `CGPath` of a table with softly rounded 4 outer corners and crisp interior dividers.
    static func gridPath(for table: TableData, in frame: CGRect,
                         excluding divider: TableRemovedDivider? = nil) -> CGPath {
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

        // 1. Rounded outer border rectangle (only when not drawing a single isolated divider)
        if divider == nil {
            // V231 (#4): Die Aussparungs-Schleife gilt NUR für den wirklich
            // entfernten Kopf. Die Vorschau (dimmedHeaderLines) zeigt die
            // normale abgerundete Border + die gedimmten Kopf-Linien darüber —
            // vorher wurde die Border schon in der Vorschau um die Aussparung
            // geroutet, was die Abrundung oben links beim Anklicken sichtbar
            // „verrutschte" und je nach Renderer (CG/Metal/Fineliner-Konverter
            // waren hier uneinig) flackerte.
            if table.isHeaderRemoved {
                // Tabellenkopf entfernt (oder Vorschau darauf): Die obere und
                // linke Linie des ERSTEN Feldes fehlen; die Ecken rechts neben
                // der oberen Linie und unter der linken Linie sind abgerundet.
                // Die Border läuft als geschlossene Schleife um die Aussparung.
                let xC1 = frame.minX + table.columnPositions[1] * frame.width
                let yR1 = frame.minY + table.rowPositions[1] * frame.height
                path.move(to: CGPoint(x: xC1 + cr, y: yMin))
                path.addLine(to: CGPoint(x: xMax - cr, y: yMin))
                path.addQuadCurve(to: CGPoint(x: xMax, y: yMin + cr),
                                  control: CGPoint(x: xMax, y: yMin))
                path.addLine(to: CGPoint(x: xMax, y: yMax - cr))
                path.addQuadCurve(to: CGPoint(x: xMax - cr, y: yMax),
                                  control: CGPoint(x: xMax, y: yMax))
                path.addLine(to: CGPoint(x: xMin + cr, y: yMax))
                path.addQuadCurve(to: CGPoint(x: xMin, y: yMax - cr),
                                  control: CGPoint(x: xMin, y: yMax))
                path.addLine(to: CGPoint(x: xMin, y: yR1 + cr))
                path.addQuadCurve(to: CGPoint(x: xMin + cr, y: yR1),
                                  control: CGPoint(x: xMin, y: yR1))
                // V234 (#1): Die innere Ecke unten rechts des ursprünglichen
                // Kopf-Feldes (xC1, yR1) ist bewusst ECKIG (keine Abrundung) —
                // nur die beiden äußeren Aussparungs-Ecken sind gerundet.
                path.addLine(to: CGPoint(x: xC1, y: yR1))
                path.addLine(to: CGPoint(x: xC1, y: yMin + cr))
                path.addQuadCurve(to: CGPoint(x: xC1 + cr, y: yMin),
                                  control: CGPoint(x: xC1, y: yMin))
                path.closeSubpath()
            } else if table.dimmedHeaderLines && table.rowCount >= 2 && table.columnCount >= 2 {
                // V232 (#2): Entfernen-Vorschau — die Kopf-Linien (oben/links
                // von (0,0) inkl. Ecke) fehlen in der Haupt-Border und werden
                // separat gedimmt gezeichnet (`headerLinePath`). Vorher lagen
                // sie deckend unter den gedimmten Linien („nicht transparent")
                // und die Volllinien trafen im Rundungsbereich eckig aufeinander.
                let xC1 = frame.minX + table.columnPositions[1] * frame.width
                let yR1 = frame.minY + table.rowPositions[1] * frame.height
                path.move(to: CGPoint(x: xC1, y: yMin))
                path.addLine(to: CGPoint(x: xMax - cr, y: yMin))
                path.addQuadCurve(to: CGPoint(x: xMax, y: yMin + cr),
                                  control: CGPoint(x: xMax, y: yMin))
                path.addLine(to: CGPoint(x: xMax, y: yMax - cr))
                path.addQuadCurve(to: CGPoint(x: xMax - cr, y: yMax),
                                  control: CGPoint(x: xMax, y: yMax))
                path.addLine(to: CGPoint(x: xMin + cr, y: yMax))
                path.addQuadCurve(to: CGPoint(x: xMin, y: yMax - cr),
                                  control: CGPoint(x: xMin, y: yMax))
                path.addLine(to: CGPoint(x: xMin, y: yR1))
            } else {
                let rounded = UIBezierPath(roundedRect: outerRect, cornerRadius: cr)
                path.addPath(rounded.cgPath)
            }
        }

        // 2. Interior horizontal dividers (1 ..< rowCount)
        if table.rowCount > 1 {
            for r in 1..<table.rowCount {
                let y = frame.minY + table.rowPositions[r] * frame.height
                var cStart: Int? = nil
                for c in 0..<table.columnCount {
                    let seg = TableRemovedDivider(axis: .horizontal, lineIndex: r, spanIndex: c)
                    let skip: Bool
                    if let target = divider {
                        skip = (seg != target)
                    } else {
                        // V232 (#2): Bei entferntem Kopf gehört das Segment unter
                        // (0,0) zur Aussparungs-Border (gerundete Innenecken) —
                        // als Volllinie würde es die Rundungen eckig durchschneiden.
                        skip = table.isDividerRemoved(seg) || table.dimmedDivider == seg
                            || (table.isHeaderRemoved && r == 1 && c == 0)
                    }
                    if !skip {
                        if cStart == nil { cStart = c }
                    } else if let s = cStart {
                        path.move(to: CGPoint(x: frame.minX + table.columnPositions[s] * frame.width, y: y))
                        path.addLine(to: CGPoint(x: frame.minX + table.columnPositions[c] * frame.width, y: y))
                        cStart = nil
                    }
                }
                if let s = cStart {
                    path.move(to: CGPoint(x: frame.minX + table.columnPositions[s] * frame.width, y: y))
                    path.addLine(to: CGPoint(x: xMax, y: y))
                }
            }
        }
        // 3. Interior vertical dividers (1 ..< columnCount)
        if table.columnCount > 1 {
            for c in 1..<table.columnCount {
                let x = frame.minX + table.columnPositions[c] * frame.width
                var rStart: Int? = nil
                for r in 0..<table.rowCount {
                    let seg = TableRemovedDivider(axis: .vertical, lineIndex: c, spanIndex: r)
                    let skip: Bool
                    if let target = divider {
                        skip = (seg != target)
                    } else {
                        // V232 (#2): s. o. — Segment rechts von (0,0) ist Teil der
                        // Aussparungs-Border, nicht der Innenlinien.
                        skip = table.isDividerRemoved(seg) || table.dimmedDivider == seg
                            || (table.isHeaderRemoved && c == 1 && r == 0)
                    }
                    if !skip {
                        if rStart == nil { rStart = r }
                    } else if let s = rStart {
                        path.move(to: CGPoint(x: x, y: frame.minY + table.rowPositions[s] * frame.height))
                        path.addLine(to: CGPoint(x: x, y: frame.minY + table.rowPositions[r] * frame.height))
                        rStart = nil
                    }
                }
                if let s = rStart {
                    path.move(to: CGPoint(x: x, y: frame.minY + table.rowPositions[s] * frame.height))
                    path.addLine(to: CGPoint(x: x, y: yMax))
                }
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
        let baseColor = PenPalette.color(appearance.color)
        ctx.saveGState()
        ctx.setStrokeColor(baseColor.cgColor)
        ctx.setLineWidth(width)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setLineDash(phase: 0, lengths: [])
        ctx.addPath(path)
        ctx.strokePath()
        if let dimmed = table.dimmedDivider {
            let dimPath = gridPath(for: table, in: frame, excluding: dimmed)
            ctx.setStrokeColor(baseColor.withAlphaComponent(0.30).cgColor)
            ctx.addPath(dimPath)
            ctx.strokePath()
        }
        // V232 (#2): Vorschau (Entfernen UND Wiederherstellen) — obere + linke
        // Linie des ersten Feldes werden mit Transparenz markiert.
        if table.dimmedHeaderLines {
            ctx.setStrokeColor(baseColor.withAlphaComponent(0.30).cgColor)
            ctx.addPath(headerLinePath(for: table, in: frame))
            ctx.strokePath()
        }
        ctx.restoreGState()
    }

    /// Die beiden Kopf-Linien (oben + links) des ersten Feldes als Pfad —
    /// für die gedimmte Vorschau beim Bestätigungsfenster.
    static func headerLinePath(for table: TableData, in frame: CGRect) -> CGPath {
        let path = CGMutablePath()
        guard table.rowCount >= 2, table.columnCount >= 2,
              let xMinN = table.columnPositions.first, let yMinN = table.rowPositions.first else {
            return path
        }
        let xMin = frame.minX + xMinN * frame.width
        let yMin = frame.minY + yMinN * frame.height
        let x1 = frame.minX + table.columnPositions[1] * frame.width
        let y1 = frame.minY + table.rowPositions[1] * frame.height
        // V232 (#2): Linien um die Eckenrundung gekürzt + Bogen in der
        // Border-Rundung — vorher trafen zwei Volllinien eckig im
        // Rundungsbereich aufeinander (eckige transparente Linien am Eck)
        // und standen über die Abrundung hinaus.
        // V233 (#1): EIN durchgehender Zug statt drei Subpaths — die runden
        // Subpath-Enden überlappten sich an den Stößen und die Alpha-Addition
        // zeigte Punkte an der Ecke. Mit gemeinsamem Join (round) wird jede
        // Stelle nur einmal geblendet.
        let cr = outerCornerRadius(for: table, in: frame)
        path.move(to: CGPoint(x: xMin, y: y1))
        path.addLine(to: CGPoint(x: xMin, y: yMin + cr))
        path.addQuadCurve(to: CGPoint(x: xMin + cr, y: yMin),
                          control: CGPoint(x: xMin, y: yMin))
        path.addLine(to: CGPoint(x: x1, y: yMin))
        return path
    }

    /// Hit-tests obere+linke Linie des ERSTEN Feldes (für „Tabellenkopf
    /// entfernen"). Greift nur bei ≥2 Zeilen und ≥2 Spalten und nur solange
    /// der Kopf noch sichtbar ist. Liefert einen Popover-Ankerpunkt.
    static func hitTestHeaderLines(screenPoint: CGPoint,
                                   table: TableData,
                                   pageFrame: CGRect,
                                   tolerancePt: CGFloat = 16.0) -> CGPoint? {
        // V232 (#2): Ist das Kopf-Feld (0,0) bereits Teil eines Verbunds
        // (kombiniert), darf der Kopf nicht entfernt werden — die Aussparung
        // würde den Verbund über die Kontur hinaus reißen.
        guard table.rowCount >= 2, table.columnCount >= 2, !table.isHeaderRemoved,
              !table.isCellMerged(row: 0, column: 0),
              let xMinN = table.columnPositions.first, let yMinN = table.rowPositions.first else {
            return nil
        }
        let xMin = pageFrame.minX + xMinN * pageFrame.width
        let yMin = pageFrame.minY + yMinN * pageFrame.height
        let x1 = pageFrame.minX + table.columnPositions[1] * pageFrame.width
        let y1 = pageFrame.minY + table.rowPositions[1] * pageFrame.height
        // Obere Linie des ersten Feldes.
        if abs(screenPoint.y - yMin) <= tolerancePt,
           screenPoint.x >= xMin - tolerancePt, screenPoint.x <= x1 + tolerancePt {
            return CGPoint(x: min(x1, max(xMin, screenPoint.x)), y: yMin)
        }
        // Linke Linie des ersten Feldes.
        if abs(screenPoint.x - xMin) <= tolerancePt,
           screenPoint.y >= yMin - tolerancePt, screenPoint.y <= y1 + tolerancePt {
            return CGPoint(x: xMin, y: min(y1, max(yMin, screenPoint.y)))
        }
        return nil
    }

    /// V231 (#4): „Wiederherstellen des Tabellenkopfs per erneutem Klick geht
    /// nicht" — Trefferzone für die Wiederherstellung. Greift nur, wenn der
    /// Kopf entfernt ist. Liefert einen Popover-Ankerpunkt.
    /// V233 (#1): Als Ziel zählt NUR die (fehlende) obere und linke Linie des
    /// ersten Feldes — exakt wie beim Entfernen (`hitTestHeaderLines`). Die
    /// V232-Ganzzellen-Zone (inkl. Zellenmitte) und die beiden Aussparungs-
    /// Innenkanten rechts/unten sind KEINE Wiederherstellen-Ziele mehr.
    static func hitTestHeaderRestoreZone(screenPoint: CGPoint,
                                         table: TableData,
                                         pageFrame: CGRect,
                                         tolerancePt: CGFloat = 16.0) -> CGPoint? {
        guard table.isHeaderRemoved,
              let xMinN = table.columnPositions.first, let yMinN = table.rowPositions.first else {
            return nil
        }
        let xMin = pageFrame.minX + xMinN * pageFrame.width
        let yMin = pageFrame.minY + yMinN * pageFrame.height
        let x1 = pageFrame.minX + table.columnPositions[1] * pageFrame.width
        let y1 = pageFrame.minY + table.rowPositions[1] * pageFrame.height
        // Fehlende obere Linie des ersten Feldes.
        if abs(screenPoint.y - yMin) <= tolerancePt,
           screenPoint.x >= xMin - tolerancePt, screenPoint.x <= x1 + tolerancePt {
            return CGPoint(x: min(x1, max(xMin, screenPoint.x)), y: yMin)
        }
        // Fehlende linke Linie des ersten Feldes.
        if abs(screenPoint.x - xMin) <= tolerancePt,
           screenPoint.y >= yMin - tolerancePt, screenPoint.y <= y1 + tolerancePt {
            return CGPoint(x: xMin, y: min(y1, max(yMin, screenPoint.y)))
        }
        return nil
    }

    /// Hit-tests whether a screen point lies directly on any outer or visible interior line of `table`.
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
            guard abs(screenPoint.y - y) <= tolerancePt else { continue }
            if r == 0 {
                if table.isHeaderRemoved {
                    // Obere Linie des ersten Feldes ist entfernt — nur die
                    // sichtbare Fortsetzung ab der zweiten Spalte zählt.
                    let x1 = pageFrame.minX + table.columnPositions[1] * pageFrame.width
                    if screenPoint.x >= x1 - tolerancePt { return true }
                    continue
                }
                return true
            }
            if r == table.rowCount { return true }
            for c in 0..<table.columnCount {
                if table.isDividerRemoved(TableRemovedDivider(axis: .horizontal, lineIndex: r, spanIndex: c)) { continue }
                let x0 = pageFrame.minX + table.columnPositions[c] * pageFrame.width
                let x1 = pageFrame.minX + table.columnPositions[c + 1] * pageFrame.width
                if screenPoint.x >= x0 - tolerancePt && screenPoint.x <= x1 + tolerancePt { return true }
            }
        }
        for c in 0...table.columnCount {
            let x = pageFrame.minX + table.columnPositions[c] * pageFrame.width
            guard abs(screenPoint.x - x) <= tolerancePt else { continue }
            if c == 0 {
                if table.isHeaderRemoved {
                    // Linke Linie des ersten Feldes ist entfernt — nur die
                    // sichtbare Fortsetzung ab der zweiten Zeile zählt.
                    let y1 = pageFrame.minY + table.rowPositions[1] * pageFrame.height
                    if screenPoint.y >= y1 - tolerancePt { return true }
                    continue
                }
                return true
            }
            if c == table.columnCount { return true }
            for r in 0..<table.rowCount {
                if table.isDividerRemoved(TableRemovedDivider(axis: .vertical, lineIndex: c, spanIndex: r)) { continue }
                let y0 = pageFrame.minY + table.rowPositions[r] * pageFrame.height
                let y1 = pageFrame.minY + table.rowPositions[r + 1] * pageFrame.height
                if screenPoint.y >= y0 - tolerancePt && screenPoint.y <= y1 + tolerancePt { return true }
            }
        }
        return false
    }

    /// Hit-tests ONLY interior divider segments (both visible and already-removed invisible segments)
    /// for combining/restoring cells in Table Resize mode.
    /// V233 (#1): Bei entferntem Kopf sind die beiden Aussparungs-Kanten
    /// (rechts neben / unter dem ersten Feld, d. h. vertikal c=1,r=0 und
    /// horizontal r=1,c=0) KEINE Innenlinien — sie gehören zur Kontur der
    /// Aussparung und werden hier übersprungen.
    static func hitTestInteriorDivider(screenPoint: CGPoint,
                                       table: TableData,
                                       pageFrame: CGRect,
                                       tolerancePt: CGFloat = 13.0) -> (divider: TableRemovedDivider, isRemoved: Bool, screenAnchor: CGPoint)? {
        guard table.rowCount >= 1, table.columnCount >= 1 else { return nil }
        var bestDist = tolerancePt
        var bestHit: (TableRemovedDivider, Bool, CGPoint)? = nil

        if table.columnCount > 1 {
            for c in 1..<table.columnCount {
                let x = pageFrame.minX + table.columnPositions[c] * pageFrame.width
                let d = abs(screenPoint.x - x)
                guard d <= bestDist else { continue }
                for r in 0..<table.rowCount {
                    if table.isHeaderRemoved, c == 1, r == 0 { continue }
                    let y0 = pageFrame.minY + table.rowPositions[r] * pageFrame.height
                    let y1 = pageFrame.minY + table.rowPositions[r + 1] * pageFrame.height
                    let margin = min(4.0, max(0, (y1 - y0) * 0.2))
                    if screenPoint.y >= y0 + margin && screenPoint.y <= y1 - margin {
                        let div = TableRemovedDivider(axis: .vertical, lineIndex: c, spanIndex: r)
                        let anchorY = min(y1 - margin, max(y0 + margin, screenPoint.y))
                        bestDist = d
                        bestHit = (div, table.isDividerRemoved(div), CGPoint(x: x, y: anchorY))
                    }
                }
            }
        }
        if table.rowCount > 1 {
            for r in 1..<table.rowCount {
                let y = pageFrame.minY + table.rowPositions[r] * pageFrame.height
                let d = abs(screenPoint.y - y)
                guard d <= bestDist else { continue }
                for c in 0..<table.columnCount {
                    if table.isHeaderRemoved, r == 1, c == 0 { continue }
                    let x0 = pageFrame.minX + table.columnPositions[c] * pageFrame.width
                    let x1 = pageFrame.minX + table.columnPositions[c + 1] * pageFrame.width
                    let margin = min(4.0, max(0, (x1 - x0) * 0.2))
                    if screenPoint.x >= x0 + margin && screenPoint.x <= x1 - margin {
                        let div = TableRemovedDivider(axis: .horizontal, lineIndex: r, spanIndex: c)
                        let anchorX = min(x1 - margin, max(x0 + margin, screenPoint.x))
                        bestDist = d
                        bestHit = (div, table.isDividerRemoved(div), CGPoint(x: anchorX, y: y))
                    }
                }
            }
        }
        return bestHit
    }

    // MARK: - Compatible Content, Obstacles & Cell Ownership

    /// Returns whether `stroke` interacts with tables (either as cell content or outside obstacle).
    /// Sticky Notes and note children are excluded; OTHER tables ARE obstacles!
    static func isTableCompatible(_ stroke: InkStroke, excludingTableID: UUID) -> Bool {
        if stroke.id == excludingTableID { return false }
        // V188 (#19): Locked objects (e.g. locked images / text boxes) are completely invisible
        // to table collision ("kein Platz mehr") AND never moved/shifted with columns or rows.
        if stroke.isLocked { return false }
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

    /// Determines if `stroke` belongs inside a specific effective cell group `(rowRange, colRange)` of `table`
    /// using a strict majority-inside rule (other tables are NEVER owned as cell contents —
    /// tables always act as solid outside obstacles to one another).
    static func ownedCellGroup(of stroke: InkStroke, in table: TableData,
                               excludingRemovedHeaderCell: Bool = true) -> (rowRange: Range<Int>, colRange: Range<Int>)? {
        if stroke.isTable { return nil }
        let tBounds = table.bounds
        guard tBounds.width > 1e-6, tBounds.height > 1e-6 else { return nil }
        let groups = table.effectiveCellGroups()
        guard !groups.isEmpty else { return nil }

        if stroke.isImage || stroke.isText {
            guard let sBounds = strokeBounds(stroke), sBounds.intersects(tBounds) else { return nil }
            let totalArea = max(1e-7, sBounds.width * sBounds.height)
            var bestGroup: TableCellGroup?
            var bestArea: CGFloat = 0
            var insideArea: CGFloat = 0
            for group in groups {
                let inter = sBounds.intersection(group.rect)
                if !inter.isNull && !inter.isEmpty {
                    let a = inter.width * inter.height
                    insideArea += a
                    if a > bestArea { bestArea = a; bestGroup = group }
                }
            }
            if insideArea >= totalArea * 0.50, let best = bestGroup {
                // V231 (#4): Entfernter Tabellenkopf — Inhalte des Kopf-Feldes
                // (0,0) sind KEINE Zell-Inhalte mehr: Sie dürfen beim
                // Verschieben der Tabelle nicht mitwandern.
                if excludingRemovedHeaderCell, table.isHeaderRemoved,
                   best.rowRange == 0..<1, best.colRange == 0..<1 {
                    return nil
                }
                return (best.rowRange, best.colRange)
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
        var groupCounts: [Int: Int] = [:]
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
            if let gIdx = groups.firstIndex(where: { $0.contains(row: rIdx, col: cIdx) }) {
                insideCount += 1
                groupCounts[gIdx, default: 0] += 1
            }
        }
        guard insideCount * 2 >= pts.count,
              let best = groupCounts.max(by: { $0.value < $1.value }) else {
            return nil
        }
        let g = groups[best.key]
        // V231 (#4): s. o. — Kopf-Feld-Inhalte nach entferntem Kopf nicht mehr
        // als Zell-Inhalte führen (kein Mitverschieben beim Tabellen-Move).
        if excludingRemovedHeaderCell, table.isHeaderRemoved,
           g.rowRange == 0..<1, g.colRange == 0..<1 {
            return nil
        }
        return (g.rowRange, g.colRange)
    }

    static func ownedCell(of stroke: InkStroke, in table: TableData) -> (row: Int, col: Int)? {
        guard let g = ownedCellGroup(of: stroke, in: table) else { return nil }
        return (g.rowRange.lowerBound, g.colRange.lowerBound)
    }

    /// Captures a drag session snapshot for resizing or moving a table.
    static func beginDragSession(tableID: UUID,
                                 target: TableResizeDragTarget,
                                 startNormPoint: CGPoint,
                                 strokes: [InkStroke]) -> TableDragSession? {
        guard let tableStroke = strokes.first(where: { $0.id == tableID }),
              let table = tableStroke.tableData else { return nil }
        var cellContents: [UUID: (rowRange: Range<Int>, colRange: Range<Int>, bounds: CGRect)] = [:]
        var obstacles: [CGRect] = []
        for s in strokes where isTableCompatible(s, excludingTableID: tableID) {
            guard let b = strokeBounds(s) else { continue }
            // V231 (#4): Roh-Ownership (ohne Kopf-Ausschluss) — Inhalte des
            // entfernten Kopf-Feldes (0,0) fallen aus BEIDEN Eimern heraus:
            // Sie wandern nicht mit der Tabelle UND blockieren ihre Bewegung
            // nicht als Hindernis (sie bleiben einfach als freie Seiten-
            // Inhalte an Ort und Stelle liegen).
            let rawGroup = ownedCellGroup(of: s, in: table, excludingRemovedHeaderCell: false)
            if table.isHeaderRemoved, let rawGroup,
               rawGroup.rowRange == 0..<1, rawGroup.colRange == 0..<1 {
                continue
            }
            if let group = rawGroup {
                cellContents[s.id] = (group.rowRange, group.colRange, b)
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
            // V188 (#19): Locked objects never act as obstacles even when placing/pasting a new table.
            if tableID == nil && (s.isNote || s.noteParent != nil || s.isLocked) { continue }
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
    /// when cell contents remain rigidly top-left anchored (respecting merged cell spans cleanly).
    private static func minimumWidthForColumn(_ c: Int, session: TableDragSession) -> CGFloat {
        let initColLeft = session.initialTable.columnPositions[c]
        let initColRight = session.initialTable.columnPositions[c + 1]
        let initColWidth = max(1e-5, initColRight - initColLeft)
        var req = minColumnWidthNorm
        for (_, info) in session.cellContents where info.colRange.upperBound == c + 1 {
            let groupLeft = session.initialTable.columnPositions[info.colRange.lowerBound]
            let rightFromGroup = (info.bounds.maxX - groupLeft) + contentCellPaddingNorm
            let precedingColsW = initColLeft - groupLeft
            let neededInColC = rightFromGroup - precedingColsW
            if neededInColC > req { req = neededInColC }
        }
        return min(req, initColWidth)
    }

    /// Minimum required height for row `r` so none of its cell contents exceed the bottom cell edge
    /// when cell contents remain rigidly top-left anchored (respecting merged cell spans cleanly).
    private static func minimumHeightForRow(_ r: Int, session: TableDragSession) -> CGFloat {
        let initRowTop = session.initialTable.rowPositions[r]
        let initRowBottom = session.initialTable.rowPositions[r + 1]
        let initRowHeight = max(1e-5, initRowBottom - initRowTop)
        var req = minRowHeightNorm
        for (_, info) in session.cellContents where info.rowRange.upperBound == r + 1 {
            let groupTop = session.initialTable.rowPositions[info.rowRange.lowerBound]
            let bottomFromGroup = (info.bounds.maxY - groupTop) + contentCellPaddingNorm
            let precedingRowsH = initRowTop - groupTop
            let neededInRowR = bottomFromGroup - precedingRowsH
            if neededInRowR > req { req = neededInRowR }
        }
        return min(req, initRowHeight)
    }

    /// Translates every owned cell stroke rigidly by its cell group's top-left delta (ZERO scaling!)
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
                      info.colRange.lowerBound < newTable.columnCount,
                      info.rowRange.lowerBound < newTable.rowCount {
                let dx = newTable.columnPositions[info.colRange.lowerBound] - session.initialTable.columnPositions[info.colRange.lowerBound]
                let dy = newTable.rowPositions[info.rowRange.lowerBound] - session.initialTable.rowPositions[info.rowRange.lowerBound]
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

        // Compute minimum uniform scaleX & scaleY allowed by cell contents (including combined groups).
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
        for (_, info) in session.cellContents {
            let initGroupLeft = initT.columnPositions[info.colRange.lowerBound]
            let initGroupW = max(1e-5, initT.columnPositions[info.colRange.upperBound] - initGroupLeft)
            let reqGroupW = min(initGroupW, (info.bounds.maxX - initGroupLeft) + contentCellPaddingNorm)
            minScaleX = max(minScaleX, reqGroupW / initGroupW)

            let initGroupTop = initT.rowPositions[info.rowRange.lowerBound]
            let initGroupH = max(1e-5, initT.rowPositions[info.rowRange.upperBound] - initGroupTop)
            let reqGroupH = min(initGroupH, (info.bounds.maxY - initGroupTop) + contentCellPaddingNorm)
            minScaleY = max(minScaleY, reqGroupH / initGroupH)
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
        let newTable = TableData(columnPositions: newCols, rowPositions: newRows,
                                 removedDividers: initT.removedDividers,
                                 headerRemoved: initT.headerRemoved)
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

            let minW = minimumWidthForColumn(c - 1, session: session)
            let minTargetX = prevX + minW
            let maxDeltaByPage = (1 - pageMarginNorm) - initB.maxX
            let desiredDelta = max(minTargetX - initLineX, min(maxDeltaByPage, rawX - initLineX))

            func buildTable(delta: CGFloat) -> TableData {
                var cols = initT.columnPositions
                for i in c...initT.columnCount { cols[i] += delta }
                return TableData(columnPositions: cols, rowPositions: initT.rowPositions,
                                 removedDividers: initT.removedDividers,
                                 headerRemoved: initT.headerRemoved)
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
            // V225 (#3a): „Das soll aber nicht so direkt beim Limit überschreiten passieren,
            // sondern wenn man die vorherige Spalte … überschreitet. Und vom Limit aus bis
            // dahin soll schon mal die rote Markierung umso weiter man da ist, immer mehr
            // eingeblendet werden." — Fade-Zone ab dem Limit (minTargetX): Progress 0 → 1
            // bis zur VORHERIGEN Linie (prevX); gelöscht wird erst beim Überschreiten
            // dieser Linie (rawX <= prevX). Die Spalte bleibt bei minW geklemmt.
            let inFadeZone = initT.canRemoveColumn && rawX <= minTargetX + 1e-5
            let triggersDelete = initT.canRemoveColumn && rawX <= prevX + 1e-5
            let fadeProgress: CGFloat = inFadeZone
                ? max(0, min(1, (minTargetX - rawX) / max(1e-6, minTargetX - prevX)))
                : 0
            let deleteRect: CGRect? = inFadeZone
                ? CGRect(x: prevX, y: initB.minY, width: minW, height: initB.height)
                : nil
            return TableDragOutcome(
                updatedStrokes: updated,
                updatedTable: newTable,
                updatedWidthMM: session.initialWidthMM,
                deleteHighlightRect: deleteRect,
                deleteAxis: triggersDelete ? .vertical : nil,
                deleteCellIndex: triggersDelete ? (c - 1) : nil,
                deleteProgress: fadeProgress)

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

            let minH = minimumHeightForRow(r - 1, session: session)
            let minTargetY = prevY + minH
            let maxDeltaByPage = (1 - pageMarginNorm) - initB.maxY
            let desiredDelta = max(minTargetY - initLineY, min(maxDeltaByPage, rawY - initLineY))

            func buildTable(delta: CGFloat) -> TableData {
                var rows = initT.rowPositions
                for i in r...initT.rowCount { rows[i] += delta }
                return TableData(columnPositions: initT.columnPositions, rowPositions: rows,
                                 removedDividers: initT.removedDividers,
                                 headerRemoved: initT.headerRemoved)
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
            // V225 (#3a): siehe Vertical — Fade-Zone ab dem Limit (minTargetY), Löschen
            // erst beim Überschreiten der vorherigen Zeile (rawY <= prevY).
            let inFadeZone = initT.canRemoveRow && rawY <= minTargetY + 1e-5
            let triggersDelete = initT.canRemoveRow && rawY <= prevY + 1e-5
            let fadeProgress: CGFloat = inFadeZone
                ? max(0, min(1, (minTargetY - rawY) / max(1e-6, minTargetY - prevY)))
                : 0
            let deleteRect: CGRect? = inFadeZone
                ? CGRect(x: initB.minX, y: prevY, width: initB.width, height: minH)
                : nil
            return TableDragOutcome(
                updatedStrokes: updated,
                updatedTable: newTable,
                updatedWidthMM: session.initialWidthMM,
                deleteHighlightRect: deleteRect,
                deleteAxis: triggersDelete ? .horizontal : nil,
                deleteCellIndex: triggersDelete ? (r - 1) : nil,
                deleteProgress: fadeProgress)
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

    /// Appends 1 column on the right edge if `columnCount < 25`.
    /// V224 (#5): „Die neue Zeile/Spalte soll so groß sein wie die letzte" (NICHT
    /// Durchschnitt) und „wenn nicht genug Platz … dann soll automatisch so viel Platz
    /// geschaffen werden, dass die Inhalte nicht berührt werden. Also die Inhalte
    /// rutschen einfach mit. Und auf den Linien soll nichts berührt werden. Falls das
    /// nicht reicht, dann wird weiterhin die Meldung angezeigt." — bei Platzmangel
    /// rutscht die GANZE Tabelle (Raster + Zell-Inhalte) so weit nach links, bis die
    /// volle neue Spalte sauber passt; anderer Inhalt (auch Striche auf Linien) wird
    /// dabei NIEMALS berührt/verschoben. Erst wenn kein sauberer Rutscher existiert,
    /// meldet der Aufrufer weiterhin „Kein Platz für eine weitere Spalte!".
    static func appendColumn(tableID: UUID, in strokes: [InkStroke]) -> [InkStroke]? {
        guard let idx = strokes.firstIndex(where: { $0.id == tableID }),
              let table = strokes[idx].tableData,
              table.canAddColumn else { return nil }
        let curB = table.bounds
        // V227 (#5): „… dann klicke ich Plus in der Tabelle, ohne über die Ränder
        // gezeichnet zu haben, die dort kommen werden. Die Tabelle soll NICHT nach
        // oben/links rutschen, sondern unten/rechts ein Feld erstellen, das die
        // Höhe/Breite des letzten Feldes nimmt oder — falls das nicht reicht —
        // höher/breiter geht über die neuen geschriebenen Sachen."
        // → Die Tabelle bleibt UNVERSCHOBEN verankert; der neue Streifen wächst
        //    so weit, bis alles, was in der Wachstumsrichtung an der Kante hängt,
        //    komplett eingefangen ist (bis zum Seitenrand). Die 2×-Obergrenze von
        //    V226 fiel; Hindernisse sind jetzt nur noch Inhalte, die den Streifen
        //    QUER schneiden (über die Tabellenkante hinausragend) — und auch die
        //    werden eingefangen, sobald der Streifen sie ganz umfasst.
        let minAdd = table.lastColumnWidth
        var addW = minAdd
        let obstacles = outsideObstacleBounds(forTableID: tableID, table: table, in: strokes)
        // V228 (#3c): „Abstand vom Start der neuen Spalte zur störenden Sache
        // PRO FELD einzeln messen, vergleichen und den größten Abstand
        // nehmen." — Jedes vorhandene Feld (Zeilen-Band) wird einzeln
        // betrachtet: Würde ein Hindernis im Feld-Span vom wachsenden
        // Streifen geschnitten, muss der Streifen bis zu dessen ferner
        // Außenkante wachsen. Das Maximum über alle Felder gewinnt.
        // Hindernisse, die kein Feld berühren (z. B. weit ober-/unterhalb
        // der Tabelle), blockieren nicht mehr — vorher musste der Streifen
        // jedes berührende Hindernis VOLLSTÄNDIG enthalten, was an der
        // Tabellen-Ober-/Unterkante kreuzende Inhalte unendlich wachsen
        // ließ („Kein Platz" trotz Platz).
        var grew = true
        while grew {
            grew = false
            for r in 0..<table.rowCount {
                let y0 = table.rowPositions[r]
                let y1 = table.rowPositions[r + 1]
                for ob in obstacles {
                    guard ob.maxY > y0, ob.minY < y1 else { continue } // Feld-Span berührt
                    guard ob.maxX > curB.maxX, ob.minX < curB.maxX + addW else { continue } // würde geschnitten
                    let need = ob.maxX - curB.maxX
                    if need > addW + 1e-9 { addW = need; grew = true }
                }
            }
        }
        // V231 (#4): Extra-Abstand — der Abstand von der Kante des letzten
        // Feldes bis zu den störenden Inhalten wird als zusätzlicher Freiraum
        // ans Streifen-Ende gelegt (Maximum über alle Feld-Zeilen), damit
        // übernommene Inhalte nie direkt am neuen Außenrand kleben.
        var extraGap: CGFloat = 0
        for r in 0..<table.rowCount {
            let y0 = table.rowPositions[r]
            let y1 = table.rowPositions[r + 1]
            var nearest: CGFloat = .greatestFiniteMagnitude
            for ob in obstacles where ob.maxY > y0 && ob.minY < y1
                                    && ob.minX >= curB.maxX && ob.minX < curB.maxX + addW {
                nearest = min(nearest, ob.minX - curB.maxX)
            }
            if nearest < .greatestFiniteMagnitude { extraGap = max(extraGap, nearest) }
        }
        addW += extraGap
        // Tabelle bleibt verankert (kein Rutsch): Passt der gewachsene Streifen
        // nicht ins Blatt, ist die Erweiterung unmöglich („Kein Platz"-Meldung).
        guard curB.maxX + addW <= 1 - pageMarginNorm + 1e-6 else { return nil }
        // Kein Hindernis darf vom neuen Außenrand geschnitten werden: Was den
        // Streifen kreuzt und über sein Ende hinausragt, lässt die Erweiterung
        // scheitern (nach dem Feld-Wachstum nur noch am Seitenrand möglich).
        // Hindernisse, die die alte Kante schon heute kreuzen und ganz im
        // Streifen enden, bleiben unverändert liegen (kein neuer Schnitt).
        let captureStrip = CGRect(x: curB.maxX, y: curB.minY, width: addW, height: curB.height)
        for ob in obstacles where ob.intersects(captureStrip) {
            guard ob.maxX <= captureStrip.maxX + 1e-9 else { return nil }
        }
        // V231 (#4): „wenn Inhalte dabei andere Linien kreuzen würden (bei
        // Spalte die Querlinien), ,kein Platz' melden" — ein Inhalt, der
        // vollständig im neuen Streifen läge, dabei aber eine horizontale
        // Rasterlinie der Tabelle kreuzt, wird nicht (halb) übernommen.
        for ob in obstacles where captureStrip.contains(ob) {
            for r in 1..<table.rowCount {
                let lineY = table.rowPositions[r]
                if ob.minY < lineY && ob.maxY > lineY { return nil }
            }
        }

        var grownCols = table.columnPositions
        grownCols.append(curB.maxX + addW)
        let newTable = TableData(columnPositions: grownCols, rowPositions: table.rowPositions,
                                 removedDividers: table.removedDividers,
                                 headerRemoved: table.headerRemoved)
        return translatedTableAndCellContents(strokes: strokes, tableID: tableID,
                                              from: table, to: newTable,
                                              appendedStripIsTrailing: true)
    }

    /// Appends 1 row on the bottom edge if `rowCount < 25`. V227 (#5): exakt wie
    /// `appendColumn` — Tabelle bleibt verankert, der neue Zeilen-Streifen wächst
    /// über das Geschriebene (mindestens letzte Höhe, nötigenfalls bis zum Rand).
    static func appendRow(tableID: UUID, in strokes: [InkStroke]) -> [InkStroke]? {
        guard let idx = strokes.firstIndex(where: { $0.id == tableID }),
              let table = strokes[idx].tableData,
              table.canAddRow else { return nil }
        let curB = table.bounds
        let minAdd = table.lastRowHeight
        var addH = minAdd
        let obstacles = outsideObstacleBounds(forTableID: tableID, table: table, in: strokes)
        // V228 (#3c): exakt wie bei der Spalte, nur felderweise über die
        // Spalten-Bänder: Abstand von der neuen Zeile zu jedem störenden
        // Inhalt im jeweiligen Feld-Span messen, Maximum nehmen, bis zur
        // maximalen Position unter den Inhalten wachsen lassen.
        var grew = true
        while grew {
            grew = false
            for c in 0..<table.columnCount {
                let x0 = table.columnPositions[c]
                let x1 = table.columnPositions[c + 1]
                for ob in obstacles {
                    guard ob.maxX > x0, ob.minX < x1 else { continue } // Feld-Span berührt
                    guard ob.maxY > curB.maxY, ob.minY < curB.maxY + addH else { continue } // würde geschnitten
                    let need = ob.maxY - curB.maxY
                    if need > addH + 1e-9 { addH = need; grew = true }
                }
            }
        }
        // V231 (#4): Extra-Abstand wie bei der Spalte (Maximum über alle
        // Feld-Spalten, vom letzten Feld-Ende bis zu den störenden Inhalten).
        var extraGap: CGFloat = 0
        for c in 0..<table.columnCount {
            let x0 = table.columnPositions[c]
            let x1 = table.columnPositions[c + 1]
            var nearest: CGFloat = .greatestFiniteMagnitude
            for ob in obstacles where ob.maxX > x0 && ob.minX < x1
                                    && ob.minY >= curB.maxY && ob.minY < curB.maxY + addH {
                nearest = min(nearest, ob.minY - curB.maxY)
            }
            if nearest < .greatestFiniteMagnitude { extraGap = max(extraGap, nearest) }
        }
        addH += extraGap
        guard curB.maxY + addH <= 1 - pageMarginNorm + 1e-6 else { return nil }
        let captureStrip = CGRect(x: curB.minX, y: curB.maxY, width: curB.width, height: addH)
        for ob in obstacles where ob.intersects(captureStrip) {
            guard ob.maxY <= captureStrip.maxY + 1e-9 else { return nil }
        }
        // V231 (#4): Inhalte, die beim Übernehmen eine vertikale Rasterlinie
        // kreuzen würden → „Kein Platz" (statt halb übernommener Inhalte).
        for ob in obstacles where captureStrip.contains(ob) {
            for c in 1..<table.columnCount {
                let lineX = table.columnPositions[c]
                if ob.minX < lineX && ob.maxX > lineX { return nil }
            }
        }

        var grownRows = table.rowPositions
        grownRows.append(curB.maxY + addH)
        let newTable = TableData(columnPositions: table.columnPositions, rowPositions: grownRows,
                                 removedDividers: table.removedDividers,
                                 headerRemoved: table.headerRemoved)
        return translatedTableAndCellContents(strokes: strokes, tableID: tableID,
                                              from: table, to: newTable,
                                              appendedStripIsTrailing: true)
    }

    /// V224 (#5): reine Tabellen-Übersetzung — das Raster wandert, die Zell-Inhalte
    /// rutschen mit (wie beim Verschieben der Tabelle, `applyTableAndCellShifts`),
    /// Striche auf Linien und anderer Außen-Inhalt bleiben unangetastet.
    /// V227 (#5): `appendedStripIsTrailing` (Plus-Erweiterung) — zusätzlich Inhalte
    /// übernehmen, die VOLLSTÄNDIG im neuen (noch nicht existierenden) Streifen
    /// liegen: Sie wurden „vorbereitend" unter/​neben die Tabelle geschrieben und
    /// werden jetzt Zell-Inhalt der neuen Zeile/Spalte (ohne Verschiebung).
    private static func translatedTableAndCellContents(strokes: [InkStroke], tableID: UUID,
                                                       from: TableData, to: TableData,
                                                       appendedStripIsTrailing: Bool = false) -> [InkStroke] {
        var result = strokes
        // Geänderte Positionen (Zeile/Spalte) erkennen.
        let colsChanged = from.columnPositions.count != to.columnPositions.count
            || zip(from.columnPositions, to.columnPositions).contains { abs($0 - $1) > 1e-6 }
        let rowsChanged = from.rowPositions.count != to.rowPositions.count
            || zip(from.rowPositions, to.rowPositions).contains { abs($0 - $1) > 1e-6 }
        let oldBounds = from.bounds
        let newStrip: CGRect
        if to.columnCount > from.columnCount {
            newStrip = CGRect(x: oldBounds.maxX, y: from.rowPositions.first ?? oldBounds.minY,
                              width: (to.columnPositions.last ?? oldBounds.maxX) - oldBounds.maxX,
                              height: oldBounds.height)
        } else if to.rowCount > from.rowCount {
            newStrip = CGRect(x: from.columnPositions.first ?? oldBounds.minX, y: oldBounds.maxY,
                              width: oldBounds.width,
                              height: (to.rowPositions.last ?? oldBounds.maxY) - oldBounds.maxY)
        } else {
            newStrip = .null
        }
        for i in result.indices {
            if result[i].id == tableID {
                result[i].tableData = to
                continue
            }
            guard isTableCompatible(result[i], excludingTableID: tableID) else { continue }
            if let group = ownedCellGroup(of: result[i], in: from),
               group.colRange.lowerBound < to.columnCount,
               group.rowRange.lowerBound < to.rowCount {
                let dx = to.columnPositions[group.colRange.lowerBound]
                    - from.columnPositions[group.colRange.lowerBound]
                let dy = to.rowPositions[group.rowRange.lowerBound]
                    - from.rowPositions[group.rowRange.lowerBound]
                if abs(dx) > 1e-6 || abs(dy) > 1e-6 {
                    result[i] = SelectionGeometry.translated(result[i], dx: dx, dy: dy)
                }
            } else if appendedStripIsTrailing, !newStrip.isNull, !newStrip.isEmpty,
                      let sb = strokeBounds(result[i]),
                      newStrip.contains(sb) {
                // V227 (#5): vorbereitend geschriebener Inhalt im neuen Streifen —
                // er bleibt an Ort und Stelle und ist ab jetzt Zell-Inhalt.
                continue
            }
            _ = colsChanged
            _ = rowsChanged
        }
        return result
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
        var newTable = TableData(columnPositions: newCols, rowPositions: initT.rowPositions,
                                 removedDividers: initT.removingColumn(at: colIndex),
                                 headerRemoved: initT.headerRemoved)
        // Kopf-Auto-Restore: Bleibt nur noch EINE Spalte übrig, wird der
        // entfernte Tabellenkopf automatisch wieder sichtbar eingehängt —
        // die Tabelle sieht dann aus wie eine ganz normale 1-spaltige Tabelle.
        if newTable.columnCount < 2 || newTable.rowCount < 2 {
            newTable.headerRemoved = false
        }

        var result: [InkStroke] = []
        result.reserveCapacity(session.initialStrokes.count)
        for s in session.initialStrokes {
            if s.id == session.tableID {
                var copy = s
                copy.tableData = newTable
                result.append(copy)
            } else if let info = session.cellContents[s.id] {
                if info.colRange == colIndex..<(colIndex + 1) {
                    continue // Delete contents inside the removed column
                } else if info.colRange.contains(colIndex) && info.bounds.midX < initT.columnPositions[colIndex + 1] {
                    continue
                } else if info.colRange.lowerBound > colIndex || (info.colRange.contains(colIndex) && info.bounds.midX >= initT.columnPositions[colIndex + 1]) {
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
        var newTable = TableData(columnPositions: initT.columnPositions, rowPositions: newRows,
                                 removedDividers: initT.removingRow(at: rowIndex),
                                 headerRemoved: initT.headerRemoved)
        // Kopf-Auto-Restore: Bleibt nur noch EINE Zeile übrig, wird der
        // entfernte Tabellenkopf automatisch wieder sichtbar eingehängt.
        if newTable.columnCount < 2 || newTable.rowCount < 2 {
            newTable.headerRemoved = false
        }

        var result: [InkStroke] = []
        result.reserveCapacity(session.initialStrokes.count)
        for s in session.initialStrokes {
            if s.id == session.tableID {
                var copy = s
                copy.tableData = newTable
                result.append(copy)
            } else if let info = session.cellContents[s.id] {
                if info.rowRange == rowIndex..<(rowIndex + 1) {
                    continue // Delete contents inside the removed row
                } else if info.rowRange.contains(rowIndex) && info.bounds.midY < initT.rowPositions[rowIndex + 1] {
                    continue
                } else if info.rowRange.lowerBound > rowIndex || (info.rowRange.contains(rowIndex) && info.bounds.midY >= initT.rowPositions[rowIndex + 1]) {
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
