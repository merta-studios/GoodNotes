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

    /// V89 Blattwerk icon name: green when selected, black (Light Mode) or
    /// white (Dark Mode) when unselected.
    func assetName(selected: Bool, traits: UITraitCollection) -> String {
        let base: String
        switch self {
        case .left:   base = "B02TextLeft"
        case .center: base = "B02TextCenter"
        case .right:  base = "B02TextRight"
        }
        if selected { return base + "Green" }
        return base + (traits.userInterfaceStyle == .dark ? "White" : "Black")
    }

    func iconImage(selected: Bool, traits: UITraitCollection) -> UIImage? {
        UIImage(named: assetName(selected: selected, traits: traits),
                in: .module, compatibleWith: traits)?.withRenderingMode(.alwaysOriginal)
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
    /// 0...100% transparency (0 = opaque, 100 = fully transparent).
    var backgroundTransparencyPct: Int = 0
    /// 0...100% transparency (0 = opaque, 100 = fully transparent).
    var borderTransparencyPct: Int = 0
    /// 0...20 pt (gradual ease-in corner roundness).
    var cornerRadiusPt: CGFloat = 0
    var hasShadow: Bool = false
    /// 0...20 pt border stroke width.
    var borderWidthPt: CGFloat = 0
    /// 0...20 pt border distance around text (Rahmenabstand).
    var paddingPt: CGFloat = 6

    enum CodingKeys: String, CodingKey {
        case id, isNone, backgroundColorHex, borderColorHex,
             backgroundTransparencyPct, borderTransparencyPct,
             cornerRadiusPt, hasShadow, borderWidthPt, paddingPt
    }

    init(id: UUID = UUID(),
         isNone: Bool = false,
         backgroundColorHex: String? = nil,
         borderColorHex: String? = nil,
         backgroundTransparencyPct: Int = 0,
         borderTransparencyPct: Int = 0,
         cornerRadiusPt: CGFloat = 0,
         hasShadow: Bool = false,
         borderWidthPt: CGFloat = 0,
         paddingPt: CGFloat = 6) {
        self.id = id
        self.isNone = isNone
        self.backgroundColorHex = backgroundColorHex
        self.borderColorHex = borderColorHex
        self.backgroundTransparencyPct = max(0, min(100, backgroundTransparencyPct))
        self.borderTransparencyPct = max(0, min(100, borderTransparencyPct))
        self.cornerRadiusPt = cornerRadiusPt
        self.hasShadow = hasShadow
        self.borderWidthPt = borderWidthPt
        self.paddingPt = paddingPt
    }

    /// Backwards-compatible decoding for V88–V92 saved notebooks/preferences.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        isNone = try c.decodeIfPresent(Bool.self, forKey: .isNone) ?? false
        backgroundColorHex = try c.decodeIfPresent(String.self, forKey: .backgroundColorHex)
        borderColorHex = try c.decodeIfPresent(String.self, forKey: .borderColorHex)
        backgroundTransparencyPct = max(0, min(100,
            try c.decodeIfPresent(Int.self, forKey: .backgroundTransparencyPct) ?? 0))
        borderTransparencyPct = max(0, min(100,
            try c.decodeIfPresent(Int.self, forKey: .borderTransparencyPct) ?? 0))
        cornerRadiusPt = try c.decodeIfPresent(CGFloat.self, forKey: .cornerRadiusPt) ?? 0
        hasShadow = try c.decodeIfPresent(Bool.self, forKey: .hasShadow) ?? false
        borderWidthPt = try c.decodeIfPresent(CGFloat.self, forKey: .borderWidthPt) ?? 0
        paddingPt = try c.decodeIfPresent(CGFloat.self, forKey: .paddingPt) ?? 6
    }

    var effectiveBackgroundAlpha: CGFloat {
        guard !isNone, backgroundColorHex != nil else { return 0 }
        return CGFloat(max(0, min(100, 100 - backgroundTransparencyPct))) / 100.0
    }

    var effectiveBorderAlpha: CGFloat {
        guard !isNone, borderColorHex != nil, borderWidthPt > 0 else { return 0 }
        return CGFloat(max(0, min(100, 100 - borderTransparencyPct))) / 100.0
    }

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

    /// V92 default presets matching the 5x2 Textfeld-Stil reference grid:
    /// Slot 0 = fixed "Kein Stil", Slots 1...9 = 4 rounded + 5 sharp standalone styles.
    static func defaultPresets() -> [TextBoxStyle] {
        [
            .none,
            // Row 1, Col 2: rounded dark charcoal, no border, no shadow
            TextBoxStyle(
                id: UUID(uuidString: "00000000-0000-4000-8000-000000000201")!,
                isNone: false,
                backgroundColorHex: "343942",
                borderColorHex: nil,
                cornerRadiusPt: 10,
                hasShadow: false,
                borderWidthPt: 0,
                paddingPt: 10
            ),
            // Row 1, Col 3: rounded bright lime green, thin green border, no shadow
            TextBoxStyle(
                id: UUID(uuidString: "00000000-0000-4000-8000-000000000202")!,
                isNone: false,
                backgroundColorHex: "A8FF56",
                borderColorHex: "7AC73E",
                cornerRadiusPt: 10,
                hasShadow: false,
                borderWidthPt: 1.5,
                paddingPt: 10
            ),
            // Row 1, Col 4: rounded soft peach, thin coral-gray border, soft drop shadow
            TextBoxStyle(
                id: UUID(uuidString: "00000000-0000-4000-8000-000000000203")!,
                isNone: false,
                backgroundColorHex: "FFD4CB",
                borderColorHex: "CEACA5",
                cornerRadiusPt: 10,
                hasShadow: true,
                borderWidthPt: 1.5,
                paddingPt: 10
            ),
            // Row 1, Col 5: rounded pure white, thin gray border, soft drop shadow
            TextBoxStyle(
                id: UUID(uuidString: "00000000-0000-4000-8000-000000000204")!,
                isNone: false,
                backgroundColorHex: "FFFFFF",
                borderColorHex: "C7C7CC",
                cornerRadiusPt: 10,
                hasShadow: true,
                borderWidthPt: 1.5,
                paddingPt: 10
            ),
            // Row 2, Col 1: sharp coral red, thin red border, no shadow
            TextBoxStyle(
                id: UUID(uuidString: "00000000-0000-4000-8000-000000000205")!,
                isNone: false,
                backgroundColorHex: "FF4D4F",
                borderColorHex: "C93A3C",
                cornerRadiusPt: 0,
                hasShadow: false,
                borderWidthPt: 1.5,
                paddingPt: 10
            ),
            // Row 2, Col 2: sharp bright yellow, thin olive-yellow border, no shadow
            TextBoxStyle(
                id: UUID(uuidString: "00000000-0000-4000-8000-000000000206")!,
                isNone: false,
                backgroundColorHex: "FFFF52",
                borderColorHex: "C9C93A",
                cornerRadiusPt: 0,
                hasShadow: false,
                borderWidthPt: 1.5,
                paddingPt: 10
            ),
            // Row 2, Col 3: sharp pale ice blue, thin steel border, no shadow
            TextBoxStyle(
                id: UUID(uuidString: "00000000-0000-4000-8000-000000000207")!,
                isNone: false,
                backgroundColorHex: "F0F6FF",
                borderColorHex: "B4C2D6",
                cornerRadiusPt: 0,
                hasShadow: false,
                borderWidthPt: 1.5,
                paddingPt: 10
            ),
            // Row 2, Col 4: sharp muted navy slate, thin dark navy border, no shadow
            TextBoxStyle(
                id: UUID(uuidString: "00000000-0000-4000-8000-000000000208")!,
                isNone: false,
                backgroundColorHex: "4C5C7D",
                borderColorHex: "394763",
                cornerRadiusPt: 0,
                hasShadow: false,
                borderWidthPt: 1.5,
                paddingPt: 10
            ),
            // Row 2, Col 5: sharp pure white, thin gray border, no shadow
            TextBoxStyle(
                id: UUID(uuidString: "00000000-0000-4000-8000-000000000209")!,
                isNone: false,
                backgroundColorHex: "FFFFFF",
                borderColorHex: "C7C7CC",
                cornerRadiusPt: 0,
                hasShadow: false,
                borderWidthPt: 1.5,
                paddingPt: 10
            )
        ]
    }

    /// Compares visual styling independent of preset UUID.
    func matchesVisually(_ other: TextBoxStyle) -> Bool {
        isNone == other.isNone &&
        backgroundColorHex == other.backgroundColorHex &&
        borderColorHex == other.borderColorHex &&
        backgroundTransparencyPct == other.backgroundTransparencyPct &&
        borderTransparencyPct == other.borderTransparencyPct &&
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
    /// 0...100 integer scale (V93 default 50 = 1.00x standard line height).
    var lineSpacing: Int = 50
    var boxStyle: TextBoxStyle = .none
    /// Optional uniform text inset in reference points. GoodNotes archives
    /// store their own inset; ordinary text boxes leave this nil.
    var insetPt: CGFloat? = nil

    enum CodingKeys: String, CodingKey {
        case colorHex, fontSize, fontFamily, isBold, isItalic,
             isUnderline, isStrikethrough, alignment, lineSpacing, boxStyle, insetPt
    }

    init(colorHex: String = "1D1B1C",
         fontSize: Int = 25,
         fontFamily: String = "Helvetica",
         isBold: Bool = false,
         isItalic: Bool = false,
         isUnderline: Bool = false,
         isStrikethrough: Bool = false,
         alignment: TextAlignmentMode = .left,
         lineSpacing: Int = 50,
         boxStyle: TextBoxStyle = .none,
         insetPt: CGFloat? = nil) {
        self.colorHex = colorHex
        self.fontSize = fontSize
        self.fontFamily = fontFamily
        self.isBold = isBold
        self.isItalic = isItalic
        self.isUnderline = isUnderline
        self.isStrikethrough = isStrikethrough
        self.alignment = alignment
        self.lineSpacing = lineSpacing
        self.boxStyle = boxStyle
        self.insetPt = insetPt
    }

    /// Backwards-compatible decoding for earlier saved notebooks & preferences.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex) ?? "1D1B1C"
        fontSize = try c.decodeIfPresent(Int.self, forKey: .fontSize) ?? 25
        fontFamily = try c.decodeIfPresent(String.self, forKey: .fontFamily) ?? "Helvetica"
        isBold = try c.decodeIfPresent(Bool.self, forKey: .isBold) ?? false
        isItalic = try c.decodeIfPresent(Bool.self, forKey: .isItalic) ?? false
        isUnderline = try c.decodeIfPresent(Bool.self, forKey: .isUnderline) ?? false
        isStrikethrough = try c.decodeIfPresent(Bool.self, forKey: .isStrikethrough) ?? false
        alignment = try c.decodeIfPresent(TextAlignmentMode.self, forKey: .alignment) ?? .left
        lineSpacing = try c.decodeIfPresent(Int.self, forKey: .lineSpacing) ?? 50
        boxStyle = try c.decodeIfPresent(TextBoxStyle.self, forKey: .boxStyle) ?? .none
        insetPt = try c.decodeIfPresent(CGFloat.self, forKey: .insetPt)
    }

    var hasAnyFormatToggle: Bool {
        isBold || isItalic || isUnderline || isStrikethrough
    }
}

