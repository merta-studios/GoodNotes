import CoreGraphics
import Foundation
import UIKit

/// Text alignment modes for V88 Text Tool.
enum TextAlignmentMode: String, Codable, CaseIterable {
    case left, center, right

    var nsAlignment: NSTextAlignment {
        switch self {
        case .left: return .left
        case .center: return .center
        case .right: return .right
        }
    }

    var placeholderSymbol: String {
        switch self {
        case .left: return "text.alignleft"
        case .center: return "text.aligncenter"
        case .right: return "text.alignright"
        }
    }

    var title: String {
        switch self {
        case .left: return "Linksbündig"
        case .center: return "Zentriert"
        case .right: return "Rechtsbündig"
        }
    }
}

/// Visual box style applied behind a canvas text box (V88 #15).
/// Slot 0 (`isNone == true`) is the fixed "Kein Stil" preset that can neither
/// be deleted nor moved.
struct TextBoxStyle: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var isNone: Bool = false
    var backgroundColorHex: String? = nil
    var borderColorHex: String? = nil
    /// 0...20 pt (corresponding linearly to 0%...100% corner roundness).
    var cornerRadiusPt: CGFloat = 0
    var hasShadow: Bool = false
    /// 0...20 pt border stroke width.
    var borderWidthPt: CGFloat = 0
    /// 0...20 pt inner text inset (Rahmenabstand).
    var paddingPt: CGFloat = 6

    static let noneID = UUID(uuidString: "00000000-0000-4000-8000-000000000088")!

    static let none = TextBoxStyle(
        id: noneID,
        isNone: true,
        backgroundColorHex: nil,
        borderColorHex: nil,
        cornerRadiusPt: 0,
        hasShadow: false,
        borderWidthPt: 0,
        paddingPt: 6
    )

    /// Clean default presets (slot 0 = fixed "Kein Stil", plus 6 balanced presets
    /// leaving room up to the 10-preset cap so the user can add custom styles).
    static func defaultPresets() -> [TextBoxStyle] {
        [
            .none,
            TextBoxStyle(
                id: UUID(uuidString: "00000000-0000-4000-8000-000000000101")!,
                isNone: false,
                backgroundColorHex: "FFFFFF",
                borderColorHex: "C7C7CC",
                cornerRadiusPt: 10,
                hasShadow: true,
                borderWidthPt: 1,
                paddingPt: 10
            ),
            TextBoxStyle(
                id: UUID(uuidString: "00000000-0000-4000-8000-000000000102")!,
                isNone: false,
                backgroundColorHex: "FFF6B8",
                borderColorHex: "E5C85C",
                cornerRadiusPt: 10,
                hasShadow: true,
                borderWidthPt: 2,
                paddingPt: 10
            ),
            TextBoxStyle(
                id: UUID(uuidString: "00000000-0000-4000-8000-000000000103")!,
                isNone: false,
                backgroundColorHex: "DCF5E4",
                borderColorHex: "4AA96C",
                cornerRadiusPt: 10,
                hasShadow: false,
                borderWidthPt: 2,
                paddingPt: 10
            ),
            TextBoxStyle(
                id: UUID(uuidString: "00000000-0000-4000-8000-000000000104")!,
                isNone: false,
                backgroundColorHex: "DCEEFF",
                borderColorHex: "3D8CE8",
                cornerRadiusPt: 10,
                hasShadow: false,
                borderWidthPt: 2,
                paddingPt: 10
            ),
            TextBoxStyle(
                id: UUID(uuidString: "00000000-0000-4000-8000-000000000105")!,
                isNone: false,
                backgroundColorHex: "FFE3E3",
                borderColorHex: "E05A5A",
                cornerRadiusPt: 16,
                hasShadow: true,
                borderWidthPt: 2,
                paddingPt: 10
            ),
            TextBoxStyle(
                id: UUID(uuidString: "00000000-0000-4000-8000-000000000106")!,
                isNone: false,
                backgroundColorHex: "26282B",
                borderColorHex: "4B4F55",
                cornerRadiusPt: 10,
                hasShadow: true,
                borderWidthPt: 1,
                paddingPt: 10
            )
        ]
    }

    /// Compares visual styling independent of preset UUID.
    func matchesVisually(_ other: TextBoxStyle) -> Bool {
        isNone == other.isNone &&
        backgroundColorHex == other.backgroundColorHex &&
        borderColorHex == other.borderColorHex &&
        abs(cornerRadiusPt - other.cornerRadiusPt) < 0.01 &&
        hasShadow == other.hasShadow &&
        abs(borderWidthPt - other.borderWidthPt) < 0.01 &&
        abs(paddingPt - other.paddingPt) < 0.01
    }

    var cornerRadiusPercent: Int {
        Int(((max(0, min(20, cornerRadiusPt)) / 20.0) * 100.0).rounded())
    }
}

