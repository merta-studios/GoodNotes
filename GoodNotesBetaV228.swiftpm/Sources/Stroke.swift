import CoreGraphics
import Foundation
import UIKit
import UniformTypeIdentifiers

// Coordinates are fractions of the A5 page, independent of the current zoom and screen.
// The model deliberately contains no encoder-to-disk, autosave, import or export yet.
enum DrawingTool: String, Codable {
    case fineliner, highlighter, pencil, tape, drawShape, eraser, lasso
}

// Only preferences (not notebook data) persist between launches.
enum EraserMode: String, CaseIterable, Equatable {
    case standard, precision, stroke

    var title: String {
        switch self {
        case .standard: return "Standard"
        case .precision: return "Präzision"
        case .stroke: return "Strich"
        }
    }

    var iconName: String {
        switch self {
        case .standard: return "EraserStandard"
        case .precision: return "EraserPrecision"
        case .stroke: return "EraserStroke"
        }
    }

    var blattwerkIcon: String {
        switch self {
        case .standard: return "BWEraserStandardColor"
        case .precision: return "BWEraserPrecisionColor"
        case .stroke: return "BWEraserStrokeColor"
        }
    }

    /// V228 (#6a): Gleiche Größen wie die anderen Radierer (kein 0,28-Faktor
    /// mehr — die „Präzision" entsteht durch die Masken-Radierung der
    /// Striche, nicht durch einen winzigen Radius).
    var radiusFactor: CGFloat { 1 }
}

struct StrokeSample: Codable, Equatable {
    var x: Double
    var y: Double
    var time: TimeInterval       // Seconds since the first sample in this stroke.
    var force: Double            // Normalized force, 0...1.
    var altitude: Double         // Pencil tilt in radians.
    var azimuth: Double          // Pencil direction in radians.
    var roll: Double = 0         // Pencil Pro axial rotation in radians.

    var point: CGPoint { CGPoint(x: CGFloat(x), y: CGFloat(y)) }
}

enum InkShapeKind: String, Codable {
    case line, curve, rectangle, circle, ellipse, polyline
    /// V97 (#15): Multi-point smooth dynamic curve and 90°-orthogonal dynamic elbow curve.
    case dynamicCurve, dynamicElbow

    var isDynamicLine: Bool {
        self == .dynamicCurve || self == .dynamicElbow
    }

    /// Only open line/curve shapes may snap endpoints to other open shapes.
    var supportsShapeSnapping: Bool {
        self == .line || self == .curve || self == .polyline ||
            self == .dynamicCurve || self == .dynamicElbow
    }

    /// Lines and polylines merge into polylines on endpoint snap; Bezier curves,
    /// Dynamic Curves, and Dynamic Elbow Curves NEVER merge into another object.
    var mergesIntoPolyline: Bool {
        self == .line || self == .polyline
    }

    /// V97 (#15): Only Dynamic Curves and Dynamic Elbow Curves support arrowheads.
    var supportsArrowheads: Bool {
        self == .dynamicCurve || self == .dynamicElbow
    }
}

// All geometry uses normalized page coordinates; points may extend past 0...1.
// A recognized shape keeps editable handles, while its sampled outline is also
// stored in InkStroke so the existing eraser can split it into real fragments.
struct InkShape: Codable, Equatable {
    var kind: InkShapeKind
    var start: CGPoint
    var end: CGPoint
    var middle: CGPoint = .zero
    var corners: [CGPoint] = []
    var draggedCorner: Int = 0
    var vertices: [CGPoint] = []
    var rotation: CGFloat = 0
    /// V96 (#10, #12): Corner rounding fraction in 0...1 for `.rectangle` and `.polyline`.
    var cornerRounding: CGFloat = 0
    /// V97 (#15): Arrowhead styles — supported ONLY on `.dynamicCurve` and `.dynamicElbow`.
    var startArrowhead: FormsArrowheadStyle = .none
    var endArrowhead: FormsArrowheadStyle = .none
    /// V190 (#3): Locked nib orientation for straight rounded-marker lines (`true` = 90° thin edge,
    /// `false` = broad chisel edge). Preserved across endpoint edits so dragging never flips roll.
    var markerThinEdge: Bool? = nil

    var hasArrowheads: Bool {
        kind.supportsArrowheads && (startArrowhead != .none || endArrowhead != .none)
    }

    enum CodingKeys: String, CodingKey {
        case kind, start, end, middle, corners, draggedCorner, vertices, rotation,
             cornerRounding, startArrowhead, endArrowhead, markerThinEdge
    }

    init(kind: InkShapeKind, start: CGPoint, end: CGPoint,
         middle: CGPoint = .zero, corners: [CGPoint] = [],
         draggedCorner: Int = 0, vertices: [CGPoint] = [],
         rotation: CGFloat = 0, cornerRounding: CGFloat = 0,
         startArrowhead: FormsArrowheadStyle = .none,
         endArrowhead: FormsArrowheadStyle = .none,
         markerThinEdge: Bool? = nil) {
        self.kind = kind
        self.start = start
        self.end = end
        self.middle = middle
        self.corners = corners
        self.draggedCorner = draggedCorner
        self.vertices = vertices
        self.rotation = rotation
        self.cornerRounding = kind == .rectangle || kind == .polyline ? max(0, min(1, cornerRounding)) : 0
        self.startArrowhead = kind.supportsArrowheads ? startArrowhead : .none
        self.endArrowhead = kind.supportsArrowheads ? endArrowhead : .none
        self.markerThinEdge = kind == .line ? markerThinEdge : nil
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = try container.decode(InkShapeKind.self, forKey: .kind)
        start = try container.decode(CGPoint.self, forKey: .start)
        end = try container.decode(CGPoint.self, forKey: .end)
        middle = try container.decodeIfPresent(CGPoint.self, forKey: .middle) ?? .zero
        corners = try container.decodeIfPresent([CGPoint].self, forKey: .corners) ?? []
        draggedCorner = try container.decodeIfPresent(Int.self, forKey: .draggedCorner) ?? 0
        vertices = try container.decodeIfPresent([CGPoint].self, forKey: .vertices) ?? []
        rotation = try container.decodeIfPresent(CGFloat.self, forKey: .rotation) ?? 0
        let rawRounding = max(0, min(1, try container.decodeIfPresent(CGFloat.self, forKey: .cornerRounding) ?? 0))
        cornerRounding = (kind == .rectangle || kind == .polyline) ? rawRounding : 0
        let rawStart = try container.decodeIfPresent(FormsArrowheadStyle.self, forKey: .startArrowhead) ?? .none
        let rawEnd = try container.decodeIfPresent(FormsArrowheadStyle.self, forKey: .endArrowhead) ?? .none
        startArrowhead = kind.supportsArrowheads ? rawStart : .none
        endArrowhead = kind.supportsArrowheads ? rawEnd : .none
        let rawThin = try container.decodeIfPresent(Bool.self, forKey: .markerThinEdge)
        markerThinEdge = (kind == .line) ? rawThin : nil
    }

    var supportsCornerRounding: Bool {
        switch kind {
        case .rectangle, .polyline: return true
        default: return false
        }
    }

    var isClosed: Bool {
        switch kind {
        case .rectangle, .circle, .ellipse: return true
        case .line, .curve, .dynamicCurve, .dynamicElbow: return false
        case .polyline:
            guard vertices.count >= 4, let first = vertices.first, let last = vertices.last else {
                return false
            }
            return hypot(first.x - last.x, (first.y - last.y) * InkGeometry.pageAspect) < 0.002
        }
    }

    /// V197 (#1): Start and end vertex are ONE merged point ("verschmolzen zu einem Punkt") —
    /// the strict closure test for "Füllung". Unlike `isClosed` (proximity < 0.002 ≈ 1.5 pt)
    /// this demands the actual merged state (≤ ~0.5 pt), never mere closeness ("fast einrasten").
    var hasMergedEndpoints: Bool {
        guard kind == .polyline, vertices.count >= 4,
              let first = vertices.first, let last = vertices.last else {
            return false
        }
        return hypot(first.x - last.x, (first.y - last.y) * InkGeometry.pageAspect) <= 0.0007
    }

    func normalizedCorners() -> [CGPoint] {
        if corners.count == 4 { return corners }
        return [start, CGPoint(x: end.x, y: start.y), end, CGPoint(x: start.x, y: end.y)]
    }

    /// Semi-axes in physical page-width units (x = page width, y = page height * aspect)
    /// for `.circle` and `.ellipse`.
    func radialSemiAxes() -> (rx: CGFloat, ry: CGFloat) {
        let aspect = InkGeometry.pageAspect
        if kind == .circle {
            let r = max(0.001, hypot(end.x - start.x, (end.y - start.y) * aspect))
            return (r, r)
        }
        return (max(0.001, abs(end.x - start.x)),
                max(0.001, abs(end.y - start.y) * aspect))
    }

    /// Maps local physical coordinates (u along rotated major axis, v perpendicular)
    /// centered at `start` back into normalized page coordinates.
    func pointFromLocalAxes(u: CGFloat, v: CGFloat) -> CGPoint {
        let aspect = InkGeometry.pageAspect
        let c = cos(rotation), s = sin(rotation)
        let wx = u * c - v * s
        let wy = u * s + v * c
        return CGPoint(x: start.x + wx, y: start.y + wy / aspect)
    }

