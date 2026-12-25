import UIKit

// One source of truth for the five inking families. Only these preferences are
// persisted; notebook drawings remain session-local.
enum PenFamily: String, CaseIterable, Codable {
    case main, marker, pencil, tape, shape
    var title: String {
        switch self {
        case .main: return "Haupt Stift"
        case .marker: return "Textmarker"
        case .pencil: return "Bleistift"
        case .tape: return "Tape"
        case .shape: return "Draw Shape"
        }
    }
    /// V182 (#9): Label shown inside the „Stiftwerkzeuge“ settings list („Stift“, not „Haupt Stift“).
    var listTitle: String { self == .main ? "Stift" : title }

    /// V182 (#9): Full name used by the Bar 3 „Stifte“ overflow window.
    var overflowAsset: String {
        switch self {
        case .main: return "BWBallpoint"
        case .marker: return "BWHighlighter"
        case .pencil: return "BWPencil"
        case .tape: return "BWTape"
        case .shape: return "BWDrawShape"
        }
    }

    var drawingTool: DrawingTool {
        switch self {
        case .main: return .fineliner
        case .marker: return .highlighter
        case .pencil: return .pencil
        case .tape: return .tape
        case .shape: return .drawShape
        }
    }
    var icon: String {
        switch self {
        case .main: return "Ballpoint"
        case .marker: return "Highlighter"
        case .pencil: return "PencilTool"
        case .tape: return "TapeTool"
        case .shape: return "BWDrawShape"
        }
    }
    var usesPastels: Bool { self == .marker || self == .tape }
    var sizeRange: ClosedRange<Double> {
        switch self {
        case .marker: return 1.00...7.70
        case .tape: return 1.00...15.40
        default: return 0.10...2.00
        }
    }
    var initialSizes: [Double] {
        switch self {
        case .marker: return [1.44, 3.30, 7.70]
        case .tape: return [3.45, 6.95, 10.40]
        default: return [0.30, 0.90, 1.50]
        }
    }
}

enum PenPalette {
    // The 21 standard and 11 pastel values from the original palette references.
    // The private source screenshots are deliberately not in the repository.
    static let standard: [String] = [
        "E05048", "E78B42", "EECB4B", "6EC35E", "69A8F8", "66B6CF", "B28BE4", "DE72AC",
        "8F2E27", "904525", "8A5E1D", "316E28", "2C667E", "3B5AAA", "68469D", "893B6D",
        "FFFFFF", "E3E2DD", "A7A6A1", "5D5C58", "1D1B1C"
    ]
    static let pastel: [String] = [
        "EEAEAF", "F2CBA4", "F2E094", "BAE7AC", "C1DAF8", "DECEF5", "EEC2DB",
        "FAFAA2", "BAF79A", "B1E9F6", "EDA6DE"
    ]
    static func color(_ hex: String) -> UIColor {
        let number = Int(hex.replacingOccurrences(of: "#", with: ""), radix: 16) ?? 0x1D1B1C
        return UIColor(red: CGFloat((number >> 16) & 255) / 255,
                       green: CGFloat((number >> 8) & 255) / 255,
                       blue: CGFloat(number & 255) / 255, alpha: 1)
    }
    static func hex(_ color: UIColor) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard color.getRed(&r, green: &g, blue: &b, alpha: &a) else { return "1D1B1C" }
        return String(format: "%02X%02X%02X", Int((r * 255).rounded()),
                      Int((g * 255).rounded()), Int((b * 255).rounded()))
    }
}

enum PenLinePattern: String, Codable, CaseIterable {
    case solid, dashed, dotted
    var title: String {
        switch self {
        case .solid: return "Durchgezogen"
        case .dashed: return "Gestrichelt"
        case .dotted: return "Gepunktet"
        }
    }
}

struct PenSubtypeOptions: Codable, Equatable {
    var stabilization: Int = 0 // 0...100; 0 retains the existing pen behavior.
    var sharpness: Int = 50 // Fountain nib: 0,25,50,75,100.
    var pressure: Int = 2  // 0...4: Minimal through Maximal.
    var rounding: Int = 0  // 0...3: circular to very narrow ellipse.
    var speedPressure = false
    /// V104 (#1): Brush velocity effect strength 0...100% in steps of 10 (default 50).
    var speedEffect: Int = 50
    var fountainRotation = true
    var drawAndHold = true
    var alignShapes = true
    var fill = false
    var fillOpacity = 0