/// Complete persisted formatting state for Text Tool & individual text boxes.
struct TextFormatting: Codable, Equatable {
    var colorHex: String = "1D1B1C"
    var fontSize: Int = 25
    var fontFamily: String = "Helvetica"
    var isBold: Bool = false
    var isItalic: Bool = false
    var isUnderline: Bool = false
    var isStrikethrough: Bool = false
    var alignment: TextAlignmentMode = .left
    /// 0...100 integer scale (default 20 ≈ 1.25x line height).
    var lineSpacing: Int = 20
    var boxStyle: TextBoxStyle = .none

    var hasAnyFormatToggle: Bool {
        isBold || isItalic || isUnderline || isStrikethrough
    }
}

/// Model payload stored on an `InkStroke` when `isText == true`.
struct TextBoxData: Codable, Equatable {
    var text: String
    var formatting: TextFormatting
}

/// Persistent preferences store for V88 Text Tool.
/// Everything persists across launches EXCEPT `isPinned` (Stecknadel).
final class TextToolPreferences {
    static let shared = TextToolPreferences()
    static let defaultColorHex = "1D1B1C"
    static let defaultFontSize = 25
    static let minFontSize = 1
    static let maxFontSize = 100
    static let defaultLineSpacing = 20
    static let minLineSpacing = 0
    static let maxLineSpacing = 100
    static let defaultFonts = ["Helvetica", "Georgia", "Chalkboard SE"]
    static let minFonts = 3
    static let maxFonts = 5
    static let maxBoxStylePresets = 10

    private static let keyFormatting = "goodnotes.textTool.formatting.v1"
    private static let keyDefaultFormatting = "goodnotes.textTool.defaultFormatting.v1"
    private static let keyFavorites = "goodnotes.textTool.favorites.v1"
    private static let keyFonts = "goodnotes.textTool.fonts.v1"
    private static let keyPresets = "goodnotes.textTool.boxPresets.v1"