    /// Four corners of the rotated bounding box for `.rectangle`, `.ellipse`, and `.circle`.
    func frameCorners() -> [CGPoint]? {
        switch kind {
        case .rectangle:
            return normalizedCorners()
        case .ellipse, .circle:
            let (rx, ry) = radialSemiAxes()
            return [
                pointFromLocalAxes(u: -rx, v: -ry),
                pointFromLocalAxes(u: rx, v: -ry),
                pointFromLocalAxes(u: rx, v: ry),
                pointFromLocalAxes(u: -rx, v: ry),
            ]
        case .line, .curve, .polyline, .dynamicCurve, .dynamicElbow:
            return nil
        }
    }

    /// Edit-Points handles for all geometric & dynamic shape types:
    /// - Viereck: 8 (4 corners + 4 edge midpoints)
    /// - Gerade Linie: 2 (start, end)
    /// - Bezier-Kurve: 3 (start, on-curve middle, end)
    /// - Oval & Kreis: 8 (4 corners + 4 cardinal sides)
    /// - Zusammengesetzte Linien: vertices (deduplicating closing vertex)
    /// - Dynamische Kurve: all control points (>= 2)
    /// - Dynamische Eckkurve: start, intermediate segment midpoints, end
    func editHandles() -> [CGPoint] {
        switch kind {
        case .line:
            return [start, end]
        case .curve:
            return [start, middle, end]
        case .rectangle:
            let c = normalizedCorners()
            return [
                c[0], c[1], c[2], c[3],
                CGPoint(x: (c[0].x + c[1].x) / 2, y: (c[0].y + c[1].y) / 2),
                CGPoint(x: (c[1].x + c[2].x) / 2, y: (c[1].y + c[2].y) / 2),
                CGPoint(x: (c[2].x + c[3].x) / 2, y: (c[2].y + c[3].y) / 2),
                CGPoint(x: (c[3].x + c[0].x) / 2, y: (c[3].y + c[0].y) / 2),
            ]
        case .ellipse, .circle:
            let (rx, ry) = radialSemiAxes()
            return [
                pointFromLocalAxes(u: -rx, v: -ry),
                pointFromLocalAxes(u: rx, v: -ry),
                pointFromLocalAxes(u: rx, v: ry),
                pointFromLocalAxes(u: -rx, v: ry),
                pointFromLocalAxes(u: 0, v: -ry),
                pointFromLocalAxes(u: rx, v: 0),
                pointFromLocalAxes(u: 0, v: ry),
                pointFromLocalAxes(u: -rx, v: 0),
            ]
        case .polyline:
            if isClosed, vertices.count >= 4 {
                return Array(vertices.dropLast())
            }
            return vertices
        case .dynamicCurve:
            return vertices.count >= 2 ? vertices : [start, end]
        case .dynamicElbow:
            let corners = vertices.count >= 2 ? vertices : [start, end]
            return DynamicCurveGeometry.elbowEditHandles(corners: corners).map(\.point)
        }
    }

    /// Absolute world orientation angle (in physical page space) used for
    /// 45° rotation snapping in Edit-Points mode. Only lines, rectangles, and
    /// ovals snap to world 45° angles in Edit-Points mode.
    func worldRotationAngle() -> CGFloat? {
        let aspect = InkGeometry.pageAspect
        switch kind {
        case .line:
            return atan2((end.y - start.y) * aspect, end.x - start.x)
        case .rectangle:
            let c = normalizedCorners()
            return atan2((c[1].y - c[0].y) * aspect, c[1].x - c[0].x)
        case .ellipse:
            return rotation
        case .circle, .curve, .polyline, .dynamicCurve, .dynamicElbow:
            return nil
        }
    }

    // Discrete positions for joining independent * shapes.
    func anchors() -> [CGPoint] {
        switch kind {
        case .line: return [start, end]
        case .curve: return [start, end]
        case .polyline:
            if isClosed { return [] }
            guard let first = vertices.first, let last = vertices.last else { return [] }
            return [first, last]
        case .dynamicCurve, .dynamicElbow:
            if let first = vertices.first, let last = vertices.last {
                return [first, last]
            }
            return [start, end]
        case .rectangle, .circle, .ellipse:
            return []
        }
    }

    func points() -> [CGPoint] {
        switch kind {
        case .line:
            let dx: CGFloat = end.x - start.x
            let dy: CGFloat = end.y - start.y
            var outline: [CGPoint] = []
            for index in 0...64 {
                let t: CGFloat = CGFloat(index) / 64
                outline.append(CGPoint(x: start.x + dx * t, y: start.y + dy * t))
            }
            return outline
        case .curve:
            // The curve passes through middle at t=0.5.
            let controlX: CGFloat = 2 * middle.x - (start.x + end.x) / 2
            let controlY: CGFloat = 2 * middle.y - (start.y + end.y) / 2
            var outline: [CGPoint] = []
            for index in 0...64 {
                let t: CGFloat = CGFloat(index) / 64
                let u: CGFloat = 1 - t
                let startWeight: CGFloat = u * u
                let controlWeight: CGFloat = 2 * u * t
                let endWeight: CGFloat = t * t
                let x: CGFloat = startWeight * start.x + controlWeight * controlX + endWeight * end.x
                let y: CGFloat = startWeight * start.y + controlWeight * controlY + endWeight * end.y
                outline.append(CGPoint(x: x, y: y))
            }
            return outline
        case .rectangle:
            let vertices = normalizedCorners()
            if cornerRounding > 0.001 {
                return Self.roundedPolygonPoints(vertices: vertices, closed: true,
                                                 rounding: cornerRounding)
            }
            var outline: [CGPoint] = []
            for side in 0..<4 {
                let a: CGPoint = vertices[side]
                let b: CGPoint = vertices[(side + 1) % 4]
                let dx: CGFloat = b.x - a.x
                let dy: CGFloat = b.y - a.y
                for index in 0..<24 {
                    let t: CGFloat = CGFloat(index) / 24
                    outline.append(CGPoint(x: a.x + dx * t, y: a.y + dy * t))
                }
            }
            outline.append(vertices[0])
            return outline
        case .polyline:
            guard vertices.count > 1 else { return vertices }
            if cornerRounding > 0.001 && vertices.count >= 3 {
                if isClosed && vertices.count >= 4 {
                    return Self.roundedPolygonPoints(vertices: Array(vertices.dropLast()),
                                                     closed: true,
                                                     rounding: cornerRounding)
                } else {
                    return Self.roundedPolygonPoints(vertices: vertices,
                                                     closed: false,
                                                     rounding: cornerRounding)
                }
            }
            var outline: [CGPoint] = []
            for side in 0..<(vertices.count - 1) {
                let a = vertices[side], b = vertices[side + 1]
                let dx: CGFloat = b.x - a.x
                let dy: CGFloat = b.y - a.y
                for index in 0..<16 {
                    let t: CGFloat = CGFloat(index) / 16
                    outline.append(CGPoint(x: a.x + dx * t, y: a.y + dy * t))
                }
            }
            outline.append(vertices[vertices.count - 1])
            return outline
        case .ellipse:
            let (rx, ry) = radialSemiAxes()
            return (0...96).map { index in
                let angle = CGFloat(index) * (2 * CGFloat.pi / 96)
                return pointFromLocalAxes(u: rx * cos(angle), v: ry * sin(angle))
            }
        case .circle:
            let dx: CGFloat = end.x - start.x
            let dy: CGFloat = (end.y - start.y) * InkGeometry.pageAspect
            let radius: CGFloat = hypot(dx, dy)
            var outline: [CGPoint] = []
            for index in 0...96 {
                let angle: CGFloat = CGFloat(index) * (2 * CGFloat.pi / 96)
                let x: CGFloat = start.x + radius * cos(angle)
                let y: CGFloat = start.y + radius * sin(angle) / InkGeometry.pageAspect
                outline.append(CGPoint(x: x, y: y))
            }
            return outline
        case .dynamicCurve:
            let ctrl = vertices.count >= 2 ? vertices : [start, end]
            return DynamicCurveGeometry.curvePoints(through: ctrl)
        case .dynamicElbow:
            let corners = vertices.count >= 2 ? vertices : [start, end]
            return DynamicCurveGeometry.elbowPoints(corners: corners)
        }
    }