    // Older beta JSON lacks some of these keys; decoding one missing subtype
    // must not discard the entire saved palette dictionary on app restart.
    private enum CodingKeys: String, CodingKey {
        case stabilization, sharpness, pressure, rounding, speedPressure, speedEffect, fountainRotation,
             drawAndHold, alignShapes, fill, fillOpacity
    }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        stabilization = (try? c.decode(Int.self, forKey: .stabilization)) ?? 0
        sharpness = (try? c.decode(Int.self, forKey: .sharpness)) ?? 50
        pressure = (try? c.decode(Int.self, forKey: .pressure)) ?? 2
        rounding = (try? c.decode(Int.self, forKey: .rounding)) ?? 0
        speedPressure = (try? c.decode(Bool.self, forKey: .speedPressure)) ?? false
        speedEffect = (try? c.decode(Int.self, forKey: .speedEffect)) ?? 50
        fountainRotation = (try? c.decode(Bool.self, forKey: .fountainRotation)) ?? true
        drawAndHold = (try? c.decode(Bool.self, forKey: .drawAndHold)) ?? true
        alignShapes = (try? c.decode(Bool.self, forKey: .alignShapes)) ?? true
        fill = (try? c.decode(Bool.self, forKey: .fill)) ?? false
        fillOpacity = (try? c.decode(Int.self, forKey: .fillOpacity)) ?? 0
    }
}

struct PenFamilyOptions: Codable, Equatable {
    var activeKind = "ballpoint" // main: fountain, ballpoint, brush; marker: round, rounded.
    var subtypes: [String: PenSubtypeOptions] = [:]
    var drawAndHold = true
    var alignShapes = true
    var straightLine = false
    var fill = false
    var fillOpacity = 0 // 0...10; enabling starts at 1.
    var reactToRotation = true
    var straightTape = false
    var pencilPressure = true
    var pencilTilt = true
    var sizes: [Double] = [0.30, 0.90, 1.50]
    var patterns: [PenLinePattern] = [.solid, .solid, .solid]
    var activeSize = 0
    var colors: [String] = ["1D1B1C", "F33F3F", "305BB0"]
    var activeColor = 0
    var presets: [String] = PenPalette.standard
    var paletteIsOriginal = true