    var formatting: TextFormatting {
        didSet { saveFormatting() }
    }
    var defaultFormatting: TextFormatting {
        didSet { saveDefaultFormatting() }
    }
    var favorites: [TextFormatting] {
        didSet { saveFavorites() }
    }
    var fontList: [String] {
        didSet { saveFonts() }
    }
    var boxStylePresets: [TextBoxStyle] {
        didSet { savePresets() }
    }
    /// Intentionally NOT persisted (V88 #15): resets to `false` on relaunch.
    var isPinned: Bool = false

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.keyDefaultFormatting),
           let decoded = try? JSONDecoder().decode(TextFormatting.self, from: data) {
            var d = decoded
            d.fontSize = max(Self.minFontSize, min(Self.maxFontSize, d.fontSize))
            d.lineSpacing = max(Self.minLineSpacing, min(Self.maxLineSpacing, d.lineSpacing))
            defaultFormatting = d
        } else {
            defaultFormatting = TextFormatting()
        }

        if let data = UserDefaults.standard.data(forKey: Self.keyFormatting),
           let decoded = try? JSONDecoder().decode(TextFormatting.self, from: data) {
            var f = decoded
            f.fontSize = max(Self.minFontSize, min(Self.maxFontSize, f.fontSize))
            f.lineSpacing = max(Self.minLineSpacing, min(Self.maxLineSpacing, f.lineSpacing))
            formatting = f
        } else {
            formatting = defaultFormatting
        }

        if let data = UserDefaults.standard.data(forKey: Self.keyFavorites),
           let decoded = try? JSONDecoder().decode([TextFormatting].self, from: data) {
            favorites = Array(decoded.prefix(16))
        } else {
            favorites = []
        }

        if let saved = UserDefaults.standard.stringArray(forKey: Self.keyFonts),
           saved.count >= Self.minFonts, saved.count <= Self.maxFonts {
            fontList = saved
        } else {
            fontList = Self.defaultFonts
        }
        if !fontList.contains(formatting.fontFamily), let first = fontList.first {
            formatting.fontFamily = first
        }

        if let data = UserDefaults.standard.data(forKey: Self.keyPresets),
           var decoded = try? JSONDecoder().decode([TextBoxStyle].self, from: data),
           !decoded.isEmpty {
            decoded[0] = .none
            if decoded.count > Self.maxBoxStylePresets {
                decoded = Array(decoded.prefix(Self.maxBoxStylePresets))
            }
            boxStylePresets = decoded
        } else {
            boxStylePresets = TextBoxStyle.defaultPresets()
        }
    }

    var isFontListDefault: Bool {
        fontList == Self.defaultFonts
    }

    func resetColorOnly() {
        formatting.colorHex = Self.defaultColorHex
    }

    func resetFontSize() {
        formatting.fontSize = Self.defaultFontSize
    }

    func resetFonts() {
        fontList = Self.defaultFonts
        formatting.fontFamily = Self.defaultFonts[0]
    }

    func resetBoxStyles() {
        boxStylePresets = TextBoxStyle.defaultPresets()
        formatting.boxStyle = .none
    }

    @discardableResult
    func addCurrentStyleToPresets() -> Bool {
        guard boxStylePresets.count < Self.maxBoxStylePresets else { return false }
        var style = formatting.boxStyle
        style.id = UUID()
        style.isNone = false
        boxStylePresets.append(style)
        formatting.boxStyle = style
        return true
    }

    func removePreset(at index: Int) {
        guard index > 0, boxStylePresets.indices.contains(index) else { return }
        let removed = boxStylePresets.remove(at: index)
        if formatting.boxStyle.id == removed.id {
            formatting.boxStyle = .none
        }
    }

    func movePreset(from source: Int, to destination: Int) {
        guard source > 0, destination > 0,
              boxStylePresets.indices.contains(source),
              boxStylePresets.indices.contains(destination),
              source != destination else { return }
        let item = boxStylePresets.remove(at: source)
        boxStylePresets.insert(item, at: destination)
    }

    private func saveFormatting() {
        if let data = try? JSONEncoder().encode(formatting) {
            UserDefaults.standard.set(data, forKey: Self.keyFormatting)
        }
    }

    private func saveDefaultFormatting() {
        if let data = try? JSONEncoder().encode(defaultFormatting) {
            UserDefaults.standard.set(data, forKey: Self.keyDefaultFormatting)
        }
    }

    private func saveFavorites() {
        if let data = try? JSONEncoder().encode(favorites) {
            UserDefaults.standard.set(data, forKey: Self.keyFavorites)
        }
    }

    private func saveFonts() {
        UserDefaults.standard.set(fontList, forKey: Self.keyFonts)
    }

    private func savePresets() {
        if let data = try? JSONEncoder().encode(boxStylePresets) {
            UserDefaults.standard.set(data, forKey: Self.keyPresets)
        }
    }

    /// Resolves a UIFont for the requested family + bold/italic combination,
    /// falling back gracefully if a family lacks a dedicated italic face.
    static func resolveFont(_ formatting: TextFormatting, size: CGFloat) -> UIFont {
        resolveFont(family: formatting.fontFamily, size: size,
                    bold: formatting.isBold, italic: formatting.isItalic)
    }

    static func resolveFont(family: String, size: CGFloat,
                            bold: Bool, italic: Bool) -> UIFont {
        let clampedSize = max(1, size)
        var traits: UIFontDescriptor.SymbolicTraits = []
        if bold { traits.insert(.traitBold) }
        if italic { traits.insert(.traitItalic) }

        if family == "System" {
            let sysBase = UIFont.systemFont(ofSize: clampedSize, weight: bold ? .bold : .regular)
            if italic {
                if let desc = sysBase.fontDescriptor.withSymbolicTraits(traits) {
                    return UIFont(descriptor: desc, size: clampedSize)
                }
                let slanted = sysBase.fontDescriptor.withMatrix(
                    CGAffineTransform(a: 1, b: 0, c: 0.24, d: 1, tx: 0, ty: 0))
                return UIFont(descriptor: slanted, size: clampedSize)
            }
            return sysBase
        }

        let base = UIFont(name: family, size: clampedSize)
            ?? UIFont(descriptor: UIFontDescriptor(fontAttributes: [.family: family]), size: clampedSize)
        if traits.isEmpty { return base }

        if let desc = base.fontDescriptor.withSymbolicTraits(traits) {
            let candidate = UIFont(descriptor: desc, size: clampedSize)
            if candidate.familyName.caseInsensitiveCompare(base.familyName) == .orderedSame {
                return candidate
            }
        }
        // Fallback: try family font names matching bold/italic, or synthetic oblique matrix.
        let familyNames = UIFont.fontNames(forFamilyName: base.familyName)
        var chosen = base
        if bold {
            if let boldName = familyNames.first(where: {
                let low = $0.lowercased()
                return low.contains("bold") && (!italic || low.contains("italic") || low.contains("oblique"))
            }) ?? familyNames.first(where: { $0.lowercased().contains("bold") }),
               let f = UIFont(name: boldName, size: clampedSize) {
                chosen = f
            } else if let desc = base.fontDescriptor.withSymbolicTraits(.traitBold) {
                chosen = UIFont(descriptor: desc, size: clampedSize)
            }
        }
        if italic && !chosen.fontDescriptor.symbolicTraits.contains(.traitItalic) {
            if let italicName = familyNames.first(where: {
                let low = $0.lowercased()
                let hasItal = low.contains("italic") || low.contains("oblique")
                return hasItal && (bold ? low.contains("bold") : !low.contains("bold"))
            }), let f = UIFont(name: italicName, size: clampedSize) {
                chosen = f
            } else {
                // Synthetic 14° italic slant via CoreText descriptor matrix.
                let matrix = CGAffineTransform(a: 1, b: 0, c: 0.24, d: 1, tx: 0, ty: 0)
                let slanted = chosen.fontDescriptor.withMatrix(matrix)
                chosen = UIFont(descriptor: slanted, size: clampedSize)
            }
        }
        return chosen
    }

    static func lineHeightMultiple(for lineSpacing: Int) -> CGFloat {
        let clamped = max(minLineSpacing, min(maxLineSpacing, lineSpacing))
        // 0 -> 0.85x (tight), 20 (default) -> 1.21x, 100 -> 2.65x (generous)
        return 0.85 + CGFloat(clamped) * 0.018
    }

    static func attributes(for formatting: TextFormatting, scale: CGFloat) -> [NSAttributedString.Key: Any] {
        let font = resolveFont(family: formatting.fontFamily,
                               size: CGFloat(formatting.fontSize) * scale,
                               bold: formatting.isBold,
                               italic: formatting.isItalic)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = formatting.alignment.nsAlignment
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.lineHeightMultiple = lineHeightMultiple(for: formatting.lineSpacing)

        var attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: PenPalette.color(formatting.colorHex),
            .paragraphStyle: paragraph
        ]
        if formatting.isUnderline {
            attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
        }
        if formatting.isStrikethrough {
            attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
        }
        return attrs
    }

    static func attributedString(for text: String, formatting: TextFormatting,
                                 scale: CGFloat) -> NSAttributedString {
        NSAttributedString(string: text, attributes: attributes(for: formatting, scale: scale))
    }
}