/// Per-character style override range (UTF-16 offsets matching `NSRange`) for
/// inline Format (Bold/Italic/Underline/Strikethrough) and Color selections in
/// `.textEdit` mode (V89).
struct TextStyleRun: Codable, Equatable {
    var location: Int
    var length: Int
    // Keep the original field order and put imported extensions at the end:
    // existing callers can continue using the original labelled initializer.
    var colorHex: String?
    var isBold: Bool?
    var isItalic: Bool?
    var isUnderline: Bool?
    var isStrikethrough: Bool?
    var backgroundColorHex: String?
    var fontFamily: String?
    var fontSize: Int?
    var colorAlpha: CGFloat?
    var backgroundColorAlpha: CGFloat?

    init(location: Int, length: Int, colorHex: String? = nil,
         isBold: Bool? = nil, isItalic: Bool? = nil,
         isUnderline: Bool? = nil, isStrikethrough: Bool? = nil,
         backgroundColorHex: String? = nil, fontFamily: String? = nil,
         fontSize: Int? = nil, colorAlpha: CGFloat? = nil,
         backgroundColorAlpha: CGFloat? = nil) {
        self.location = location
        self.length = length
        self.colorHex = colorHex
        self.isBold = isBold
        self.isItalic = isItalic
        self.isUnderline = isUnderline
        self.isStrikethrough = isStrikethrough
        self.backgroundColorHex = backgroundColorHex
        self.fontFamily = fontFamily
        self.fontSize = fontSize
        self.colorAlpha = colorAlpha
        self.backgroundColorAlpha = backgroundColorAlpha
    }

    var hasAnyOverride: Bool {
        colorHex != nil || colorAlpha != nil || isBold != nil || isItalic != nil ||
        isUnderline != nil || isStrikethrough != nil || backgroundColorHex != nil ||
        backgroundColorAlpha != nil || fontFamily != nil || fontSize != nil
    }
}

/// Model payload stored on an `InkStroke` when `isText == true`.
struct TextBoxData: Codable, Equatable {
    var text: String
    var formatting: TextFormatting
    var styleRuns: [TextStyleRun] = []

    enum CodingKeys: String, CodingKey {
        case text, formatting, styleRuns
    }

    init(text: String, formatting: TextFormatting, styleRuns: [TextStyleRun] = []) {
        self.text = text
        self.formatting = formatting
        self.styleRuns = styleRuns
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = try c.decode(String.self, forKey: .text)
        formatting = try c.decode(TextFormatting.self, forKey: .formatting)
        styleRuns = try c.decodeIfPresent([TextStyleRun].self, forKey: .styleRuns) ?? []
    }