    // Family-specific fallbacks matter when an older marker/tape profile is
    // missing sizes or colors: main-pen defaults would silently change it.
    static let familyCodingKey = CodingUserInfoKey(rawValue: "penFamily")!
    private enum CodingKeys: String, CodingKey {
        case activeKind, subtypes, drawAndHold, alignShapes, straightLine, fill, fillOpacity,
             reactToRotation, straightTape, pencilPressure, pencilTilt, sizes, patterns, activeSize, colors, activeColor,
             presets, paletteIsOriginal
    }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let family = (decoder.userInfo[Self.familyCodingKey] as? PenFamily) ?? .main
        let base = Self.defaults(family)
        activeKind = (try? c.decode(String.self, forKey: .activeKind)) ?? base.activeKind
        subtypes = (try? c.decode([String: PenSubtypeOptions].self, forKey: .subtypes)) ?? base.subtypes
        drawAndHold = (try? c.decode(Bool.self, forKey: .drawAndHold)) ?? base.drawAndHold
        alignShapes = (try? c.decode(Bool.self, forKey: .alignShapes)) ?? base.alignShapes
        straightLine = (try? c.decode(Bool.self, forKey: .straightLine)) ?? base.straightLine
        fill = (try? c.decode(Bool.self, forKey: .fill)) ?? base.fill
        fillOpacity = (try? c.decode(Int.self, forKey: .fillOpacity)) ?? base.fillOpacity
        reactToRotation = (try? c.decode(Bool.self, forKey: .reactToRotation)) ?? base.reactToRotation
        straightTape = (try? c.decode(Bool.self, forKey: .straightTape)) ?? base.straightTape
        pencilPressure = (try? c.decode(Bool.self, forKey: .pencilPressure)) ?? true
        pencilTilt = (try? c.decode(Bool.self, forKey: .pencilTilt)) ?? true
        sizes = (try? c.decode([Double].self, forKey: .sizes)) ?? base.sizes
        patterns = (try? c.decode([PenLinePattern].self, forKey: .patterns)) ?? base.patterns
        activeSize = (try? c.decode(Int.self, forKey: .activeSize)) ?? base.activeSize
        colors = (try? c.decode([String].self, forKey: .colors)) ?? base.colors
        activeColor = (try? c.decode(Int.self, forKey: .activeColor)) ?? base.activeColor
        presets = (try? c.decode([String].self, forKey: .presets)) ?? base.presets
        paletteIsOriginal = (try? c.decode(Bool.self, forKey: .paletteIsOriginal)) ?? base.paletteIsOriginal
        if sizes.count != 3 { sizes = base.sizes }
        if colors.count < 3 { colors = base.colors }
        if family == .pencil {
            drawAndHold = false
            alignShapes = false
            fill = false
            fillOpacity = 0
        } else if family == .marker {
            alignShapes = false
            fill = false
            fillOpacity = 0
        }
        normalize()
    }

    static func defaults(_ family: PenFamily) -> Self {
        var result = Self()
        result.sizes = family.initialSizes
        result.presets = family.usesPastels ? PenPalette.pastel : PenPalette.standard
        switch family {
        case .main, .shape: break
        case .marker:
            result.activeKind = "round"
            result.colors = ["F2E094", "BAE7AC", "C1DAF8"]
            result.straightLine = false
            result.alignShapes = false
            result.fill = false
            result.fillOpacity = 0
        case .pencil:
            result.activeKind = "pencil"
            result.colors = ["1D1B1C", "444444", "666666"]
            result.drawAndHold = false
            result.alignShapes = false
            result.fill = false
            result.fillOpacity = 0
        case .tape:
            result.activeKind = "tape"
            result.colors = ["EEAEAF", "F2CBA4", "BAE7AC"]
            result.drawAndHold = false
        }
        return result
    }
    var subtype: PenSubtypeOptions { subtypes[activeKind == "rounded" ? "round" : activeKind] ?? PenSubtypeOptions() }
    mutating func updateSubtype(_ update: (inout PenSubtypeOptions) -> Void) {
        let key = activeKind == "rounded" ? "round" : activeKind
        var value = subtype
        update(&value)
        subtypes[key] = value
    }
    mutating func setHold(_ enabled: Bool) {
        drawAndHold = enabled
        if !enabled { fill = false; fillOpacity = 0 }
    }
    mutating func setFill(_ enabled: Bool) {
        fill = enabled && drawAndHold
        if fill { if fillOpacity == 0 { fillOpacity = 1 } }
        else { fillOpacity = 0 }
    }
    mutating func setFillOpacity(_ step: Int) {
        fillOpacity = max(0, min(10, step))
        if fillOpacity == 0 { fill = false }
    }
    mutating func normalize() {
        colors = Array(colors.prefix(13))
        if colors.count < 3 { colors = Self().colors }
        presets = Array(presets.prefix(24))
        activeColor = max(0, min(colors.count - 1, activeColor))
        activeSize = max(0, min(2, activeSize))
        sizes = sizes.count == 3 ? sizes : [0.30, 0.90, 1.50]
        patterns = patterns.count == 3 ? patterns : [.solid, .solid, .solid]
    }
}