/// Geometry, layout measurement, and Core Graphics rendering for canvas text boxes.
enum TextBoxGeometry {
    static let referenceWidth: CGFloat = PencilKitProjectionView.referenceSize.width // 720 pt
    static let defaultInitialWidthRef: CGFloat = 240
    static let minimumWidthRef: CGFloat = 54
    static let minimumHeightRef: CGFloat = 28
    static let minWidthRatio: CGFloat = minimumWidthRef / referenceWidth

    /// Returns the axis-aligned normalized bounding rect of a text box stroke.
    static func rect(of stroke: InkStroke) -> CGRect {
        let c = corners(of: stroke)
        guard let first = c.first else {
            return CGRect(x: 0.30, y: 0.30, width: 0.33, height: 0.08)
        }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in c.dropFirst() {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: max(minWidthRatio, maxX - minX),
                      height: max(0.02, maxY - minY))
    }

    /// Computes a clamped normalized rect sized cleanly to fit `data` at `widthRatio`.
    static func fittingNormalizedRect(origin: CGPoint, widthRatio: CGFloat,
                                      data: TextBoxData) -> CGRect {
        let aspect = InkGeometry.pageAspect
        let clampedW = max(minWidthRatio, min(0.96, widthRatio))
        let widthRef = clampedW * referenceWidth
        let heightRef = measureHeightRef(text: data.text, formatting: data.formatting, widthRef: widthRef)
        let normH = min(0.95, heightRef / (referenceWidth * aspect))
        let x = max(0.01, min(0.99 - clampedW, origin.x))
        let y = max(0.01, min(0.99 - normH, origin.y))
        return CGRect(x: x, y: y, width: clampedW, height: normH)
    }