    /// Builds the full attributed string applying base `formatting` plus any
    /// per-range inline `styleRuns` (Color / B / I / U / S).
    func attributedString(scale: CGFloat, textOverride: String? = nil,
                          applyLineSpacing: Bool = true) -> NSAttributedString {
        let source = textOverride ?? text
        let result = NSMutableAttributedString(
            string: source,
            attributes: TextToolPreferences.attributes(
                for: formatting, scale: scale, applyLineSpacing: applyLineSpacing)
        )
        let totalLen = (source as NSString).length
        guard totalLen > 0, !styleRuns.isEmpty else { return result }
        let scaledFontSize = CGFloat(formatting.fontSize) * scale
        for run in styleRuns {
            let start = max(0, min(totalLen, run.location))
            let end = max(start, min(totalLen, run.location + run.length))
            let len = end - start
            guard len > 0 else { continue }
            let range = NSRange(location: start, length: len)
            if let hex = run.colorHex {
                let color = PenPalette.color(hex)
                result.addAttribute(.foregroundColor,
                                    value: run.colorAlpha.map { color.withAlphaComponent($0) } ?? color,
                                    range: range)
            } else if let alpha = run.colorAlpha {
                result.addAttribute(.foregroundColor,
                                    value: PenPalette.color(formatting.colorHex).withAlphaComponent(alpha),
                                    range: range)
            }
            if let hex = run.backgroundColorHex {
                let color = PenPalette.color(hex)
                result.addAttribute(.backgroundColor,
                                    value: run.backgroundColorAlpha.map { color.withAlphaComponent($0) } ?? color,
                                    range: range)
            } else if let alpha = run.backgroundColorAlpha {
                result.removeAttribute(.backgroundColor, range: range)
            }
            if run.isBold != nil || run.isItalic != nil ||
                run.fontFamily != nil || run.fontSize != nil {
                let effBold = run.isBold ?? formatting.isBold
                let effItalic = run.isItalic ?? formatting.isItalic
                let font = TextToolPreferences.resolveFont(
                    family: run.fontFamily ?? formatting.fontFamily,
                    size: run.fontSize.map { CGFloat($0) * scale } ?? scaledFontSize,
                    bold: effBold,
                    italic: effItalic
                )
                result.addAttribute(.font, value: font, range: range)
            }
            if let u = run.isUnderline {
                if u {
                    result.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range)
                } else {
                    result.removeAttribute(.underlineStyle, range: range)
                }
            }
            if let s = run.isStrikethrough {
                if s {
                    result.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
                } else {
                    result.removeAttribute(.strikethroughStyle, range: range)
                }
            }
        }
        return result
    }

    /// Returns per-character effective style flags across `range`:
    /// `true` if ALL characters have it ON, `false` if ALL have it OFF,
    /// `nil` if the selection is MIXED (displayed unselected in Format popover).
    func effectiveFlags(in range: NSRange) -> (bold: Bool?, italic: Bool?, underline: Bool?, strikethrough: Bool?) {
        let totalLen = (text as NSString).length
        guard totalLen > 0, range.length > 0 else {
            return (formatting.isBold, formatting.isItalic, formatting.isUnderline, formatting.isStrikethrough)
        }
        let start = max(0, min(totalLen, range.location))
        let end = max(start, min(totalLen, range.location + range.length))
        guard end > start else {
            return (formatting.isBold, formatting.isItalic, formatting.isUnderline, formatting.isStrikethrough)
        }
        var boldState: Bool? = nil, boldMixed = false
        var italicState: Bool? = nil, italicMixed = false
        var underState: Bool? = nil, underMixed = false
        var strikeState: Bool? = nil, strikeMixed = false

        var pos = start
        while pos < end {
            let run = styleRuns.first { $0.location <= pos && pos < $0.location + $0.length }
            let nextBoundary = min(end, run.map { $0.location + $0.length } ??
                (styleRuns.filter { $0.location > pos }.map(\.location).min() ?? end))
            let b = run?.isBold ?? formatting.isBold
            let i = run?.isItalic ?? formatting.isItalic
            let u = run?.isUnderline ?? formatting.isUnderline
            let s = run?.isStrikethrough ?? formatting.isStrikethrough
            if let cur = boldState { if cur != b { boldMixed = true } } else { boldState = b }
            if let cur = italicState { if cur != i { italicMixed = true } } else { italicState = i }
            if let cur = underState { if cur != u { underMixed = true } } else { underState = u }
            if let cur = strikeState { if cur != s { strikeMixed = true } } else { strikeState = s }
            pos = max(pos + 1, nextBoundary)
        }
        return (boldMixed ? nil : boldState,
                italicMixed ? nil : italicState,
                underMixed ? nil : underState,
                strikeMixed ? nil : strikeState)
    }

    /// Returns unique color hexes present across `range` (or whole text box if `range == nil`).
    func colorHexes(in range: NSRange? = nil) -> [String] {
        let totalLen = (text as NSString).length
        guard totalLen > 0 else { return [formatting.colorHex] }
        let r = range ?? NSRange(location: 0, length: totalLen)
        let start = max(0, min(totalLen, r.location))
        let end = max(start, min(totalLen, r.location + r.length))
        guard end > start else { return [formatting.colorHex] }
        var colors: Set<String> = []
        var pos = start
        while pos < end {
            let run = styleRuns.first { $0.location <= pos && pos < $0.location + $0.length }
            let nextBoundary = min(end, run.map { $0.location + $0.length } ??
                (styleRuns.filter { $0.location > pos }.map(\.location).min() ?? end))
            colors.insert(run?.colorHex ?? formatting.colorHex)
            pos = max(pos + 1, nextBoundary)
        }
        return Array(colors).sorted()
    }

    /// Applies an inline Format or Color override to `range` (splitting/coalescing `styleRuns`).
    mutating func applyInlineOverride(to range: NSRange,
                                      colorHex: String? = nil,
                                      bold: Bool? = nil,
                                      italic: Bool? = nil,
                                      underline: Bool? = nil,
                                      strikethrough: Bool? = nil) {
        let totalLen = (text as NSString).length
        let start = max(0, min(totalLen, range.location))
        let end = max(start, min(totalLen, range.location + range.length))
        guard end > start else { return }

        // Collect all split boundaries in [0...totalLen]
        var cuts: Set<Int> = [0, totalLen, start, end]
        for run in styleRuns {
            cuts.insert(max(0, min(totalLen, run.location)))
            cuts.insert(max(0, min(totalLen, run.location + run.length)))
        }
        let sorted = cuts.sorted()
        var rebuilt: [TextStyleRun] = []
        for idx in 0..<(sorted.count - 1) {
            let a = sorted[idx], b = sorted[idx + 1]
            guard b > a else { continue }
            var run = styleRuns.first { $0.location <= a && b <= $0.location + $0.length }
                ?? TextStyleRun(location: a, length: b - a)
            run.location = a
            run.length = b - a
            if a >= start && b <= end {
                if let c = colorHex { run.colorHex = (c == formatting.colorHex) ? nil : c }
                if let val = bold { run.isBold = (val == formatting.isBold) ? nil : val }
                if let val = italic { run.isItalic = (val == formatting.isItalic) ? nil : val }
                if let val = underline { run.isUnderline = (val == formatting.isUnderline) ? nil : val }
                if let val = strikethrough { run.isStrikethrough = (val == formatting.isStrikethrough) ? nil : val }
            }
            if run.hasAnyOverride {
                if var prev = rebuilt.last,
                   prev.location + prev.length == run.location,
                   prev.colorHex == run.colorHex,
                   prev.colorAlpha == run.colorAlpha,
                   prev.backgroundColorHex == run.backgroundColorHex,
                   prev.backgroundColorAlpha == run.backgroundColorAlpha,
                   prev.fontFamily == run.fontFamily,
                   prev.fontSize == run.fontSize,
                   prev.isBold == run.isBold,
                   prev.isItalic == run.isItalic,
                   prev.isUnderline == run.isUnderline,
                   prev.isStrikethrough == run.isStrikethrough {
                    prev.length += run.length
                    rebuilt[rebuilt.count - 1] = prev
                } else {
                    rebuilt.append(run)
                }
            }
        }
        styleRuns = rebuilt
    }

    /// Clears a specific inline override field across all runs when the user applies
    /// a whole-box Format or Color change.
    mutating func clearInlineOverrides(color: Bool = false, bold: Bool = false,
                                       italic: Bool = false, underline: Bool = false,
                                       strikethrough: Bool = false) {
        styleRuns = styleRuns.compactMap { run in
            var copy = run
            if color { copy.colorHex = nil }
            if bold { copy.isBold = nil }
            if italic { copy.isItalic = nil }
            if underline { copy.isUnderline = nil }
            if strikethrough { copy.isStrikethrough = nil }
            return copy.hasAnyOverride ? copy : nil
        }
    }

    /// Synchronizes `text` and `styleRuns` from a live `UITextView`'s `attributedText`
    /// so user typing, pasting, and deleting preserve inline Format & Color runs accurately.
    mutating func syncFromAttributedText(_ attributed: NSAttributedString, scale: CGFloat = 1) {
        text = attributed.string
        let totalLen = attributed.length
        guard totalLen > 0 else {
            styleRuns.removeAll()
            return
        }
        let safeScale = max(0.01, scale)
        var extracted: [TextStyleRun] = []
        attributed.enumerateAttributes(in: NSRange(location: 0, length: totalLen), options: []) { attrs, range, _ in
            guard range.length > 0 else { return }
            var run = TextStyleRun(location: range.location, length: range.length)
            if let font = attrs[.font] as? UIFont {
                let traits = font.fontDescriptor.symbolicTraits
                let isB = traits.contains(.traitBold)
                let isI = traits.contains(.traitItalic) || abs(font.fontDescriptor.matrix.c) > 0.05
                if isB != formatting.isBold { run.isBold = isB }
                if isI != formatting.isItalic { run.isItalic = isI }
                // `attributedText` uses the editor's display scale.  Store the
                // unscaled reference size, otherwise every edit would scale it
                // a second time.  Family names, unlike font-descriptor names,
                // are also accepted by resolveFont.
                let family = font.familyName
                if formatting.fontFamily != "System",
                   family.caseInsensitiveCompare(formatting.fontFamily) != .orderedSame {
                    run.fontFamily = family
                }
                let size = Int((font.pointSize / safeScale).rounded())
                if size != formatting.fontSize { run.fontSize = size }
            }
            let hasU = ((attrs[.underlineStyle] as? Int) ?? 0) != 0
            if hasU != formatting.isUnderline { run.isUnderline = hasU }
            let hasS = ((attrs[.strikethroughStyle] as? Int) ?? 0) != 0
            if hasS != formatting.isStrikethrough { run.isStrikethrough = hasS }
            if let col = attrs[.foregroundColor] as? UIColor {
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
                if col.getRed(&r, green: &g, blue: &b, alpha: &a) {
                    let hex = PenPalette.hex(col)
                    if hex.caseInsensitiveCompare(formatting.colorHex) != .orderedSame {
                        run.colorHex = hex
                    }
                    if a < 0.999 { run.colorAlpha = a }
                }
            }
            if let col = attrs[.backgroundColor] as? UIColor {
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
                if col.getRed(&r, green: &g, blue: &b, alpha: &a) {
                    run.backgroundColorHex = PenPalette.hex(col)
                    if a < 0.999 { run.backgroundColorAlpha = a }
                }
            }
            if run.hasAnyOverride {
                if var prev = extracted.last,
                   prev.location + prev.length == run.location,
                   prev.colorHex == run.colorHex,
                   prev.colorAlpha == run.colorAlpha,
                   prev.backgroundColorHex == run.backgroundColorHex,
                   prev.backgroundColorAlpha == run.backgroundColorAlpha,
                   prev.fontFamily == run.fontFamily,
                   prev.fontSize == run.fontSize,
                   prev.isBold == run.isBold,
                   prev.isItalic == run.isItalic,
                   prev.isUnderline == run.isUnderline,
                   prev.isStrikethrough == run.isStrikethrough {
                    prev.length += run.length
                    extracted[extracted.count - 1] = prev
                } else {
                    extracted.append(run)
                }
            }
        }
        styleRuns = extracted
    }
}