final class PenSettingsStore {
    // Keep the V15 key: upgrading the app must not wipe existing profiles.
    private let key = "goodnotes.penSettingsV15"
    private(set) var values: [String: PenFamilyOptions]
    init() {
        let saved = UserDefaults.standard.data(forKey: key)
        if let saved, let parsed = try? JSONSerialization.jsonObject(with: saved) as? [String: Any] {
            // Decode families independently: one damaged or older family does
            // not wipe all the others. Keep the original V15 defaults key.
            var restored: [String: PenFamilyOptions] = [:]
            for family in PenFamily.allCases {
                guard let raw = parsed[family.rawValue],
                      let bytes = try? JSONSerialization.data(withJSONObject: raw) else { continue }
                let decoder = JSONDecoder()
                decoder.userInfo[PenFamilyOptions.familyCodingKey] = family
                if let option = try? decoder.decode(PenFamilyOptions.self, from: bytes) {
                    restored[family.rawValue] = option
                }
            }
            values = restored
        } else { values = [:] }
        for family in PenFamily.allCases where values[family.rawValue] == nil {
            values[family.rawValue] = PenFamilyOptions.defaults(family)
        }
        // Migrate a saved rounded-only marker profile without losing its settings.
        if var marker = values[PenFamily.marker.rawValue],
           marker.subtypes["round"] == nil, let previous = marker.subtypes["rounded"] {
            marker.subtypes["round"] = previous
            values[PenFamily.marker.rawValue] = marker
        }
        // Shape keeps its own toggles; only its visible color/size collection is shared.
    }
    func options(_ family: PenFamily) -> PenFamilyOptions {
        var result = values[family.rawValue] ?? .defaults(family)
        if family == .main {
            let subtype = result.subtype
            result.drawAndHold = subtype.drawAndHold
            result.alignShapes = subtype.alignShapes
            result.fill = subtype.fill
            result.fillOpacity = subtype.fillOpacity
        }
        if family == .shape, let shared = values[PenFamily.main.rawValue] {
            result.colors = shared.colors
            result.presets = shared.presets
            result.activeColor = shared.activeColor
            result.sizes = shared.sizes
            result.patterns = shared.patterns
            result.activeSize = shared.activeSize
        }
        return result
    }
    func edit(_ family: PenFamily, _ change: (inout PenFamilyOptions) -> Void) {
        var value = options(family)
        let oldKind = value.activeKind
        change(&value)
        value.normalize()
        if family == .main {
            if oldKind != value.activeKind {
                let subtype = value.subtype
                value.drawAndHold = subtype.drawAndHold
                value.alignShapes = subtype.alignShapes
                value.fill = subtype.fill
                value.fillOpacity = subtype.fillOpacity
            } else {
                let hold = value.drawAndHold, align = value.alignShapes
                let fill = value.fill, opacity = value.fillOpacity
                value.updateSubtype {
                    $0.drawAndHold = hold; $0.alignShapes = align
                    $0.fill = fill; $0.fillOpacity = opacity
                }
            }
        }
        if family == .shape {
            var main = options(.main)
            main.colors = value.colors; main.presets = value.presets
            main.activeColor = value.activeColor; main.sizes = value.sizes
            main.patterns = value.patterns; main.activeSize = value.activeSize
            values[PenFamily.main.rawValue] = main
        }
        values[family.rawValue] = value
        if let data = try? JSONEncoder().encode(values) { UserDefaults.standard.set(data, forKey: self.key) }
    }
    func resetAll() {
        UserDefaults.standard.removeObject(forKey: key)
        var fresh: [String: PenFamilyOptions] = [:]
        for family in PenFamily.allCases {
            fresh[family.rawValue] = PenFamilyOptions.defaults(family)
        }
        values = fresh
    }
    func reset(_ family: PenFamily) {
        // Settings reset must not silently erase the user's swatches, presets,
        // custom thicknesses or line patterns (those have separate reset UI).
        edit(family) { current in
            let defaults = PenFamilyOptions.defaults(family)
            current.activeKind = defaults.activeKind
            current.subtypes = defaults.subtypes
            current.drawAndHold = defaults.drawAndHold
            current.alignShapes = defaults.alignShapes
            current.straightLine = defaults.straightLine
            current.fill = defaults.fill
            current.fillOpacity = defaults.fillOpacity
            current.reactToRotation = defaults.reactToRotation
            current.straightTape = defaults.straightTape
            current.pencilPressure = defaults.pencilPressure
            current.pencilTilt = defaults.pencilTilt
        }
    }
}

struct InkAppearance: Codable, Equatable {
    var color = "1D1B1C"
    var widthMM = 0.30
    var pattern: PenLinePattern = .solid
    var kind = "ballpoint"
    var fillOpacity = 0.0
    /// Optional independent interior colour.  `nil` preserves the traditional
    /// behaviour of filling with `color` (including all existing notebooks).
    var fillColor: String? = nil
    var sharpness = 50
    var pressure = 2
    var rounding = 0
    var speedPressure = false
    /// V104 (#1): Brush speed-to-width effect strength (0...100%, steps of 10, default 50).
    var speedEffect = 50
    var fountainRotation = true
    var markerOpacity = 1.0
    var straightTape = false
    var straightMarker = false
    var pencilPressure = true
    var pencilTilt = true
    var reactToRotation = true
    /// V99 (#11): Hides the outline stroke of a closed geometric shape ("Kein Strich").
    var hideOutline = false