    /// Creates an upright text box stroke for an explicit normalized `rect`.
    static func make(rect: CGRect, data: TextBoxData, noteParent: UUID? = nil) -> InkStroke {
        let tl = CGPoint(x: rect.minX, y: rect.minY)
        let tr = CGPoint(x: rect.maxX, y: rect.minY)
        let br = CGPoint(x: rect.maxX, y: rect.maxY)
        let bl = CGPoint(x: rect.minX, y: rect.maxY)
        let shape = InkShape(kind: .rectangle, start: tl, end: br, corners: [tl, tr, br, bl])
        var stroke = InkStroke(
            tool: .drawShape,
            samples: [],
            shape: shape,
            appearance: InkAppearance(color: data.formatting.colorHex, widthMM: 0.4, kind: "text"),
            noteParent: noteParent,
            isText: true,
            textData: data
        )
        stroke.setShape(shape)
        return stroke
    }

    /// Replaces the text box stroke's rectangle corners with `rect`.
    static func updatingRect(_ rect: CGRect, on stroke: InkStroke) -> InkStroke {
        let tl = CGPoint(x: rect.minX, y: rect.minY)
        let tr = CGPoint(x: rect.maxX, y: rect.minY)
        let br = CGPoint(x: rect.maxX, y: rect.maxY)
        let bl = CGPoint(x: rect.minX, y: rect.maxY)
        let shape = InkShape(kind: .rectangle, start: tl, end: br, corners: [tl, tr, br, bl])
        var updated = stroke
        updated.setShape(shape)
        return updated
    }