/// Persistent preferences store for V88 Text Tool.
/// Everything persists across launches EXCEPT `isPinned` (Stecknadel).
final class TextToolPreferences {
    static let shared = TextToolPreferences()
    static let defaultColorHex = "1D1B1C"
    static let defaultFontSize = 25
    static let minFontSize = 1
    static let maxFontSize = 100
    static let defaultLineSpacing = 50
    static let minLineSpacing = 0
    static let maxLineSpacing = 100
    static let defaultFonts = ["Helvetica", "Georgia", "Chalkboard SE"]
    static let minFonts = 3
    static let maxFonts = 6
    static let minBoxStylePresets = 5
    static let maxBoxStylePresets = 10

    private static let keyFormatting = "goodnotes.textTool.formatting.v1"
    private static let keyDefaultFormatting = "goodnotes.textTool.defaultFormatting.v1"
    private static let keyLineSpacingV93Migrated = "goodnotes.textTool.lineSpacingV93Migrated"
    private static let keyFavorites = "goodnotes.textTool.favorites.v1"
    private static let keyFonts = "goodnotes.textTool.fonts.v1"
    private static let keyPresets = "goodnotes.textTool.boxPresets.v2"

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
        let needsLineSpacingV93Migration = !UserDefaults.standard.bool(forKey: Self.keyLineSpacingV93Migrated)
        if let data = UserDefaults.standard.data(forKey: Self.keyDefaultFormatting),
           let decoded = try? JSONDecoder().decode(TextFormatting.self, from: data) {
            var d = decoded
            d.fontSize = max(Self.minFontSize, min(Self.maxFontSize, d.fontSize))
            if needsLineSpacingV93Migration && d.lineSpacing == 20 {
                d.lineSpacing = Self.defaultLineSpacing
            }
            d.lineSpacing = max(Self.minLineSpacing, min(Self.maxLineSpacing, d.lineSpacing))
            defaultFormatting = d
        } else {
            defaultFormatting = TextFormatting()
        }

        if let data = UserDefaults.standard.data(forKey: Self.keyFormatting),
           let decoded = try? JSONDecoder().decode(TextFormatting.self, from: data) {
            var f = decoded
            f.fontSize = max(Self.minFontSize, min(Self.maxFontSize, f.fontSize))
            if needsLineSpacingV93Migration && f.lineSpacing == 20 {
                f.lineSpacing = Self.defaultLineSpacing
            }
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
            if decoded.count < Self.minBoxStylePresets {
                let defaults = TextBoxStyle.defaultPresets()
                for candidate in defaults where decoded.count < Self.minBoxStylePresets {
                    if !decoded.contains(where: { $0.id == candidate.id }) {
                        decoded.append(candidate)
                    }
                }
            }
            boxStylePresets = decoded
        } else {
            boxStylePresets = TextBoxStyle.defaultPresets()
        }