    var fillUIColor: UIColor { PenPalette.color(fillColor ?? color) }

    /// Keeps the existing colour pipeline when no independent fill was stored,
    /// including highlighter-specific alpha and blend behaviour.
    func interiorColor(_ outlineColor: UIColor) -> UIColor {
        fillColor.map { PenPalette.color($0) } ?? outlineColor
    }

    enum CodingKeys: String, CodingKey {
        case color, widthMM, pattern, kind, fillOpacity, fillColor, sharpness, pressure, rounding
        case speedPressure, speedEffect, fountainRotation, markerOpacity, straightTape, straightMarker
        case pencilPressure, pencilTilt, reactToRotation, hideOutline
    }

    init(color: String = "1D1B1C",
         widthMM: Double = 0.30,
         pattern: PenLinePattern = .solid,
         kind: String = "ballpoint",
         fillOpacity: Double = 0.0,
         sharpness: Int = 50,
         pressure: Int = 2,
         rounding: Int = 0,
         speedPressure: Bool = false,
         speedEffect: Int = 50,
         fountainRotation: Bool = true,
         markerOpacity: Double = 1.0,
         straightTape: Bool = false,
         straightMarker: Bool = false,
         pencilPressure: Bool = true,
         pencilTilt: Bool = true,
         reactToRotation: Bool = true,
         hideOutline: Bool = false,
         fillColor: String? = nil) {
        self.color = color
        self.widthMM = widthMM
        self.pattern = pattern
        self.kind = kind
        self.fillOpacity = fillOpacity
        self.fillColor = fillColor
        self.sharpness = sharpness
        self.pressure = pressure
        self.rounding = rounding
        self.speedPressure = speedPressure
        self.speedEffect = speedEffect
        self.fountainRotation = fountainRotation
        self.markerOpacity = markerOpacity
        self.straightTape = straightTape
        self.straightMarker = straightMarker
        self.pencilPressure = pencilPressure
        self.pencilTilt = pencilTilt
        self.reactToRotation = reactToRotation
        self.hideOutline = hideOutline
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        color = try c.decodeIfPresent(String.self, forKey: .color) ?? "1D1B1C"
        widthMM = try c.decodeIfPresent(Double.self, forKey: .widthMM) ?? 0.30
        pattern = try c.decodeIfPresent(PenLinePattern.self, forKey: .pattern) ?? .solid
        kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? "ballpoint"
        fillOpacity = try c.decodeIfPresent(Double.self, forKey: .fillOpacity) ?? 0.0
        fillColor = try c.decodeIfPresent(String.self, forKey: .fillColor)
        sharpness = try c.decodeIfPresent(Int.self, forKey: .sharpness) ?? 50
        pressure = try c.decodeIfPresent(Int.self, forKey: .pressure) ?? 2
        rounding = try c.decodeIfPresent(Int.self, forKey: .rounding) ?? 0
        speedPressure = try c.decodeIfPresent(Bool.self, forKey: .speedPressure) ?? false
        speedEffect = try c.decodeIfPresent(Int.self, forKey: .speedEffect) ?? 50
        fountainRotation = try c.decodeIfPresent(Bool.self, forKey: .fountainRotation) ?? true
        markerOpacity = try c.decodeIfPresent(Double.self, forKey: .markerOpacity) ?? 1.0
        straightTape = try c.decodeIfPresent(Bool.self, forKey: .straightTape) ?? false
        straightMarker = try c.decodeIfPresent(Bool.self, forKey: .straightMarker) ?? false
        pencilPressure = try c.decodeIfPresent(Bool.self, forKey: .pencilPressure) ?? true
        pencilTilt = try c.decodeIfPresent(Bool.self, forKey: .pencilTilt) ?? true
        reactToRotation = try c.decodeIfPresent(Bool.self, forKey: .reactToRotation) ?? true
        hideOutline = try c.decodeIfPresent(Bool.self, forKey: .hideOutline) ?? false
    }
}