    /// Returns the text box's 4 ordered normalized page corners [TL, TR, BR, BL].
    static func corners(of stroke: InkStroke) -> [CGPoint] {
        if let shape = stroke.shape {
            let c = shape.normalizedCorners()
            if c.count == 4 { return c }
        }
        let rect = SelectionGeometry.bounds(of: [stroke]) ??
            CGRect(x: 0.30, y: 0.30, width: 0.33, height: 0.08)
        return [
            CGPoint(x: rect.minX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.maxY)
        ]
    }

    /// Physical box width, height, center, and rotation in `frame` coordinates.
    static func boxTransform(of stroke: InkStroke, in frame: CGRect)
        -> (center: CGPoint, width: CGFloat, height: CGFloat, angle: CGFloat) {
        let c = corners(of: stroke)
        let p0 = CGPoint(x: frame.minX + c[0].x * frame.width,
                         y: frame.minY + c[0].y * frame.height)
        let p1 = CGPoint(x: frame.minX + c[1].x * frame.width,
                         y: frame.minY + c[1].y * frame.height)
        let p2 = CGPoint(x: frame.minX + c[2].x * frame.width,
                         y: frame.minY + c[2].y * frame.height)
        let p3 = CGPoint(x: frame.minX + c[3].x * frame.width,
                         y: frame.minY + c[3].y * frame.height)
        let width = max(1, hypot(p1.x - p0.x, p1.y - p0.y))
        let height = max(1, hypot(p3.x - p0.x, p3.y - p0.y))
        let angle = atan2(p1.y - p0.y, p1.x - p0.x)
        let center = CGPoint(x: (p0.x + p1.x + p2.x + p3.x) * 0.25,
                             y: (p0.y + p1.y + p2.y + p3.y) * 0.25)
        return (center, width, height, angle)
    }

    /// Measures required box height in 720-pt reference coordinates for the given text,
    /// formatting, and reference box width.
    static func measureHeightRef(text: String, formatting: TextFormatting,
                                 widthRef: CGFloat) -> CGFloat {
        let pad = formatting.boxStyle.isNone ? 6.0 : max(0, min(20, formatting.boxStyle.paddingPt))
        let border = formatting.boxStyle.isNone ? 0.0 : max(0, min(20, formatting.boxStyle.borderWidthPt))
        let inset = pad + border
        let innerW = max(24, widthRef - inset * 2)
        let sampleText = text.isEmpty ? "Ag" : (text.hasSuffix("\n") ? text + " " : text)
        let attr = TextToolPreferences.attributedString(for: sampleText, formatting: formatting, scale: 1.0)
        let bounds = attr.boundingRect(
            with: CGSize(width: innerW, height: 10_000),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        )
        let measured = ceil(bounds.height) + inset * 2 + 4
        return max(minimumHeightRef, measured)
    }

    /// Creates a new upright text box stroke anchored with its top-left near `anchorNormalized`.
    static func make(text: String, formatting: TextFormatting,
                     anchorNormalized: CGPoint,
                     widthRef: CGFloat = defaultInitialWidthRef,
                     noteParent: UUID? = nil) -> InkStroke {
        let aspect = InkGeometry.pageAspect
        let wRef = max(minimumWidthRef, min(referenceWidth * 0.92, widthRef))
        let hRef = measureHeightRef(text: text, formatting: formatting, widthRef: wRef)
        let normW = wRef / referenceWidth
        let normH = hRef / (referenceWidth * aspect)
        let marginX: CGFloat = 0.02
        let marginY: CGFloat = 0.015
        let minX = max(marginX, min(1 - marginX - normW, anchorNormalized.x - normW * 0.12))
        let minY = max(marginY, min(1 - marginY - normH, anchorNormalized.y - normH * 0.35))
        let tl = CGPoint(x: minX, y: minY)
        let tr = CGPoint(x: minX + normW, y: minY)
        let br = CGPoint(x: minX + normW, y: minY + normH)
        let bl = CGPoint(x: minX, y: minY + normH)
        let shape = InkShape(kind: .rectangle, start: tl, end: br, corners: [tl, tr, br, bl])
        var stroke = InkStroke(
            tool: .drawShape,
            samples: [],
            shape: shape,
            appearance: InkAppearance(color: formatting.colorHex, widthMM: 0.4, kind: "text"),
            noteParent: noteParent,
            isText: true,
            textData: TextBoxData(text: text, formatting: formatting)
        )
        stroke.setShape(shape)
        return stroke
    }