    /// V96 (#10, #12): Generates dense normalized contour points with exact circular-fillet
    /// corner rounding in physical page-aspect space for `.rectangle` and `.polyline`.
    static func roundedPolygonPoints(vertices: [CGPoint], closed: Bool, rounding: CGFloat) -> [CGPoint] {
        let n = vertices.count
        guard n >= 2 else { return vertices }
        let aspect = InkGeometry.pageAspect
        let frac = max(0, min(1, rounding))
        let phys = vertices.map { CGPoint(x: $0.x, y: $0.y * aspect) }

        struct CornerFillet {
            let entry: CGPoint
            let exit: CGPoint
            let arcPoints: [CGPoint]
        }

        var fillets: [CornerFillet] = []
        fillets.reserveCapacity(n)

        for i in 0..<n {
            let curr = phys[i]
            if !closed && (i == 0 || i == n - 1) {
                fillets.append(CornerFillet(entry: curr, exit: curr, arcPoints: [curr]))
                continue
            }
            let prev = phys[(i - 1 + n) % n]
            let next = phys[(i + 1) % n]
            let inX = prev.x - curr.x, inY = prev.y - curr.y
            let outX = next.x - curr.x, outY = next.y - curr.y
            let len1 = hypot(inX, inY)
            let len2 = hypot(outX, outY)
            guard len1 > 1e-6, len2 > 1e-6 else {
                fillets.append(CornerFillet(entry: curr, exit: curr, arcPoints: [curr]))
                continue
            }
            let u1 = CGPoint(x: inX / len1, y: inY / len1)
            let u2 = CGPoint(x: outX / len2, y: outY / len2)
            let dotVal = max(-1, min(1, u1.x * u2.x + u1.y * u2.y))
            let trim = min(len1, len2) * 0.5 * frac
            guard trim > 1e-6 else {
                fillets.append(CornerFillet(entry: curr, exit: curr, arcPoints: [curr]))
                continue
            }
            let entry = CGPoint(x: curr.x + u1.x * trim, y: curr.y + u1.y * trim)
            let exit = CGPoint(x: curr.x + u2.x * trim, y: curr.y + u2.y * trim)
            let halfAngle = acos(dotVal) * 0.5
            let bx = u1.x + u2.x, by = u1.y + u2.y
            let bLen = hypot(bx, by)
            var arcPts: [CGPoint] = []
            if abs(dotVal) < 0.9995 && halfAngle > 0.01 && halfAngle < (.pi * 0.5 - 0.01) && bLen > 1e-6 {
                let radius = trim * tan(halfAngle)
                let distToCenter = trim / cos(halfAngle)
                let center = CGPoint(x: curr.x + (bx / bLen) * distToCenter,
                                     y: curr.y + (by / bLen) * distToCenter)
                let a1 = atan2(entry.y - center.y, entry.x - center.x)
                let a2 = atan2(exit.y - center.y, exit.x - center.x)
                let delta = atan2(sin(a2 - a1), cos(a2 - a1))
                let arcSteps = 12
                arcPts.reserveCapacity(arcSteps + 1)
                for step in 0...arcSteps {
                    let a = a1 + delta * (CGFloat(step) / CGFloat(arcSteps))
                    arcPts.append(CGPoint(x: center.x + radius * cos(a),
                                          y: center.y + radius * sin(a)))
                }
            } else {
                let steps = 8
                arcPts.reserveCapacity(steps + 1)
                for step in 0...steps {
                    let t = CGFloat(step) / CGFloat(steps)
                    let u = 1 - t
                    arcPts.append(CGPoint(
                        x: u * u * entry.x + 2 * u * t * curr.x + t * t * exit.x,
                        y: u * u * entry.y + 2 * u * t * curr.y + t * t * exit.y))
                }
            }
            fillets.append(CornerFillet(entry: entry, exit: exit, arcPoints: arcPts))
        }

        var physOutline: [CGPoint] = []
        let segmentCount = closed ? n : (n - 1)
        for i in 0..<n {
            for pt in fillets[i].arcPoints {
                if let last = physOutline.last,
                   hypot(pt.x - last.x, pt.y - last.y) < 1e-6 { continue }
                physOutline.append(pt)
            }
            if i < segmentCount {
                let a = fillets[i].exit
                let b = fillets[(i + 1) % n].entry
                let segLen = hypot(b.x - a.x, b.y - a.y)
                if segLen > 1e-5 {
                    let subSteps = 12
                    for s in 1..<subSteps {
                        let t = CGFloat(s) / CGFloat(subSteps)
                        physOutline.append(CGPoint(x: a.x + (b.x - a.x) * t,
                                                   y: a.y + (b.y - a.y) * t))
                    }
                }
            }
        }
        if closed, let first = physOutline.first {
            if let last = physOutline.last, hypot(first.x - last.x, first.y - last.y) > 1e-6 {
                physOutline.append(first)
            }
        }
        return physOutline.map { CGPoint(x: $0.x, y: $0.y / aspect) }
    }

    /// Closed interior fill path mapped into `frame`, honoring `cornerRounding` when set.
    func fillCGPath(in frame: CGRect) -> CGPath? {
        guard isClosed else { return nil }
        let outline = points()
        guard outline.count >= 3 else { return nil }
        let path = CGMutablePath()
        let first = CGPoint(x: frame.minX + outline[0].x * frame.width,
                            y: frame.minY + outline[0].y * frame.height)
        path.move(to: first)
        for pt in outline.dropFirst() {
            path.addLine(to: CGPoint(x: frame.minX + pt.x * frame.width,
                                     y: frame.minY + pt.y * frame.height))
        }
        path.closeSubpath()
        return path
    }
}

enum PageObjectCategory: String, CaseIterable {
    case pen
    case highlighter
    case crayon
    case tape
    case shapes
    case text
    case images
    case notes
    case tables

    var title: String {
        switch self {
        case .pen: return "Stift"
        case .highlighter: return "Textmarker"
        case .crayon: return "Buntstift"
        case .tape: return "Tape"
        case .shapes: return "Formen"
        case .text: return "Text"
        case .images: return "Bilder"
        case .notes: return "Notizzettel"
        case .tables: return "Tabellen"
        }
    }

    static func category(of stroke: InkStroke) -> PageObjectCategory? {
        if stroke.isNote { return .notes }
        if stroke.isImage { return .images }
        if stroke.isText { return .text }
        if stroke.isTable { return .tables }
        if stroke.tool == .tape { return .tape }
        if stroke.tool == .drawShape || stroke.shape != nil || stroke.wasShapeFragment {
            return .shapes
        }
        switch stroke.tool {
        case .fineliner: return .pen
        case .highlighter: return .highlighter
        case .pencil: return .crayon
        case .drawShape: return .shapes
        case .tape: return .tape
        case .eraser, .lasso: return nil
        }
    }
}

struct InkStroke: Codable, Identifiable, Equatable {
    var id = UUID()
    var tool: DrawingTool = .fineliner
    var samples: [StrokeSample]
    var shape: InkShape? = nil
    var wasPrecisionClipped = false
    var wasShapeFragment = false // Its samples ARE its real editable vertices.
    var isClosedFragment = false // Implicit final straight edge, no duplicate vertex.
    var appearance = InkAppearance()
    // A note is a first-class page item; its attached ink remains separate
    // strokes so it can be selected and moved independently of the note.
    var isNote = false
    var noteParent: UUID? = nil
    var noteCollapsed = false
    var noteOpenShape: InkShape? = nil
    /// V84: Tape can be temporarily revealed (no shadow, semi-transparent) on tap.
    var tapeRevealed = false
    /// V85: Inserted image object backed by ImageAssetStore (lossless crop in 0...1).
    var isImage = false
    var imageAssetID: UUID? = nil
    /// V88 (#4): Untouched original image asset stored alongside every inserted image.
    var originalImageAssetID: UUID? = nil
    var imageCropRect: CGRect? = nil
    /// V87 (#18): Locked image pinned permanently to the very back layer until
    /// explicitly unlocked from Image Tool Settings.
    var isLocked = false
    /// V88 (#15): Editable canvas text box object.
    var isText = false
    var textData: TextBoxData? = nil
    /// V99 (#10): Dedicated editable canvas table (always layered above Highlighter, below all other ink/objects).
    var isTable = false
    var tableData: TableData? = nil
    /// V99 (#11): True when this stroke is a closed geometric shape eligible for "Kein Strich".
    var isClosedGeometricShape: Bool {
        guard !isTable, !isNote, !isImage, !isText else { return false }
        return shape?.isClosed == true
    }
    var supportsArrowheads: Bool { shape?.kind.supportsArrowheads == true }

    private enum CodingKeys: String, CodingKey {
        case id, tool, samples, shape, wasPrecisionClipped, wasShapeFragment,
             isClosedFragment, appearance, isNote, noteParent, noteCollapsed,
             noteOpenShape, tapeRevealed, isImage, imageAssetID,
             originalImageAssetID, imageCropRect, isLocked, isText, textData,
             isTable, tableData
    }