        if needsLineSpacingV93Migration {
            UserDefaults.standard.set(true, forKey: Self.keyLineSpacingV93Migrated)
            saveDefaultFormatting()
            saveFormatting()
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

    @discardableResult
    func addFont(_ family: String) -> Bool {
        guard fontList.count < Self.maxFonts, !fontList.contains(family) else { return false }
        fontList.append(family)
        return true
    }

    @discardableResult
    func removeFont(at index: Int) -> Bool {
        guard fontList.count > Self.minFonts, fontList.indices.contains(index) else { return false }
        let removed = fontList.remove(at: index)
        if formatting.fontFamily == removed, let first = fontList.first {
            formatting.fontFamily = first
        }
        return true
    }

    func moveFont(from source: Int, to destination: Int) {
        guard fontList.indices.contains(source),
              fontList.indices.contains(destination),
              source != destination else { return }
        let item = fontList.remove(at: source)
        fontList.insert(item, at: destination)
    }

    var areBoxStylesDefault: Bool {
        boxStylePresets == TextBoxStyle.defaultPresets() &&
        formatting.boxStyle.matchesVisually(.none) &&
        defaultFormatting.boxStyle.matchesVisually(.none)
    }

    func resetBoxStyles() {
        boxStylePresets = TextBoxStyle.defaultPresets()
        formatting.boxStyle = .none
        defaultFormatting.boxStyle = .none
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

    @discardableResult
    func removePreset(at index: Int) -> Bool {
        guard index > 0,
              boxStylePresets.count > Self.minBoxStylePresets,
              boxStylePresets.indices.contains(index) else { return false }
        let removed = boxStylePresets.remove(at: index)
        if formatting.boxStyle.id == removed.id {
            formatting.boxStyle = .none
        }
        return true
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
        // V93: Shifted downward by 50 with default 50 = 1.00x standard line height.
        // Values < 50 tighten spacing smoothly (down to 0.60x); > 50 widen smoothly (up to 1.75x).
        if clamped <= 50 {
            return 0.60 + (CGFloat(clamped) / 50.0) * 0.40
        }
        return 1.00 + (CGFloat(clamped - 50) / 50.0) * 0.75
    }

    static func attributes(for formatting: TextFormatting, scale: CGFloat,
                           applyLineSpacing: Bool = true) -> [NSAttributedString.Key: Any] {
        let font = resolveFont(family: formatting.fontFamily,
                               size: CGFloat(formatting.fontSize) * scale,
                               bold: formatting.isBold,
                               italic: formatting.isItalic)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = formatting.alignment.nsAlignment
        paragraph.lineBreakMode = .byWordWrapping
        // V184 (#16): Never shift, inflate, or clip a single-line text box when adjusting line spacing.
        // For widened spacing (> 50), use inter-line `paragraph.lineSpacing` (never added after the last line).
        // For tightened spacing (< 50), apply `lineHeightMultiple` only when 2+ lines exist.
        if applyLineSpacing {
            let mult = lineHeightMultiple(for: formatting.lineSpacing)
            if mult >= 1.0 {
                paragraph.lineSpacing = (mult - 1.0) * font.lineHeight
            } else {
                paragraph.lineHeightMultiple = mult
            }
        }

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
                                 scale: CGFloat,
                                 applyLineSpacing: Bool = true) -> NSAttributedString {
        NSAttributedString(string: text,
                           attributes: attributes(for: formatting, scale: scale,
                                                  applyLineSpacing: applyLineSpacing))
    }
}

/// Geometry, layout measurement, and Core Graphics rendering for canvas text boxes.
enum TextBoxGeometry {
    /// V151 (#4): Reference width for a page of `mm` physical width. The 720 pt
    /// basis is the A5 convention; a page of W mm uses `720 * W / 148` reference
    /// units so the SAME stored fontSize / border / inset renders at the same
    /// PHYSICAL size on every format — A5 (148 mm) keeps the historic exact
    /// value, so existing notebooks are byte-identical.
    static func referenceWidth(forPageWidthMM mm: CGFloat) -> CGFloat {
        PencilKitProjectionView.referenceSize.width * max(1.0, mm) / 148.0
    }
    /// Active page's corrected reference width (creation, editing, hit geometry).
    static var referenceWidth: CGFloat { referenceWidth(forPageWidthMM: InkGeometry.pageWidthMM) }
    static let defaultInitialWidthRef: CGFloat = 240
    // V184 (#16): Low reference floors so auto-sizing scales accurately below font size 10 (down to 1 pt).
    static let minimumWidthRef: CGFloat = 12
    static let minimumHeightRef: CGFloat = 6
    /// V151 (#4): computed so the normalized minimum tracks the corrected
    /// reference width — the same physical minimum box width on every format.
    static var minWidthRatio: CGFloat { minimumWidthRef / referenceWidth }

    /// Uniform inset applied identically to ALL 4 sides (top, bottom, left, right)
    /// in 720-pt reference coordinates so text spacing is symmetric on every edge.
    /// V93: When a border color is active, `paddingPt` (0...20 pt) controls the true
    /// distance between the text and the border (`Rahmenabstand`), down to tight 1 pt!
    /// V184 (#16): Below font size 10, unstyled default padding scales down proportionally
    /// (identical 8.0 pt for all font sizes >= 10).
    static func uniformInsetRef(for formatting: TextFormatting) -> CGFloat {
        if let importedInset = formatting.insetPt {
            return max(0, importedInset)
        }
        let defaultPad: CGFloat = formatting.fontSize < 10
            ? max(2.0, CGFloat(formatting.fontSize) * 0.8)
            : 8.0
        let style = formatting.boxStyle
        if style.isNone { return defaultPad }
        let hasBorder = style.borderColorHex != nil && style.borderWidthPt > 0 && style.borderTransparencyPct < 100
        let pad: CGFloat = hasBorder
            ? max(1.0, min(20.0, style.paddingPt))
            : defaultPad
        let border: CGFloat = hasBorder ? max(0.0, min(20.0, style.borderWidthPt)) : 0.0
        return pad + border
    }

    /// Returns true when `data` actually lays out into 2 or more visual lines at `innerWidthRef`
    /// (or contains an explicit newline).
    static func isMultiLine(data: TextBoxData, innerWidthRef: CGFloat) -> Bool {
        if data.text.isEmpty { return false }
        if data.text.contains("\n") { return true }
        let safeW = max(2, innerWidthRef)
        let attr = data.attributedString(scale: 1.0, applyLineSpacing: false)
        let storage = NSTextStorage(attributedString: attr)
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: safeW, height: 10_000))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)
        let glyphRange = manager.glyphRange(for: container)
        var lineCount = 0
        manager.enumerateLineFragments(forGlyphRange: glyphRange) { _, _, _, _, stop in
            lineCount += 1
            if lineCount >= 2 { stop.pointee = true }
        }
        return lineCount >= 2
    }

    /// V93: Gradual ease-in corner radius curve so corner rounding increases smoothly
    /// from sharp -> gently rounded -> rounded without jumping suddenly to circular.
    static func resolvedCornerRadius(for style: TextBoxStyle, boxSize: CGSize, scale: CGFloat) -> CGFloat {
        guard !style.isNone, style.cornerRadiusPt > 0.01 else { return 0 }
        let t = max(0, min(1, style.cornerRadiusPt / 20.0))
        let smoothT = t * t * 0.45 + t * 0.55
        let maxRadius = min(boxSize.width, boxSize.height) * 0.5
        return min(maxRadius, smoothT * 20.0 * scale)
    }

    /// Exact height (in 720-pt reference coordinates) of a single-line text box
    /// with uniform 4-side padding for `formatting`.
    /// V187 (#4): Uses TextKit 1 `NSLayoutManager` with `lineFragmentPadding = 0` so
    /// height measurement, committed drawing, and live `UITextView` match pixel-for-pixel
    /// without any iOS 26 downward vertical offset.
    static func singleLineBoxHeightRef(for formatting: TextFormatting) -> CGFloat {
        let inset = uniformInsetRef(for: formatting)
        let attr = TextToolPreferences.attributedString(
            for: "Ag", formatting: formatting, scale: 1.0, applyLineSpacing: false)
        let measuredH = layoutManagerTextHeight(for: attr, width: 10_000)
        return max(minimumHeightRef, ceil(measuredH) + inset * 2)
    }

    /// Unified TextKit 1 height measurement shared by `singleLineBoxHeightRef`,
    /// `measureHeightRef`, and `draw(_:in:frame:widthMM:)`.
    static func layoutManagerTextHeight(for attr: NSAttributedString, width: CGFloat) -> CGFloat {
        let storage = NSTextStorage(attributedString: attr)
        let manager = NSLayoutManager()
        manager.usesFontLeading = false
        let container = NSTextContainer(size: CGSize(width: max(2, width), height: 100_000))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)
        let used = manager.usedRect(for: container)
        return max(1, used.height)
    }

    /// V89: Initial creation minimum text box width equals 3× the height of a single-line text box.
    static func minimumWidthRef(for formatting: TextFormatting) -> CGFloat {
        let threeX = singleLineBoxHeightRef(for: formatting) * 3.0
        return max(minimumWidthRef, min(referenceWidth * 0.94, threeX))
    }

    /// V91 (#30): After initial creation (in Text Box Edit mode), the minimum
    /// width may be narrower than 3×H as long as the resulting box remains at
    /// least square with its own height (`width >= height`).
    static func minimumSquareWidthRef(for data: TextBoxData) -> CGFloat {
        let singleH = max(minimumHeightRef, singleLineBoxHeightRef(for: data.formatting))
        let maxW = referenceWidth * 0.94
        if singleH >= maxW { return maxW }
        if measureHeightRef(data: data, widthRef: singleH) <= singleH + 0.5 {
            return singleH
        }
        var lo = singleH
        var hi = maxW
        for _ in 0..<12 {
            let mid = (lo + hi) * 0.5
            let h = measureHeightRef(data: data, widthRef: mid)
            if mid >= h { hi = mid } else { lo = mid }
        }
        return min(maxW, ceil(hi))
    }

    static func minWidthRatio(for formatting: TextFormatting) -> CGFloat {
        minimumWidthRef(for: formatting) / referenceWidth
    }

    /// V91 (#37): Visual ink bounds in normalized page coordinates for General
    /// Resize mode. Styled boxes use their full box outline; unstyled (`isNone`)
    /// text boxes measure how far the text actually extends visually.
    static func visualBoundsNormalized(of stroke: InkStroke) -> CGRect {
        let boxCorners = corners(of: stroke)
        guard stroke.isText, let data = stroke.textData else {
            return boundingRect(of: boxCorners)
        }
        if !data.formatting.boxStyle.isNone || data.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return boundingRect(of: boxCorners)
        }
        let refBox = referenceBox(of: stroke)
        let inset = uniformInsetRef(for: data.formatting)
        let innerW = max(2, refBox.widthRef - inset * 2)
        let sampleText = data.text.hasSuffix("\n") ? data.text + " " : data.text
        let multi = isMultiLine(data: data, innerWidthRef: innerW)
        let attr = data.attributedString(scale: 1.0, textOverride: sampleText, applyLineSpacing: multi)

        let storage = NSTextStorage(attributedString: attr)
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: innerW, height: 10_000))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)

        var usedMinX = innerW
        var usedMaxX: CGFloat = 0
        var usedMinY: CGFloat = 10_000
        var usedMaxY: CGFloat = 0
        var foundLine = false
        let glyphRange = manager.glyphRange(for: container)
        manager.enumerateLineFragments(forGlyphRange: glyphRange) { _, usedRect, _, _, _ in
            guard usedRect.width > 0.1 || usedRect.height > 0.1 else { return }
            foundLine = true
            usedMinX = min(usedMinX, usedRect.minX)
            usedMaxX = max(usedMaxX, usedRect.maxX)
            usedMinY = min(usedMinY, usedRect.minY)
            usedMaxY = max(usedMaxY, usedRect.maxY)
        }
        guard foundLine, usedMaxX > usedMinX, usedMaxY > usedMinY else {
            return boundingRect(of: boxCorners)
        }

        let pad: CGFloat = 3.0
        let lx0 = -refBox.widthRef * 0.5 + inset + max(0, usedMinX - pad)
        let lx1 = -refBox.widthRef * 0.5 + inset + min(innerW, usedMaxX + pad)
        let ly0 = -refBox.heightRef * 0.5 + inset + max(0, usedMinY - pad)
        let ly1 = -refBox.heightRef * 0.5 + inset + min(max(2, refBox.heightRef - inset * 2), usedMaxY + pad)

        let aspect = InkGeometry.pageAspect
        let refH = referenceWidth * aspect
        let ux = cos(refBox.angle), uy = sin(refBox.angle)
        let vx = -sin(refBox.angle), vy = cos(refBox.angle)
        func normPt(_ lx: CGFloat, _ ly: CGFloat) -> CGPoint {
            CGPoint(
                x: (refBox.centerRef.x + ux * lx + vx * ly) / referenceWidth,
                y: (refBox.centerRef.y + uy * lx + vy * ly) / refH
            )
        }
        return boundingRect(of: [
            normPt(lx0, ly0), normPt(lx1, ly0),
            normPt(lx1, ly1), normPt(lx0, ly1)
        ])
    }

    // MARK: - Wirkliche Textfläche (Glyphen) für Lasso-/Tap-Treffer

    private static let glyphCacheLock = NSLock()
    private static var glyphCache: [UUID: (data: TextBoxData, boxCorners: [CGPoint], corners: [CGPoint]?)] = [:]

    /// Ecken der WIRKLICH gerenderten Glyphen (Zeilen-Used-Rects) in normierten
    /// Seitenkoordinaten — IMMER an der Textfläche gemessen, unabhängig vom
    /// (größeren) Box-Feld/Rahmen. `nil`, wenn kein sichtbarer Text vorhanden ist.
    /// Das sichtbare Feld bleibt unverändert; nur Treffer (Lasso-Umkreisung und
    /// Anklicken) zählen ausschließlich diese Fläche.
    static func glyphBoundsCornersNormalized(of stroke: InkStroke) -> [CGPoint]? {
        guard stroke.isText, let data = stroke.textData,
              !data.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let boxCorners = corners(of: stroke)
        glyphCacheLock.lock()
        if let hit = glyphCache[stroke.id], hit.data == data, hit.boxCorners == boxCorners {
            let cached = hit.corners
            glyphCacheLock.unlock()
            return cached
        }
        glyphCacheLock.unlock()
        let measured = measureGlyphCorners(stroke: stroke, data: data)
        glyphCacheLock.lock()
        if glyphCache.count > 64 { glyphCache.removeAll(keepingCapacity: false) }
        glyphCache[stroke.id] = (data, boxCorners, measured)
        glyphCacheLock.unlock()
        return measured
    }

    private static func measureGlyphCorners(stroke: InkStroke, data: TextBoxData) -> [CGPoint]? {
        let refBox = referenceBox(of: stroke)
        let inset = uniformInsetRef(for: data.formatting)
        let innerW = max(2, refBox.widthRef - inset * 2)
        let sampleText = data.text.hasSuffix("\n") ? data.text + " " : data.text
        let multi = isMultiLine(data: data, innerWidthRef: innerW)
        let attr = data.attributedString(scale: 1.0, textOverride: sampleText, applyLineSpacing: multi)

        let storage = NSTextStorage(attributedString: attr)
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: innerW, height: 10_000))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)

        var usedMinX = innerW
        var usedMaxX: CGFloat = 0
        var usedMinY: CGFloat = 10_000
        var usedMaxY: CGFloat = 0
        var foundLine = false
        let glyphRange = manager.glyphRange(for: container)
        manager.enumerateLineFragments(forGlyphRange: glyphRange) { _, usedRect, _, _, _ in
            guard usedRect.width > 0.1 || usedRect.height > 0.1 else { return }
            foundLine = true
            usedMinX = min(usedMinX, usedRect.minX)
            usedMaxX = max(usedMaxX, usedRect.maxX)
            usedMinY = min(usedMinY, usedRect.minY)
            usedMaxY = max(usedMaxY, usedRect.maxY)
        }
        guard foundLine, usedMaxX > usedMinX, usedMaxY > usedMinY else { return nil }

        let pad: CGFloat = 3.0
        let lx0 = -refBox.widthRef * 0.5 + inset + max(0, usedMinX - pad)
        let lx1 = -refBox.widthRef * 0.5 + inset + min(innerW, usedMaxX + pad)
        let ly0 = -refBox.heightRef * 0.5 + inset + max(0, usedMinY - pad)
        let ly1 = -refBox.heightRef * 0.5 + inset + min(max(2, refBox.heightRef - inset * 2), usedMaxY + pad)

        let aspect = InkGeometry.pageAspect
        let refH = referenceWidth * aspect
        let ux = cos(refBox.angle), uy = sin(refBox.angle)
        let vx = -sin(refBox.angle), vy = cos(refBox.angle)
        func normPt(_ lx: CGFloat, _ ly: CGFloat) -> CGPoint {
            CGPoint(
                x: (refBox.centerRef.x + ux * lx + vx * ly) / referenceWidth,
                y: (refBox.centerRef.y + uy * lx + vy * ly) / refH
            )
        }
        return [
            normPt(lx0, ly0), normPt(lx1, ly0),
            normPt(lx1, ly1), normPt(lx0, ly1)
        ]
    }

    /// True, wenn `point` (normiert) wirklich auf dem gerenderten Text liegt —
    /// nicht nur irgendwo im (deutlich größeren) Feld der Textbox. Leere Boxen
    /// ohne sichtbaren Text bleiben über ihr Feld treffbar (Fallback), damit sie
    /// nicht unantastbar werden.
    static func hitsActualText(at point: CGPoint, stroke: InkStroke) -> Bool {
        guard let glyphCorners = glyphBoundsCornersNormalized(of: stroke) else {
            return SelectionGeometry.contains(point, polygon: corners(of: stroke))
        }
        return SelectionGeometry.contains(point, polygon: glyphCorners)
    }

    private static func boundingRect(of pts: [CGPoint]) -> CGRect {
        guard let first = pts.first else {
            return CGRect(x: 0.30, y: 0.30, width: 0.33, height: 0.08)
        }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in pts.dropFirst() {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: max(0.01, maxX - minX), height: max(0.01, maxY - minY))
    }

    /// Measures the unwrapped single-line width needed for the longest paragraph
    /// in `data` (used ONLY during initial creation typing to auto-grow width).
    static func unwrappedWidthRef(for data: TextBoxData) -> CGFloat {
        let inset = uniformInsetRef(for: data.formatting)
        let lines = data.text.components(separatedBy: "\n")
        var maxLineW: CGFloat = 0
        for line in lines {
            let sample = line.isEmpty ? " " : line
            let attr = TextToolPreferences.attributedString(
                for: sample, formatting: data.formatting, scale: 1.0, applyLineSpacing: false)
            let b = attr.boundingRect(
                with: CGSize(width: 10_000, height: 10_000),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                context: nil
            )
            maxLineW = max(maxLineW, ceil(b.width))
        }
        let trailingPad: CGFloat = max(2, min(8, CGFloat(data.formatting.fontSize) * 0.6))
        return max(minimumWidthRef(for: data.formatting), maxLineW + inset * 2 + trailingPad)
    }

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
        let minW = stroke.textData.map { singleLineBoxHeightRef(for: $0.formatting) / referenceWidth } ?? minWidthRatio
        return CGRect(x: minX, y: minY, width: max(minW, maxX - minX),
                      height: max(0.004, maxY - minY))
    }

    /// Computes a clamped normalized rect sized cleanly to fit `data` at `widthRatio`.
    static func fittingNormalizedRect(origin: CGPoint, widthRatio: CGFloat,
                                      data: TextBoxData) -> CGRect {
        let aspect = InkGeometry.pageAspect
        let minW = minWidthRatio(for: data.formatting)
        let clampedW = max(minW, min(0.96, widthRatio))
        let widthRef = clampedW * referenceWidth
        let heightRef = measureHeightRef(data: data, widthRef: widthRef)
        let normH = min(0.96, heightRef / (referenceWidth * aspect))
        let x = max(0.015, min(0.985 - clampedW, origin.x))
        let y = max(0.015, min(0.985 - normH, origin.y))
        return CGRect(x: x, y: y, width: clampedW, height: normH)
    }

    /// V89: Computes the initial creation text box rect anchored by alignment:
    /// - Left-aligned: left edge at tap X
    /// - Center-aligned: horizontal center at tap X
    /// - Right-aligned: right edge at tap X
    /// - Vertically centered at tap Y, starting at `minimumWidthRef` (`3 × H`).
    static func initialCreationRect(anchorNormalized: CGPoint,
                                    formatting: TextFormatting) -> (rect: CGRect, clampedAnchorX: CGFloat) {
        let aspect = InkGeometry.pageAspect
        let wRef = minimumWidthRef(for: formatting)
        let hRef = singleLineBoxHeightRef(for: formatting)
        let normW = min(0.94, wRef / referenceWidth)
        let normH = min(0.94, hRef / (referenceWidth * aspect))
        let marginX: CGFloat = 0.02
        let marginY: CGFloat = 0.015

        let rawMinX: CGFloat
        switch formatting.alignment {
        case .left:   rawMinX = anchorNormalized.x
        case .center: rawMinX = anchorNormalized.x - normW * 0.5
        case .right:  rawMinX = anchorNormalized.x - normW
        }
        let minX = max(marginX, min(1 - marginX - normW, rawMinX))
        let minY = max(marginY, min(1 - marginY - normH, anchorNormalized.y - normH * 0.5))
        let clampedAnchorX: CGFloat
        switch formatting.alignment {
        case .left:   clampedAnchorX = minX
        case .center: clampedAnchorX = minX + normW * 0.5
        case .right:  clampedAnchorX = minX + normW
        }
        return (CGRect(x: minX, y: minY, width: normW, height: normH), clampedAnchorX)
    }

    /// V89: Auto-grows width ONLY during initial creation typing, anchored by
    /// alignment until reaching the page edge, where text wraps to subsequent lines.
    static func autoGrowingRect(anchorX: CGFloat, topY: CGFloat, data: TextBoxData) -> CGRect {
        let aspect = InkGeometry.pageAspect
        let marginX: CGFloat = 0.02
        let marginY: CGFloat = 0.015
        let minWRef = minimumWidthRef(for: data.formatting)
        let desiredWRef = unwrappedWidthRef(for: data)

        let maxWRef: CGFloat
        switch data.formatting.alignment {
        case .left:
            maxWRef = max(minWRef, (1 - marginX - anchorX) * referenceWidth)
        case .right:
            maxWRef = max(minWRef, (anchorX - marginX) * referenceWidth)
        case .center:
            let symmetric = min(anchorX - marginX, 1 - marginX - anchorX) * 2 * referenceWidth
            maxWRef = max(minWRef, min((1 - marginX * 2) * referenceWidth, max(symmetric, minWRef)))
        }
        let wRef = max(minWRef, min(maxWRef, desiredWRef))
        let normW = min(1 - marginX * 2, wRef / referenceWidth)
        let rawMinX: CGFloat
        switch data.formatting.alignment {
        case .left:   rawMinX = anchorX
        case .center: rawMinX = anchorX - normW * 0.5
        case .right:  rawMinX = anchorX - normW
        }
        let minX = max(marginX, min(1 - marginX - normW, rawMinX))
        let hRef = measureHeightRef(data: data, widthRef: normW * referenceWidth)
        let normH = min(1 - marginY * 2, hRef / (referenceWidth * aspect))
        let minY = max(marginY, min(1 - marginY - normH, topY))
        return CGRect(x: minX, y: minY, width: normW, height: normH)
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

    /// Replaces the text box's 4 rotated corners cleanly from center, ref size, and angle.
    static func updatingOrientedBox(centerNormalized: CGPoint, widthRef: CGFloat,
                                    heightRef: CGFloat, angle: CGFloat,
                                    on stroke: InkStroke) -> InkStroke {
        let aspect = InkGeometry.pageAspect
        let refH = referenceWidth * aspect
        let cx = centerNormalized.x * referenceWidth
        let cy = centerNormalized.y * refH
        let ux = cos(angle), uy = sin(angle)
        let vx = -sin(angle), vy = cos(angle)
        let hw = widthRef * 0.5, hh = heightRef * 0.5
        func pt(_ lx: CGFloat, _ ly: CGFloat) -> CGPoint {
            CGPoint(x: (cx + ux * lx + vx * ly) / referenceWidth,
                    y: (cy + uy * lx + vy * ly) / refH)
        }
        let tl = pt(-hw, -hh), tr = pt(hw, -hh), br = pt(hw, hh), bl = pt(-hw, hh)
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

    /// Reference-space (720-pt wide) width, height, center, and rotation angle.
    static func referenceBox(of stroke: InkStroke)
        -> (centerRef: CGPoint, widthRef: CGFloat, heightRef: CGFloat, angle: CGFloat) {
        let refFrame = CGRect(x: 0, y: 0, width: referenceWidth,
                              height: referenceWidth * InkGeometry.pageAspect)
        let t = boxTransform(of: stroke, in: refFrame)
        return (t.center, t.width, t.height, t.angle)
    }

    /// Measures required box height in 720-pt reference coordinates with uniform 4-side padding.
    static func measureHeightRef(data: TextBoxData, widthRef: CGFloat) -> CGFloat {
        let inset = uniformInsetRef(for: data.formatting)
        let innerW = max(2, widthRef - inset * 2)
        let sampleText = data.text.isEmpty ? "Ag" : (data.text.hasSuffix("\n") ? data.text + " " : data.text)
        let multi = !data.text.isEmpty && isMultiLine(data: data, innerWidthRef: innerW)
        let attr = data.attributedString(scale: 1.0, textOverride: sampleText, applyLineSpacing: multi)
        let measuredH = layoutManagerTextHeight(for: attr, width: innerW)
        return max(singleLineBoxHeightRef(for: data.formatting), ceil(measuredH) + inset * 2)
    }

    static func measureHeightRef(text: String, formatting: TextFormatting,
                                 widthRef: CGFloat) -> CGFloat {
        measureHeightRef(data: TextBoxData(text: text, formatting: formatting), widthRef: widthRef)
    }

    /// Creates a new upright text box stroke anchored by alignment at `anchorNormalized`.
    static func make(text: String, formatting: TextFormatting,
                     anchorNormalized: CGPoint,
                     widthRef: CGFloat = defaultInitialWidthRef,
                     noteParent: UUID? = nil) -> InkStroke {
        let (rect, _) = initialCreationRect(anchorNormalized: anchorNormalized, formatting: formatting)
        return make(rect: rect, data: TextBoxData(text: text, formatting: formatting), noteParent: noteParent)
    }

    /// Rebuilds the top or bottom corners of a text box to match its measured text height
    /// while preserving its width and rotation angle.
    /// - `anchorBottom == false`: keeps top edge [TL, TR] stationary (grows/shrinks downward).
    /// - `anchorBottom == true` (V91 #33): keeps bottom edge [BL, BR] stationary (grows/shrinks upward)
    ///   so a Selection Bar sitting below the text box never jumps.
    static func updatingHeight(of stroke: InkStroke, anchorBottom: Bool = false) -> InkStroke {
        guard stroke.isText, let data = stroke.textData else { return stroke }
        let c = corners(of: stroke)
        let aspect = InkGeometry.pageAspect
        let ux = (c[1].x - c[0].x) * referenceWidth
        let uy = (c[1].y - c[0].y) * referenceWidth * aspect
        let minAllowedW = singleLineBoxHeightRef(for: data.formatting)
        let widthRef = max(minAllowedW, hypot(ux, uy))
        let heightRef = measureHeightRef(data: data, widthRef: widthRef)
        let angle = atan2(uy, ux)
        let vx = -sin(angle)
        let vy = cos(angle)
        let dxH = (vx * heightRef) / referenceWidth
        let dyH = (vy * heightRef) / (referenceWidth * aspect)
        let tl: CGPoint
        let tr: CGPoint
        let br: CGPoint
        let bl: CGPoint
        if anchorBottom {
            bl = c[3]
            br = CGPoint(x: bl.x + (cos(angle) * widthRef) / referenceWidth,
                         y: bl.y + (sin(angle) * widthRef) / (referenceWidth * aspect))
            tl = CGPoint(x: bl.x - dxH, y: bl.y - dyH)
            tr = CGPoint(x: br.x - dxH, y: br.y - dyH)
        } else {
            tl = c[0]
            tr = CGPoint(x: tl.x + (cos(angle) * widthRef) / referenceWidth,
                         y: tl.y + (sin(angle) * widthRef) / (referenceWidth * aspect))
            bl = CGPoint(x: tl.x + dxH, y: tl.y + dyH)
            br = CGPoint(x: tr.x + dxH, y: tr.y + dyH)
        }
        let shape = InkShape(kind: .rectangle, start: tl, end: br, corners: [tl, tr, br, bl])
        var updated = stroke
        updated.setShape(shape)
        return updated
    }

    /// Draws the visual box preview swatch (used in Bar 3 button, Selection Bar, and 5x2 grid).
    static func drawStyleSwatch(_ style: TextBoxStyle, in ctx: CGContext, rect: CGRect,
                                scaleFactor: CGFloat = 1.0) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        if style.isNone {
            let inset = rect.insetBy(dx: 2.5, dy: 2.5)
            let radius = min(10, inset.width * 0.24)
            let path = UIBezierPath(roundedRect: inset, cornerRadius: radius)
            // Subtle crisp white/surface interior matching the reference Slot 0 tile.
            ctx.addPath(path.cgPath)
            ctx.setFillColor(AppTheme.surface.cgColor)
            ctx.fillPath()
            ctx.addPath(path.cgPath)
            ctx.setStrokeColor(UIColor.systemGray3.cgColor)
            ctx.setLineWidth(1.2)
            ctx.strokePath()
            // Top-left to bottom-right diagonal slash `\` matching IMG_0689 reference.
            let slashInset = max(4.0, inset.width * 0.14)
            ctx.setStrokeColor(AppTheme.ink.cgColor)
            ctx.setLineWidth(max(1.5, 1.8 * min(1.2, scaleFactor)))
            ctx.setLineCap(.round)
            ctx.move(to: CGPoint(x: inset.minX + slashInset, y: inset.minY + slashInset))
            ctx.addLine(to: CGPoint(x: inset.maxX - slashInset, y: inset.maxY - slashInset))
            ctx.strokePath()
            return
        }
        let hasBorder = style.borderColorHex != nil && style.borderWidthPt > 0 && style.effectiveBorderAlpha > 0.001
        let hasBg = style.backgroundColorHex != nil && style.effectiveBackgroundAlpha > 0.001
        // Subtle margin shift reflects Rahmenabstand on border styles (0 pt = tighter, 20 pt = fuller).
        let baseMargin: CGFloat = hasBorder
            ? (4.2 - (max(0, min(20, style.paddingPt)) / 20.0) * 2.0)
            : 3.0
        let inset = rect.insetBy(dx: baseMargin, dy: baseMargin)
        let t = max(0, min(1, style.cornerRadiusPt / 20.0))
        let smoothT = t * t * 0.45 + t * 0.55
        let maxR = min(inset.width, inset.height) * 0.38
        let r = style.cornerRadiusPt <= 0.05 ? 0 : (smoothT * maxR)
        let path = UIBezierPath(roundedRect: inset, cornerRadius: r)
        if style.hasShadow {
            ctx.setShadow(offset: CGSize(width: 0, height: 2.0 * scaleFactor),
                          blur: 4.5 * scaleFactor,
                          color: UIColor.black.withAlphaComponent(0.24).cgColor)
        }
        if hasBg, let bgHex = style.backgroundColorHex {
            ctx.addPath(path.cgPath)
            ctx.setFillColor(PenPalette.color(bgHex).withAlphaComponent(style.effectiveBackgroundAlpha).cgColor)
            ctx.fillPath()
        } else {
            ctx.addPath(path.cgPath)
            ctx.setFillColor(UIColor.clear.cgColor)
            ctx.fillPath()
        }
        ctx.setShadow(offset: .zero, blur: 0)
        if hasBorder, let borderHex = style.borderColorHex {
            let bw = max(1.0, min(4.2, style.borderWidthPt * 0.45 * scaleFactor))
            let bPath = UIBezierPath(roundedRect: inset.insetBy(dx: bw * 0.5, dy: bw * 0.5),
                                     cornerRadius: max(0, r - bw * 0.5))
            ctx.addPath(bPath.cgPath)
            ctx.setStrokeColor(PenPalette.color(borderHex).withAlphaComponent(style.effectiveBorderAlpha).cgColor)
            ctx.setLineWidth(bw)
            ctx.strokePath()
        } else if !hasBg {
            // Light dashed outline so a completely transparent non-none style stays legible.
            ctx.addPath(path.cgPath)
            ctx.setStrokeColor(UIColor.systemGray3.cgColor)
            ctx.setLineWidth(1.1)
            ctx.setLineDash(phase: 0, lengths: [3, 2])
            ctx.strokePath()
        }
    }

    /// Renders a committed canvas text box into `ctx` (page coordinates inside `frame`).
    static func draw(_ stroke: InkStroke, in ctx: CGContext, frame: CGRect,
                     widthMM: CGFloat = InkGeometry.pageWidthMM) {
        guard stroke.isText, let data = stroke.textData,
              frame.width > 0, frame.height > 0 else { return }
        let (center, width, height, angle) = boxTransform(of: stroke, in: frame)
        // V151 (#4): font, border, inset, corner radius and shadow all scale with
        // the page's physical width, so text is physically equal across formats.
        let scale = max(0.05, frame.width / referenceWidth(forPageWidthMM: widthMM))
        let style = data.formatting.boxStyle

        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: angle)
        let localRect = CGRect(x: -width * 0.5, y: -height * 0.5, width: width, height: height)

        // V243 (#2): „Der Stil muss den Text exakt an der Textkante umschließen,
        // nicht die Distanz zur Lasso-Auswahlbox." — Text-Geometrie + Glyphen-
        // Union ZUERST; der Stil (Hintergrund/Rahmen/Schatten) wird auf die
        // tatsächliche Textausdehnung gezogen. Die Box-Geometrie (Lasso-
        // Auswahl, selectionPath, corners, Hit-Test, Umbruch) bleibt exakt
        // wie bisher — nur die Stilkante rückt an die Textkante.
        let insetRef = uniformInsetRef(for: data.formatting)
        let inset = insetRef * scale
        let textRect = localRect.insetBy(dx: inset, dy: inset)
        let hasText = !data.text.isEmpty && textRect.width > 1 && textRect.height > 1

        var styleRect = localRect
        var storage: NSTextStorage?
        var manager: NSLayoutManager?
        var glyphRange = NSRange(location: 0, length: 0)
        if hasText {
            let innerWRef = max(2, width / scale - insetRef * 2)
            let multi = isMultiLine(data: data, innerWidthRef: innerWRef)
            let attr = data.attributedString(scale: scale, applyLineSpacing: multi)
            // V187 (#4): Draw strictly via TextKit 1 `NSLayoutManager` anchored at `textRect.origin`
            // with `usesFontLeading = false` & `lineFragmentPadding = 0`, matching the live TextKit 1
            // `UITextView` and eliminating the iOS 26 downward vertical shift.
            let s = NSTextStorage(attributedString: attr)
            let m = NSLayoutManager()
            m.usesFontLeading = false
            let c = NSTextContainer(size: CGSize(width: textRect.width,
                                                 height: max(textRect.height + 4 * scale, 100_000)))
            c.lineFragmentPadding = 0
            m.addTextContainer(c)
            s.addLayoutManager(m)
            m.ensureLayout(for: c)
            glyphRange = m.glyphRange(for: c)
            // V243 (#2): Union der Zeilen-`usedRect`s = tatsächliche Glyphen-
            // ausdehnung (zeilenweise, nicht die volle Fragmentbreite), auf die
            // Zeichenfläche begrenzt (überlaufende Glyphen werden geclippt).
            var ink: CGRect?
            m.enumerateLineFragments(forGlyphRange: glyphRange) { _, used, _, _, _ in
                guard used.width > 0.1 || used.height > 0.1 else { return }
                ink = ink == nil ? used : ink!.union(used)
            }
            if let ink {
                let placed = CGRect(x: ink.origin.x + textRect.origin.x,
                                    y: ink.origin.y + textRect.origin.y,
                                    width: ink.width, height: ink.height)
                let clamped = placed.intersection(textRect)
                if !clamped.isNull, clamped.width > 1, clamped.height > 1 {
                    let bw = (style.borderWidthPt > 0 && style.effectiveBorderAlpha > 0.001)
                        ? max(0.5, style.borderWidthPt * scale) : 0
                    // Optischer Pad: Rahmen liegt innerhalb der Stilkante.
                    let pad = max(1.5, bw + 0.5)
                    styleRect = clamped.insetBy(dx: -pad, dy: -pad)
                }
            }
            storage = s
            manager = m
        }

        if !style.isNone {
            let radius = resolvedCornerRadius(for: style, boxSize: styleRect.size, scale: scale)
            let boxPath = UIBezierPath(roundedRect: styleRect, cornerRadius: radius)

            if style.hasShadow {
                ctx.setShadow(offset: CGSize(width: 0, height: 3 * scale),
                              blur: 8 * scale,
                              color: UIColor.black.withAlphaComponent(0.20).cgColor)
            }
            if let bgHex = style.backgroundColorHex, style.effectiveBackgroundAlpha > 0.001 {
                ctx.addPath(boxPath.cgPath)
                ctx.setFillColor(PenPalette.color(bgHex).withAlphaComponent(style.effectiveBackgroundAlpha).cgColor)
                ctx.fillPath()
            }
            ctx.setShadow(offset: .zero, blur: 0)

            if let borderHex = style.borderColorHex, style.borderWidthPt > 0, style.effectiveBorderAlpha > 0.001 {
                let bw = max(0.5, style.borderWidthPt * scale)
                let strokeRect = styleRect.insetBy(dx: bw * 0.5, dy: bw * 0.5)
                if strokeRect.width > 0 && strokeRect.height > 0 {
                    let bPath = UIBezierPath(roundedRect: strokeRect,
                                             cornerRadius: max(0, radius - bw * 0.5))
                    ctx.addPath(bPath.cgPath)
                    ctx.setStrokeColor(PenPalette.color(borderHex).withAlphaComponent(style.effectiveBorderAlpha).cgColor)
                    ctx.setLineWidth(bw)
                    ctx.strokePath()
                }
            }
        }

        guard hasText, storage != nil, let manager else { return }
        UIGraphicsPushContext(ctx)
        ctx.saveGState()
        ctx.clip(to: textRect.insetBy(dx: -1, dy: -1))
        manager.drawBackground(forGlyphRange: glyphRange, at: textRect.origin)
        manager.drawGlyphs(forGlyphRange: glyphRange, at: textRect.origin)
        ctx.restoreGState()
        UIGraphicsPopContext()
    }
}