    /// Rebuilds the bottom corners (BR, BL) of a text box to match its measured text height
    /// while preserving its exact top-left origin, width, and rotation angle.
    static func updatingHeight(of stroke: InkStroke) -> InkStroke {
        guard stroke.isText, let data = stroke.textData else { return stroke }
        let c = corners(of: stroke)
        let aspect = InkGeometry.pageAspect
        let ux = (c[1].x - c[0].x) * referenceWidth
        let uy = (c[1].y - c[0].y) * referenceWidth * aspect
        let widthRef = max(minimumWidthRef, hypot(ux, uy))
        let heightRef = measureHeightRef(text: data.text, formatting: data.formatting, widthRef: widthRef)
        let angle = atan2(uy, ux)
        // Perpendicular unit vector pointing downward along local +Y.
        let vx = -sin(angle)
        let vy = cos(angle)
        let tl = c[0]
        let tr = c[1]
        let dxH = (vx * heightRef) / referenceWidth
        let dyH = (vy * heightRef) / (referenceWidth * aspect)
        let bl = CGPoint(x: tl.x + dxH, y: tl.y + dyH)
        let br = CGPoint(x: tr.x + dxH, y: tr.y + dyH)
        let shape = InkShape(kind: .rectangle, start: tl, end: br, corners: [tl, tr, br, bl])
        var updated = stroke
        updated.setShape(shape)
        return updated
    }