    init(id: UUID = UUID(), tool: DrawingTool = .fineliner,
         samples: [StrokeSample], shape: InkShape? = nil,
         wasPrecisionClipped: Bool = false, wasShapeFragment: Bool = false,
         isClosedFragment: Bool = false, appearance: InkAppearance = InkAppearance(),
         isNote: Bool = false, noteParent: UUID? = nil, noteCollapsed: Bool = false,
         noteOpenShape: InkShape? = nil, tapeRevealed: Bool = false,
         isImage: Bool = false, imageAssetID: UUID? = nil,
         originalImageAssetID: UUID? = nil, imageCropRect: CGRect? = nil,
         isLocked: Bool = false, isText: Bool = false, textData: TextBoxData? = nil,
         isTable: Bool = false, tableData: TableData? = nil) {
        self.id = id
        self.tool = tool
        self.samples = samples
        self.shape = shape
        self.wasPrecisionClipped = wasPrecisionClipped
        self.wasShapeFragment = wasShapeFragment
        self.isClosedFragment = isClosedFragment
        self.appearance = appearance
        self.isNote = isNote
        self.noteParent = noteParent
        self.noteCollapsed = noteCollapsed
        self.noteOpenShape = noteOpenShape
        self.tapeRevealed = tapeRevealed
        self.isImage = isImage
        self.imageAssetID = imageAssetID
        self.originalImageAssetID = originalImageAssetID ?? imageAssetID
        self.imageCropRect = imageCropRect
        self.isLocked = isLocked
        self.isText = isText
        self.textData = textData
        self.isTable = isTable
        self.tableData = tableData
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        tool = (try? c.decode(DrawingTool.self, forKey: .tool)) ?? .fineliner
        samples = (try? c.decode([StrokeSample].self, forKey: .samples)) ?? []
        shape = try? c.decode(InkShape.self, forKey: .shape)
        wasPrecisionClipped = (try? c.decode(Bool.self, forKey: .wasPrecisionClipped)) ?? false
        wasShapeFragment = (try? c.decode(Bool.self, forKey: .wasShapeFragment)) ?? false
        isClosedFragment = (try? c.decode(Bool.self, forKey: .isClosedFragment)) ?? false
        appearance = (try? c.decode(InkAppearance.self, forKey: .appearance)) ?? InkAppearance()
        isNote = (try? c.decode(Bool.self, forKey: .isNote)) ?? false
        noteParent = try? c.decode(UUID.self, forKey: .noteParent)
        noteCollapsed = (try? c.decode(Bool.self, forKey: .noteCollapsed)) ?? false
        noteOpenShape = try? c.decode(InkShape.self, forKey: .noteOpenShape)
        tapeRevealed = (try? c.decode(Bool.self, forKey: .tapeRevealed)) ?? false
        isImage = (try? c.decode(Bool.self, forKey: .isImage)) ?? false
        imageAssetID = try? c.decode(UUID.self, forKey: .imageAssetID)
        originalImageAssetID = (try? c.decode(UUID.self, forKey: .originalImageAssetID)) ?? imageAssetID
        imageCropRect = try? c.decode(CGRect.self, forKey: .imageCropRect)
        isLocked = (try? c.decode(Bool.self, forKey: .isLocked)) ?? false
        isText = (try? c.decode(Bool.self, forKey: .isText)) ?? false
        textData = try? c.decode(TextBoxData.self, forKey: .textData)
        isTable = (try? c.decode(Bool.self, forKey: .isTable)) ?? false
        tableData = try? c.decode(TableData.self, forKey: .tableData)
    }

    /// V112: O(1) Copy-on-Write buffer-identity fast path for `[StrokeSample]` equality.
    /// Avoids scanning hundreds of `StrokeSample` structs in `-Onone` when comparing
    /// cached or undo-snapshotted strokes whose sample arrays share the same CoW backing.
    @inline(__always)
    static func samplesEqualFast(_ lhs: [StrokeSample], _ rhs: [StrokeSample]) -> Bool {
        if lhs.count != rhs.count { return false }
        if lhs.isEmpty { return true }
        let sameBacking = lhs.withUnsafeBufferPointer { a in
            rhs.withUnsafeBufferPointer { b in
                a.baseAddress == b.baseAddress
            }
        }
        if sameBacking { return true }
        return lhs == rhs
    }

    static func == (lhs: InkStroke, rhs: InkStroke) -> Bool {
        guard lhs.id == rhs.id,
              lhs.tool == rhs.tool,
              lhs.samples.count == rhs.samples.count,
              lhs.wasPrecisionClipped == rhs.wasPrecisionClipped,
              lhs.wasShapeFragment == rhs.wasShapeFragment,
              lhs.isClosedFragment == rhs.isClosedFragment,
              lhs.isNote == rhs.isNote,
              lhs.noteParent == rhs.noteParent,
              lhs.noteCollapsed == rhs.noteCollapsed,
              lhs.tapeRevealed == rhs.tapeRevealed,
              lhs.isImage == rhs.isImage,
              lhs.imageAssetID == rhs.imageAssetID,
              lhs.originalImageAssetID == rhs.originalImageAssetID,
              lhs.imageCropRect == rhs.imageCropRect,
              lhs.isLocked == rhs.isLocked,
              lhs.isText == rhs.isText,
              lhs.isTable == rhs.isTable,
              lhs.appearance == rhs.appearance,
              lhs.shape == rhs.shape,
              lhs.noteOpenShape == rhs.noteOpenShape,
              lhs.textData == rhs.textData,
              lhs.tableData == rhs.tableData else {
            return false
        }
        return samplesEqualFast(lhs.samples, rhs.samples)
    }

    /// V197 (#1): TRUE only when this stroke really is a snapped, CLOSED form whose start and end
    /// have merged into ONE point — "wo es wirklich kein Ende und Anfang der Linien mehr gibt und
    /// sie verschmolzen sind zu einem Punkt".
    ///
    /// This is the single gate every fill path must consult. Previously "Füllung" was offered and
    /// applied as soon as the endpoints were merely NEAR each other (option from ~15 pt, render
    /// from ~12 pt / ~2.6 pt / ~1.5 pt — "sie nur fast einrasten würden"), so open forms that never
    /// merged were filled. A fill may exist ONLY on a form that is actually closed.
    var isSnappedClosedForm: Bool {
        guard let shape else { return false }
        guard !isNote, !isImage, !isText, !isTable else { return false }
        switch shape.kind {
        case .circle, .ellipse, .rectangle:
            // Recognized rings have no start/end at all.
            return true
        case .polyline:
            // A polyline is closed only when its own first and last vertex ARE one merged point —
            // not when they are within snapping/near distance of each other.
            return shape.hasMergedEndpoints
        default:
            // line, curve, dynamicCurve, dynamicElbow: never a fillable closed form.
            return false
        }
    }

    mutating func setShape(_ newShape: InkShape) {
        var resolvedShape = newShape
        var template = samples.first ?? StrokeSample(x: 0, y: 0, time: 0, force: 0,
                                                     altitude: 0, azimuth: 0)
        // V189 (#3) / V190 (#3): Lock & preserve straight rounded-marker nib rotation
        // (especially the 90° thin edge) across creation AND every subsequent endpoint drag.
        if tool == .highlighter && resolvedShape.kind == .line {
            let newDir = atan2((resolvedShape.end.y - resolvedShape.start.y) * InkGeometry.pageAspect,
                               resolvedShape.end.x - resolvedShape.start.x)
            if let existingLock = shape?.markerThinEdge ?? resolvedShape.markerThinEdge {
                resolvedShape.markerThinEdge = existingLock
                let targetNibRoll = existingLock ? newDir : (newDir + .pi / 2)
                var encoded = Double(.pi / 2 - targetNibRoll)
                if abs(encoded) < 0.001 { encoded = 0.002 }
                template.roll = encoded
            } else if samples.count >= 2 {
                // First conversion into a straight line (or legacy shape before V190):
                // inspect roll against the prior line direction if editing an existing line.
                let refDir: CGFloat
                if let prev = shape, prev.kind == .line,
                   hypot(prev.end.x - prev.start.x, prev.end.y - prev.start.y) > 1e-5 {
                    refDir = atan2((prev.end.y - prev.start.y) * InkGeometry.pageAspect,
                                   prev.end.x - prev.start.x)
                } else {
                    refDir = newDir
                }
                let thin = appearance.reactToRotation &&
                    MarkerNib.detectThinEdge(direction: refDir, samples: samples)
                resolvedShape.markerThinEdge = thin
                let targetNibRoll = thin ? newDir : (newDir + .pi / 2)
                var encoded = Double(.pi / 2 - targetNibRoll)
                if abs(encoded) < 0.001 { encoded = 0.002 }
                template.roll = encoded
            }
        }
        shape = resolvedShape
        // V99 (#11): If a closed geometric shape becomes an open shape, re-enable its outline immediately.
        if !resolvedShape.isClosed && appearance.hideOutline {
            appearance.hideOutline = false
        }
        samples = resolvedShape.points().enumerated().map { index, point in
            var sample = template
            sample.x = Double(point.x)
            sample.y = Double(point.y)
            sample.time = Double(index) / 96
            return sample
        }
    }
}

struct NotebookPage: Codable {
    // V111: Stable per-page identifier so per-page projection & spatial caches stay
    // collision-free even across page insertion, deletion, duplication, and Undo/Redo.
    var id: UUID = UUID()
    // A5 is 148 × 210 mm. Coordinates in samples are normalized to this page.
    var widthMillimeters: Double = 148
    var heightMillimeters: Double = 210
    var template: PageTemplateDescriptor = .defaultBlankA5
    var strokes: [InkStroke] = []
    var isBookmarked: Bool = false
    var outlineTitle: String? = nil

    private enum CodingKeys: String, CodingKey {
        case id, widthMillimeters, heightMillimeters, template, strokes, isBookmarked, outlineTitle
    }

    init(id: UUID = UUID(),
         widthMillimeters: Double = 148,
         heightMillimeters: Double = 210,
         template: PageTemplateDescriptor = .defaultBlankA5,
         strokes: [InkStroke] = [],
         isBookmarked: Bool = false,
         outlineTitle: String? = nil) {
        self.id = id
        self.widthMillimeters = widthMillimeters
        self.heightMillimeters = heightMillimeters
        self.template = template
        self.strokes = strokes
        self.isBookmarked = isBookmarked
        self.outlineTitle = outlineTitle
    }

    init(id: UUID = UUID(), strokes: [InkStroke], template: PageTemplateDescriptor, isBookmarked: Bool = false, outlineTitle: String? = nil) {
        self.id = id
        self.widthMillimeters = template.widthMillimeters
        self.heightMillimeters = template.heightMillimeters
        self.template = template
        self.strokes = strokes
        self.isBookmarked = isBookmarked
        self.outlineTitle = outlineTitle
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        widthMillimeters = (try? c.decodeIfPresent(Double.self, forKey: .widthMillimeters)) ?? 148
        heightMillimeters = (try? c.decodeIfPresent(Double.self, forKey: .heightMillimeters)) ?? 210
        template = (try? c.decodeIfPresent(PageTemplateDescriptor.self, forKey: .template)) ?? .defaultBlankA5
        strokes = (try? c.decodeIfPresent([InkStroke].self, forKey: .strokes)) ?? []
        isBookmarked = (try? c.decodeIfPresent(Bool.self, forKey: .isBookmarked)) ?? false
        outlineTitle = try? c.decodeIfPresent(String.self, forKey: .outlineTitle)
    }

    static func make(from template: PageTemplateDescriptor) -> NotebookPage {
        NotebookPage(
            widthMillimeters: template.widthMillimeters,
            heightMillimeters: template.heightMillimeters,
            template: template,
            strokes: [])
    }
}

// MARK: - GodNotes Advanced (V222 #8)

/// V222 (#8): „GodNotes Advanced" — eigenes Dateiformat OHNE Bilddaten/Pixel:
/// ein versionierter JSON-Container um die EXAKTEN Seiten-Daten (Striche,
/// Radieren, Text — alles nach dem Re-Import weiter bearbeitbar). Speichert
/// EINZELNE Seiten („es wird nur einzelne Seiten gespeichert, nicht ganze
/// Notizbücher"). Dateiendung: `.godnotesadvanced`.
struct GodNotesAdvancedFile: Codable {
    static let currentFormatVersion = 1
    static let fileExtension = "godnotesadvanced"
    static let utiIdentifier = "de.mertastudios.goodnotes.advanced"

    let format: String
    let formatVersion: Int
    let appVersion: String?
    let exportedAt: Date?
    let pages: [NotebookPage]

    init(pages: [NotebookPage]) {
        self.format = "godnotesadvanced"
        self.formatVersion = GodNotesAdvancedFile.currentFormatVersion
        self.appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        self.exportedAt = Date()
        self.pages = pages
    }

    /// Encoder EXAKT wie `DocumentLibraryStore.makeEncoder` (ISO8601-Daten,
    /// NaN/Infinity als String — sonst schlägt das Encoden ganzer Seiten fehl).
    func encoded() throws -> Data {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.nonConformingFloatEncodingStrategy = .convertToString(
            positiveInfinity: "Infinity", negativeInfinity: "-Infinity", nan: "NaN")
        return try enc.encode(self)
    }

    static func decode(from data: Data) throws -> GodNotesAdvancedFile {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        dec.nonConformingFloatDecodingStrategy = .convertFromString(
            positiveInfinity: "Infinity", negativeInfinity: "-Infinity", nan: "NaN")
        let file = try dec.decode(GodNotesAdvancedFile.self, from: data)
        guard file.format == "godnotesadvanced" else {
            throw GodNotesAdvancedError.wrongFormat
        }
        return file
    }
}

enum GodNotesAdvancedError: Error {
    case wrongFormat
}

extension UTType {
    /// V222 (#8): UTI der `.godnotesadvanced`-Dateien (in Info.plist deklariert).
    static let godNotesAdvanced = UTType(exportedAs: GodNotesAdvancedFile.utiIdentifier)
}

// Kept separate from the view so erasing can split a stroke rather than delete
// every line that happens to intersect the eraser.
enum InkGeometry {
    // Radius measured in page-width units, so the eraser footprint is round
    // on the active page's physical aspect ratio instead of an ellipse in screen coordinates.
    static let eraserRadius: CGFloat = 0.028
    static var pageAspect: CGFloat = 210 / 148
    /// V151 (#4): Physical millimeter width of the ACTIVE page. All stored
    /// millimeter sizes (pen widths, table lines, eraser/selection envelopes)
    /// are resolved against this value so every page format renders them at the
    /// same PHYSICAL size — A5 (148 mm) is the reference format where the
    /// historic `/148` convention was already exact. Legacy data needs no
    /// migration: only the render-time conversion changes.
    static var pageWidthMM: CGFloat = 148

    /// V151 (#4): The single sync point for the active page's physical metrics.
    /// Always update `pageAspect` and `pageWidthMM` together via this helper so
    /// mixed-format documents can never mix an A4 width with an A5 aspect.
    static func setPage(_ template: PageTemplateDescriptor) {
        pageAspect = template.aspectRatio
        pageWidthMM = max(1.0, template.physicalSizeMM.width)
    }

    // A named, explicitly typed predicate keeps the two canvas callers and
    // precision eraser consistent without asking the iPad compiler to infer
    // a nested optional/map/array/hypot expression inside their hot paths.
    static func isClosedContour(_ stroke: InkStroke) -> Bool {
        if stroke.isClosedFragment { return true }
        guard let shape = stroke.shape else { return false }
        switch shape.kind {
        case .rectangle, .circle, .ellipse:
            return true
        case .polyline:
            guard shape.vertices.count > 2,
                  let first = shape.vertices.first,
                  let last = shape.vertices.last else { return false }
            let dx: CGFloat = first.x - last.x
            let dy: CGFloat = first.y - last.y
            return hypot(dx, dy) < 0.02
        case .line, .curve, .dynamicCurve, .dynamicElbow:
            return false
        }
    }