    /// Draws the visual box preview swatch (used in Bar 3 button and Voreinstellungen 5x2 grid).
    static func drawStyleSwatch(_ style: TextBoxStyle, in ctx: CGContext, rect: CGRect,
                                scaleFactor: CGFloat = 1.0) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        if style.isNone {
            let inset = rect.insetBy(dx: 2.5, dy: 2.5)
            let radius = min(8, inset.width * 0.24)
            let path = UIBezierPath(roundedRect: inset, cornerRadius: radius)
            ctx.addPath(path.cgPath)
            ctx.setStrokeColor(UIColor.systemGray2.cgColor)
            ctx.setLineWidth(1.5)
            ctx.strokePath()
            // 45° black diagonal slash across the unfilled rounded square (V88 #15).
            let slashInset: CGFloat = 4.5
            ctx.setStrokeColor(AppTheme.ink.cgColor)
            ctx.setLineWidth(1.8)
            ctx.setLineCap(.round)
            ctx.move(to: CGPoint(x: inset.minX + slashInset, y: inset.maxY - slashInset))
            ctx.addLine(to: CGPoint(x: inset.maxX - slashInset, y: inset.minY + slashInset))
            ctx.strokePath()
            return
        }
        let inset = rect.insetBy(dx: 3.5, dy: 3.5)
        let maxR = min(inset.width, inset.height) * 0.48
        let r = min(maxR, (max(0, min(20, style.cornerRadiusPt)) / 20.0) * maxR)
        let path = UIBezierPath(roundedRect: inset, cornerRadius: r)
        if style.hasShadow {
            ctx.setShadow(offset: CGSize(width: 0, height: 1.5 * scaleFactor),
                          blur: 3.0 * scaleFactor,
                          color: UIColor.black.withAlphaComponent(0.24).cgColor)
        }
        if let bgHex = style.backgroundColorHex {
            ctx.addPath(path.cgPath)
            ctx.setFillColor(PenPalette.color(bgHex).cgColor)
            ctx.fillPath()
        } else {
            // Subtle fill indicator when transparent background has border/shadow.
            ctx.addPath(path.cgPath)
            ctx.setFillColor(UIColor.clear.cgColor)
            ctx.fillPath()
        }
        ctx.setShadow(offset: .zero, blur: 0)
        if let borderHex = style.borderColorHex, style.borderWidthPt > 0 {
            let bw = max(0.9, min(4.2, style.borderWidthPt * 0.25 * scaleFactor))
            let bPath = UIBezierPath(roundedRect: inset.insetBy(dx: bw * 0.5, dy: bw * 0.5),
                                     cornerRadius: max(0, r - bw * 0.5))
            ctx.addPath(bPath.cgPath)
            ctx.setStrokeColor(PenPalette.color(borderHex).cgColor)
            ctx.setLineWidth(bw)
            ctx.strokePath()
        } else if style.backgroundColorHex == nil {
            // Light dashed hint so a completely clear non-none style stays visible.
            ctx.addPath(path.cgPath)
            ctx.setStrokeColor(UIColor.systemGray3.cgColor)
            ctx.setLineWidth(1)
            ctx.setLineDash(phase: 0, lengths: [3, 2])
            ctx.strokePath()
        }
    }

    /// Renders a committed canvas text box into `ctx` (page coordinates inside `frame`).
    static func draw(_ stroke: InkStroke, in ctx: CGContext, frame: CGRect) {
        guard stroke.isText, let data = stroke.textData,
              frame.width > 0, frame.height > 0 else { return }
        let (center, width, height, angle) = boxTransform(of: stroke, in: frame)
        let scale = max(0.05, frame.width / referenceWidth)
        let style = data.formatting.boxStyle

        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: angle)
        let localRect = CGRect(x: -width * 0.5, y: -height * 0.5, width: width, height: height)

        if !style.isNone {
            let maxRadius = min(width, height) * 0.5
            let cornerRatio = max(0, min(20, style.cornerRadiusPt)) / 20.0
            let radius = min(maxRadius, min(20 * scale, cornerRatio * maxRadius))
            let boxPath = UIBezierPath(roundedRect: localRect, cornerRadius: radius)

            if style.hasShadow {
                ctx.setShadow(offset: CGSize(width: 0, height: 3 * scale),
                              blur: 8 * scale,
                              color: UIColor.black.withAlphaComponent(0.20).cgColor)
            }
            if let bgHex = style.backgroundColorHex {
                ctx.addPath(boxPath.cgPath)
                ctx.setFillColor(PenPalette.color(bgHex).cgColor)
                ctx.fillPath()
            }
            ctx.setShadow(offset: .zero, blur: 0)

            if let borderHex = style.borderColorHex, style.borderWidthPt > 0 {
                let bw = max(0.5, style.borderWidthPt * scale)
                let strokeRect = localRect.insetBy(dx: bw * 0.5, dy: bw * 0.5)
                if strokeRect.width > 0 && strokeRect.height > 0 {
                    let bPath = UIBezierPath(roundedRect: strokeRect,
                                             cornerRadius: max(0, radius - bw * 0.5))
                    ctx.addPath(bPath.cgPath)
                    ctx.setStrokeColor(PenPalette.color(borderHex).cgColor)
                    ctx.setLineWidth(bw)
                    ctx.strokePath()
                }
            }
        }

        let pad = (style.isNone ? 6.0 : max(0, min(20, style.paddingPt))) * scale
        let border = (style.isNone ? 0.0 : max(0, min(20, style.borderWidthPt))) * scale
        let inset = pad + border
        let textRect = localRect.insetBy(dx: inset, dy: inset)
        guard textRect.width > 1, textRect.height > 1, !data.text.isEmpty else { return }

        let attr = TextToolPreferences.attributedString(
            for: data.text,
            formatting: data.formatting,
            scale: scale
        )
        UIGraphicsPushContext(ctx)
        attr.draw(with: textRect, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        UIGraphicsPopContext()
    }
}