    static func distance(_ point: CGPoint, to a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return hypot(point.x - a.x, point.y - a.y) }
        let projection: CGFloat = (point.x - a.x) * dx + (point.y - a.y) * dy
        let t: CGFloat = max(0, min(1, projection / lengthSquared))
        let nearestX: CGFloat = a.x + t * dx
        let nearestY: CGFloat = a.y + t * dy
        return hypot(point.x - nearestX, point.y - nearestY)
    }

    // Precision mode clips each SEGMENT at the exact intersections with the
    // physical circular eraser, rather than discarding every touched sample.
    // This preserves both visible ends of sparse straight lines and curves.
    private static func interpolate(_ a: StrokeSample, _ b: StrokeSample,
                                    at t: CGFloat) -> StrokeSample {
        let f = Double(t)
        return StrokeSample(x: a.x + (b.x - a.x) * f,
                            y: a.y + (b.y - a.y) * f,
                            time: a.time + (b.time - a.time) * f,
                            force: a.force + (b.force - a.force) * f,
                            altitude: a.altitude + (b.altitude - a.altitude) * f,
                            azimuth: a.azimuth + (b.azimuth - a.azimuth) * f,
                            roll: a.roll + (b.roll - a.roll) * f)
    }

    private static func coveredInterval(_ a: StrokeSample, _ b: StrokeSample,
                                        center: CGPoint, radius: CGFloat) -> ClosedRange<CGFloat>? {
        let ax = CGFloat(a.x) - center.x
        let ay = CGFloat(a.y) * pageAspect - center.y
        let dx = CGFloat(b.x - a.x)
        let dy = CGFloat(b.y - a.y) * pageAspect
        let aa = dx * dx + dy * dy
        if aa < 1e-14 { return ax * ax + ay * ay < radius * radius ? 0...1 : nil }
        let bb = 2 * (ax * dx + ay * dy)
        let cc = ax * ax + ay * ay - radius * radius
        let discriminant = bb * bb - 4 * aa * cc
        guard discriminant > 0 else { return nil }
        let root = sqrt(discriminant)
        let entry = max(0, (-bb - root) / (2 * aa))
        let exit = min(1, (-bb + root) / (2 * aa))
        return entry < exit ? entry...exit : nil
    }

    // Remove intermediate points only when their physical distance from the
    // actual straight edge is subpixel. Rectangle sides then retain just their
    // real corners and cut endpoints; there are no hidden grip-less samples.
    static func simplifiedFragment(_ samples: [StrokeSample], tolerance: CGFloat) -> [StrokeSample] {
        guard samples.count > 2 else { return samples }
        var kept: Set<Int> = [0, samples.count - 1]
        var intervals = [(0, samples.count - 1)]
        while let (start, end) = intervals.popLast() {
            guard end > start + 1 else { continue }
            let a = samples[start].point, b = samples[end].point
            let from = CGPoint(x: a.x, y: a.y * pageAspect)
            let to = CGPoint(x: b.x, y: b.y * pageAspect)
            var farthest = start, error: CGFloat = 0
            for index in (start + 1)..<end {
                let p = samples[index].point
                let deviation = distance(CGPoint(x: p.x, y: p.y * pageAspect), to: from, to)
                if deviation > error { error = deviation; farthest = index }
            }
            if error > tolerance {
                kept.insert(farthest)
                intervals.append((start, farthest))
                intervals.append((farthest, end))
            }
        }
        return kept.sorted().map { samples[$0] }
    }

    static func erasePrecision(_ strokes: [InkStroke], at point: CGPoint,
                               radius: CGFloat) -> [InkStroke] {
        erasePrecision(strokes, along: [point], radius: radius)
    }

    /// Clip a whole coalesced eraser sweep in one geometry pass per stroke.
    /// Merging circle intervals avoids rescanning/reallocating every fragment
    /// for every interpolated Pencil sample.
    static func erasePrecision(_ strokes: [InkStroke], along points: [CGPoint],
                               radius: CGFloat,
                               degradeToPlainStrokes: Bool = false) -> [InkStroke] {
        guard !points.isEmpty else { return strokes }
        let centers = points.map { CGPoint(x: $0.x, y: $0.y * pageAspect) }
        var sweepMinX = centers[0].x, sweepMaxX = centers[0].x
        var sweepMinY = centers[0].y, sweepMaxY = centers[0].y
        for c in centers.dropFirst() {
            if c.x < sweepMinX { sweepMinX = c.x }
            if c.x > sweepMaxX { sweepMaxX = c.x }
            if c.y < sweepMinY { sweepMinY = c.y }
            if c.y > sweepMaxY { sweepMaxY = c.y }
        }
        sweepMinX -= radius; sweepMaxX += radius
        sweepMinY -= radius; sweepMaxY += radius
        var result: [InkStroke] = []
        result.reserveCapacity(strokes.count)
        for stroke in strokes {
            // V228 (#6b): Dynamische Kurven/Eckkurven sind für KEINEN Radierer
            // radierbar; Tabellen und Gesperrtes grundsätzlich auch nicht.
            if stroke.isLocked || stroke.isTable || stroke.shape?.kind.isDynamicLine == true {
                result.append(stroke); continue
            }
            let template = stroke.samples.first ?? StrokeSample(x: 0, y: 0, time: 0,
                force: 0, altitude: 0, azimuth: 0)
            func makeSamples(from pts: [CGPoint]) -> [StrokeSample] {
                pts.enumerated().map { offset, point in
                    var sample = template
                    sample.x = Double(point.x); sample.y = Double(point.y)
                    sample.time = Double(offset) / 96
                    return sample
                }
            }
            // V97 (#7): Corner rounding is purely visual, NOT baked background vertices.
            // For rounded rectangles/polylines, first test hit against the visual rounded contour;
            // if touched, clip the UNROUNDED underlying skeleton so surviving polylines keep
            // only their true corner vertices AND preserve `cornerRounding`!
            let visualSamples: [StrokeSample] = stroke.shape.map { makeSamples(from: $0.points()) }
                ?? (stroke.isClosedFragment ? stroke.samples + Array(stroke.samples.prefix(1)) : stroke.samples)
            let isRoundedCornerShape = stroke.shape.map {
                $0.supportsCornerRounding && $0.cornerRounding > 0.001
            } ?? false

            func sweepHits(_ testSamples: [StrokeSample], clipRadius: CGFloat) -> Bool {
                guard let f = testSamples.first else { return false }
                let rSq = clipRadius * clipRadius
                let padExtra = clipRadius - radius
                let minX = sweepMinX - padExtra, maxX = sweepMaxX + padExtra
                let minY = sweepMinY - padExtra, maxY = sweepMaxY + padExtra
                if testSamples.count == 1 {
                    let px = CGFloat(f.x), py = CGFloat(f.y) * pageAspect
                    guard px >= minX && px <= maxX && py >= minY && py <= maxY else { return false }
                    return centers.contains {
                        let dx = px - $0.x, dy = py - $0.y
                        return dx * dx + dy * dy < rSq
                    }
                }
                var ax = CGFloat(f.x), ay = CGFloat(f.y) * pageAspect
                for i in 1..<testSamples.count {
                    let a = testSamples[i - 1], b = testSamples[i]
                    let bx = CGFloat(b.x), by = CGFloat(b.y) * pageAspect
                    let segMinX = ax < bx ? ax : bx, segMaxX = ax > bx ? ax : bx
                    let segMinY = ay < by ? ay : by, segMaxY = ay > by ? ay : by
                    ax = bx; ay = by
                    if segMaxX < minX || segMinX > maxX || segMaxY < minY || segMinY > maxY {
                        continue
                    }
                    for center in centers {
                        if center.x + clipRadius < segMinX || center.x - clipRadius > segMaxX ||
                           center.y + clipRadius < segMinY || center.y - clipRadius > segMaxY {
                            continue
                        }
                        if coveredInterval(a, b, center: center, radius: clipRadius) != nil {
                            return true
                        }
                    }
                }
                return false
            }

            let samples: [StrokeSample]
            var effectiveRadius = radius
            if isRoundedCornerShape, let origShape = stroke.shape {
                if !sweepHits(visualSamples, clipRadius: radius) {
                    result.append(stroke)
                    continue
                }
                var unrounded = origShape
                unrounded.cornerRounding = 0
                let skeletonSamples = makeSamples(from: unrounded.points())
                // If the eraser grazed ONLY the rounded fillet arc without quite reaching the
                // unrounded sharp corner vertex behind it, nudge the skeleton clip radius up
                // just enough to clip that touched corner cleanly on the straight skeleton.
                if !sweepHits(skeletonSamples, clipRadius: radius) {
                    effectiveRadius = radius * 1.45
                    if !sweepHits(skeletonSamples, clipRadius: effectiveRadius) {
                        effectiveRadius = radius * 2.1
                    }
                }
                samples = skeletonSamples
            } else {
                samples = visualSamples
            }
            let effectiveRadiusSq = effectiveRadius * effectiveRadius
            let effSweepMinX = sweepMinX - (effectiveRadius - radius)
            let effSweepMaxX = sweepMaxX + (effectiveRadius - radius)
            let effSweepMinY = sweepMinY - (effectiveRadius - radius)
            let effSweepMaxY = sweepMaxY + (effectiveRadius - radius)

            guard let first = samples.first else { result.append(stroke); continue }
            if samples.count == 1 {
                let px = CGFloat(first.x), py = CGFloat(first.y) * pageAspect
                if px >= effSweepMinX && px <= effSweepMaxX && py >= effSweepMinY && py <= effSweepMaxY &&
                   centers.contains(where: { let dx = px - $0.x, dy = py - $0.y; return dx * dx + dy * dy < effectiveRadiusSq }) {
                    continue
                }
                result.append(stroke)
                continue
            }

            var current = [first]
            current.reserveCapacity(samples.count)
            var pieces: [[StrokeSample]] = []
            var hit = false
            var cuts: [ClosedRange<CGFloat>] = []
            cuts.reserveCapacity(centers.count)
            var merged: [ClosedRange<CGFloat>] = []
            merged.reserveCapacity(centers.count)
            var ax = CGFloat(first.x), ay = CGFloat(first.y) * pageAspect
            for index in 1..<samples.count {
                let a = samples[index - 1], b = samples[index]
                let bx = CGFloat(b.x), by = CGFloat(b.y) * pageAspect
                let segMinX = ax < bx ? ax : bx, segMaxX = ax > bx ? ax : bx
                let segMinY = ay < by ? ay : by, segMaxY = ay > by ? ay : by
                ax = bx; ay = by
                if segMaxX < effSweepMinX || segMinX > effSweepMaxX ||
                   segMaxY < effSweepMinY || segMinY > effSweepMaxY {
                    if current.isEmpty { current = [a] }
                    current.append(b)
                    continue
                }
                cuts.removeAll(keepingCapacity: true)
                for center in centers {
                    if center.x + effectiveRadius < segMinX || center.x - effectiveRadius > segMaxX ||
                       center.y + effectiveRadius < segMinY || center.y - effectiveRadius > segMaxY {
                        continue
                    }
                    if let cut = coveredInterval(a, b, center: center, radius: effectiveRadius) {
                        cuts.append(cut)
                    }
                }
                guard !cuts.isEmpty else {
                    if current.isEmpty { current = [a] }
                    current.append(b)
                    continue
                }
                hit = true
                if cuts.count > 1 { cuts.sort { $0.lowerBound < $1.lowerBound } }
                merged.removeAll(keepingCapacity: true)
                for cut in cuts {
                    if let last = merged.last, cut.lowerBound <= last.upperBound {
                        merged[merged.count - 1] = last.lowerBound...max(last.upperBound, cut.upperBound)
                    } else {
                        merged.append(cut)
                    }
                }

                var cursor: CGFloat = 0
                for cut in merged {
                    let lower = max(cursor, cut.lowerBound)
                    if lower > cursor {
                        if current.isEmpty { current = [interpolate(a, b, at: cursor)] }
                        current.append(interpolate(a, b, at: lower))
                        if current.count > 1 { pieces.append(current) }
                    } else if current.count > 1 {
                        pieces.append(current)
                    }
                    current = []
                    cursor = max(cursor, cut.upperBound)
                }
                if cursor < 1 {
                    current = [interpolate(a, b, at: cursor), b]
                }
            }
            if !hit { result.append(stroke); continue }
            if current.count > 1 { pieces.append(current) }
            // A closed rectangle is a cyclic contour, not two unrelated
            // strokes at the old first vertex. Join the tail and head around
            // the untouched seam so one erasure leaves ONE editable form.
            let closed: Bool = isClosedContour(stroke)
            if closed && pieces.count > 1,
               let tailLast = pieces.last?.last, let headFirst = pieces.first?.first,
               hypot(CGFloat(tailLast.x - headFirst.x),
                     CGFloat(tailLast.y - headFirst.y) * pageAspect) < 0.004 {
                let tail = pieces.removeLast()
                let head = pieces.removeFirst()
                pieces.insert(tail + Array(head.dropFirst()), at: 0)
            }
            for segment in pieces {
                if degradeToPlainStrokes, stroke.shape != nil || stroke.wasShapeFragment {
                    // V228 (#6b): Präzisions-Modus — berührte geometrische
                    // Formen werden zu PLAIN Strich-Fragmenten degradiert
                    // (keine Form mehr, nicht mehr als Form anklickbar).
                    guard segment.count >= 2 else { continue }
                    var piece = InkStroke(tool: stroke.tool, samples: segment,
                                          appearance: stroke.appearance)
                    piece.wasPrecisionClipped = true
                    piece.wasShapeFragment = false
                    piece.appearance.fillOpacity = 0
                    piece.appearance.hideOutline = false
                    result.append(piece)
                } else if let originalShape = stroke.shape {
                    let degraded = degradedShapes(from: segment, originalShape: originalShape)
                    for shape in degraded {
                        var piece = InkStroke(tool: stroke.tool, samples: segment,
                                              appearance: stroke.appearance)
                        piece.setShape(shape)
                        piece.wasPrecisionClipped = true
                        piece.wasShapeFragment = false
                        piece.appearance.fillOpacity = 0 // Open fragments cannot be filled.
                        piece.appearance.hideOutline = false // V99 (#11): Open shape must show outline again.
                        result.append(piece)
                    }
                } else if stroke.wasShapeFragment {
                    let vertices = simplifiedFragment(segment, tolerance: 0.00055).map(\.point)
                    guard vertices.count >= 2 else { continue }
                    var piece = InkStroke(tool: stroke.tool, samples: segment,
                                          appearance: stroke.appearance)
                    piece.setShape(InkShape(kind: .polyline, start: vertices[0],
                                            end: vertices[vertices.count - 1],
                                            vertices: vertices))
                    piece.wasPrecisionClipped = true
                    piece.wasShapeFragment = false
                    piece.appearance.fillOpacity = 0
                    piece.appearance.hideOutline = false
                    result.append(piece)
                } else {
                    guard segment.count >= 2 else { continue }
                    var piece = InkStroke(tool: stroke.tool, samples: segment,
                                          appearance: stroke.appearance)
                    piece.wasPrecisionClipped = true
                    piece.wasShapeFragment = false
                    piece.appearance.fillOpacity = 0
                    piece.appearance.hideOutline = false
                    result.append(piece)
                }
            }
        }
        return result
    }

    /// Degrades a surviving precision-erased segment of a geometric shape into
    /// clean editable shapes whose geometry stays faithful to the original form:
    /// - line -> line
    /// - rectangle / polyline (incl. triangle) -> polyline
    /// - curve -> exact de Casteljau quadratic Bezier sub-curve
    /// - ellipse / circle -> analytical G1-continuous quadratic Bezier arcs
    ///   (each <= 36 deg, exact tangent intersections, <0.12% radial error).
    private static func degradedShapes(from segment: [StrokeSample],
                                       originalShape: InkShape) -> [InkShape] {
        guard segment.count >= 2,
              let first = segment.first?.point,
              let last = segment.last?.point else { return [] }
        switch originalShape.kind {
        case .line:
            guard hypot(last.x - first.x, (last.y - first.y) * pageAspect) > 0.0005 else {
                return []
            }
            return [InkShape(kind: .line, start: first, end: last)]
        case .rectangle, .polyline:
            let vertices = simplifiedFragment(segment, tolerance: 0.00055).map(\.point)
            guard vertices.count >= 2 else { return [] }
            // V97 (#7): Preserve original cornerRounding visually on any remaining polyline
            // that still has at least one corner (>= 3 vertices).
            let preservedRounding: CGFloat = vertices.count >= 3 ? originalShape.cornerRounding : 0
            return [InkShape(kind: .polyline, start: vertices[0],
                             end: vertices[vertices.count - 1],
                             vertices: vertices,
                             cornerRounding: preservedRounding)]
        case .dynamicCurve, .dynamicElbow:
            return DynamicCurveGeometry.degradedDynamicShapes(from: segment, originalShape: originalShape)
        case .curve:
            guard hypot(last.x - first.x, (last.y - first.y) * pageAspect) > 0.0005 else {
                return []
            }
            // Exact de Casteljau midpoint on the original quadratic Bezier.
            let control = CGPoint(
                x: 2 * originalShape.middle.x - (originalShape.start.x + originalShape.end.x) * 0.5,
                y: 2 * originalShape.middle.y - (originalShape.start.y + originalShape.end.y) * 0.5)
            func eval(_ t: CGFloat) -> CGPoint {
                let u = 1 - t
                return CGPoint(
                    x: u * u * originalShape.start.x + 2 * u * t * control.x + t * t * originalShape.end.x,
                    y: u * u * originalShape.start.y + 2 * u * t * control.y + t * t * originalShape.end.y)
            }
            func nearestT(for target: CGPoint) -> CGFloat {
                var bestT: CGFloat = 0
                var bestD = CGFloat.greatestFiniteMagnitude
                let steps = 128
                for i in 0...steps {
                    let t = CGFloat(i) / CGFloat(steps)
                    let p = eval(t)
                    let d = hypot(p.x - target.x, (p.y - target.y) * pageAspect)
                    if d < bestD { bestD = d; bestT = t }
                }
                // Refine locally via ternary search.
                var lo = max(0, bestT - 1.0 / CGFloat(steps))
                var hi = min(1, bestT + 1.0 / CGFloat(steps))
                for _ in 0..<10 {
                    let m1 = lo + (hi - lo) / 3
                    let m2 = hi - (hi - lo) / 3
                    let p1 = eval(m1), p2 = eval(m2)
                    let d1 = hypot(p1.x - target.x, (p1.y - target.y) * pageAspect)
                    let d2 = hypot(p2.x - target.x, (p2.y - target.y) * pageAspect)
                    if d1 < d2 { hi = m2 } else { lo = m1 }
                }
                return (lo + hi) * 0.5
            }
            let t0 = nearestT(for: first)
            let t1 = nearestT(for: last)
            let mid = eval((t0 + t1) * 0.5)
            return [InkShape(kind: .curve, start: first, end: last, middle: mid)]
        case .ellipse, .circle:
            // V87 (#3): Reconstruct exact analytical quadratic Bezier sub-arcs
            // directly from the original circle/ellipse parameters so erasing
            // leaves the EXACT remaining circular/elliptical arc with G1
            // tangent continuity and zero flattening or bulges.
            let (rx, ry) = originalShape.radialSemiAxes()
            guard rx > 1e-5, ry > 1e-5 else { return [] }
            let rot: CGFloat = originalShape.kind == .circle ? 0 : originalShape.rotation
            let cosR = cos(rot), sinR = sin(rot)
            let center = originalShape.start

            func ellipseAngle(for point: CGPoint) -> CGFloat {
                let wx = point.x - center.x
                let wy = (point.y - center.y) * pageAspect
                let u = wx * cosR + wy * sinR
                let v = -wx * sinR + wy * cosR
                return atan2(v / ry, u / rx)
            }

            func ellipsePoint(u: CGFloat, v: CGFloat) -> CGPoint {
                let wx = u * cosR - v * sinR
                let wy = u * sinR + v * cosR
                return CGPoint(x: center.x + wx, y: center.y + wy / pageAspect)
            }

            var unwrapped: [CGFloat] = []
            unwrapped.reserveCapacity(segment.count)
            for sample in segment {
                let angle = ellipseAngle(for: sample.point)
                if let prev = unwrapped.last {
                    var delta = angle - prev
                    while delta > .pi { delta -= 2 * .pi }
                    while delta < -.pi { delta += 2 * .pi }
                    unwrapped.append(prev + delta)
                } else {
                    unwrapped.append(angle)
                }
            }
            guard let theta0 = unwrapped.first, let theta1 = unwrapped.last else { return [] }
            let totalSpan = theta1 - theta0
            guard abs(totalSpan) > 0.008 else { return [] }
            // Keep each quadratic Bezier arc <= 36° (pi/5) for <0.12% radial error.
            let pieceCount = max(1, min(12, Int(ceil(abs(totalSpan) / (CGFloat.pi / 5.0)))))
            var curves: [InkShape] = []
            curves.reserveCapacity(pieceCount)
            for part in 0..<pieceCount {
                let a0 = theta0 + totalSpan * (CGFloat(part) / CGFloat(pieceCount))
                let a1 = theta0 + totalSpan * (CGFloat(part + 1) / CGFloat(pieceCount))
                let am = (a0 + a1) * 0.5
                let halfSpan = (a1 - a0) * 0.5
                let cosHalf = max(0.25, cos(halfSpan))
                let p0 = part == 0 ? first : ellipsePoint(u: rx * cos(a0), v: ry * sin(a0))
                let p2 = part == pieceCount - 1 ? last : ellipsePoint(u: rx * cos(a1), v: ry * sin(a1))
                // Exact intersection of tangents at a0 and a1 gives G1 continuity.
                let q = ellipsePoint(u: rx * cos(am) / cosHalf, v: ry * sin(am) / cosHalf)
                // InkShape.curve stores on-curve midpoint B(0.5) = 0.25*(p0+p2) + 0.5*Q.
                let onCurveMid = CGPoint(
                    x: 0.25 * (p0.x + p2.x) + 0.5 * q.x,
                    y: 0.25 * (p0.y + p2.y) + 0.5 * q.y)
                guard hypot(p2.x - p0.x, (p2.y - p0.y) * pageAspect) > 0.0005 else { continue }
                curves.append(InkShape(kind: .curve, start: p0, end: p2, middle: onCurveMid))
            }
            return curves
        }
    }

    // Stroke mode removes the whole source stroke on the first contact.
    // Fragment IDs from a prior standard erase are separate strokes already.
    static func eraseWholeStrokes(_ strokes: [InkStroke], at point: CGPoint,
                                  radius: CGFloat) -> [InkStroke] {
        eraseWholeStrokes(strokes, along: [point], radius: radius)
    }

    static func eraseWholeStrokes(_ strokes: [InkStroke], along points: [CGPoint],
                                  radius: CGFloat) -> [InkStroke] {
        guard !points.isEmpty else { return strokes }
        let centers = points.map { CGPoint(x: $0.x, y: $0.y * pageAspect) }
        var sweepMinX = centers[0].x, sweepMaxX = centers[0].x
        var sweepMinY = centers[0].y, sweepMaxY = centers[0].y
        for c in centers.dropFirst() {
            if c.x < sweepMinX { sweepMinX = c.x }
            if c.x > sweepMaxX { sweepMaxX = c.x }
            if c.y < sweepMinY { sweepMinY = c.y }
            if c.y > sweepMaxY { sweepMaxY = c.y }
        }
        sweepMinX -= radius; sweepMaxX += radius
        sweepMinY -= radius; sweepMaxY += radius
        let radiusSq = radius * radius
        return strokes.filter { stroke in
            // V228 (#6b): Dynamische Kurven/Eckkurven nie radieren.
            if stroke.isLocked || stroke.isTable || stroke.shape?.kind.isDynamicLine == true { return true }
            if stroke.isClosedFragment, let first = stroke.samples.first?.point,
               let last = stroke.samples.last?.point {
                let a = CGPoint(x: last.x, y: last.y * pageAspect)
                let b = CGPoint(x: first.x, y: first.y * pageAspect)
                if max(a.x, b.x) >= sweepMinX && min(a.x, b.x) <= sweepMaxX &&
                   max(a.y, b.y) >= sweepMinY && min(a.y, b.y) <= sweepMaxY &&
                   centers.contains(where: { distance($0, to: a, b) <= radius }) { return false }
            }
            var prevPoint = CGPoint.zero
            for (index, sample) in stroke.samples.enumerated() {
                let current = CGPoint(x: CGFloat(sample.x),
                                      y: CGFloat(sample.y) * pageAspect)
                if index == 0 {
                    if current.x >= sweepMinX && current.x <= sweepMaxX &&
                       current.y >= sweepMinY && current.y <= sweepMaxY &&
                       centers.contains(where: {
                           let dx = $0.x - current.x, dy = $0.y - current.y
                           return dx * dx + dy * dy <= radiusSq
                       }) { return false }
                } else {
                    let minX = min(prevPoint.x, current.x), maxX = max(prevPoint.x, current.x)
                    let minY = min(prevPoint.y, current.y), maxY = max(prevPoint.y, current.y)
                    if maxX >= sweepMinX && minX <= sweepMaxX &&
                       maxY >= sweepMinY && minY <= sweepMaxY {
                        for center in centers {
                            let dx = center.x - current.x, dy = center.y - current.y
                            if dx * dx + dy * dy <= radiusSq { return false }
                            if center.x + radius >= minX && center.x - radius <= maxX &&
                               center.y + radius >= minY && center.y - radius <= maxY &&
                               distance(center, to: prevPoint, current) <= radius {
                                return false
                            }
                        }
                    }
                }
                prevPoint = current
            }
            return true
        }
    }

    static func erase(_ strokes: [InkStroke], at point: CGPoint,
                      radius: CGFloat = eraserRadius) -> [InkStroke] {
        erase(strokes, along: [point], radius: radius)
    }

    /// Remove a complete sampled sweep in one pass rather than rerunning the
    /// per-stroke fragmenter for every interpolated Pencil point.
    static func erase(_ strokes: [InkStroke], along points: [CGPoint],
                      radius: CGFloat = eraserRadius) -> [InkStroke] {
        guard !points.isEmpty else { return strokes }
        // Shape outlines need interpolated entry/exit points too. The coarse
        // sample-discarding eraser otherwise removes a whole rectangle side.
        let shapes = strokes.filter { $0.shape != nil || $0.wasPrecisionClipped }
        let clippedShapes = erasePrecision(shapes, along: points, radius: radius)
        let centers = points.map { CGPoint(x: $0.x, y: $0.y * pageAspect) }
        var sweepMinX = centers[0].x, sweepMaxX = centers[0].x
        var sweepMinY = centers[0].y, sweepMaxY = centers[0].y
        for c in centers.dropFirst() {
            if c.x < sweepMinX { sweepMinX = c.x }
            if c.x > sweepMaxX { sweepMaxX = c.x }
            if c.y < sweepMinY { sweepMinY = c.y }
            if c.y > sweepMaxY { sweepMaxY = c.y }
        }
        sweepMinX -= radius; sweepMaxX += radius
        sweepMinY -= radius; sweepMaxY += radius
        let radiusSq = radius * radius
        let hits = centers.map { center in
            (right: abs(center.x - 1) <= radius,
             left: abs(center.x) <= radius,
             bottom: abs(center.y - pageAspect) <= radius,
             top: abs(center.y) <= radius)
        }
        var result: [InkStroke] = []
        result.reserveCapacity(strokes.count)
        for stroke in strokes where stroke.shape == nil && !stroke.wasPrecisionClipped {
            if stroke.isTable { result.append(stroke); continue }
            var fragment: [StrokeSample] = []
            fragment.reserveCapacity(stroke.samples.count)
            var fragments: [[StrokeSample]] = []
            var hit = false
            var clipRightEdge = false, clipLeftEdge = false
            var clipBottomEdge = false, clipTopEdge = false
            var prev = CGPoint.zero
            for (index, sample) in stroke.samples.enumerated() {
                let p = CGPoint(x: CGFloat(sample.x), y: CGFloat(sample.y) * pageAspect)
                let a = prev
                prev = p
                var sampleHit = false
                let segMinX = index > 0 ? min(a.x, p.x) : p.x
                let segMaxX = index > 0 ? max(a.x, p.x) : p.x
                let segMinY = index > 0 ? min(a.y, p.y) : p.y
                let segMaxY = index > 0 ? max(a.y, p.y) : p.y
                if segMaxX >= sweepMinX && segMinX <= sweepMaxX &&
                   segMaxY >= sweepMinY && segMinY <= sweepMaxY {
                    for (centerIndex, center) in centers.enumerated() {
                        if center.x + radius < segMinX || center.x - radius > segMaxX ||
                           center.y + radius < segMinY || center.y - radius > segMaxY {
                            continue
                        }
                        let dx = center.x - p.x, dy = center.y - p.y
                        let near = dx * dx + dy * dy <= radiusSq
                        let crossing = !near && index > 0 && distance(center, to: a, p) <= radius
                        if near || crossing {
                            sampleHit = true
                            let edge = hits[centerIndex]
                            clipRightEdge = clipRightEdge || edge.right
                            clipLeftEdge = clipLeftEdge || edge.left
                            clipBottomEdge = clipBottomEdge || edge.bottom
                            clipTopEdge = clipTopEdge || edge.top
                        }
                    }
                }
                if sampleHit {
                    hit = true
                    if !fragment.isEmpty {
                        fragments.append(fragment)
                        fragment.removeAll(keepingCapacity: true)
                    }
                } else {
                    fragment.append(sample)
                }
            }
            if !hit { result.append(stroke); continue }
            if !fragment.isEmpty { fragments.append(fragment) }
            for piece in fragments {
                // When an eraser crosses a paper edge, also remove the tail
                // running BEHIND that same edge. Never silently keep invisible
                // remnants just outside the page that reappear after panning.
                var kept = piece
                if clipRightEdge || clipLeftEdge || clipBottomEdge || clipTopEdge {
                    kept = piece.filter { sample -> Bool in
                        let x: CGFloat = CGFloat(sample.x)
                        let y: CGFloat = CGFloat(sample.y) * pageAspect
                        if clipRightEdge && x > 1 { return false }
                        if clipLeftEdge && x < 0 { return false }
                        if clipBottomEdge && y > pageAspect { return false }
                        if clipTopEdge && y < 0 { return false }
                        return true
                    }
                }
                if !kept.isEmpty {
                    result.append(InkStroke(tool: stroke.tool, samples: kept,
                                            appearance: stroke.appearance))
                }
            }
        }
        return result + clippedShapes
    }
}
