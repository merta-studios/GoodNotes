import UIKit
import UniformTypeIdentifiers

// MARK: - V105 (#22) & V106 (#13, #17, #18): Multi-Format Page Sizes, Templates, Categories & UI

enum PagePaperSize: String, Codable, CaseIterable, Hashable {
    case a3
    case a4
    case a5
    case a6
    case a7
    case letter
    case square
    case widescreen
    case custom

    static var standardPresets: [PagePaperSize] {
        [.a3, .a4, .a5, .a6, .a7, .letter, .square, .widescreen]
    }

    var title: String {
        switch self {
        case .a3: return "A3"
        case .a4: return "A4"
        case .a5: return "A5"
        case .a6: return "A6"
        case .a7: return "A7"
        case .letter: return "US Letter"
        case .square: return "Quadrat"
        case .widescreen: return "16:9"
        case .custom: return "Benutzerdefiniert"
        }
    }

    /// Physical portrait dimensions in millimeters.
    var portraitMillimeters: (width: Double, height: Double) {
        switch self {
        case .a3: return (297, 420)
        case .a4: return (210, 297)
        case .a5: return (148, 210)
        case .a6: return (105, 148)
        case .a7: return (74, 105)
        case .letter: return (216, 279)
        case .square: return (160, 160)
        case .widescreen: return (135, 240)
        case .custom: return (148, 210)
        }
    }

    var defaultOrientation: PageOrientation {
        self == .widescreen ? .landscape : .portrait
    }

    func dimensions(for orientation: PageOrientation) -> (width: Double, height: Double) {
        let base = portraitMillimeters
        switch orientation {
        case .portrait:
            return (min(base.width, base.height), max(base.width, base.height))
        case .landscape:
            return (max(base.width, base.height), min(base.width, base.height))
        }
    }
}

enum PageOrientation: String, Codable, CaseIterable, Hashable {
    case portrait
    case landscape

    var title: String {
        switch self {
        case .portrait: return "Hochformat"
        case .landscape: return "Querformat"
        }
    }
}

enum PagePaperColor: String, Codable, CaseIterable, Hashable {
    case white
    case cream
    case dark
    case custom

    static var presetSwatches: [PagePaperColor] {
        [.white, .cream, .dark]
    }

    var title: String {
        switch self {
        case .white: return "Weiß"
        case .cream: return "Creme"
        case .dark: return "Dunkel"
        case .custom: return "Eigene Farbe"
        }
    }

    var backgroundColor: UIColor {
        switch self {
        case .white: return .white
        case .cream: return UIColor(red: 0.992, green: 0.976, blue: 0.935, alpha: 1)
        case .dark: return UIColor(red: 0.130, green: 0.140, blue: 0.150, alpha: 1)
        case .custom: return .white
        }
    }

    var lineColor: UIColor {
        switch self {
        case .white: return UIColor(red: 0.62, green: 0.66, blue: 0.72, alpha: 0.44)
        case .cream: return UIColor(red: 0.65, green: 0.60, blue: 0.50, alpha: 0.44)
        case .dark: return UIColor(red: 0.58, green: 0.63, blue: 0.69, alpha: 0.30)
        case .custom: return UIColor(red: 0.62, green: 0.66, blue: 0.72, alpha: 0.44)
        }
    }

    var accentLineColor: UIColor {
        switch self {
        case .white: return UIColor(red: 0.80, green: 0.38, blue: 0.38, alpha: 0.40)
        case .cream: return UIColor(red: 0.76, green: 0.40, blue: 0.34, alpha: 0.38)
        case .dark: return UIColor(red: 0.72, green: 0.45, blue: 0.45, alpha: 0.40)
        case .custom: return UIColor(red: 0.80, green: 0.38, blue: 0.38, alpha: 0.40)
        }
    }
}

enum PageTemplatePattern: String, Codable, CaseIterable, Hashable {
    // Grundlagen (6)
    case blank
    case dotted
    case squared
    case squaredLarge
    case lined
    case linedWide
    // Lernen & Schreiben (5)
    case cornell
    case twoColumn
    case threeColumn
    case todo
    case meetingNotes
    // Fach & Kreativ (5)
    case millimeter
    case isometric
    case hexagonal
    case music
    case storyboard
    // Custom / Imported
    case importedImage
    // V233 (#6) / V234 (#7c): Handschrift-Übungsseite (Querformat-Tutorial mit
    // Buchstaben-Raster) — NUR für den nicht gespeicherten Sondertabs aus
    // „Handschrift hinzufügen“, daher bewusst NICHT in `selectableTemplates`
    // (keine wählbare Vorlage für echte Dokumente).
    case handwritingPractice

    static var selectableTemplates: [PageTemplatePattern] {
        [
            .blank, .dotted, .squared, .squaredLarge, .lined, .linedWide,
            .cornell, .twoColumn, .threeColumn, .todo, .meetingNotes,
            .millimeter, .isometric, .hexagonal, .music, .storyboard
        ]
    }

    /// V109 (#7): Templates supporting the `"Ohne Rand"` borderless switch.
    var supportsBorderlessOption: Bool {
        switch self {
        case .squared, .squaredLarge, .lined, .linedWide, .millimeter:
            return true
        default:
            return false
        }
    }

    /// V109 (#7): All built-in ruled/grid/patterned templates except `"Leer"` & imported images
    /// support the `"Dicke der Linien"` slider (`0.1` – `2.0`).
    var supportsLineThicknessOption: Bool {
        self != .blank && self != .importedImage
    }

    /// V116 (#7): Templates whose line/grid spacing is generated automatically and can
    /// therefore expose the `"Automatische Zeilenhöhe"` switch in Zoom-View settings.
    /// Custom/imported, blank, isometric, hexagonal, music and blank-sheet patterns stay
    /// unsupported (switch dimmed & off, spacing must be set manually).
    var supportsAutomaticLineHeight: Bool {
        switch self {
        case .dotted, .squared, .squaredLarge, .lined, .linedWide, .cornell,
             .twoColumn, .threeColumn, .todo, .meetingNotes, .millimeter, .storyboard:
            return true
        case .blank, .importedImage, .isometric, .hexagonal, .music, .handwritingPractice:
            return false
        }
    }

    /// V116 (#7): Automatic vertical line spacing (in millimeters) for templates whose grid
    /// is generated automatically. `nil` means the template has no automatic line height, so
    /// the Zoom View switch stays dimmed/off and the user sets the spacing manually.
    var automaticLineStepMillimeters: CGFloat? {
        switch self {
        case .dotted: return 5.0
        case .squared: return 5.0
        case .squaredLarge: return 7.0
        case .lined: return 7.0
        case .linedWide: return 9.0
        case .cornell: return 7.0
        case .twoColumn: return 7.0
        // V188 (#7): Exact match to `PageTemplateRenderer.draw` (`7.5 * ptsPerMMY` for
        // threeColumn & meetingNotes, `5.0 mm` major grid for millimeter, `4.5 * sqrt(3)`
        // for hexagonal, `2.1 * 9.5 = 19.95 mm` for music).
        case .threeColumn: return 7.5
        case .todo: return 9.0
        case .meetingNotes: return 7.5
        case .millimeter: return 5.0
        case .storyboard: return 9.0
        case .isometric: return 7.0
        case .hexagonal: return 4.5 * sqrt(3.0)
        case .music: return 2.1 * 9.5
        case .blank, .importedImage, .handwritingPractice: return nil
        }
    }

    var title: String {
        switch self {
        case .blank: return "Leer"
        case .dotted: return "Gepunktet"
        case .squared: return "Kariert"
        case .squaredLarge: return "Kariert Groß"
        case .lined: return "Liniert"
        case .linedWide: return "Liniert Breit"
        case .cornell: return "Cornell"
        case .twoColumn: return "Vokabelblatt"
        case .threeColumn: return "Dreispaltig"
        case .todo: return "To-Do"
        case .meetingNotes: return "Besprechung"
        case .millimeter: return "Millimeterpapier"
        case .isometric: return "Isometrisch"
        case .hexagonal: return "Hexagonalpapier"
        case .music: return "Notenblatt"
        case .storyboard: return "Storyboard"
        case .importedImage: return "Importiert"
        case .handwritingPractice: return "Handschrift"
        }
    }
}

// MARK: - Color Hex Helpers for Custom Paper Colors (V106 #18)

enum PaperHexColor {
    static func hexString(from color: UIColor) -> String {
        var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
        color.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
            .getRed(&r, green: &g, blue: &b, alpha: &a)
        let ri = max(0, min(255, Int(round(r * 255))))
        let gi = max(0, min(255, Int(round(g * 255))))
        let bi = max(0, min(255, Int(round(b * 255))))
        return String(format: "#%02X%02X%02X", ri, gi, bi)
    }

    static func color(fromHex hex: String?) -> UIColor? {
        guard var s = hex?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let val = UInt32(s, radix: 16) else { return nil }
        let r = CGFloat((val >> 16) & 0xFF) / 255.0
        let g = CGFloat((val >> 8) & 0xFF) / 255.0
        let b = CGFloat(val & 0xFF) / 255.0
        return UIColor(red: r, green: g, blue: b, alpha: 1.0)
    }

    static func isDark(_ color: UIColor) -> Bool {
        var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
        return lum < 0.42
    }
}

struct PageTemplateDescriptor: Codable, Equatable, Hashable {
    var paperSize: PagePaperSize
    var widthMillimeters: Double
    var heightMillimeters: Double
    var orientation: PageOrientation
    var pattern: PageTemplatePattern
    var paperColor: PagePaperColor
    var importedImageID: UUID?
    /// V106 (#18): Optional custom paper color hex (e.g. `"#F2F6FA"`) when `paperColor == .custom`.
    var customColorHex: String?
    /// V106 (#18): Optional custom display title for user-imported templates.
    var customTitle: String?
    /// V109 (#7) / V116 (#8): Inverted sense — `"Mit Rand"` toggle. `borderless == true`
    /// is the DEFAULT for every compatible template, so sheets start without a margin
    /// until the user explicitly switches "Mit Rand" on.
    var borderless: Bool = true
    /// V109 (#7): `"Dicke der Linien"` multiplier (`0.1` – `2.0`, default `1.0`).
    var lineWidthMultiplier: Double = 1.0

    enum CodingKeys: String, CodingKey {
        case paperSize, widthMillimeters, heightMillimeters, orientation, pattern, paperColor
        case importedImageID, customColorHex, customTitle, borderless, lineWidthMultiplier
    }

    init(paperSize: PagePaperSize,
         widthMillimeters: Double,
         heightMillimeters: Double,
         orientation: PageOrientation,
         pattern: PageTemplatePattern,
         paperColor: PagePaperColor,
         importedImageID: UUID? = nil,
         customColorHex: String? = nil,
         customTitle: String? = nil,
         borderless: Bool = true,
         lineWidthMultiplier: Double = 1.0) {
        self.paperSize = paperSize
        self.widthMillimeters = widthMillimeters
        self.heightMillimeters = heightMillimeters
        self.orientation = orientation
        self.pattern = pattern
        self.paperColor = paperColor
        self.importedImageID = importedImageID
        self.customColorHex = customColorHex
        self.customTitle = customTitle
        self.borderless = borderless
        self.lineWidthMultiplier = max(0.1, min(2.0, lineWidthMultiplier))
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        paperSize = try c.decode(PagePaperSize.self, forKey: .paperSize)
        widthMillimeters = try c.decode(Double.self, forKey: .widthMillimeters)
        heightMillimeters = try c.decode(Double.self, forKey: .heightMillimeters)
        orientation = try c.decode(PageOrientation.self, forKey: .orientation)
        pattern = try c.decode(PageTemplatePattern.self, forKey: .pattern)
        paperColor = try c.decode(PagePaperColor.self, forKey: .paperColor)
        importedImageID = try c.decodeIfPresent(UUID.self, forKey: .importedImageID)
        customColorHex = try c.decodeIfPresent(String.self, forKey: .customColorHex)
        customTitle = try c.decodeIfPresent(String.self, forKey: .customTitle)
        borderless = try c.decodeIfPresent(Bool.self, forKey: .borderless) ?? true
        let mult = try c.decodeIfPresent(Double.self, forKey: .lineWidthMultiplier) ?? 1.0
        lineWidthMultiplier = max(0.1, min(2.0, mult))
    }

    static let defaultBlankA5 = PageTemplateDescriptor(
        paperSize: .a5,
        widthMillimeters: 148,
        heightMillimeters: 210,
        orientation: .portrait,
        pattern: .blank,
        paperColor: .white,
        importedImageID: nil,
        customColorHex: nil,
        customTitle: nil,
        borderless: true,
        lineWidthMultiplier: 1.0)

    static func standard(size: PagePaperSize,
                         orientation: PageOrientation? = nil,
                         pattern: PageTemplatePattern,
                         paperColor: PagePaperColor = .white,
                         customWidthMM: Double? = nil,
                         customHeightMM: Double? = nil,
                         customColorHex: String? = nil,
                         borderless: Bool = true,
                         lineWidthMultiplier: Double = 1.0) -> PageTemplateDescriptor {
        let orient = orientation ?? size.defaultOrientation
        let dims: (width: Double, height: Double)
        if size == .custom, let cw = customWidthMM, let ch = customHeightMM, cw >= 20, ch >= 20 {
            dims = (cw, ch)
        } else {
            dims = size.dimensions(for: orient)
        }
        return PageTemplateDescriptor(
            paperSize: size,
            widthMillimeters: dims.width,
            heightMillimeters: dims.height,
            orientation: orient,
            pattern: pattern,
            paperColor: paperColor,
            importedImageID: nil,
            customColorHex: paperColor == .custom ? customColorHex : nil,
            customTitle: nil,
            borderless: pattern.supportsBorderlessOption ? borderless : false,
            lineWidthMultiplier: pattern.supportsLineThicknessOption ? max(0.1, min(2.0, lineWidthMultiplier)) : 1.0)
    }

    static func importedImage(from image: UIImage) -> PageTemplateDescriptor {
        importedImage(image: image, physicalMillimeters: nil)
    }

    static func importedPDFPage(mediaBoxPoints: CGSize, image: UIImage) -> PageTemplateDescriptor {
        let mm = CGSize(
            width: max(20, mediaBoxPoints.width * 25.4 / 72.0),
            height: max(20, mediaBoxPoints.height * 25.4 / 72.0))
        return importedImage(image: image, physicalMillimeters: mm)
    }

    static func importedImage(image: UIImage,
                              physicalMillimeters: CGSize? = nil,
                              existingID: UUID? = nil,
                              customTitle: String? = nil) -> PageTemplateDescriptor {
        let id = existingID ?? UUID()
        PageTemplateImageCache.shared.store(image, for: id)
        let mmW: Double
        let mmH: Double
        if let physicalMillimeters, physicalMillimeters.width > 1, physicalMillimeters.height > 1 {
            mmW = Double(physicalMillimeters.width)
            mmH = Double(physicalMillimeters.height)
        } else {
            let pxW = max(1, Double(image.size.width * image.scale))
            let pxH = max(1, Double(image.size.height * image.scale))
            var rawW = pxW * 25.4 / 144.0
            var rawH = pxH * 25.4 / 144.0
            let maxSide = max(rawW, rawH)
            if maxSide > 600 {
                let s = 600.0 / maxSide
                rawW *= s; rawH *= s
            } else if maxSide < 35 {
                let s = 35.0 / maxSide
                rawW *= s; rawH *= s
            }
            mmW = max(20, rawW)
            mmH = max(20, rawH)
        }
        let orient: PageOrientation = mmW > mmH ? .landscape : .portrait
        return PageTemplateDescriptor(
            paperSize: .custom,
            widthMillimeters: mmW,
            heightMillimeters: mmH,
            orientation: orient,
            pattern: .importedImage,
            paperColor: .white,
            importedImageID: id,
            customColorHex: nil,
            customTitle: customTitle)
    }

    var effectiveWidthMM: Double { max(20.0, widthMillimeters) }
    var effectiveHeightMM: Double { max(20.0, heightMillimeters) }

    var resolvedPaperUIColor: UIColor {
        if paperColor == .custom, let c = PaperHexColor.color(fromHex: customColorHex) {
            return c
        }
        return paperColor.backgroundColor
    }

    var resolvedLineUIColor: UIColor {
        if paperColor == .custom {
            let bg = resolvedPaperUIColor
            return PaperHexColor.isDark(bg)
                ? UIColor(white: 0.92, alpha: 0.28)
                : UIColor(white: 0.24, alpha: 0.30)
        }
        return paperColor.lineColor
    }

    var resolvedAccentLineUIColor: UIColor {
        if paperColor == .custom {
            let bg = resolvedPaperUIColor
            return PaperHexColor.isDark(bg)
                ? UIColor(red: 0.88, green: 0.56, blue: 0.56, alpha: 0.38)
                : UIColor(red: 0.78, green: 0.34, blue: 0.34, alpha: 0.36)
        }
        return paperColor.accentLineColor
    }

    var isImported: Bool {
        pattern == .importedImage || importedImageID != nil
    }

    var isPlainBlankWhite: Bool {
        pattern == .blank && paperColor == .white && importedImageID == nil
    }

    var aspectRatio: CGFloat {
        max(0.2, min(5.0, CGFloat(heightMillimeters / max(1, widthMillimeters))))
    }

    var physicalSizeMM: CGSize {
        CGSize(width: CGFloat(widthMillimeters), height: CGFloat(heightMillimeters))
    }

    /// V152 (P2 #2): Standard margin (mm) from the paper edge where the Zoom-View
    /// return lines (Rücksprunglinien) automatically sit on OUR OWN templates that
    /// were switched to "Mit Rand". Mirrors the exact geometry `PageTemplateRenderer`
    /// draws, so the lines land on the first real grid/ruling column. `nil` = the
    /// template has no margin (Ohne Rand / foreign / blank) and the lines stay at
    /// the page edge.
    var standardWritingMarginMM: CGFloat? {
        guard !isImported, pattern != .blank else { return nil }
        guard !borderless else { return nil } // "Ohne Rand" (default): no margin at all.
        let w = CGFloat(widthMillimeters)
        let h = CGFloat(heightMillimeters)
        switch pattern {
        case .squared, .squaredLarge:
            let step: CGFloat = pattern == .squaredLarge ? 7.0 : 5.0
            let targetMarginMM = step * 1.5
            let cols = max(1, Int(floor((w - 2 * targetMarginMM) / step)))
            return max(0, (w - CGFloat(cols) * step) * 0.5)
        case .millimeter:
            let targetMarginMM = min(10.0 * 1.5, min(w, h) * 0.14)
            let cols = max(1, Int(floor((w - 2 * targetMarginMM) / 10.0)))
            return max(0, (w - CGFloat(cols) * 10.0) * 0.5)
        case .lined, .linedWide:
            return min(10.0, w * 0.07)
        default:
            return nil
        }
    }

    var displayTitle: String {
        if let customTitle, !customTitle.isEmpty { return customTitle }
        return pattern.title
    }

    /// Standard paper size name (e.g. "A5", "A4") OR German cm formatting (e.g. "6,7cm x 6,7cm").
    var sizeSubtitle: String {
        if paperSize != .custom && !isImported {
            if orientation == .landscape && paperSize != .square && paperSize != .widescreen {
                return "\(paperSize.title) Quer"
            }
            return paperSize.title
        }
        return Self.formatCentimeters(widthMM: widthMillimeters, heightMM: heightMillimeters)
    }

    static func formatCentimeters(widthMM: Double, heightMM: Double) -> String {
        func fmt(_ cm: Double) -> String {
            let rounded = (cm * 10).rounded() / 10
            if abs(rounded - rounded.rounded()) < 0.05 {
                return String(format: "%.0f", rounded)
            }
            return String(format: "%.1f", rounded).replacingOccurrences(of: ".", with: ",")
        }
        return "\(fmt(widthMM / 10.0))cm × \(fmt(heightMM / 10.0))cm"
    }

    func matchesForRecommendation(_ other: PageTemplateDescriptor) -> Bool {
        if isImported || other.isImported {
            return importedImageID != nil && importedImageID == other.importedImageID
        }
        // V224 (#2): „es soll nicht dupliziert werden, sondern nach vorne rücken" —
        // der Vergleich normalisiert Mikro-Drift (nil vs. "", Hex-Fall, Rundungen),
        // sonst erschien dieselbe Vorlage DOPPELT („Aktuelle Vorlage" + Recent-Karte)
        // und `recordUsed` rückte nichts nach vorne.
        func norm(_ hex: String?) -> String { (hex ?? "").uppercased() }
        return paperSize == other.paperSize &&
               orientation == other.orientation &&
               pattern == other.pattern &&
               paperColor == other.paperColor &&
               norm(customColorHex) == norm(other.customColorHex) &&
               borderless == other.borderless &&
               abs(lineWidthMultiplier - other.lineWidthMultiplier) < 0.06 &&
               abs(widthMillimeters - other.widthMillimeters) < 2.0 &&
               abs(heightMillimeters - other.heightMillimeters) < 2.0
    }
}

// MARK: - Thread-Safe Cache & Disk Persistence for Imported Page Template Images

final class PageTemplateImageCache {
    static let shared = PageTemplateImageCache()
    private let lock = NSLock()
    // V199 (#1): PER-SIZE-CLASS variant cache — the same architecture that makes live strokes
    // instant: strokes render into per-page layer caches that STAY in memory; bitmaps kept
    // dying because ONE decoded variant per asset got evicted-and-replaced whenever sidebar
    // (~480 px) and page view (~2048 px) alternated. Now each (asset, class) keeps its own
    // decoded image; classes NEVER replace each other.
    //   .thumb  ≤ 768 px  (sidebar tiles, library thumbnails)
    //   .screen ≤ 2600 px (page views, zoom pages, rotation export) — fixed 2048 px decode
    //   .full   original  (export, print, PNG persistence)
    enum VariantClass: Int {
        case thumb = 0
        case screen = 1
        case full = 2

        static func classify(maxPixel: CGFloat) -> VariantClass {
            // V201 (#1): requests above 2048 px become caller-sized `.full` decodes — the old
            // 2600 boundary forced every display request into the fixed 2048-px `.screen`
            // decode ("seit V200 wieder schlechtere Qualität" even at full-screen/zoom).
            if maxPixel <= 768 { return .thumb }
            if maxPixel <= 2048 { return .screen }
            return .full
        }

        /// Fixed decode size per class so ONE decode serves every request in the class.
        var decodePixel: CGFloat {
            switch self {
            case .thumb: return 640
            case .screen: return 2048
            case .full: return 0 // caller-sized / original
            }
        }
    }

    private var variants: [UUID: [Int: UIImage]] = [:] // id -> [VariantClass.rawValue: image]
    // LRU over (id, class) keys, least-recently-used FIRST. Keys: "\(uuid)-\(class)".
    private var lruOrder: [String] = []
    private var lruBytes: [String: Int] = [:]
    private var inFlight: [String: [(UIImage?) -> Void]] = [:]
    private let decodeQueue = DispatchQueue(label: "de.mertastudios.goodnotes.templateDecode",
                                            qos: .userInitiated, attributes: .concurrent)
    /// Pinned asset (active page): never evicted.
    private var pinnedID: UUID?

    /// V190 (#13): Optional lazy disk loader provided by `DocumentLibraryStore` so imported
    /// PDF / photo page backgrounds survive restarts without preloading at app startup.
    var externalDiskLoader: ((UUID) -> UIImage?)?
    /// V198 (#1): Optional raw file URL resolver (Assets dir) so decodes can be right-sized via
    /// ImageIO instead of full-res `UIImage(data:)` on the caller's thread.
    var externalDiskURLResolver: ((UUID) -> URL?)?

    private var customDirURL: URL? {
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = docs.appendingPathComponent("CustomPageTemplates", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    func store(_ image: UIImage, for id: UUID, persistToDisk: Bool = false) {
        // V200/V201 (#1): giant FULL originals must NEVER stay in RAM — a 6144-px imported
        // PDF page decodes to ~108 MB and a whole-document import piled them up until the
        // app was killed. V201 raises the ceiling 2048 -> 3072 px (zoomed pages keep their
        // crisp decode, "Qualität seit V200 schlechter"); bigger images are persisted to
        // disk and re-decoded on demand, and the 320 MB LRU budget bounds total RAM.
        let maxSide = max(image.size.width, image.size.height) * image.scale
        if maxSide <= 3072 {
            lock.lock()
            variants[id, default: [:]][VariantClass.full.rawValue] = image
            touchLocked(id, .full)
            evictLRUIfNeededLocked()
            lock.unlock()
        }
        if persistToDisk, let dir = customDirURL, let data = image.pngData() {
            let url = dir.appendingPathComponent("\(id.uuidString).png")
            try? data.write(to: url, options: .atomic)
        }
    }

    // MARK: - LRU bookkeeping (lock held)

    private func keyLocked(_ id: UUID, _ cls: VariantClass) -> String {
        // "#" separator — UUID strings contain "-" themselves.
        "\(id.uuidString)#\(cls.rawValue)"
    }

    private func touchLocked(_ id: UUID, _ cls: VariantClass) {
        let k = keyLocked(id, cls)
        lruOrder.removeAll { $0 == k }
        lruOrder.append(k)
    }

    private func insertLocked(_ img: UIImage, for id: UUID, _ cls: VariantClass) {
        let k = keyLocked(id, cls)
        if let old = variants[id]?[cls.rawValue] {
            lruBytes[k] = (lruBytes[k] ?? 0) - Self.byteCost(old)
        }
        variants[id, default: [:]][cls.rawValue] = img
        lruBytes[k] = (lruBytes[k] ?? 0) + Self.byteCost(img)
        touchLocked(id, cls)
        evictLRUIfNeededLocked()
    }

    private static func byteCost(_ img: UIImage) -> Int {
        if let cg = img.cgImage {
            return cg.width * cg.height * 4
        }
        return Int(img.size.width * img.scale) * Int(img.size.height * img.scale) * 4
    }

    private func pixelSize(_ img: UIImage) -> CGFloat {
        max(img.size.width * img.scale, img.size.height * img.scale)
    }

    /// V199 (#1): byte-budget eviction (320 MB) over (id, class) entries. The active page's
    /// asset is pinned and never evicted; entries reload lazily from disk otherwise.
    private func evictLRUIfNeededLocked() {
        var total = 0
        for (_, b) in lruBytes { total += b }
        let budget = 320 * 1024 * 1024
        var idx = 0
        while total > budget, idx < lruOrder.count {
            let k = lruOrder[idx]
            guard lruBytes[k] != nil else { idx += 1; continue }
            let parts = k.split(separator: "#")
            let idStr = parts.first.map(String.init) ?? ""
            let clsRaw = parts.last.flatMap { Int($0) } ?? 0
            let isPinned = pinnedID?.uuidString == idStr
            if isPinned {
                idx += 1
                continue
            }
            if let id = UUID(uuidString: idStr), let img = variants[id]?.removeValue(forKey: clsRaw) {
                total -= Self.byteCost(img)
            }
            lruBytes.removeValue(forKey: k)
            idx += 1
        }
        if idx > 0 {
            lruOrder.removeFirst(idx)
        }
    }

    /// V199 (#1): pin the ACTIVE page's asset so it can never be evicted mid-view.
    func pinActive(_ id: UUID?) {
        lock.lock()
        pinnedID = id
        lock.unlock()
    }

    // MARK: - Disk loading

    /// Resolves the on-disk file for an imported template image (CustomPageTemplates pool first,
    /// then the DocumentLibraryStore Assets pool) — WITHOUT decoding it.
    private func fileURL(for id: UUID) -> URL? {
        if let dir = customDirURL {
            let url = dir.appendingPathComponent("\(id.uuidString).png")
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        if let resolver = externalDiskURLResolver, let url = resolver(id) { return url }
        return nil
    }

    /// Decodes the file right-sized via ImageIO (bounded CPU + RAM).
    private func decodeRightSized(id: UUID, maxPixel: CGFloat) -> UIImage? {
        if let url = fileURL(for: id),
           let src = CGImageSourceCreateWithURL(url as CFURL, nil),
           let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [
               kCGImageSourceCreateThumbnailFromImageAlways: true,
               kCGImageSourceCreateThumbnailWithTransform: true,
               kCGImageSourceThumbnailMaxPixelSize: maxPixel,
           ] as CFDictionary) {
            return UIImage(cgImage: cg)
        }
        lock.lock()
        let loader = externalDiskLoader
        lock.unlock()
        if let full = loader?(id) {
            if pixelSize(full) > maxPixel * 1.25 {
                return ImageAssetStore.normalizeAndDownsample(full, maxDimension: maxPixel)
            }
            return full
        }
        return nil
    }

    /// Right-sized decode for a variant class. `.screen`/`.thumb` decode at fixed class sizes;
    /// `.full` decodes at `requestPixel` (or the original via `image(for:)`).
    private func decodeVariant(id: UUID, cls: VariantClass, requestPixel: CGFloat) -> UIImage? {
        let cap = cls.decodePixel > 0 ? cls.decodePixel : requestPixel
        return decodeRightSized(id: id, maxPixel: cap)
    }

    // MARK: - Public lookup

    /// ORIGINAL-resolution lookup (exports, print, asset persistence, image rotation). Never
    /// returns a downsampled variant. Safe to call from any thread (sync disk fallback —
    /// callers on export paths accept that).
    func image(for id: UUID?) -> UIImage? {
        guard let id else { return nil }
        lock.lock()
        if let hit = variants[id]?[VariantClass.full.rawValue] {
            touchLocked(id, .full)
            lock.unlock()
            return hit
        }
        // A decoded screen/thumb variant must NEVER satisfy an export request.
        lock.unlock()
        if let dir = customDirURL {
            let url = dir.appendingPathComponent("\(id.uuidString).png")
            if let data = try? Data(contentsOf: url), let img = UIImage(data: data) {
                lock.lock()
                insertLocked(img, for: id, .full)
                lock.unlock()
                return img
            }
        }
        lock.lock()
        let loader = externalDiskLoader
        lock.unlock()
        if let loaded = loader?(id) {
            lock.lock()
            insertLocked(loaded, for: id, .full)
            lock.unlock()
            return loaded
        }
        return nil
    }

    /// SYNC right-sized lookup for RENDER TARGETS (`PageTemplateRenderer.draw`, thumbnails).
    /// The request class decides the variant; classes never replace each other (V199 #1).
    func imageForDrawing(for id: UUID?, maxPixel: CGFloat) -> UIImage? {
        guard let id else { return nil }
        let cls = VariantClass.classify(maxPixel: maxPixel)
        lock.lock()
        if let hit = variants[id]?[cls.rawValue] {
            touchLocked(id, cls)
            lock.unlock()
            return hit
        }
        // Larger cached classes may be downscaled in-memory (cheap, bounded) — no disk I/O.
        if cls == .thumb, let bigger = variants[id]?[VariantClass.screen.rawValue] ?? variants[id]?[VariantClass.full.rawValue] {
            lock.unlock()
            let scaled = ImageAssetStore.normalizeAndDownsample(bigger, maxDimension: cls.decodePixel)
            lock.lock()
            insertLocked(scaled, for: id, cls)
            lock.unlock()
            return scaled
        }
        if cls == .screen, let full = variants[id]?[VariantClass.full.rawValue] {
            lock.unlock()
            let scaled = ImageAssetStore.normalizeAndDownsample(full, maxDimension: cls.decodePixel)
            lock.lock()
            insertLocked(scaled, for: id, cls)
            lock.unlock()
            return scaled
        }
        lock.unlock()
        guard let decoded = decodeVariant(id: id, cls: cls, requestPixel: maxPixel) else { return nil }
        lock.lock()
        insertLocked(decoded, for: id, cls)
        lock.unlock()
        return decoded
    }

    /// V199 (#1): best ALREADY-CACHED variant (largest class first) for progressive fill —
    /// the background view shows this instantly (thumb beats white) and upgrades when the
    /// async screen decode lands.
    func bestCachedVariant(for id: UUID?) -> UIImage? {
        guard let id else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if let full = variants[id]?[VariantClass.full.rawValue] { return full }
        if let screen = variants[id]?[VariantClass.screen.rawValue] { return screen }
        return variants[id]?[VariantClass.thumb.rawValue]
    }

    /// V200 (#1): prefetch the small variants (.thumb + .screen) of an asset into the cache so
    /// scrolling/refreshing imported pages NEVER waits for a decode. Called right after an
    /// import persisted the original to disk. Runs on the cache's decode queue.
    func prefetchVariants(for id: UUID) {
        for cls in [VariantClass.thumb, VariantClass.screen] {
            let k = keyLocked(id, cls)
            lock.lock()
            if variants[id]?[cls.rawValue] != nil || inFlight[k] != nil {
                lock.unlock()
                continue
            }
            inFlight[k] = []
            lock.unlock()
            decodeQueue.async { [weak self] in
                guard let self else { return }
                let decoded = self.decodeVariant(id: id, cls: cls, requestPixel: cls.decodePixel)
                self.lock.lock()
                if let decoded {
                    self.insertLocked(decoded, for: id, cls)
                }
                let waiters = self.inFlight.removeValue(forKey: k) ?? []
                self.lock.unlock()
                DispatchQueue.main.async {
                    for waiter in waiters { waiter(decoded) }
                }
            }
        }
    }

    /// ASYNC right-sized decode with SINGLE-FLIGHT per (id, class): concurrent requests for
    /// the same variant share ONE decode (the previous code re-decoded on every layout pass).
    /// `completion` is always called on the main queue (nil = image really unavailable).
    func bestImage(for id: UUID?, maxPixel: CGFloat,
                   completion: @escaping (UIImage?) -> Void) {
        guard let id else {
            DispatchQueue.main.async { completion(nil) }
            return
        }
        let cls = VariantClass.classify(maxPixel: maxPixel)
        lock.lock()
        if let hit = variants[id]?[cls.rawValue] {
            touchLocked(id, cls)
            lock.unlock()
            DispatchQueue.main.async { completion(hit) }
            return
        }
        let k = keyLocked(id, cls)
        if inFlight[k] != nil {
            inFlight[k]?.append(completion)
            lock.unlock()
            return
        }
        inFlight[k] = [completion]
        lock.unlock()
        decodeQueue.async { [weak self] in
            guard let self else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            let decoded = self.decodeVariant(id: id, cls: cls, requestPixel: maxPixel)
            self.lock.lock()
            if let decoded {
                self.insertLocked(decoded, for: id, cls)
            }
            let waiters = self.inFlight.removeValue(forKey: k) ?? []
            self.lock.unlock()
            DispatchQueue.main.async {
                for waiter in waiters { waiter(decoded) }
            }
        }
    }

    /// V199 (#1): async prefetch (single-flight, decode-queue QoS `.utility`-like via shared
    /// queue). Repeated calls are free — a request for an already-cached or in-flight variant
    /// is a no-op. Used to warm sidebar thumbs and neighbor-page screen variants.
    func warmUp(id: UUID?, maxPixel: CGFloat) {
        guard let id else { return }
        let cls = VariantClass.classify(maxPixel: maxPixel)
        lock.lock()
        if variants[id]?[cls.rawValue] != nil || inFlight[keyLocked(id, cls)] != nil {
            lock.unlock()
            return
        }
        lock.unlock()
        bestImage(for: id, maxPixel: maxPixel) { _ in }
    }

    func removePersisted(for id: UUID) {
        lock.lock()
        if let dict = variants.removeValue(forKey: id) {
            for (raw, img) in dict {
                lruBytes.removeValue(forKey: "\(id.uuidString)#\(raw)")
                _ = img
            }
        }
        lruOrder.removeAll { $0.hasPrefix(id.uuidString) }
        lock.unlock()
        if let dir = customDirURL {
            let url = dir.appendingPathComponent("\(id.uuidString).png")
            try? FileManager.default.removeItem(at: url)
        }
    }
}

// MARK: - Insert Position, Template Library Categories & Persistence (V106 #18)

enum PageInsertPosition: Int, CaseIterable {
    case beforeCurrent = 0
    case afterCurrent = 1
    case lastPage = 2
    /// V204 (#7c): immer als ERSTE SEITE (Umschlag-System).
    case firstPage = 3

    var title: String {
        switch self {
        case .beforeCurrent: return "Vor dieser"
        case .afterCurrent: return "Nach dieser"
        case .lastPage: return "Letzte Seite"
        case .firstPage: return "Erste Seite"
        }
    }

    func insertionIndex(activePageIndex: Int, pageCount: Int) -> Int {
        switch self {
        case .firstPage:
            return 0
        case .beforeCurrent:
            return max(0, min(pageCount, activePageIndex))
        case .afterCurrent:
            return max(0, min(pageCount, activePageIndex + 1))
        case .lastPage:
            return max(0, pageCount)
        }
    }
}

enum AddPageImportSource {
    case photoLibrary
    case scanDocuments
    case takePhoto
    case importFile
    case pasteboard
}

struct TemplateLibraryItem: Codable, Equatable, Hashable {
    let id: String
    var title: String
    var pattern: PageTemplatePattern
    var customImageID: UUID?
    var customWidthMM: Double?
    var customHeightMM: Double?
    /// V109 (#7): Dominant background color hex extracted from an imported template image.
    var dominantColorHex: String?

    var isCustomImported: Bool {
        pattern == .importedImage && customImageID != nil
    }

    static func builtIn(_ pattern: PageTemplatePattern) -> TemplateLibraryItem {
        TemplateLibraryItem(
            id: "builtin-\(pattern.rawValue)",
            title: pattern.title,
            pattern: pattern,
            customImageID: nil,
            customWidthMM: nil,
            customHeightMM: nil,
            dominantColorHex: nil)
    }

    func descriptor(size: PagePaperSize,
                    orientation: PageOrientation,
                    paperColor: PagePaperColor,
                    customWidthMM: Double,
                    customHeightMM: Double,
                    customColorHex: String?,
                    borderless: Bool = false,
                    lineWidthMultiplier: Double = 1.0) -> PageTemplateDescriptor {
        if let imgID = customImageID, pattern == .importedImage {
            let w = self.customWidthMM ?? customWidthMM
            let h = self.customHeightMM ?? customHeightMM
            let orient: PageOrientation = w > h ? .landscape : .portrait
            return PageTemplateDescriptor(
                paperSize: .custom,
                widthMillimeters: max(20, w),
                heightMillimeters: max(20, h),
                orientation: orient,
                pattern: .importedImage,
                paperColor: dominantColorHex != nil ? .custom : .white,
                importedImageID: imgID,
                customColorHex: dominantColorHex,
                customTitle: title,
                borderless: false,
                lineWidthMultiplier: 1.0)
        }
        return PageTemplateDescriptor.standard(
            size: size,
            orientation: orientation,
            pattern: pattern,
            paperColor: paperColor,
            customWidthMM: customWidthMM,
            customHeightMM: customHeightMM,
            customColorHex: customColorHex,
            borderless: borderless,
            lineWidthMultiplier: lineWidthMultiplier)
    }
}

struct TemplateCategory: Codable, Equatable, Hashable {
    let id: String
    var name: String
    var items: [TemplateLibraryItem]

    static func defaultCategories() -> [TemplateCategory] {
        [
            TemplateCategory(
                id: "cat-basics",
                name: "Grundlagen",
                items: [
                    .builtIn(.blank),
                    .builtIn(.dotted),
                    .builtIn(.squared),
                    .builtIn(.squaredLarge),
                    .builtIn(.lined),
                    .builtIn(.linedWide)
                ]),
            TemplateCategory(
                id: "cat-study",
                name: "Lernen & Schreiben",
                items: [
                    .builtIn(.cornell),
                    .builtIn(.twoColumn),
                    .builtIn(.threeColumn),
                    .builtIn(.todo),
                    .builtIn(.meetingNotes)
                ]),
            TemplateCategory(
                id: "cat-creative",
                name: "Fach & Kreativ",
                items: [
                    .builtIn(.millimeter),
                    .builtIn(.isometric),
                    .builtIn(.hexagonal),
                    .builtIn(.music),
                    .builtIn(.storyboard)
                ])
        ]
    }
}

final class PageTemplateStore {
    static let shared = PageTemplateStore()

    private let insertPositionKey = "GoodNotesV105.AddPageInsertPosition"
    private let recentTemplatesKey = "GoodNotesV105.RecentPageTemplates"
    private let categoriesKey = "GoodNotesV106.TemplateCategories"
    private let customColorHexKey = "GoodNotesV106.LastCustomPaperColorHex"
    private let maxPersistedRecents = 11
    private let maxDisplayedCards = 10

    var insertPosition: PageInsertPosition {
        get {
            let raw = UserDefaults.standard.object(forKey: insertPositionKey) as? Int
            let value = raw.flatMap(PageInsertPosition.init(rawValue:)) ?? .afterCurrent
            // V211 (#4): „Erste Seite" gibt es nicht mehr — alter Persistenzwert → „Nach aktueller".
            return value == .firstPage ? .afterCurrent : value
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: insertPositionKey)
        }
    }

    var lastCustomPaperColorHex: String {
        get { UserDefaults.standard.string(forKey: customColorHexKey) ?? "#EAF2F8" }
        set { UserDefaults.standard.set(newValue, forKey: customColorHexKey) }
    }

    private(set) var recentTemplates: [PageTemplateDescriptor] = []
    private(set) var categories: [TemplateCategory] = []

    private init() {
        load()
    }

    private func load() {
        if let data = UserDefaults.standard.data(forKey: recentTemplatesKey),
           let decoded = try? JSONDecoder().decode([PageTemplateDescriptor].self, from: data) {
            recentTemplates = Array(decoded.filter { !$0.isImported }.prefix(maxPersistedRecents))
        } else {
            recentTemplates = []
        }

        if let data = UserDefaults.standard.data(forKey: categoriesKey),
           let decoded = try? JSONDecoder().decode([TemplateCategory].self, from: data),
           !decoded.isEmpty {
            categories = decoded
            // V109 (#6): Non-destructively refresh built-in display titles ("Vokabelblatt",
            // "Millimeterpapier") and ensure new built-in "Hexagonalpapier" appears in "Fach & Kreativ".
            var migrated = false
            for cIdx in categories.indices {
                for iIdx in categories[cIdx].items.indices {
                    let item = categories[cIdx].items[iIdx]
                    if !item.isCustomImported && item.title != item.pattern.title {
                        categories[cIdx].items[iIdx].title = item.pattern.title
                        migrated = true
                    }
                }
            }
            let hasHex = categories.contains { cat in
                cat.items.contains { $0.pattern == .hexagonal }
            }
            if !hasHex {
                if let creativeIdx = categories.firstIndex(where: { $0.id == "cat-creative" }) {
                    let insertPos = min(2, categories[creativeIdx].items.count)
                    categories[creativeIdx].items.insert(.builtIn(.hexagonal), at: insertPos)
                    migrated = true
                }
            }
            if migrated { saveCategories() }
        } else {
            categories = TemplateCategory.defaultCategories()
        }
    }

    private func saveRecents() {
        let filtered = Array(recentTemplates.filter { !$0.isImported }.prefix(maxPersistedRecents))
        if let data = try? JSONEncoder().encode(filtered) {
            UserDefaults.standard.set(data, forKey: recentTemplatesKey)
        }
    }

    private func saveCategories() {
        if let data = try? JSONEncoder().encode(categories) {
            UserDefaults.standard.set(data, forKey: categoriesKey)
        }
    }

    func recordUsed(_ template: PageTemplateDescriptor) {
        guard !template.isImported else { return }
        recentTemplates.removeAll { $0.matchesForRecommendation(template) }
        recentTemplates.insert(template, at: 0)
        if recentTemplates.count > maxPersistedRecents {
            recentTemplates = Array(recentTemplates.prefix(maxPersistedRecents))
        }
        saveRecents()
    }

    // MARK: Category & Custom Template Editing API (V106 #18)

    @discardableResult
    func addCategory(name: String) -> TemplateCategory {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cat = TemplateCategory(id: "cat-\(UUID().uuidString)",
                                   name: clean.isEmpty ? "Neue Kategorie" : clean,
                                   items: [])
        categories.append(cat)
        saveCategories()
        return cat
    }

    func renameCategory(id: String, to newName: String) {
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let idx = categories.firstIndex(where: { $0.id == id }) else { return }
        categories[idx].name = clean
        saveCategories()
    }

    func deleteCategory(id: String) {
        guard let idx = categories.firstIndex(where: { $0.id == id }) else { return }
        for item in categories[idx].items {
            if let imgID = item.customImageID {
                PageTemplateImageCache.shared.removePersisted(for: imgID)
            }
        }
        categories.remove(at: idx)
        if categories.isEmpty {
            categories = TemplateCategory.defaultCategories()
        }
        saveCategories()
    }

    func moveCategory(id: String, delta: Int) {
        guard let idx = categories.firstIndex(where: { $0.id == id }) else { return }
        let target = max(0, min(categories.count - 1, idx + delta))
        guard target != idx else { return }
        let item = categories.remove(at: idx)
        categories.insert(item, at: target)
        saveCategories()
    }

    func moveCategory(from sourceIndex: Int, to destIndex: Int) {
        guard categories.indices.contains(sourceIndex),
              destIndex >= 0, destIndex < categories.count,
              sourceIndex != destIndex else { return }
        let cat = categories.remove(at: sourceIndex)
        categories.insert(cat, at: destIndex)
        saveCategories()
    }

    var isAtDefaultState: Bool {
        categories == TemplateCategory.defaultCategories()
    }

    func deleteSelected(categoryIDs: Set<String>,
                        itemsByCategory: [String: Set<String>]) {
        for cat in categories where categoryIDs.contains(cat.id) {
            for item in cat.items {
                if let imgID = item.customImageID {
                    PageTemplateImageCache.shared.removePersisted(for: imgID)
                }
            }
        }
        categories.removeAll { categoryIDs.contains($0.id) }
        for idx in categories.indices {
            let cid = categories[idx].id
            guard let itemIDs = itemsByCategory[cid], !itemIDs.isEmpty else { continue }
            for item in categories[idx].items where itemIDs.contains(item.id) {
                if let imgID = item.customImageID {
                    PageTemplateImageCache.shared.removePersisted(for: imgID)
                }
            }
            categories[idx].items.removeAll { itemIDs.contains($0.id) }
        }
        saveCategories()
    }

    func deleteTemplate(itemID: String, inCategory categoryID: String) {
        guard let cIdx = categories.firstIndex(where: { $0.id == categoryID }),
              let iIdx = categories[cIdx].items.firstIndex(where: { $0.id == itemID }) else { return }
        let removed = categories[cIdx].items.remove(at: iIdx)
        if let imgID = removed.customImageID {
            PageTemplateImageCache.shared.removePersisted(for: imgID)
        }
        saveCategories()
    }

    func moveTemplate(itemID: String, inCategory categoryID: String, delta: Int) {
        guard let cIdx = categories.firstIndex(where: { $0.id == categoryID }),
              let iIdx = categories[cIdx].items.firstIndex(where: { $0.id == itemID }) else { return }
        let target = max(0, min(categories[cIdx].items.count - 1, iIdx + delta))
        guard target != iIdx else { return }
        let item = categories[cIdx].items.remove(at: iIdx)
        categories[cIdx].items.insert(item, at: target)
        saveCategories()
    }

    func moveTemplate(itemID: String, fromCategory sourceID: String, toCategory destID: String,
                      atIndex destIndex: Int? = nil) {
        guard let sIdx = categories.firstIndex(where: { $0.id == sourceID }),
              let dIdx = categories.firstIndex(where: { $0.id == destID }),
              let iIdx = categories[sIdx].items.firstIndex(where: { $0.id == itemID }) else { return }
        let item = categories[sIdx].items.remove(at: iIdx)
        let insertIdx: Int
        if let destIndex {
            insertIdx = max(0, min(categories[dIdx].items.count, destIndex))
        } else {
            insertIdx = categories[dIdx].items.count
        }
        categories[dIdx].items.insert(item, at: insertIdx)
        saveCategories()
    }

    func renameTemplate(itemID: String, inCategory categoryID: String, to newTitle: String) {
        let clean = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty,
              let cIdx = categories.firstIndex(where: { $0.id == categoryID }),
              let iIdx = categories[cIdx].items.firstIndex(where: { $0.id == itemID }) else { return }
        categories[cIdx].items[iIdx].title = clean
        saveCategories()
    }

    @discardableResult
    func addCustomTemplate(image: UIImage,
                           title: String,
                           physicalMM: CGSize? = nil,
                           dominantColorHex: String? = nil,
                           toCategory categoryID: String?) -> TemplateLibraryItem {
        let desc = PageTemplateDescriptor.importedImage(image: image, physicalMillimeters: physicalMM)
        let imgID = desc.importedImageID ?? UUID()
        PageTemplateImageCache.shared.store(image, for: imgID, persistToDisk: true)
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedDomHex = dominantColorHex ?? PaperHexColor.hexString(from: PageTemplateRenderer.dominantColor(of: image))
        let item = TemplateLibraryItem(
            id: "custom-\(imgID.uuidString)",
            title: clean.isEmpty ? "Eigene Vorlage" : clean,
            pattern: .importedImage,
            customImageID: imgID,
            customWidthMM: desc.widthMillimeters,
            customHeightMM: desc.heightMillimeters,
            dominantColorHex: resolvedDomHex)
        if let cid = categoryID, let cIdx = categories.firstIndex(where: { $0.id == cid }) {
            categories[cIdx].items.append(item)
        } else if !categories.isEmpty {
            categories[0].items.append(item)
        } else {
            categories = TemplateCategory.defaultCategories()
            categories[0].items.append(item)
        }
        saveCategories()
        return item
    }

    func resetCategoriesToDefault() {
        for cat in categories {
            for item in cat.items {
                if let imgID = item.customImageID {
                    PageTemplateImageCache.shared.removePersisted(for: imgID)
                }
            }
        }
        categories = TemplateCategory.defaultCategories()
        saveCategories()
    }

    struct RecommendationCard {
        let title: String
        let subtitle: String
        let template: PageTemplateDescriptor
        let isCurrent: Bool
    }

    func recommendedCards(forCurrent current: PageTemplateDescriptor) -> [RecommendationCard] {
        var result: [RecommendationCard] = [
            RecommendationCard(
                title: "Aktuelle Vorlage",
                subtitle: current.sizeSubtitle,
                template: current,
                isCurrent: true)
        ]

        var seen: [PageTemplateDescriptor] = [current]

        for item in recentTemplates where !item.isImported {
            if seen.contains(where: { $0.matchesForRecommendation(item) }) { continue }
            result.append(RecommendationCard(
                title: item.displayTitle,
                subtitle: item.sizeSubtitle,
                template: item,
                isCurrent: false))
            seen.append(item)
            if result.count >= maxDisplayedCards { return result }
        }

        // V224 (#2): „Beim Öffnen von ‚Seite hinzufügen' unter ‚Empfohlen' auch
        // Umschläge merken … genau wie bei Papier sollen da einfach die kürzlichen
        // Sachen sein und unverändert beim Klick hinzufügen." — zuletzt benutzte
        // Umschläge werden als SEITEN-Vorlagen eingefügt (exakt wie der Umschlag-
        // Anwendungs-Pfad: gerendertes Cover-Bild als importiertes Bild-Template).
        for cover in CoverTemplateStore.shared.recentCovers
        where !cover.isNoCover && result.count < maxDisplayedCards {
            guard let img = CoverTemplateRenderer.renderNotebookCoverImage(
                for: cover, longEdgePixels: 900) else { continue }
            let template = PageTemplateDescriptor.importedImage(
                image: img, customTitle: cover.title)
            if seen.contains(where: { $0.matchesForRecommendation(template) }) { continue }
            result.append(RecommendationCard(
                title: cover.title,
                subtitle: template.sizeSubtitle,
                template: template,
                isCurrent: false))
            seen.append(template)
        }

        let fallbackSize: PagePaperSize = current.paperSize
        let fallbackColor: PagePaperColor = current.isImported ? .white : current.paperColor
        let defaults: [PageTemplatePattern] = [.squared, .lined, .dotted, .blank]
        for pat in defaults where result.count < 3 {
            let candidate = PageTemplateDescriptor(
                paperSize: fallbackSize,
                widthMillimeters: current.widthMillimeters,
                heightMillimeters: current.heightMillimeters,
                orientation: current.orientation,
                pattern: pat,
                paperColor: fallbackColor,
                importedImageID: nil,
                customColorHex: current.customColorHex,
                customTitle: nil)
            if seen.contains(where: { $0.matchesForRecommendation(candidate) }) { continue }
            result.append(RecommendationCard(
                title: candidate.displayTitle,
                subtitle: candidate.sizeSubtitle,
                template: candidate,
                isCurrent: false))
            seen.append(candidate)
        }

        return Array(result.prefix(maxDisplayedCards))
    }
}

// MARK: - Crisp Hairline Vector + Imported-Image Page Template Renderer (V106 #18)

enum PageTemplateRenderer {
    /// V109 (#7): Extracts the dominant paper/background color from an imported template image
    /// via fast quantized histogram sampling over a 36×36 downsampled RGBA buffer.
    static func dominantColor(of image: UIImage) -> UIColor {
        guard let cg = image.cgImage else { return .white }
        let side = 36
        var pixels = [UInt8](repeating: 255, count: side * side * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return .white
        }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))

        // Quantize to 5-bit channels (32 levels/channel) and pick the highest-frequency bucket
        // (slightly weighting edge pixels where paper background dominates over printed grids).
        struct Bucket {
            var weight: Int = 0
            var rSum: Int = 0
            var gSum: Int = 0
            var bSum: Int = 0
        }
        var buckets: [Int: Bucket] = [:]
        for y in 0..<side {
            for x in 0..<side {
                let offset = (y * side + x) * 4
                let a = Int(pixels[offset + 3])
                guard a > 32 else { continue }
                let r = Int(pixels[offset])
                let g = Int(pixels[offset + 1])
                let b = Int(pixels[offset + 2])
                let key = ((r >> 3) << 10) | ((g >> 3) << 5) | (b >> 3)
                let isBorder = (x < 4 || x >= side - 4 || y < 4 || y >= side - 4)
                let w = isBorder ? 2 : 1
                var entry = buckets[key] ?? Bucket()
                entry.weight += w
                entry.rSum += r * w
                entry.gSum += g * w
                entry.bSum += b * w
                buckets[key] = entry
            }
        }
        guard let winner = buckets.values.max(by: { $0.weight < $1.weight }), winner.weight > 0 else {
            return .white
        }
        let rf = CGFloat(winner.rSum) / CGFloat(winner.weight * 255)
        let gf = CGFloat(winner.gSum) / CGFloat(winner.weight * 255)
        let bf = CGFloat(winner.bSum) / CGFloat(winner.weight * 255)
        return UIColor(red: rf, green: gf, blue: bf, alpha: 1.0)
    }

    // MARK: - V234 (#7c): Handschrift-Übungsblatt (Querformat-Tutorial)

    /// Ziel-Zeichen des Übungsblatts in Schreibreihenfolge: alle Groß-/Klein-
    /// buchstaben, besondere Buchstaben (Umlaute + ß), Ziffern und typische
    /// Satz-/Sonderzeichen — bewusst ohne exotische Unicode-Zeichen.
    static let handwritingPracticeCharacters: [Character] = {
        var chars: [Character] = []
        chars += "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
        chars += "abcdefghijklmnopqrstuvwxyz"
        chars += "ÄÖÜäöüß"
        chars += "0123456789"
        chars += ".,!?:;()„“'–…"
        return chars
    }()

    struct HandwritingPracticeLayout {
        var cols: Int
        var rows: Int
        /// Feld-Rechtecke in Millimetern (Ursprung = Seiten-Oberkante links), zeilenweise.
        var cellRectsMM: [CGRect]
        /// Unterkante des Kopfbereichs (Titel + Anweisung) in mm.
        var headerBottomMM: CGFloat
        var sidePadMM: CGFloat
        var topPadMM: CGFloat
    }

    /// Gemeinsames Layout für Renderer UND Glyphen-Extraktion beim
    /// „Fertig stellen“ — beide müssen exakt dieselben Feld-Geometrien sehen.
    static func handwritingPracticeLayout(widthMM: CGFloat, heightMM: CGFloat) -> HandwritingPracticeLayout {
        let sidePad: CGFloat = 8
        let topPad: CGFloat = 6
        let bottomPad: CGFloat = 6
        // Kopf: Titelzeile (10 mm) + Anweisung (12 mm) + Abstand (4 mm).
        let headerBottom: CGFloat = topPad + 10 + 12 + 4
        let gridW = max(40, widthMM - sidePad * 2)
        let gridH = max(30, heightMM - headerBottom - bottomPad)
        let gap: CGFloat = 1.6
        let cols = max(5, min(14, Int((gridW / 17.5).rounded())))
        let rows = max(1, Int(ceil(Double(handwritingPracticeCharacters.count) / Double(cols))))
        let cellW = (gridW - gap * CGFloat(cols - 1)) / CGFloat(cols)
        let cellH = max(6, (gridH - gap * CGFloat(rows - 1)) / CGFloat(rows))
        var rects: [CGRect] = []
        rects.reserveCapacity(cols * rows)
        for r in 0..<rows {
            for c in 0..<cols {
                let x = sidePad + CGFloat(c) * (cellW + gap)
                let y = headerBottom + CGFloat(r) * (cellH + gap)
                rects.append(CGRect(x: x, y: y, width: cellW, height: cellH))
            }
        }
        return HandwritingPracticeLayout(cols: cols, rows: rows, cellRectsMM: rects,
                                         headerBottomMM: headerBottom, sidePadMM: sidePad, topPadMM: topPad)
    }

    static func draw(template: PageTemplateDescriptor, in ctx: CGContext, frame: CGRect) {
        guard frame.width > 1, frame.height > 1 else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: frame)

        // 1. Base paper sheet color (supports Weiß, Creme, Dunkel, AND custom hex!)
        ctx.setFillColor(template.resolvedPaperUIColor.cgColor)
        ctx.fill(frame)

        // 2. Imported page-template background — V198 (#1): decode right-sized for the actual
        // destination pixels (CTM-aware): thumbnails decode tiny, exports at export resolution.
        // The old unconditional full-res lookup made every thumbnail render swallow a full decode.
        if template.pattern == .importedImage {
            let ctmScale = max(hypot(ctx.ctm.a, ctx.ctm.b), hypot(ctx.ctm.c, ctx.ctm.d))
            let destPixel = max(256, min(8192, max(frame.width, frame.height) * max(1, ctmScale) * 1.5))
            if let img = PageTemplateImageCache.shared.imageForDrawing(
                for: template.importedImageID, maxPixel: destPixel) {
                UIGraphicsPushContext(ctx)
                img.draw(in: frame)
                UIGraphicsPopContext()
                return
            }
        }

        guard template.pattern != .blank else { return }

        let widthMM = max(20.0, template.widthMillimeters)
        let heightMM = max(20.0, template.heightMillimeters)
        let ptsPerMMX = frame.width / CGFloat(widthMM)
        let ptsPerMMY = frame.height / CGFloat(heightMM)
        let ptsPerMM = (ptsPerMMX + ptsPerMMY) * 0.5
        // V106 (#18) / V109 (#7): Uniform `"Dicke der Linien"` multiplier (0.1 – 2.0, default 1.0)
        // applied across all lines and dots on every surface!
        let thicknessScale = CGFloat(max(0.1, min(2.0, template.lineWidthMultiplier)))
        let isTinyPreview = frame.width < 150
        let baseHair = isTinyPreview
            ? max(0.32, min(0.55, ptsPerMM * 0.14))
            : max(0.42, ptsPerMM * 0.145)
        let hair = max(0.12, baseHair * thicknessScale)
        let baseLine = template.resolvedLineUIColor
        let lineColor = baseLine.cgColor
        let softLineColor = baseLine.withAlphaComponent(baseLine.cgColor.alpha * 0.55).cgColor
        // V109 (#6): Every Lernen & Schreiben accent line uses the exact same normal gray (`lineColor`).
        let subtleDividerColor = lineColor

        ctx.setShouldAntialias(true)
        ctx.setAllowsAntialiasing(true)
        ctx.setLineCap(.butt)

        switch template.pattern {
        case .blank, .importedImage:
            break

        case .dotted:
            // V109 (#6): Push dots close to the edges (no large page margin) while centering cleanly.
            let stepMM: CGFloat = 5.0
            let minEdgeMM: CGFloat = 1.8
            let cols = max(1, Int(floor((CGFloat(widthMM) - minEdgeMM * 2) / stepMM)))
            let rows = max(1, Int(floor((CGFloat(heightMM) - minEdgeMM * 2) / stepMM)))
            let spanW = CGFloat(cols) * stepMM
            let spanH = CGFloat(rows) * stepMM
            let originXMM = (CGFloat(widthMM) - spanW) * 0.5
            let originYMM = (CGFloat(heightMM) - spanH) * 0.5
            let baseRadius = isTinyPreview
                ? max(0.38, min(0.65, ptsPerMM * 0.18))
                : max(0.50, ptsPerMM * 0.19)
            let r = max(0.16, baseRadius * thicknessScale)
            ctx.setFillColor(baseLine.withAlphaComponent(min(0.62, baseLine.cgColor.alpha * 1.25)).cgColor)
            for row in 0...rows {
                let py = frame.minY + (originYMM + CGFloat(row) * stepMM) * ptsPerMMY
                for col in 0...cols {
                    let px = frame.minX + (originXMM + CGFloat(col) * stepMM) * ptsPerMMX
                    ctx.fillEllipse(in: CGRect(x: px - r, y: py - r, width: r * 2, height: r * 2))
                }
            }

        case .squared, .squaredLarge:
            let stepMM: CGFloat = template.pattern == .squared ? 5.0 : 7.0
            ctx.setStrokeColor(lineColor)
            ctx.setLineWidth(hair)
            if template.borderless {
                // V109 (#7): "Ohne Rand" ON -> start directly at top-left (0, 0), clipping right/bottom.
                var xMM: CGFloat = 0
                while xMM <= CGFloat(widthMM) + 0.01 {
                    let px = frame.minX + xMM * ptsPerMMX
                    ctx.move(to: CGPoint(x: px, y: frame.minY))
                    ctx.addLine(to: CGPoint(x: px, y: frame.maxY))
                    xMM += stepMM
                }
                var yMM: CGFloat = 0
                while yMM <= CGFloat(heightMM) + 0.01 {
                    let py = frame.minY + yMM * ptsPerMMY
                    ctx.move(to: CGPoint(x: frame.minX, y: py))
                    ctx.addLine(to: CGPoint(x: frame.maxX, y: py))
                    yMM += stepMM
                }
            } else {
                // V109 (#6): Center whole grid squares symmetrically with ~1.5-square margin on all edges
                // (never any clipped half-squares on the right or bottom!).
                let targetMarginMM = stepMM * 1.5
                let cols = max(1, Int(floor((CGFloat(widthMM) - 2 * targetMarginMM) / stepMM)))
                let rows = max(1, Int(floor((CGFloat(heightMM) - 2 * targetMarginMM) / stepMM)))
                let gridWMM = CGFloat(cols) * stepMM
                let gridHMM = CGFloat(rows) * stepMM
                let originXMM = (CGFloat(widthMM) - gridWMM) * 0.5
                let originYMM = (CGFloat(heightMM) - gridHMM) * 0.5
                let startX = frame.minX + originXMM * ptsPerMMX
                let endX = frame.minX + (originXMM + gridWMM) * ptsPerMMX
                let startY = frame.minY + originYMM * ptsPerMMY
                let endY = frame.minY + (originYMM + gridHMM) * ptsPerMMY
                for col in 0...cols {
                    let px = frame.minX + (originXMM + CGFloat(col) * stepMM) * ptsPerMMX
                    ctx.move(to: CGPoint(x: px, y: startY))
                    ctx.addLine(to: CGPoint(x: px, y: endY))
                }
                for row in 0...rows {
                    let py = frame.minY + (originYMM + CGFloat(row) * stepMM) * ptsPerMMY
                    ctx.move(to: CGPoint(x: startX, y: py))
                    ctx.addLine(to: CGPoint(x: endX, y: py))
                }
            }
            ctx.strokePath()

        case .lined, .linedWide:
            // V109 (#6): Red left margin line removed; V109 (#7): "Ohne Rand" spans full left-to-right
            // width while preserving the top header space before the first ruled line.
            let stepMM: CGFloat = template.pattern == .lined ? 7.0 : 9.0
            let topMarginMM: CGFloat = min(20.0, CGFloat(heightMM) * 0.11)
            let sideMarginMM: CGFloat = template.borderless ? 0.0 : min(10.0, CGFloat(widthMM) * 0.07)
            let bottomMarginMM: CGFloat = template.borderless ? 0.0 : 8.0
            let startX = frame.minX + sideMarginMM * ptsPerMMX
            let endX = frame.maxX - sideMarginMM * ptsPerMMX
            ctx.setStrokeColor(lineColor)
            ctx.setLineWidth(hair)
            var yMM = topMarginMM
            while yMM <= CGFloat(heightMM) - bottomMarginMM + 0.01 {
                let py = frame.minY + yMM * ptsPerMMY
                ctx.move(to: CGPoint(x: startX, y: py))
                ctx.addLine(to: CGPoint(x: endX, y: py))
                yMM += stepMM
            }
            ctx.strokePath()

        case .cornell:
            let headerY = frame.minY + frame.height * 0.12
            let summaryY = frame.minY + frame.height * 0.84
            let cueX = frame.minX + frame.width * 0.30
            let sidePad = frame.width * 0.055
            ctx.setStrokeColor(lineColor)
            ctx.setLineWidth(hair)
            let stepPts = max(3.5, 7.0 * ptsPerMMY)
            var y = headerY + stepPts
            while y < summaryY - 2 {
                ctx.move(to: CGPoint(x: cueX + max(2, 3 * ptsPerMMX), y: y))
                ctx.addLine(to: CGPoint(x: frame.maxX - sidePad, y: y))
                y += stepPts
            }
            var sy = summaryY + stepPts
            while sy < frame.maxY - sidePad {
                ctx.move(to: CGPoint(x: frame.minX + sidePad, y: sy))
                ctx.addLine(to: CGPoint(x: frame.maxX - sidePad, y: sy))
                sy += stepPts
            }
            ctx.strokePath()
            // V109 (#6): Normal gray divider lines (no red lines in Lernen & Schreiben).
            ctx.setStrokeColor(subtleDividerColor)
            ctx.setLineWidth(max(0.18, hair * 1.45))
            ctx.move(to: CGPoint(x: frame.minX + sidePad, y: headerY))
            ctx.addLine(to: CGPoint(x: frame.maxX - sidePad, y: headerY))
            ctx.move(to: CGPoint(x: frame.minX + sidePad, y: summaryY))
            ctx.addLine(to: CGPoint(x: frame.maxX - sidePad, y: summaryY))
            ctx.move(to: CGPoint(x: cueX, y: headerY))
            ctx.addLine(to: CGPoint(x: cueX, y: summaryY))
            ctx.strokePath()

        case .twoColumn:
            // V109 (#6): "Vokabelblatt" — normal gray center divider line.
            let sidePad = frame.width * 0.06
            let topPad = frame.height * 0.10
            let bottomPad = frame.height * 0.06
            let gutter = frame.width * 0.045
            let colW = (frame.width - sidePad * 2 - gutter) * 0.5
            let stepPts = max(3.5, 7.0 * ptsPerMMY)
            ctx.setStrokeColor(lineColor)
            ctx.setLineWidth(hair)
            var y = frame.minY + topPad
            while y <= frame.maxY - bottomPad {
                ctx.move(to: CGPoint(x: frame.minX + sidePad, y: y))
                ctx.addLine(to: CGPoint(x: frame.minX + sidePad + colW, y: y))
                let rightX = frame.minX + sidePad + colW + gutter
                ctx.move(to: CGPoint(x: rightX, y: y))
                ctx.addLine(to: CGPoint(x: rightX + colW, y: y))
                y += stepPts
            }
            ctx.strokePath()
            ctx.setStrokeColor(subtleDividerColor)
            ctx.setLineWidth(max(0.16, hair * 1.2))
            ctx.move(to: CGPoint(x: frame.midX, y: frame.minY + topPad * 0.72))
            ctx.addLine(to: CGPoint(x: frame.midX, y: frame.maxY - bottomPad))
            ctx.strokePath()

        case .threeColumn:
            let sidePad = frame.width * 0.055
            let headerY = frame.minY + frame.height * 0.11
            let bottomPad = frame.height * 0.06
            let usableW = frame.width - sidePad * 2
            let colW = usableW / 3.0
            let stepPts = max(3.5, 7.5 * ptsPerMMY)
            ctx.setStrokeColor(lineColor)
            ctx.setLineWidth(hair)
            var y = headerY + stepPts
            while y <= frame.maxY - bottomPad {
                ctx.move(to: CGPoint(x: frame.minX + sidePad, y: y))
                ctx.addLine(to: CGPoint(x: frame.maxX - sidePad, y: y))
                y += stepPts
            }
            ctx.strokePath()
            ctx.setStrokeColor(subtleDividerColor)
            ctx.setLineWidth(max(0.18, hair * 1.35))
            ctx.move(to: CGPoint(x: frame.minX + sidePad, y: headerY))
            ctx.addLine(to: CGPoint(x: frame.maxX - sidePad, y: headerY))
            for col in 1...2 {
                let cx = frame.minX + sidePad + CGFloat(col) * colW
                ctx.move(to: CGPoint(x: cx, y: frame.minY + frame.height * 0.06))
                ctx.addLine(to: CGPoint(x: cx, y: frame.maxY - bottomPad))
            }
            ctx.strokePath()

        case .todo:
            let stepMM: CGFloat = 9.0
            let topMarginMM: CGFloat = min(20.0, CGFloat(heightMM) * 0.11)
            let leftMarginMM: CGFloat = min(11.0, CGFloat(widthMM) * 0.08)
            let boxSize = max(2.6, 4.0 * ptsPerMM)
            let headerY = frame.minY + max(8, (topMarginMM - 5.5) * ptsPerMMY)
            ctx.setStrokeColor(subtleDividerColor)
            ctx.setLineWidth(max(0.18, hair * 1.35))
            ctx.move(to: CGPoint(x: frame.minX + leftMarginMM * ptsPerMMX, y: headerY))
            ctx.addLine(to: CGPoint(x: frame.maxX - leftMarginMM * ptsPerMMX, y: headerY))
            ctx.strokePath()
            ctx.setStrokeColor(lineColor)
            ctx.setLineWidth(hair)
            var yMM = topMarginMM + 2.0
            while yMM <= CGFloat(heightMM) - 9.0 {
                let py = frame.minY + yMM * ptsPerMMY
                let bx = frame.minX + leftMarginMM * ptsPerMMX
                let boxRect = CGRect(x: bx, y: py - boxSize * 0.80, width: boxSize, height: boxSize)
                let boxPath = UIBezierPath(roundedRect: boxRect, cornerRadius: max(0.8, boxSize * 0.24))
                ctx.addPath(boxPath.cgPath)
                let lineStart = boxRect.maxX + max(2.2, 2.5 * ptsPerMMX)
                ctx.move(to: CGPoint(x: lineStart, y: py))
                ctx.addLine(to: CGPoint(x: frame.maxX - leftMarginMM * ptsPerMMX, y: py))
                yMM += stepMM
            }
            ctx.strokePath()

        case .meetingNotes:
            let pad = frame.width * 0.06
            let headerTop = frame.minY + frame.height * 0.055
            let headerBottom = frame.minY + frame.height * 0.165
            let splitX = frame.minX + frame.width * 0.64
            let bottomY = frame.maxY - frame.height * 0.06
            ctx.setStrokeColor(subtleDividerColor)
            ctx.setLineWidth(max(0.18, hair * 1.35))
            let headerRect = CGRect(x: frame.minX + pad, y: headerTop,
                                    width: frame.width - pad * 2, height: headerBottom - headerTop)
            ctx.addPath(UIBezierPath(roundedRect: headerRect, cornerRadius: max(2, 2.5 * ptsPerMM)).cgPath)
            ctx.move(to: CGPoint(x: splitX, y: headerBottom + max(3, 3 * ptsPerMMY)))
            ctx.addLine(to: CGPoint(x: splitX, y: bottomY))
            ctx.strokePath()
            let stepPts = max(3.5, 7.5 * ptsPerMMY)
            let boxSize = max(2.2, 3.3 * ptsPerMM)
            ctx.setStrokeColor(lineColor)
            ctx.setLineWidth(hair)
            var y = headerBottom + max(6, 7.5 * ptsPerMMY)
            while y <= bottomY {
                ctx.move(to: CGPoint(x: frame.minX + pad, y: y))
                ctx.addLine(to: CGPoint(x: splitX - max(3, 3.5 * ptsPerMMX), y: y))
                let bx = splitX + max(3, 3.5 * ptsPerMMX)
                let boxRect = CGRect(x: bx, y: y - boxSize * 0.78, width: boxSize, height: boxSize)
                ctx.addPath(UIBezierPath(roundedRect: boxRect, cornerRadius: max(0.7, boxSize * 0.22)).cgPath)
                ctx.move(to: CGPoint(x: boxRect.maxX + max(2, 2 * ptsPerMMX), y: y))
                ctx.addLine(to: CGPoint(x: frame.maxX - pad, y: y))
                y += stepPts
            }
            ctx.strokePath()

        case .millimeter:
            // V109 (#6, #7): "Millimeterpapier" — centered whole 10mm major squares with ~1.5-unit
            // margin when `borderless == false`, OR edge-to-edge starting at (0, 0) when `borderless == true`.
            let show1mm = ptsPerMM >= 2.2
            let fineStep: CGFloat = show1mm ? 1.0 : (isTinyPreview ? 5.0 : 2.5)
            let majorStep: CGFloat = 10.0

            let originXMM: CGFloat
            let originYMM: CGFloat
            let spanWMM: CGFloat
            let spanHMM: CGFloat
            if template.borderless {
                originXMM = 0
                originYMM = 0
                spanWMM = CGFloat(widthMM)
                spanHMM = CGFloat(heightMM)
            } else {
                let targetMarginMM = min(majorStep * 1.5, min(CGFloat(widthMM), CGFloat(heightMM)) * 0.14)
                let cols = max(1, Int(floor((CGFloat(widthMM) - 2 * targetMarginMM) / majorStep)))
                let rows = max(1, Int(floor((CGFloat(heightMM) - 2 * targetMarginMM) / majorStep)))
                spanWMM = CGFloat(cols) * majorStep
                spanHMM = CGFloat(rows) * majorStep
                originXMM = (CGFloat(widthMM) - spanWMM) * 0.5
                originYMM = (CGFloat(heightMM) - spanHMM) * 0.5
            }

            let startX = frame.minX + originXMM * ptsPerMMX
            let endX = frame.minX + (originXMM + spanWMM) * ptsPerMMX
            let startY = frame.minY + originYMM * ptsPerMMY
            let endY = frame.minY + (originYMM + spanHMM) * ptsPerMMY

            ctx.setStrokeColor(softLineColor)
            ctx.setLineWidth(max(0.10, hair * 0.55))
            var dxMM: CGFloat = 0
            while dxMM <= spanWMM + 0.01 {
                let px = frame.minX + (originXMM + dxMM) * ptsPerMMX
                ctx.move(to: CGPoint(x: px, y: startY))
                ctx.addLine(to: CGPoint(x: px, y: endY))
                dxMM += fineStep
            }
            var dyMM: CGFloat = 0
            while dyMM <= spanHMM + 0.01 {
                let py = frame.minY + (originYMM + dyMM) * ptsPerMMY
                ctx.move(to: CGPoint(x: startX, y: py))
                ctx.addLine(to: CGPoint(x: endX, y: py))
                dyMM += fineStep
            }
            ctx.strokePath()

            // Major 10mm grid
            ctx.setStrokeColor(lineColor)
            ctx.setLineWidth(max(0.16, hair * 1.15))
            dxMM = 0
            while dxMM <= spanWMM + 0.01 {
                let px = frame.minX + (originXMM + dxMM) * ptsPerMMX
                ctx.move(to: CGPoint(x: px, y: startY))
                ctx.addLine(to: CGPoint(x: px, y: endY))
                dxMM += majorStep
            }
            dyMM = 0
            while dyMM <= spanHMM + 0.01 {
                let py = frame.minY + (originYMM + dyMM) * ptsPerMMY
                ctx.move(to: CGPoint(x: startX, y: py))
                ctx.addLine(to: CGPoint(x: endX, y: py))
                dyMM += majorStep
            }
            ctx.strokePath()

        case .isometric:
            // V109 (#6): Edge-to-edge directly from the page border (no margin).
            let sideMM: CGFloat = isTinyPreview ? 10.0 : 7.0
            let dx = max(3.5, sideMM * ptsPerMMX * 0.8660254) // cos(30°)
            let dy = max(2.0, sideMM * ptsPerMMY)
            ctx.setStrokeColor(lineColor)
            ctx.setLineWidth(max(0.12, hair * 0.88))
            var x = frame.minX
            while x <= frame.maxX + 0.5 {
                ctx.move(to: CGPoint(x: x, y: frame.minY))
                ctx.addLine(to: CGPoint(x: x, y: frame.maxY))
                x += dx
            }
            let slope: CGFloat = 0.57735027 // tan(30°)
            let spanY = frame.width * slope
            var startY = frame.minY - spanY
            while startY <= frame.maxY + spanY {
                ctx.move(to: CGPoint(x: frame.minX, y: startY))
                ctx.addLine(to: CGPoint(x: frame.maxX, y: startY + spanY))
                ctx.move(to: CGPoint(x: frame.minX, y: startY))
                ctx.addLine(to: CGPoint(x: frame.maxX, y: startY - spanY))
                startY += dy
            }
            ctx.strokePath()

        case .hexagonal:
            // V109 (#6): Regular flat-top hexagon tessellation starting directly at the edge (no margin).
            let radiusMM: CGFloat = isTinyPreview ? 6.5 : 4.5
            let rx = max(2.8, radiusMM * ptsPerMMX)
            let ry = max(2.8, radiusMM * ptsPerMMY)
            let sqrt3: CGFloat = 1.7320508
            let colStep = rx * 1.5
            let rowStep = ry * sqrt3
            ctx.setStrokeColor(lineColor)
            ctx.setLineWidth(max(0.12, hair * 0.90))
            ctx.setLineJoin(.miter)

            let cols = Int(ceil(frame.width / colStep)) + 2
            let rows = Int(ceil(frame.height / rowStep)) + 2
            for col in -1...cols {
                let cx = frame.minX + CGFloat(col) * colStep
                let yOffset: CGFloat = (col & 1) == 0 ? 0 : rowStep * 0.5
                for row in -1...rows {
                    let cy = frame.minY + CGFloat(row) * rowStep + yOffset
                    // Draw 3 unique edges per hex cell (top-right, bottom-right, bottom) to avoid
                    // double-stroking shared interior edges and keep every hairline razor uniform!
                    let v0 = CGPoint(x: cx + rx, y: cy)
                    let v1 = CGPoint(x: cx + rx * 0.5, y: cy + ry * sqrt3 * 0.5)
                    let v2 = CGPoint(x: cx - rx * 0.5, y: cy + ry * sqrt3 * 0.5)
                    let v5 = CGPoint(x: cx + rx * 0.5, y: cy - ry * sqrt3 * 0.5)
                    ctx.move(to: v5)
                    ctx.addLine(to: v0)
                    ctx.addLine(to: v1)
                    ctx.addLine(to: v2)
                }
            }
            ctx.strokePath()

        case .music:
            let sidePad = frame.width * 0.08
            let topPad = frame.height * 0.09
            let lineGap = max(1.3, 2.1 * ptsPerMMY)
            let staveGap = lineGap * 9.5
            ctx.setStrokeColor(lineColor)
            ctx.setLineWidth(max(0.14, hair * 0.90))
            var baseY = frame.minY + topPad
            while baseY + lineGap * 4 <= frame.maxY - frame.height * 0.06 {
                for l in 0..<5 {
                    let py = baseY + CGFloat(l) * lineGap
                    ctx.move(to: CGPoint(x: frame.minX + sidePad, y: py))
                    ctx.addLine(to: CGPoint(x: frame.maxX - sidePad, y: py))
                }
                ctx.move(to: CGPoint(x: frame.minX + sidePad, y: baseY))
                ctx.addLine(to: CGPoint(x: frame.minX + sidePad, y: baseY + lineGap * 4))
                ctx.move(to: CGPoint(x: frame.maxX - sidePad, y: baseY))
                ctx.addLine(to: CGPoint(x: frame.maxX - sidePad, y: baseY + lineGap * 4))
                baseY += staveGap
            }
            ctx.strokePath()

        case .handwritingPractice:
            // V234 (#7c): Querformat-Tutorial-Blatt — oben Titel „Handschrift
            // erstellen“ + Anweisung, darunter ein Raster aus Schreibfeldern
            // mit kleinem Ziel-Buchstaben oben links und einer feinen Schreib-
            // linie je Feld. Die Feld-Geometrie kommt aus dem geteilten Layout
            // (identisch zur Glyphen-Extraktion beim „Fertig stellen“).
            let layout = handwritingPracticeLayout(widthMM: CGFloat(widthMM), heightMM: CGFloat(heightMM))
            let textColor = baseLine.withAlphaComponent(min(1, baseLine.cgColor.alpha * 1.5 + 0.25))
            UIGraphicsPushContext(ctx)
            let titleFont = UIFont.systemFont(ofSize: max(4, 6.2 * ptsPerMM), weight: .bold)
            let titleStyle = NSMutableParagraphStyle()
            titleStyle.alignment = .center
            let contentX = frame.minX + layout.sidePadMM * ptsPerMMX
            let contentW = max(10, frame.width - layout.sidePadMM * 2 * ptsPerMMX)
            let titleRect = CGRect(x: contentX, y: frame.minY + layout.topPadMM * ptsPerMMY,
                                   width: contentW, height: 10 * ptsPerMMY)
            ("Handschrift erstellen" as NSString).draw(
                with: titleRect, options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: titleFont, .foregroundColor: textColor, .paragraphStyle: titleStyle],
                context: nil)
            let bodyFont = UIFont.systemFont(ofSize: max(2, 3.4 * ptsPerMM), weight: .regular)
            let bodyStyle = NSMutableParagraphStyle()
            bodyStyle.alignment = .center
            bodyStyle.lineSpacing = 1.2 * ptsPerMMY
            let instruction = "Zeichne mit deiner Handschrift in die Felder die Buchstaben mit deiner Handschrift ein. Klicke auf ..., wenn du soweit bist."
            let bodyRect = CGRect(x: contentX, y: frame.minY + (layout.topPadMM + 10) * ptsPerMMY,
                                  width: contentW, height: 12 * ptsPerMMY)
            (instruction as NSString).draw(
                with: bodyRect, options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine],
                attributes: [.font: bodyFont, .foregroundColor: textColor, .paragraphStyle: bodyStyle],
                context: nil)
            let fieldFont = UIFont.systemFont(ofSize: max(1.6, 3.4 * ptsPerMM), weight: .semibold)
            let fieldColor = baseLine.withAlphaComponent(min(0.85, baseLine.cgColor.alpha * 1.2 + 0.1))
            for (index, ch) in handwritingPracticeCharacters.enumerated() where layout.cellRectsMM.indices.contains(index) {
                let cell = layout.cellRectsMM[index]
                let origin = CGPoint(x: frame.minX + (cell.minX + 1.3) * ptsPerMMX,
                                     y: frame.minY + (cell.minY + 0.8) * ptsPerMMY)
                (String(ch) as NSString).draw(at: origin, withAttributes: [.font: fieldFont, .foregroundColor: fieldColor])
            }
            UIGraphicsPopContext()
            ctx.setStrokeColor(lineColor)
            ctx.setLineWidth(max(0.16, hair * 1.25))
            for cell in layout.cellRectsMM {
                let rect = CGRect(x: frame.minX + cell.minX * ptsPerMMX,
                                  y: frame.minY + cell.minY * ptsPerMMY,
                                  width: cell.width * ptsPerMMX,
                                  height: cell.height * ptsPerMMY)
                ctx.addPath(UIBezierPath(roundedRect: rect, cornerRadius: max(1, 1.1 * ptsPerMM)).cgPath)
            }
            ctx.strokePath()
            ctx.setStrokeColor(softLineColor)
            ctx.setLineWidth(hair)
            for cell in layout.cellRectsMM {
                let y = frame.minY + (cell.minY + cell.height * 0.78) * ptsPerMMY
                let x0 = frame.minX + (cell.minX + 1.6) * ptsPerMMX
                let x1 = frame.minX + (cell.maxX - 1.6) * ptsPerMMX
                ctx.move(to: CGPoint(x: x0, y: y))
                ctx.addLine(to: CGPoint(x: x1, y: y))
            }
            ctx.strokePath()

        case .storyboard: return 9.0
        case .isometric: return 7.0
        case .hexagonal: return 4.5 * sqrt(3.0)
        case .music: return 2.1 * 9.5
        case .blank, .importedImage, .handwritingPractice: return nil
        }
    }

    var title: String {
        switch self {
        case .blank: return "Leer"
        case .dotted: return "Gepunktet"
        case .squared: return "Kariert"
        case .squaredLarge: return "Kariert Groß"
        case .lined: return "Liniert"
        case .linedWide: return "Liniert Breit"
        case .cornell: return "Cornell"
        case .twoColumn: return "Vokabelblatt"
        case .threeColumn: return "Dreispaltig"
        case .todo: return "To-Do"
        case .meetingNotes: return "Besprechung"
        case .millimeter: return "Millimeterpapier"
        case .isometric: return "Isometrisch"
        case .hexagonal: return "Hexagonalpapier"
        case .music: return "Notenblatt"
        case .storyboard: return "Storyboard"
        case .importedImage: return "Importiert"
        case .handwritingPractice: return "Handschrift"
        }
    }
}

// MARK: - Color Hex Helpers for Custom Paper Colors (V106 #18)

enum PaperHexColor {
    static func hexString(from color: UIColor) -> String {
        var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
        color.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
            .getRed(&r, green: &g, blue: &b, alpha: &a)
        let ri = max(0, min(255, Int(round(r * 255))))
        let gi = max(0, min(255, Int(round(g * 255))))
        let bi = max(0, min(255, Int(round(b * 255))))
        return String(format: "#%02X%02X%02X", ri, gi, bi)
    }

    static func color(fromHex hex: String?) -> UIColor? {
        guard var s = hex?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let val = UInt32(s, radix: 16) else { return nil }
        let r = CGFloat((val >> 16) & 0xFF) / 255.0
        let g = CGFloat((val >> 8) & 0xFF) / 255.0
        let b = CGFloat(val & 0xFF) / 255.0
        return UIColor(red: r, green: g, blue: b, alpha: 1.0)
    }

    static func isDark(_ color: UIColor) -> Bool {
        var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
        return lum < 0.42
    }
}

struct PageTemplateDescriptor: Codable, Equatable, Hashable {
    var paperSize: PagePaperSize
    var widthMillimeters: Double
    var heightMillimeters: Double
    var orientation: PageOrientation
    var pattern: PageTemplatePattern
    var paperColor: PagePaperColor
    var importedImageID: UUID?
    /// V106 (#18): Optional custom paper color hex (e.g. `"#F2F6FA"`) when `paperColor == .custom`.
    var customColorHex: String?
    /// V106 (#18): Optional custom display title for user-imported templates.
    var customTitle: String?
    /// V109 (#7) / V116 (#8): Inverted sense — `"Mit Rand"` toggle. `borderless == true`
    /// is the DEFAULT for every compatible template, so sheets start without a margin
    /// until the user explicitly switches "Mit Rand" on.
    var borderless: Bool = true
    /// V109 (#7): `"Dicke der Linien"` multiplier (`0.1` – `2.0`, default `1.0`).
    var lineWidthMultiplier: Double = 1.0

    enum CodingKeys: String, CodingKey {
        case paperSize, widthMillimeters, heightMillimeters, orientation, pattern, paperColor
        case importedImageID, customColorHex, customTitle, borderless, lineWidthMultiplier
    }

    init(paperSize: PagePaperSize,
         widthMillimeters: Double,
         heightMillimeters: Double,
         orientation: PageOrientation,
         pattern: PageTemplatePattern,
         paperColor: PagePaperColor,
         importedImageID: UUID? = nil,
         customColorHex: String? = nil,
         customTitle: String? = nil,
         borderless: Bool = true,
         lineWidthMultiplier: Double = 1.0) {
        self.paperSize = paperSize
        self.widthMillimeters = widthMillimeters
        self.heightMillimeters = heightMillimeters
        self.orientation = orientation
        self.pattern = pattern
        self.paperColor = paperColor
        self.importedImageID = importedImageID
        self.customColorHex = customColorHex
        self.customTitle = customTitle
        self.borderless = borderless
        self.lineWidthMultiplier = max(0.1, min(2.0, lineWidthMultiplier))
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        paperSize = try c.decode(PagePaperSize.self, forKey: .paperSize)
        widthMillimeters = try c.decode(Double.self, forKey: .widthMillimeters)
        heightMillimeters = try c.decode(Double.self, forKey: .heightMillimeters)
        orientation = try c.decode(PageOrientation.self, forKey: .orientation)
        pattern = try c.decode(PageTemplatePattern.self, forKey: .pattern)
        paperColor = try c.decode(PagePaperColor.self, forKey: .paperColor)
        importedImageID = try c.decodeIfPresent(UUID.self, forKey: .importedImageID)
        customColorHex = try c.decodeIfPresent(String.self, forKey: .customColorHex)
        customTitle = try c.decodeIfPresent(String.self, forKey: .customTitle)
        borderless = try c.decodeIfPresent(Bool.self, forKey: .borderless) ?? true
        let mult = try c.decodeIfPresent(Double.self, forKey: .lineWidthMultiplier) ?? 1.0
        lineWidthMultiplier = max(0.1, min(2.0, mult))
    }

    static let defaultBlankA5 = PageTemplateDescriptor(
        paperSize: .a5,
        widthMillimeters: 148,
        heightMillimeters: 210,
        orientation: .portrait,
        pattern: .blank,
        paperColor: .white,
        importedImageID: nil,
        customColorHex: nil,
        customTitle: nil,
        borderless: true,
        lineWidthMultiplier: 1.0)

    static func standard(size: PagePaperSize,
                         orientation: PageOrientation? = nil,
                         pattern: PageTemplatePattern,
                         paperColor: PagePaperColor = .white,
                         customWidthMM: Double? = nil,
                         customHeightMM: Double? = nil,
                         customColorHex: String? = nil,
                         borderless: Bool = true,
                         lineWidthMultiplier: Double = 1.0) -> PageTemplateDescriptor {
        let orient = orientation ?? size.defaultOrientation
        let dims: (width: Double, height: Double)
        if size == .custom, let cw = customWidthMM, let ch = customHeightMM, cw >= 20, ch >= 20 {
            dims = (cw, ch)
        } else {
            dims = size.dimensions(for: orient)
        }
        return PageTemplateDescriptor(
            paperSize: size,
            widthMillimeters: dims.width,
            heightMillimeters: dims.height,
            orientation: orient,
            pattern: pattern,
            paperColor: paperColor,
            importedImageID: nil,
            customColorHex: paperColor == .custom ? customColorHex : nil,
            customTitle: nil,
            borderless: pattern.supportsBorderlessOption ? borderless : false,
            lineWidthMultiplier: pattern.supportsLineThicknessOption ? max(0.1, min(2.0, lineWidthMultiplier)) : 1.0)
    }

    static func importedImage(from image: UIImage) -> PageTemplateDescriptor {
        importedImage(image: image, physicalMillimeters: nil)
    }

    static func importedPDFPage(mediaBoxPoints: CGSize, image: UIImage) -> PageTemplateDescriptor {
        let mm = CGSize(
            width: max(20, mediaBoxPoints.width * 25.4 / 72.0),
            height: max(20, mediaBoxPoints.height * 25.4 / 72.0))
        return importedImage(image: image, physicalMillimeters: mm)
    }

    static func importedImage(image: UIImage,
                              physicalMillimeters: CGSize? = nil,
                              existingID: UUID? = nil,
                              customTitle: String? = nil) -> PageTemplateDescriptor {
        let id = existingID ?? UUID()
        PageTemplateImageCache.shared.store(image, for: id)
        let mmW: Double
        let mmH: Double
        if let physicalMillimeters, physicalMillimeters.width > 1, physicalMillimeters.height > 1 {
            mmW = Double(physicalMillimeters.width)
            mmH = Double(physicalMillimeters.height)
        } else {
            let pxW = max(1, Double(image.size.width * image.scale))
            let pxH = max(1, Double(image.size.height * image.scale))
            var rawW = pxW * 25.4 / 144.0
            var rawH = pxH * 25.4 / 144.0
            let maxSide = max(rawW, rawH)
            if maxSide > 600 {
                let s = 600.0 / maxSide
                rawW *= s; rawH *= s
            } else if maxSide < 35 {
                let s = 35.0 / maxSide
                rawW *= s; rawH *= s
            }
            mmW = max(20, rawW)
            mmH = max(20, rawH)
        }
        let orient: PageOrientation = mmW > mmH ? .landscape : .portrait
        return PageTemplateDescriptor(
            paperSize: .custom,
            widthMillimeters: mmW,
            heightMillimeters: mmH,
            orientation: orient,
            pattern: .importedImage,
            paperColor: .white,
            importedImageID: id,
            customColorHex: nil,
            customTitle: customTitle)
    }

    var effectiveWidthMM: Double { max(20.0, widthMillimeters) }
    var effectiveHeightMM: Double { max(20.0, heightMillimeters) }

    var resolvedPaperUIColor: UIColor {
        if paperColor == .custom, let c = PaperHexColor.color(fromHex: customColorHex) {
            return c
        }
        return paperColor.backgroundColor
    }

    var resolvedLineUIColor: UIColor {
        if paperColor == .custom {
            let bg = resolvedPaperUIColor
            return PaperHexColor.isDark(bg)
                ? UIColor(white: 0.92, alpha: 0.28)
                : UIColor(white: 0.24, alpha: 0.30)
        }
        return paperColor.lineColor
    }

    var resolvedAccentLineUIColor: UIColor {
        if paperColor == .custom {
            let bg = resolvedPaperUIColor
            return PaperHexColor.isDark(bg)
                ? UIColor(red: 0.88, green: 0.56, blue: 0.56, alpha: 0.38)
                : UIColor(red: 0.78, green: 0.34, blue: 0.34, alpha: 0.36)
        }
        return paperColor.accentLineColor
    }

    var isImported: Bool {
        pattern == .importedImage || importedImageID != nil
    }

    var isPlainBlankWhite: Bool {
        pattern == .blank && paperColor == .white && importedImageID == nil
    }

    var aspectRatio: CGFloat {
        max(0.2, min(5.0, CGFloat(heightMillimeters / max(1, widthMillimeters))))
    }

    var physicalSizeMM: CGSize {
        CGSize(width: CGFloat(widthMillimeters), height: CGFloat(heightMillimeters))
    }

    /// V152 (P2 #2): Standard margin (mm) from the paper edge where the Zoom-View
    /// return lines (Rücksprunglinien) automatically sit on OUR OWN templates that
    /// were switched to "Mit Rand". Mirrors the exact geometry `PageTemplateRenderer`
    /// draws, so the lines land on the first real grid/ruling column. `nil` = the
    /// template has no margin (Ohne Rand / foreign / blank) and the lines stay at
    /// the page edge.
    var standardWritingMarginMM: CGFloat? {
        guard !isImported, pattern != .blank else { return nil }
        guard !borderless else { return nil } // "Ohne Rand" (default): no margin at all.
        let w = CGFloat(widthMillimeters)
        let h = CGFloat(heightMillimeters)
        switch pattern {
        case .squared, .squaredLarge:
            let step: CGFloat = pattern == .squaredLarge ? 7.0 : 5.0
            let targetMarginMM = step * 1.5
            let cols = max(1, Int(floor((w - 2 * targetMarginMM) / step)))
            return max(0, (w - CGFloat(cols) * step) * 0.5)
        case .millimeter:
            let targetMarginMM = min(10.0 * 1.5, min(w, h) * 0.14)
            let cols = max(1, Int(floor((w - 2 * targetMarginMM) / 10.0)))
            return max(0, (w - CGFloat(cols) * 10.0) * 0.5)
        case .lined, .linedWide:
            return min(10.0, w * 0.07)
        default:
            return nil
        }
    }

    var displayTitle: String {
        if let customTitle, !customTitle.isEmpty { return customTitle }
        return pattern.title
    }

    /// Standard paper size name (e.g. "A5", "A4") OR German cm formatting (e.g. "6,7cm x 6,7cm").
    var sizeSubtitle: String {
        if paperSize != .custom && !isImported {
            if orientation == .landscape && paperSize != .square && paperSize != .widescreen {
                return "\(paperSize.title) Quer"
            }
            return paperSize.title
        }
        return Self.formatCentimeters(widthMM: widthMillimeters, heightMM: heightMillimeters)
    }

    static func formatCentimeters(widthMM: Double, heightMM: Double) -> String {
        func fmt(_ cm: Double) -> String {
            let rounded = (cm * 10).rounded() / 10
            if abs(rounded - rounded.rounded()) < 0.05 {
                return String(format: "%.0f", rounded)
            }
            return String(format: "%.1f", rounded).replacingOccurrences(of: ".", with: ",")
        }
        return "\(fmt(widthMM / 10.0))cm × \(fmt(heightMM / 10.0))cm"
    }

    func matchesForRecommendation(_ other: PageTemplateDescriptor) -> Bool {
        if isImported || other.isImported {
            return importedImageID != nil && importedImageID == other.importedImageID
        }
        // V224 (#2): „es soll nicht dupliziert werden, sondern nach vorne rücken" —
        // der Vergleich normalisiert Mikro-Drift (nil vs. "", Hex-Fall, Rundungen),
        // sonst erschien dieselbe Vorlage DOPPELT („Aktuelle Vorlage" + Recent-Karte)
        // und `recordUsed` rückte nichts nach vorne.
        func norm(_ hex: String?) -> String { (hex ?? "").uppercased() }
        return paperSize == other.paperSize &&
               orientation == other.orientation &&
               pattern == other.pattern &&
               paperColor == other.paperColor &&
               norm(customColorHex) == norm(other.customColorHex) &&
               borderless == other.borderless &&
               abs(lineWidthMultiplier - other.lineWidthMultiplier) < 0.06 &&
               abs(widthMillimeters - other.widthMillimeters) < 2.0 &&
               abs(heightMillimeters - other.heightMillimeters) < 2.0
    }
}

// MARK: - Thread-Safe Cache & Disk Persistence for Imported Page Template Images

final class PageTemplateImageCache {
    static let shared = PageTemplateImageCache()
    private let lock = NSLock()
    // V199 (#1): PER-SIZE-CLASS variant cache — the same architecture that makes live strokes
    // instant: strokes render into per-page layer caches that STAY in memory; bitmaps kept
    // dying because ONE decoded variant per asset got evicted-and-replaced whenever sidebar
    // (~480 px) and page view (~2048 px) alternated. Now each (asset, class) keeps its own
    // decoded image; classes NEVER replace each other.
    //   .thumb  ≤ 768 px  (sidebar tiles, library thumbnails)
    //   .screen ≤ 2600 px (page views, zoom pages, rotation export) — fixed 2048 px decode
    //   .full   original  (export, print, PNG persistence)
    enum VariantClass: Int {
        case thumb = 0
        case screen = 1
        case full = 2

        static func classify(maxPixel: CGFloat) -> VariantClass {
            // V201 (#1): requests above 2048 px become caller-sized `.full` decodes — the old
            // 2600 boundary forced every display request into the fixed 2048-px `.screen`
            // decode ("seit V200 wieder schlechtere Qualität" even at full-screen/zoom).
            if maxPixel <= 768 { return .thumb }
            if maxPixel <= 2048 { return .screen }
            return .full
        }

        /// Fixed decode size per class so ONE decode serves every request in the class.
        var decodePixel: CGFloat {
            switch self {
            case .thumb: return 640
            case .screen: return 2048
            case .full: return 0 // caller-sized / original
            }
        }
    }

    private var variants: [UUID: [Int: UIImage]] = [:] // id -> [VariantClass.rawValue: image]
    // LRU over (id, class) keys, least-recently-used FIRST. Keys: "\(uuid)-\(class)".
    private var lruOrder: [String] = []
    private var lruBytes: [String: Int] = [:]
    private var inFlight: [String: [(UIImage?) -> Void]] = [:]
    private let decodeQueue = DispatchQueue(label: "de.mertastudios.goodnotes.templateDecode",
                                            qos: .userInitiated, attributes: .concurrent)
    /// Pinned asset (active page): never evicted.
    private var pinnedID: UUID?

    /// V190 (#13): Optional lazy disk loader provided by `DocumentLibraryStore` so imported
    /// PDF / photo page backgrounds survive restarts without preloading at app startup.
    var externalDiskLoader: ((UUID) -> UIImage?)?
    /// V198 (#1): Optional raw file URL resolver (Assets dir) so decodes can be right-sized via
    /// ImageIO instead of full-res `UIImage(data:)` on the caller's thread.
    var externalDiskURLResolver: ((UUID) -> URL?)?

    private var customDirURL: URL? {
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = docs.appendingPathComponent("CustomPageTemplates", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    func store(_ image: UIImage, for id: UUID, persistToDisk: Bool = false) {
        // V200/V201 (#1): giant FULL originals must NEVER stay in RAM — a 6144-px imported
        // PDF page decodes to ~108 MB and a whole-document import piled them up until the
        // app was killed. V201 raises the ceiling 2048 -> 3072 px (zoomed pages keep their
        // crisp decode, "Qualität seit V200 schlechter"); bigger images are persisted to
        // disk and re-decoded on demand, and the 320 MB LRU budget bounds total RAM.
        let maxSide = max(image.size.width, image.size.height) * image.scale
        if maxSide <= 3072 {
            lock.lock()
            variants[id, default: [:]][VariantClass.full.rawValue] = image
            touchLocked(id, .full)
            evictLRUIfNeededLocked()
            lock.unlock()
        }
        if persistToDisk, let dir = customDirURL, let data = image.pngData() {
            let url = dir.appendingPathComponent("\(id.uuidString).png")
            try? data.write(to: url, options: .atomic)
        }
    }

    // MARK: - LRU bookkeeping (lock held)

    private func keyLocked(_ id: UUID, _ cls: VariantClass) -> String {
        // "#" separator — UUID strings contain "-" themselves.
        "\(id.uuidString)#\(cls.rawValue)"
    }

    private func touchLocked(_ id: UUID, _ cls: VariantClass) {
        let k = keyLocked(id, cls)
        lruOrder.removeAll { $0 == k }
        lruOrder.append(k)
    }

    private func insertLocked(_ img: UIImage, for id: UUID, _ cls: VariantClass) {
        let k = keyLocked(id, cls)
        if let old = variants[id]?[cls.rawValue] {
            lruBytes[k] = (lruBytes[k] ?? 0) - Self.byteCost(old)
        }
        variants[id, default: [:]][cls.rawValue] = img
        lruBytes[k] = (lruBytes[k] ?? 0) + Self.byteCost(img)
        touchLocked(id, cls)
        evictLRUIfNeededLocked()
    }

    private static func byteCost(_ img: UIImage) -> Int {
        if let cg = img.cgImage {
            return cg.width * cg.height * 4
        }
        return Int(img.size.width * img.scale) * Int(img.size.height * img.scale) * 4
    }

    private func pixelSize(_ img: UIImage) -> CGFloat {
        max(img.size.width * img.scale, img.size.height * img.scale)
    }

    /// V199 (#1): byte-budget eviction (320 MB) over (id, class) entries. The active page's
    /// asset is pinned and never evicted; entries reload lazily from disk otherwise.
    private func evictLRUIfNeededLocked() {
        var total = 0
        for (_, b) in lruBytes { total += b }
        let budget = 320 * 1024 * 1024
        var idx = 0
        while total > budget, idx < lruOrder.count {
            let k = lruOrder[idx]
            guard lruBytes[k] != nil else { idx += 1; continue }
            let parts = k.split(separator: "#")
            let idStr = parts.first.map(String.init) ?? ""
            let clsRaw = parts.last.flatMap { Int($0) } ?? 0
            let isPinned = pinnedID?.uuidString == idStr
            if isPinned {
                idx += 1
                continue
            }
            if let id = UUID(uuidString: idStr), let img = variants[id]?.removeValue(forKey: clsRaw) {
                total -= Self.byteCost(img)
            }
            lruBytes.removeValue(forKey: k)
            idx += 1
        }
        if idx > 0 {
            lruOrder.removeFirst(idx)
        }
    }

    /// V199 (#1): pin the ACTIVE page's asset so it can never be evicted mid-view.
    func pinActive(_ id: UUID?) {
        lock.lock()
        pinnedID = id
        lock.unlock()
    }

    // MARK: - Disk loading

    /// Resolves the on-disk file for an imported template image (CustomPageTemplates pool first,
    /// then the DocumentLibraryStore Assets pool) — WITHOUT decoding it.
    private func fileURL(for id: UUID) -> URL? {
        if let dir = customDirURL {
            let url = dir.appendingPathComponent("\(id.uuidString).png")
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        if let resolver = externalDiskURLResolver, let url = resolver(id) { return url }
        return nil
    }

    /// Decodes the file right-sized via ImageIO (bounded CPU + RAM).
    private func decodeRightSized(id: UUID, maxPixel: CGFloat) -> UIImage? {
        if let url = fileURL(for: id),
           let src = CGImageSourceCreateWithURL(url as CFURL, nil),
           let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [
               kCGImageSourceCreateThumbnailFromImageAlways: true,
               kCGImageSourceCreateThumbnailWithTransform: true,
               kCGImageSourceThumbnailMaxPixelSize: maxPixel,
           ] as CFDictionary) {
            return UIImage(cgImage: cg)
        }
        lock.lock()
        let loader = externalDiskLoader
        lock.unlock()
        if let full = loader?(id) {
            if pixelSize(full) > maxPixel * 1.25 {
                return ImageAssetStore.normalizeAndDownsample(full, maxDimension: maxPixel)
            }
            return full
        }
        return nil
    }

    /// Right-sized decode for a variant class. `.screen`/`.thumb` decode at fixed class sizes;
    /// `.full` decodes at `requestPixel` (or the original via `image(for:)`).
    private func decodeVariant(id: UUID, cls: VariantClass, requestPixel: CGFloat) -> UIImage? {
        let cap = cls.decodePixel > 0 ? cls.decodePixel : requestPixel
        return decodeRightSized(id: id, maxPixel: cap)
    }

    // MARK: - Public lookup

    /// ORIGINAL-resolution lookup (exports, print, asset persistence, image rotation). Never
    /// returns a downsampled variant. Safe to call from any thread (sync disk fallback —
    /// callers on export paths accept that).
    func image(for id: UUID?) -> UIImage? {
        guard let id else { return nil }
        lock.lock()
        if let hit = variants[id]?[VariantClass.full.rawValue] {
            touchLocked(id, .full)
            lock.unlock()
            return hit
        }
        // A decoded screen/thumb variant must NEVER satisfy an export request.
        lock.unlock()
        if let dir = customDirURL {
            let url = dir.appendingPathComponent("\(id.uuidString).png")
            if let data = try? Data(contentsOf: url), let img = UIImage(data: data) {
                lock.lock()
                insertLocked(img, for: id, .full)
                lock.unlock()
                return img
            }
        }
        lock.lock()
        let loader = externalDiskLoader
        lock.unlock()
        if let loaded = loader?(id) {
            lock.lock()
            insertLocked(loaded, for: id, .full)
            lock.unlock()
            return loaded
        }
        return nil
    }

    /// SYNC right-sized lookup for RENDER TARGETS (`PageTemplateRenderer.draw`, thumbnails).
    /// The request class decides the variant; classes never replace each other (V199 #1).
    func imageForDrawing(for id: UUID?, maxPixel: CGFloat) -> UIImage? {
        guard let id else { return nil }
        let cls = VariantClass.classify(maxPixel: maxPixel)
        lock.lock()
        if let hit = variants[id]?[cls.rawValue] {
            touchLocked(id, cls)
            lock.unlock()
            return hit
        }
        // Larger cached classes may be downscaled in-memory (cheap, bounded) — no disk I/O.
        if cls == .thumb, let bigger = variants[id]?[VariantClass.screen.rawValue] ?? variants[id]?[VariantClass.full.rawValue] {
            lock.unlock()
            let scaled = ImageAssetStore.normalizeAndDownsample(bigger, maxDimension: cls.decodePixel)
            lock.lock()
            insertLocked(scaled, for: id, cls)
            lock.unlock()
            return scaled
        }
        if cls == .screen, let full = variants[id]?[VariantClass.full.rawValue] {
            lock.unlock()
            let scaled = ImageAssetStore.normalizeAndDownsample(full, maxDimension: cls.decodePixel)
            lock.lock()
            insertLocked(scaled, for: id, cls)
            lock.unlock()
            return scaled
        }
        lock.unlock()
        guard let decoded = decodeVariant(id: id, cls: cls, requestPixel: maxPixel) else { return nil }
        lock.lock()
        insertLocked(decoded, for: id, cls)
        lock.unlock()
        return decoded
    }

    /// V199 (#1): best ALREADY-CACHED variant (largest class first) for progressive fill —
    /// the background view shows this instantly (thumb beats white) and upgrades when the
    /// async screen decode lands.
    func bestCachedVariant(for id: UUID?) -> UIImage? {
        guard let id else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if let full = variants[id]?[VariantClass.full.rawValue] { return full }
        if let screen = variants[id]?[VariantClass.screen.rawValue] { return screen }
        return variants[id]?[VariantClass.thumb.rawValue]
    }

    /// V200 (#1): prefetch the small variants (.thumb + .screen) of an asset into the cache so
    /// scrolling/refreshing imported pages NEVER waits for a decode. Called right after an
    /// import persisted the original to disk. Runs on the cache's decode queue.
    func prefetchVariants(for id: UUID) {
        for cls in [VariantClass.thumb, VariantClass.screen] {
            let k = keyLocked(id, cls)
            lock.lock()
            if variants[id]?[cls.rawValue] != nil || inFlight[k] != nil {
                lock.unlock()
                continue
            }
            inFlight[k] = []
            lock.unlock()
            decodeQueue.async { [weak self] in
                guard let self else { return }
                let decoded = self.decodeVariant(id: id, cls: cls, requestPixel: cls.decodePixel)
                self.lock.lock()
                if let decoded {
                    self.insertLocked(decoded, for: id, cls)
                }
                let waiters = self.inFlight.removeValue(forKey: k) ?? []
                self.lock.unlock()
                DispatchQueue.main.async {
                    for waiter in waiters { waiter(decoded) }
                }
            }
        }
    }

    /// ASYNC right-sized decode with SINGLE-FLIGHT per (id, class): concurrent requests for
    /// the same variant share ONE decode (the previous code re-decoded on every layout pass).
    /// `completion` is always called on the main queue (nil = image really unavailable).
    func bestImage(for id: UUID?, maxPixel: CGFloat,
                   completion: @escaping (UIImage?) -> Void) {
        guard let id else {
            DispatchQueue.main.async { completion(nil) }
            return
        }
        let cls = VariantClass.classify(maxPixel: maxPixel)
        lock.lock()
        if let hit = variants[id]?[cls.rawValue] {
            touchLocked(id, cls)
            lock.unlock()
            DispatchQueue.main.async { completion(hit) }
            return
        }
        let k = keyLocked(id, cls)
        if inFlight[k] != nil {
            inFlight[k]?.append(completion)
            lock.unlock()
            return
        }
        inFlight[k] = [completion]
        lock.unlock()
        decodeQueue.async { [weak self] in
            guard let self else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            let decoded = self.decodeVariant(id: id, cls: cls, requestPixel: maxPixel)
            self.lock.lock()
            if let decoded {
                self.insertLocked(decoded, for: id, cls)
            }
            let waiters = self.inFlight.removeValue(forKey: k) ?? []
            self.lock.unlock()
            DispatchQueue.main.async {
                for waiter in waiters { waiter(decoded) }
            }
        }
    }

    /// V199 (#1): async prefetch (single-flight, decode-queue QoS `.utility`-like via shared
    /// queue). Repeated calls are free — a request for an already-cached or in-flight variant
    /// is a no-op. Used to warm sidebar thumbs and neighbor-page screen variants.
    func warmUp(id: UUID?, maxPixel: CGFloat) {
        guard let id else { return }
        let cls = VariantClass.classify(maxPixel: maxPixel)
        lock.lock()
        if variants[id]?[cls.rawValue] != nil || inFlight[keyLocked(id, cls)] != nil {
            lock.unlock()
            return
        }
        lock.unlock()
        bestImage(for: id, maxPixel: maxPixel) { _ in }
    }

    func removePersisted(for id: UUID) {
        lock.lock()
        if let dict = variants.removeValue(forKey: id) {
            for (raw, img) in dict {
                lruBytes.removeValue(forKey: "\(id.uuidString)#\(raw)")
                _ = img
            }
        }
        lruOrder.removeAll { $0.hasPrefix(id.uuidString) }
        lock.unlock()
        if let dir = customDirURL {
            let url = dir.appendingPathComponent("\(id.uuidString).png")
            try? FileManager.default.removeItem(at: url)
        }
    }
}

// MARK: - Insert Position, Template Library Categories & Persistence (V106 #18)

enum PageInsertPosition: Int, CaseIterable {
    case beforeCurrent = 0
    case afterCurrent = 1
    case lastPage = 2
    /// V204 (#7c): immer als ERSTE SEITE (Umschlag-System).
    case firstPage = 3

    var title: String {
        switch self {
        case .beforeCurrent: return "Vor dieser"
        case .afterCurrent: return "Nach dieser"
        case .lastPage: return "Letzte Seite"
        case .firstPage: return "Erste Seite"
        }
    }

    func insertionIndex(activePageIndex: Int, pageCount: Int) -> Int {
        switch self {
        case .firstPage:
            return 0
        case .beforeCurrent:
            return max(0, min(pageCount, activePageIndex))
        case .afterCurrent:
            return max(0, min(pageCount, activePageIndex + 1))
        case .lastPage:
            return max(0, pageCount)
        }
    }
}

enum AddPageImportSource {
    case photoLibrary
    case scanDocuments
    case takePhoto
    case importFile
    case pasteboard
}

struct TemplateLibraryItem: Codable, Equatable, Hashable {
    let id: String
    var title: String
    var pattern: PageTemplatePattern
    var customImageID: UUID?
    var customWidthMM: Double?
    var customHeightMM: Double?
    /// V109 (#7): Dominant background color hex extracted from an imported template image.
    var dominantColorHex: String?

    var isCustomImported: Bool {
        pattern == .importedImage && customImageID != nil
    }

    static func builtIn(_ pattern: PageTemplatePattern) -> TemplateLibraryItem {
        TemplateLibraryItem(
            id: "builtin-\(pattern.rawValue)",
            title: pattern.title,
            pattern: pattern,
            customImageID: nil,
            customWidthMM: nil,
            customHeightMM: nil,
            dominantColorHex: nil)
    }

    func descriptor(size: PagePaperSize,
                    orientation: PageOrientation,
                    paperColor: PagePaperColor,
                    customWidthMM: Double,
                    customHeightMM: Double,
                    customColorHex: String?,
                    borderless: Bool = false,
                    lineWidthMultiplier: Double = 1.0) -> PageTemplateDescriptor {
        if let imgID = customImageID, pattern == .importedImage {
            let w = self.customWidthMM ?? customWidthMM
            let h = self.customHeightMM ?? customHeightMM
            let orient: PageOrientation = w > h ? .landscape : .portrait
            return PageTemplateDescriptor(
                paperSize: .custom,
                widthMillimeters: max(20, w),
                heightMillimeters: max(20, h),
                orientation: orient,
                pattern: .importedImage,
                paperColor: dominantColorHex != nil ? .custom : .white,
                importedImageID: imgID,
                customColorHex: dominantColorHex,
                customTitle: title,
                borderless: false,
                lineWidthMultiplier: 1.0)
        }
        return PageTemplateDescriptor.standard(
            size: size,
            orientation: orientation,
            pattern: pattern,
            paperColor: paperColor,
            customWidthMM: customWidthMM,
            customHeightMM: customHeightMM,
            customColorHex: customColorHex,
            borderless: borderless,
            lineWidthMultiplier: lineWidthMultiplier)
    }
}

struct TemplateCategory: Codable, Equatable, Hashable {
    let id: String
    var name: String
    var items: [TemplateLibraryItem]

    static func defaultCategories() -> [TemplateCategory] {
        [
            TemplateCategory(
                id: "cat-basics",
                name: "Grundlagen",
                items: [
                    .builtIn(.blank),
                    .builtIn(.dotted),
                    .builtIn(.squared),
                    .builtIn(.squaredLarge),
                    .builtIn(.lined),
                    .builtIn(.linedWide)
                ]),
            TemplateCategory(
                id: "cat-study",
                name: "Lernen & Schreiben",
                items: [
                    .builtIn(.cornell),
                    .builtIn(.twoColumn),
                    .builtIn(.threeColumn),
                    .builtIn(.todo),
                    .builtIn(.meetingNotes)
                ]),
            TemplateCategory(
                id: "cat-creative",
                name: "Fach & Kreativ",
                items: [
                    .builtIn(.millimeter),
                    .builtIn(.isometric),
                    .builtIn(.hexagonal),
                    .builtIn(.music),
                    .builtIn(.storyboard)
                ])
        ]
    }
}

final class PageTemplateStore {
    static let shared = PageTemplateStore()

    private let insertPositionKey = "GoodNotesV105.AddPageInsertPosition"
    private let recentTemplatesKey = "GoodNotesV105.RecentPageTemplates"
    private let categoriesKey = "GoodNotesV106.TemplateCategories"
    private let customColorHexKey = "GoodNotesV106.LastCustomPaperColorHex"
    private let maxPersistedRecents = 11
    private let maxDisplayedCards = 10

    var insertPosition: PageInsertPosition {
        get {
            let raw = UserDefaults.standard.object(forKey: insertPositionKey) as? Int
            let value = raw.flatMap(PageInsertPosition.init(rawValue:)) ?? .afterCurrent
            // V211 (#4): „Erste Seite" gibt es nicht mehr — alter Persistenzwert → „Nach aktueller".
            return value == .firstPage ? .afterCurrent : value
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: insertPositionKey)
        }
    }

    var lastCustomPaperColorHex: String {
        get { UserDefaults.standard.string(forKey: customColorHexKey) ?? "#EAF2F8" }
        set { UserDefaults.standard.set(newValue, forKey: customColorHexKey) }
    }

    private(set) var recentTemplates: [PageTemplateDescriptor] = []
    private(set) var categories: [TemplateCategory] = []

    private init() {
        load()
    }

    private func load() {
        if let data = UserDefaults.standard.data(forKey: recentTemplatesKey),
           let decoded = try? JSONDecoder().decode([PageTemplateDescriptor].self, from: data) {
            recentTemplates = Array(decoded.filter { !$0.isImported }.prefix(maxPersistedRecents))
        } else {
            recentTemplates = []
        }

        if let data = UserDefaults.standard.data(forKey: categoriesKey),
           let decoded = try? JSONDecoder().decode([TemplateCategory].self, from: data),
           !decoded.isEmpty {
            categories = decoded
            // V109 (#6): Non-destructively refresh built-in display titles ("Vokabelblatt",
            // "Millimeterpapier") and ensure new built-in "Hexagonalpapier" appears in "Fach & Kreativ".
            var migrated = false
            for cIdx in categories.indices {
                for iIdx in categories[cIdx].items.indices {
                    let item = categories[cIdx].items[iIdx]
                    if !item.isCustomImported && item.title != item.pattern.title {
                        categories[cIdx].items[iIdx].title = item.pattern.title
                        migrated = true
                    }
                }
            }
            let hasHex = categories.contains { cat in
                cat.items.contains { $0.pattern == .hexagonal }
            }
            if !hasHex {
                if let creativeIdx = categories.firstIndex(where: { $0.id == "cat-creative" }) {
                    let insertPos = min(2, categories[creativeIdx].items.count)
                    categories[creativeIdx].items.insert(.builtIn(.hexagonal), at: insertPos)
                    migrated = true
                }
            }
            if migrated { saveCategories() }
        } else {
            categories = TemplateCategory.defaultCategories()
        }
    }

    private func saveRecents() {
        let filtered = Array(recentTemplates.filter { !$0.isImported }.prefix(maxPersistedRecents))
        if let data = try? JSONEncoder().encode(filtered) {
            UserDefaults.standard.set(data, forKey: recentTemplatesKey)
        }
    }

    private func saveCategories() {
        if let data = try? JSONEncoder().encode(categories) {
            UserDefaults.standard.set(data, forKey: categoriesKey)
        }
    }

    func recordUsed(_ template: PageTemplateDescriptor) {
        guard !template.isImported else { return }
        recentTemplates.removeAll { $0.matchesForRecommendation(template) }
        recentTemplates.insert(template, at: 0)
        if recentTemplates.count > maxPersistedRecents {
            recentTemplates = Array(recentTemplates.prefix(maxPersistedRecents))
        }
        saveRecents()
    }

    // MARK: Category & Custom Template Editing API (V106 #18)

    @discardableResult
    func addCategory(name: String) -> TemplateCategory {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cat = TemplateCategory(id: "cat-\(UUID().uuidString)",
                                   name: clean.isEmpty ? "Neue Kategorie" : clean,
                                   items: [])
        categories.append(cat)
        saveCategories()
        return cat
    }

    func renameCategory(id: String, to newName: String) {
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let idx = categories.firstIndex(where: { $0.id == id }) else { return }
        categories[idx].name = clean
        saveCategories()
    }

    func deleteCategory(id: String) {
        guard let idx = categories.firstIndex(where: { $0.id == id }) else { return }
        for item in categories[idx].items {
            if let imgID = item.customImageID {
                PageTemplateImageCache.shared.removePersisted(for: imgID)
            }
        }
        categories.remove(at: idx)
        if categories.isEmpty {
            categories = TemplateCategory.defaultCategories()
        }
        saveCategories()
    }

    func moveCategory(id: String, delta: Int) {
        guard let idx = categories.firstIndex(where: { $0.id == id }) else { return }
        let target = max(0, min(categories.count - 1, idx + delta))
        guard target != idx else { return }
        let item = categories.remove(at: idx)
        categories.insert(item, at: target)
        saveCategories()
    }

    func moveCategory(from sourceIndex: Int, to destIndex: Int) {
        guard categories.indices.contains(sourceIndex),
              destIndex >= 0, destIndex < categories.count,
              sourceIndex != destIndex else { return }
        let cat = categories.remove(at: sourceIndex)
        categories.insert(cat, at: destIndex)
        saveCategories()
    }

    var isAtDefaultState: Bool {
        categories == TemplateCategory.defaultCategories()
    }

    func deleteSelected(categoryIDs: Set<String>,
                        itemsByCategory: [String: Set<String>]) {
        for cat in categories where categoryIDs.contains(cat.id) {
            for item in cat.items {
                if let imgID = item.customImageID {
                    PageTemplateImageCache.shared.removePersisted(for: imgID)
                }
            }
        }
        categories.removeAll { categoryIDs.contains($0.id) }
        for idx in categories.indices {
            let cid = categories[idx].id
            guard let itemIDs = itemsByCategory[cid], !itemIDs.isEmpty else { continue }
            for item in categories[idx].items where itemIDs.contains(item.id) {
                if let imgID = item.customImageID {
                    PageTemplateImageCache.shared.removePersisted(for: imgID)
                }
            }
            categories[idx].items.removeAll { itemIDs.contains($0.id) }
        }
        saveCategories()
    }

    func deleteTemplate(itemID: String, inCategory categoryID: String) {
        guard let cIdx = categories.firstIndex(where: { $0.id == categoryID }),
              let iIdx = categories[cIdx].items.firstIndex(where: { $0.id == itemID }) else { return }
        let removed = categories[cIdx].items.remove(at: iIdx)
        if let imgID = removed.customImageID {
            PageTemplateImageCache.shared.removePersisted(for: imgID)
        }
        saveCategories()
    }

    func moveTemplate(itemID: String, inCategory categoryID: String, delta: Int) {
        guard let cIdx = categories.firstIndex(where: { $0.id == categoryID }),
              let iIdx = categories[cIdx].items.firstIndex(where: { $0.id == itemID }) else { return }
        let target = max(0, min(categories[cIdx].items.count - 1, iIdx + delta))
        guard target != iIdx else { return }
        let item = categories[cIdx].items.remove(at: iIdx)
        categories[cIdx].items.insert(item, at: target)
        saveCategories()
    }

    func moveTemplate(itemID: String, fromCategory sourceID: String, toCategory destID: String,
                      atIndex destIndex: Int? = nil) {
        guard let sIdx = categories.firstIndex(where: { $0.id == sourceID }),
              let dIdx = categories.firstIndex(where: { $0.id == destID }),
              let iIdx = categories[sIdx].items.firstIndex(where: { $0.id == itemID }) else { return }
        let item = categories[sIdx].items.remove(at: iIdx)
        let insertIdx: Int
        if let destIndex {
            insertIdx = max(0, min(categories[dIdx].items.count, destIndex))
        } else {
            insertIdx = categories[dIdx].items.count
        }
        categories[dIdx].items.insert(item, at: insertIdx)
        saveCategories()
    }

    func renameTemplate(itemID: String, inCategory categoryID: String, to newTitle: String) {
        let clean = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty,
              let cIdx = categories.firstIndex(where: { $0.id == categoryID }),
              let iIdx = categories[cIdx].items.firstIndex(where: { $0.id == itemID }) else { return }
        categories[cIdx].items[iIdx].title = clean
        saveCategories()
    }

    @discardableResult
    func addCustomTemplate(image: UIImage,
                           title: String,
                           physicalMM: CGSize? = nil,
                           dominantColorHex: String? = nil,
                           toCategory categoryID: String?) -> TemplateLibraryItem {
        let desc = PageTemplateDescriptor.importedImage(image: image, physicalMillimeters: physicalMM)
        let imgID = desc.importedImageID ?? UUID()
        PageTemplateImageCache.shared.store(image, for: imgID, persistToDisk: true)
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedDomHex = dominantColorHex ?? PaperHexColor.hexString(from: PageTemplateRenderer.dominantColor(of: image))
        let item = TemplateLibraryItem(
            id: "custom-\(imgID.uuidString)",
            title: clean.isEmpty ? "Eigene Vorlage" : clean,
            pattern: .importedImage,
            customImageID: imgID,
            customWidthMM: desc.widthMillimeters,
            customHeightMM: desc.heightMillimeters,
            dominantColorHex: resolvedDomHex)
        if let cid = categoryID, let cIdx = categories.firstIndex(where: { $0.id == cid }) {
            categories[cIdx].items.append(item)
        } else if !categories.isEmpty {
            categories[0].items.append(item)
        } else {
            categories = TemplateCategory.defaultCategories()
            categories[0].items.append(item)
        }
        saveCategories()
        return item
    }

    func resetCategoriesToDefault() {
        for cat in categories {
            for item in cat.items {
                if let imgID = item.customImageID {
                    PageTemplateImageCache.shared.removePersisted(for: imgID)
                }
            }
        }
        categories = TemplateCategory.defaultCategories()
        saveCategories()
    }

    struct RecommendationCard {
        let title: String
        let subtitle: String
        let template: PageTemplateDescriptor
        let isCurrent: Bool
    }

    func recommendedCards(forCurrent current: PageTemplateDescriptor) -> [RecommendationCard] {
        var result: [RecommendationCard] = [
            RecommendationCard(
                title: "Aktuelle Vorlage",
                subtitle: current.sizeSubtitle,
                template: current,
                isCurrent: true)
        ]

        var seen: [PageTemplateDescriptor] = [current]

        for item in recentTemplates where !item.isImported {
            if seen.contains(where: { $0.matchesForRecommendation(item) }) { continue }
            result.append(RecommendationCard(
                title: item.displayTitle,
                subtitle: item.sizeSubtitle,
                template: item,
                isCurrent: false))
            seen.append(item)
            if result.count >= maxDisplayedCards { return result }
        }

        // V224 (#2): „Beim Öffnen von ‚Seite hinzufügen' unter ‚Empfohlen' auch
        // Umschläge merken … genau wie bei Papier sollen da einfach die kürzlichen
        // Sachen sein und unverändert beim Klick hinzufügen." — zuletzt benutzte
        // Umschläge werden als SEITEN-Vorlagen eingefügt (exakt wie der Umschlag-
        // Anwendungs-Pfad: gerendertes Cover-Bild als importiertes Bild-Template).
        for cover in CoverTemplateStore.shared.recentCovers
        where !cover.isNoCover && result.count < maxDisplayedCards {
            guard let img = CoverTemplateRenderer.renderNotebookCoverImage(
                for: cover, longEdgePixels: 900) else { continue }
            let template = PageTemplateDescriptor.importedImage(
                image: img, customTitle: cover.title)
            if seen.contains(where: { $0.matchesForRecommendation(template) }) { continue }
            result.append(RecommendationCard(
                title: cover.title,
                subtitle: template.sizeSubtitle,
                template: template,
                isCurrent: false))
            seen.append(template)
        }

        let fallbackSize: PagePaperSize = current.paperSize
        let fallbackColor: PagePaperColor = current.isImported ? .white : current.paperColor
        let defaults: [PageTemplatePattern] = [.squared, .lined, .dotted, .blank]
        for pat in defaults where result.count < 3 {
            let candidate = PageTemplateDescriptor(
                paperSize: fallbackSize,
                widthMillimeters: current.widthMillimeters,
                heightMillimeters: current.heightMillimeters,
                orientation: current.orientation,
                pattern: pat,
                paperColor: fallbackColor,
                importedImageID: nil,
                customColorHex: current.customColorHex,
                customTitle: nil)
            if seen.contains(where: { $0.matchesForRecommendation(candidate) }) { continue }
            result.append(RecommendationCard(
                title: candidate.displayTitle,
                subtitle: candidate.sizeSubtitle,
                template: candidate,
                isCurrent: false))
            seen.append(candidate)
        }

        return Array(result.prefix(maxDisplayedCards))
    }
}

// MARK: - Crisp Hairline Vector + Imported-Image Page Template Renderer (V106 #18)

enum PageTemplateRenderer {
    /// V109 (#7): Extracts the dominant paper/background color from an imported template image
    /// via fast quantized histogram sampling over a 36×36 downsampled RGBA buffer.
    static func dominantColor(of image: UIImage) -> UIColor {
        guard let cg = image.cgImage else { return .white }
        let side = 36
        var pixels = [UInt8](repeating: 255, count: side * side * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return .white
        }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))

        // Quantize to 5-bit channels (32 levels/channel) and pick the highest-frequency bucket
        // (slightly weighting edge pixels where paper background dominates over printed grids).
        struct Bucket {
            var weight: Int = 0
            var rSum: Int = 0
            var gSum: Int = 0
            var bSum: Int = 0
        }
        var buckets: [Int: Bucket] = [:]
        for y in 0..<side {
            for x in 0..<side {
                let offset = (y * side + x) * 4
                let a = Int(pixels[offset + 3])
                guard a > 32 else { continue }
                let r = Int(pixels[offset])
                let g = Int(pixels[offset + 1])
                let b = Int(pixels[offset + 2])
                let key = ((r >> 3) << 10) | ((g >> 3) << 5) | (b >> 3)
                let isBorder = (x < 4 || x >= side - 4 || y < 4 || y >= side - 4)
                let w = isBorder ? 2 : 1
                var entry = buckets[key] ?? Bucket()
                entry.weight += w
                entry.rSum += r * w
                entry.gSum += g * w
                entry.bSum += b * w
                buckets[key] = entry
            }
        }
        guard let winner = buckets.values.max(by: { $0.weight < $1.weight }), winner.weight > 0 else {
            return .white
        }
        let rf = CGFloat(winner.rSum) / CGFloat(winner.weight * 255)
        let gf = CGFloat(winner.gSum) / CGFloat(winner.weight * 255)
        let bf = CGFloat(winner.bSum) / CGFloat(winner.weight * 255)
        return UIColor(red: rf, green: gf, blue: bf, alpha: 1.0)
    }

    // MARK: - V234 (#7c): Handschrift-Übungsblatt (Querformat-Tutorial)

    /// Ziel-Zeichen des Übungsblatts in Schreibreihenfolge: alle Groß-/Klein-
    /// buchstaben, besondere Buchstaben (Umlaute + ß), Ziffern und typische
    /// Satz-/Sonderzeichen — bewusst ohne exotische Unicode-Zeichen.
    static let handwritingPracticeCharacters: [Character] = {
        var chars: [Character] = []
        chars += "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
        chars += "abcdefghijklmnopqrstuvwxyz"
        chars += "ÄÖÜäöüß"
        chars += "0123456789"
        chars += ".,!?:;()„“'–…"
        return chars
    }()

    struct HandwritingPracticeLayout {
        var cols: Int
        var rows: Int
        /// Feld-Rechtecke in Millimetern (Ursprung = Seiten-Oberkante links), zeilenweise.
        var cellRectsMM: [CGRect]
        /// Unterkante des Kopfbereichs (Titel + Anweisung) in mm.
        var headerBottomMM: CGFloat
        var sidePadMM: CGFloat
        var topPadMM: CGFloat
    }

    /// Gemeinsames Layout für Renderer UND Glyphen-Extraktion beim
    /// „Fertig stellen“ — beide müssen exakt dieselben Feld-Geometrien sehen.
    static func handwritingPracticeLayout(widthMM: CGFloat, heightMM: CGFloat) -> HandwritingPracticeLayout {
        let sidePad: CGFloat = 8
        let topPad: CGFloat = 6
        let bottomPad: CGFloat = 6
        // Kopf: Titelzeile (10 mm) + Anweisung (12 mm) + Abstand (4 mm).
        let headerBottom: CGFloat = topPad + 10 + 12 + 4
        let gridW = max(40, widthMM - sidePad * 2)
        let gridH = max(30, heightMM - headerBottom - bottomPad)
        let gap: CGFloat = 1.6
        let cols = max(5, min(14, Int((gridW / 17.5).rounded())))
        let rows = max(1, Int(ceil(Double(handwritingPracticeCharacters.count) / Double(cols))))
        let cellW = (gridW - gap * CGFloat(cols - 1)) / CGFloat(cols)
        let cellH = max(6, (gridH - gap * CGFloat(rows - 1)) / CGFloat(rows))
        var rects: [CGRect] = []
        rects.reserveCapacity(cols * rows)
        for r in 0..<rows {
            for c in 0..<cols {
                let x = sidePad + CGFloat(c) * (cellW + gap)
                let y = headerBottom + CGFloat(r) * (cellH + gap)
                rects.append(CGRect(x: x, y: y, width: cellW, height: cellH))
            }
        }
        return HandwritingPracticeLayout(cols: cols, rows: rows, cellRectsMM: rects,
                                         headerBottomMM: headerBottom, sidePadMM: sidePad, topPadMM: topPad)
    }

    static func draw(template: PageTemplateDescriptor, in ctx: CGContext, frame: CGRect) {
        guard frame.width > 1, frame.height > 1 else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: frame)

        // 1. Base paper sheet color (supports Weiß, Creme, Dunkel, AND custom hex!)
        ctx.setFillColor(template.resolvedPaperUIColor.cgColor)
        ctx.fill(frame)

        // 2. Imported page-template background — V198 (#1): decode right-sized for the actual
        // destination pixels (CTM-aware): thumbnails decode tiny, exports at export resolution.
        // The old unconditional full-res lookup made every thumbnail render swallow a full decode.
        if template.pattern == .importedImage {
            let ctmScale = max(hypot(ctx.ctm.a, ctx.ctm.b), hypot(ctx.ctm.c, ctx.ctm.d))
            let destPixel = max(256, min(8192, max(frame.width, frame.height) * max(1, ctmScale) * 1.5))
            if let img = PageTemplateImageCache.shared.imageForDrawing(
                for: template.importedImageID, maxPixel: destPixel) {
                UIGraphicsPushContext(ctx)
                img.draw(in: frame)
                UIGraphicsPopContext()
                return
            }
        }

        guard template.pattern != .blank else { return }

        let widthMM = max(20.0, template.widthMillimeters)
        let heightMM = max(20.0, template.heightMillimeters)
        let ptsPerMMX = frame.width / CGFloat(widthMM)
        let ptsPerMMY = frame.height / CGFloat(heightMM)
        let ptsPerMM = (ptsPerMMX + ptsPerMMY) * 0.5
        // V106 (#18) / V109 (#7): Uniform `"Dicke der Linien"` multiplier (0.1 – 2.0, default 1.0)
        // applied across all lines and dots on every surface!
        let thicknessScale = CGFloat(max(0.1, min(2.0, template.lineWidthMultiplier)))
        let isTinyPreview = frame.width < 150
        let baseHair = isTinyPreview
            ? max(0.32, min(0.55, ptsPerMM * 0.14))
            : max(0.42, ptsPerMM * 0.145)
        let hair = max(0.12, baseHair * thicknessScale)
        let baseLine = template.resolvedLineUIColor
        let lineColor = baseLine.cgColor
        let softLineColor = baseLine.withAlphaComponent(baseLine.cgColor.alpha * 0.55).cgColor
        // V109 (#6): Every Lernen & Schreiben accent line uses the exact same normal gray (`lineColor`).
        let subtleDividerColor = lineColor

        ctx.setShouldAntialias(true)
        ctx.setAllowsAntialiasing(true)
        ctx.setLineCap(.butt)

        switch template.pattern {
        case .blank, .importedImage:
            break

        case .dotted:
            // V109 (#6): Push dots close to the edges (no large page margin) while centering cleanly.
            let stepMM: CGFloat = 5.0
            let minEdgeMM: CGFloat = 1.8
            let cols = max(1, Int(floor((CGFloat(widthMM) - minEdgeMM * 2) / stepMM)))
            let rows = max(1, Int(floor((CGFloat(heightMM) - minEdgeMM * 2) / stepMM)))
            let spanW = CGFloat(cols) * stepMM
            let spanH = CGFloat(rows) * stepMM
            let originXMM = (CGFloat(widthMM) - spanW) * 0.5
            let originYMM = (CGFloat(heightMM) - spanH) * 0.5
            let baseRadius = isTinyPreview
                ? max(0.38, min(0.65, ptsPerMM * 0.18))
                : max(0.50, ptsPerMM * 0.19)
            let r = max(0.16, baseRadius * thicknessScale)
            ctx.setFillColor(baseLine.withAlphaComponent(min(0.62, baseLine.cgColor.alpha * 1.25)).cgColor)
            for row in 0...rows {
                let py = frame.minY + (originYMM + CGFloat(row) * stepMM) * ptsPerMMY
                for col in 0...cols {
                    let px = frame.minX + (originXMM + CGFloat(col) * stepMM) * ptsPerMMX
                    ctx.fillEllipse(in: CGRect(x: px - r, y: py - r, width: r * 2, height: r * 2))
                }
            }

        case .squared, .squaredLarge:
            let stepMM: CGFloat = template.pattern == .squared ? 5.0 : 7.0
            ctx.setStrokeColor(lineColor)
            ctx.setLineWidth(hair)
            if template.borderless {
                // V109 (#7): "Ohne Rand" ON -> start directly at top-left (0, 0), clipping right/bottom.
                var xMM: CGFloat = 0
                while xMM <= CGFloat(widthMM) + 0.01 {
                    let px = frame.minX + xMM * ptsPerMMX
                    ctx.move(to: CGPoint(x: px, y: frame.minY))
                    ctx.addLine(to: CGPoint(x: px, y: frame.maxY))
                    xMM += stepMM
                }
                var yMM: CGFloat = 0
                while yMM <= CGFloat(heightMM) + 0.01 {
                    let py = frame.minY + yMM * ptsPerMMY
                    ctx.move(to: CGPoint(x: frame.minX, y: py))
                    ctx.addLine(to: CGPoint(x: frame.maxX, y: py))
                    yMM += stepMM
                }
            } else {
                // V109 (#6): Center whole grid squares symmetrically with ~1.5-square margin on all edges
                // (never any clipped half-squares on the right or bottom!).
                let targetMarginMM = stepMM * 1.5
                let cols = max(1, Int(floor((CGFloat(widthMM) - 2 * targetMarginMM) / stepMM)))
                let rows = max(1, Int(floor((CGFloat(heightMM) - 2 * targetMarginMM) / stepMM)))
                let gridWMM = CGFloat(cols) * stepMM
                let gridHMM = CGFloat(rows) * stepMM
                let originXMM = (CGFloat(widthMM) - gridWMM) * 0.5
                let originYMM = (CGFloat(heightMM) - gridHMM) * 0.5
                let startX = frame.minX + originXMM * ptsPerMMX
                let endX = frame.minX + (originXMM + gridWMM) * ptsPerMMX
                let startY = frame.minY + originYMM * ptsPerMMY
                let endY = frame.minY + (originYMM + gridHMM) * ptsPerMMY
                for col in 0...cols {
                    let px = frame.minX + (originXMM + CGFloat(col) * stepMM) * ptsPerMMX
                    ctx.move(to: CGPoint(x: px, y: startY))
                    ctx.addLine(to: CGPoint(x: px, y: endY))
                }
                for row in 0...rows {
                    let py = frame.minY + (originYMM + CGFloat(row) * stepMM) * ptsPerMMY
                    ctx.move(to: CGPoint(x: startX, y: py))
                    ctx.addLine(to: CGPoint(x: endX, y: py))
                }
            }
            ctx.strokePath()

        case .lined, .linedWide:
            // V109 (#6): Red left margin line removed; V109 (#7): "Ohne Rand" spans full left-to-right
            // width while preserving the top header space before the first ruled line.
            let stepMM: CGFloat = template.pattern == .lined ? 7.0 : 9.0
            let topMarginMM: CGFloat = min(20.0, CGFloat(heightMM) * 0.11)
            let sideMarginMM: CGFloat = template.borderless ? 0.0 : min(10.0, CGFloat(widthMM) * 0.07)
            let bottomMarginMM: CGFloat = template.borderless ? 0.0 : 8.0
            let startX = frame.minX + sideMarginMM * ptsPerMMX
            let endX = frame.maxX - sideMarginMM * ptsPerMMX
            ctx.setStrokeColor(lineColor)
            ctx.setLineWidth(hair)
            var yMM = topMarginMM
            while yMM <= CGFloat(heightMM) - bottomMarginMM + 0.01 {
                let py = frame.minY + yMM * ptsPerMMY
                ctx.move(to: CGPoint(x: startX, y: py))
                ctx.addLine(to: CGPoint(x: endX, y: py))
                yMM += stepMM
            }
            ctx.strokePath()

        case .cornell:
            let headerY = frame.minY + frame.height * 0.12
            let summaryY = frame.minY + frame.height * 0.84
            let cueX = frame.minX + frame.width * 0.30
            let sidePad = frame.width * 0.055
            ctx.setStrokeColor(lineColor)
            ctx.setLineWidth(hair)
            let stepPts = max(3.5, 7.0 * ptsPerMMY)
            var y = headerY + stepPts
            while y < summaryY - 2 {
                ctx.move(to: CGPoint(x: cueX + max(2, 3 * ptsPerMMX), y: y))
                ctx.addLine(to: CGPoint(x: frame.maxX - sidePad, y: y))
                y += stepPts
            }
            var sy = summaryY + stepPts
            while sy < frame.maxY - sidePad {
                ctx.move(to: CGPoint(x: frame.minX + sidePad, y: sy))
                ctx.addLine(to: CGPoint(x: frame.maxX - sidePad, y: sy))
                sy += stepPts
            }
            ctx.strokePath()
            // V109 (#6): Normal gray divider lines (no red lines in Lernen & Schreiben).
            ctx.setStrokeColor(subtleDividerColor)
            ctx.setLineWidth(max(0.18, hair * 1.45))
            ctx.move(to: CGPoint(x: frame.minX + sidePad, y: headerY))
            ctx.addLine(to: CGPoint(x: frame.maxX - sidePad, y: headerY))
            ctx.move(to: CGPoint(x: frame.minX + sidePad, y: summaryY))
            ctx.addLine(to: CGPoint(x: frame.maxX - sidePad, y: summaryY))
            ctx.move(to: CGPoint(x: cueX, y: headerY))
            ctx.addLine(to: CGPoint(x: cueX, y: summaryY))
            ctx.strokePath()

        case .twoColumn:
            // V109 (#6): "Vokabelblatt" — normal gray center divider line.
            let sidePad = frame.width * 0.06
            let topPad = frame.height * 0.10
            let bottomPad = frame.height * 0.06
            let gutter = frame.width * 0.045
            let colW = (frame.width - sidePad * 2 - gutter) * 0.5
            let stepPts = max(3.5, 7.0 * ptsPerMMY)
            ctx.setStrokeColor(lineColor)
            ctx.setLineWidth(hair)
            var y = frame.minY + topPad
            while y <= frame.maxY - bottomPad {
                ctx.move(to: CGPoint(x: frame.minX + sidePad, y: y))
                ctx.addLine(to: CGPoint(x: frame.minX + sidePad + colW, y: y))
                let rightX = frame.minX + sidePad + colW + gutter
                ctx.move(to: CGPoint(x: rightX, y: y))
                ctx.addLine(to: CGPoint(x: rightX + colW, y: y))
                y += stepPts
            }
            ctx.strokePath()
            ctx.setStrokeColor(subtleDividerColor)
            ctx.setLineWidth(max(0.16, hair * 1.2))
            ctx.move(to: CGPoint(x: frame.midX, y: frame.minY + topPad * 0.72))
            ctx.addLine(to: CGPoint(x: frame.midX, y: frame.maxY - bottomPad))
            ctx.strokePath()

        case .threeColumn:
            let sidePad = frame.width * 0.055
            let headerY = frame.minY + frame.height * 0.11
            let bottomPad = frame.height * 0.06
            let usableW = frame.width - sidePad * 2
            let colW = usableW / 3.0
            let stepPts = max(3.5, 7.5 * ptsPerMMY)
            ctx.setStrokeColor(lineColor)
            ctx.setLineWidth(hair)
            var y = headerY + stepPts
            while y <= frame.maxY - bottomPad {
                ctx.move(to: CGPoint(x: frame.minX + sidePad, y: y))
                ctx.addLine(to: CGPoint(x: frame.maxX - sidePad, y: y))
                y += stepPts
            }
            ctx.strokePath()
            ctx.setStrokeColor(subtleDividerColor)
            ctx.setLineWidth(max(0.18, hair * 1.35))
            ctx.move(to: CGPoint(x: frame.minX + sidePad, y: headerY))
            ctx.addLine(to: CGPoint(x: frame.maxX - sidePad, y: headerY))
            for col in 1...2 {
                let cx = frame.minX + sidePad + CGFloat(col) * colW
                ctx.move(to: CGPoint(x: cx, y: frame.minY + frame.height * 0.06))
                ctx.addLine(to: CGPoint(x: cx, y: frame.maxY - bottomPad))
            }
            ctx.strokePath()

        case .todo:
            let stepMM: CGFloat = 9.0
            let topMarginMM: CGFloat = min(20.0, CGFloat(heightMM) * 0.11)
            let leftMarginMM: CGFloat = min(11.0, CGFloat(widthMM) * 0.08)
            let boxSize = max(2.6, 4.0 * ptsPerMM)
            let headerY = frame.minY + max(8, (topMarginMM - 5.5) * ptsPerMMY)
            ctx.setStrokeColor(subtleDividerColor)
            ctx.setLineWidth(max(0.18, hair * 1.35))
            ctx.move(to: CGPoint(x: frame.minX + leftMarginMM * ptsPerMMX, y: headerY))
            ctx.addLine(to: CGPoint(x: frame.maxX - leftMarginMM * ptsPerMMX, y: headerY))
            ctx.strokePath()
            ctx.setStrokeColor(lineColor)
            ctx.setLineWidth(hair)
            var yMM = topMarginMM + 2.0
            while yMM <= CGFloat(heightMM) - 9.0 {
                let py = frame.minY + yMM * ptsPerMMY
                let bx = frame.minX + leftMarginMM * ptsPerMMX
                let boxRect = CGRect(x: bx, y: py - boxSize * 0.80, width: boxSize, height: boxSize)
                let boxPath = UIBezierPath(roundedRect: boxRect, cornerRadius: max(0.8, boxSize * 0.24))
                ctx.addPath(boxPath.cgPath)
                let lineStart = boxRect.maxX + max(2.2, 2.5 * ptsPerMMX)
                ctx.move(to: CGPoint(x: lineStart, y: py))
                ctx.addLine(to: CGPoint(x: frame.maxX - leftMarginMM * ptsPerMMX, y: py))
                yMM += stepMM
            }
            ctx.strokePath()

        case .meetingNotes:
            let pad = frame.width * 0.06
            let headerTop = frame.minY + frame.height * 0.055
            let headerBottom = frame.minY + frame.height * 0.165
            let splitX = frame.minX + frame.width * 0.64
            let bottomY = frame.maxY - frame.height * 0.06
            ctx.setStrokeColor(subtleDividerColor)
            ctx.setLineWidth(max(0.18, hair * 1.35))
            let headerRect = CGRect(x: frame.minX + pad, y: headerTop,
                                    width: frame.width - pad * 2, height: headerBottom - headerTop)
            ctx.addPath(UIBezierPath(roundedRect: headerRect, cornerRadius: max(2, 2.5 * ptsPerMM)).cgPath)
            ctx.move(to: CGPoint(x: splitX, y: headerBottom + max(3, 3 * ptsPerMMY)))
            ctx.addLine(to: CGPoint(x: splitX, y: bottomY))
            ctx.strokePath()
            let stepPts = max(3.5, 7.5 * ptsPerMMY)
            let boxSize = max(2.2, 3.3 * ptsPerMM)
            ctx.setStrokeColor(lineColor)
            ctx.setLineWidth(hair)
            var y = headerBottom + max(6, 7.5 * ptsPerMMY)
            while y <= bottomY {
                ctx.move(to: CGPoint(x: frame.minX + pad, y: y))
                ctx.addLine(to: CGPoint(x: splitX - max(3, 3.5 * ptsPerMMX), y: y))
                let bx = splitX + max(3, 3.5 * ptsPerMMX)
                let boxRect = CGRect(x: bx, y: y - boxSize * 0.78, width: boxSize, height: boxSize)
                ctx.addPath(UIBezierPath(roundedRect: boxRect, cornerRadius: max(0.7, boxSize * 0.22)).cgPath)
                ctx.move(to: CGPoint(x: boxRect.maxX + max(2, 2 * ptsPerMMX), y: y))
                ctx.addLine(to: CGPoint(x: frame.maxX - pad, y: y))
                y += stepPts
            }
            ctx.strokePath()

        case .millimeter:
            // V109 (#6, #7): "Millimeterpapier" — centered whole 10mm major squares with ~1.5-unit
            // margin when `borderless == false`, OR edge-to-edge starting at (0, 0) when `borderless == true`.
            let show1mm = ptsPerMM >= 2.2
            let fineStep: CGFloat = show1mm ? 1.0 : (isTinyPreview ? 5.0 : 2.5)
            let majorStep: CGFloat = 10.0

            let originXMM: CGFloat
            let originYMM: CGFloat
            let spanWMM: CGFloat
            let spanHMM: CGFloat
            if template.borderless {
                originXMM = 0
                originYMM = 0
                spanWMM = CGFloat(widthMM)
                spanHMM = CGFloat(heightMM)
            } else {
                let targetMarginMM = min(majorStep * 1.5, min(CGFloat(widthMM), CGFloat(heightMM)) * 0.14)
                let cols = max(1, Int(floor((CGFloat(widthMM) - 2 * targetMarginMM) / majorStep)))
                let rows = max(1, Int(floor((CGFloat(heightMM) - 2 * targetMarginMM) / majorStep)))
                spanWMM = CGFloat(cols) * majorStep
                spanHMM = CGFloat(rows) * majorStep
                originXMM = (CGFloat(widthMM) - spanWMM) * 0.5
                originYMM = (CGFloat(heightMM) - spanHMM) * 0.5
            }

            let startX = frame.minX + originXMM * ptsPerMMX
            let endX = frame.minX + (originXMM + spanWMM) * ptsPerMMX
            let startY = frame.minY + originYMM * ptsPerMMY
            let endY = frame.minY + (originYMM + spanHMM) * ptsPerMMY

            ctx.setStrokeColor(softLineColor)
            ctx.setLineWidth(max(0.10, hair * 0.55))
            var dxMM: CGFloat = 0
            while dxMM <= spanWMM + 0.01 {
                let px = frame.minX + (originXMM + dxMM) * ptsPerMMX
                ctx.move(to: CGPoint(x: px, y: startY))
                ctx.addLine(to: CGPoint(x: px, y: endY))
                dxMM += fineStep
            }
            var dyMM: CGFloat = 0
            while dyMM <= spanHMM + 0.01 {
                let py = frame.minY + (originYMM + dyMM) * ptsPerMMY
                ctx.move(to: CGPoint(x: startX, y: py))
                ctx.addLine(to: CGPoint(x: endX, y: py))
                dyMM += fineStep
            }
            ctx.strokePath()

            // Major 10mm grid
            ctx.setStrokeColor(lineColor)
            ctx.setLineWidth(max(0.16, hair * 1.15))
            dxMM = 0
            while dxMM <= spanWMM + 0.01 {
                let px = frame.minX + (originXMM + dxMM) * ptsPerMMX
                ctx.move(to: CGPoint(x: px, y: startY))
                ctx.addLine(to: CGPoint(x: px, y: endY))
                dxMM += majorStep
            }
            dyMM = 0
            while dyMM <= spanHMM + 0.01 {
                let py = frame.minY + (originYMM + dyMM) * ptsPerMMY
                ctx.move(to: CGPoint(x: startX, y: py))
                ctx.addLine(to: CGPoint(x: endX, y: py))
                dyMM += majorStep
            }
            ctx.strokePath()

        case .isometric:
            // V109 (#6): Edge-to-edge directly from the page border (no margin).
            let sideMM: CGFloat = isTinyPreview ? 10.0 : 7.0
            let dx = max(3.5, sideMM * ptsPerMMX * 0.8660254) // cos(30°)
            let dy = max(2.0, sideMM * ptsPerMMY)
            ctx.setStrokeColor(lineColor)
            ctx.setLineWidth(max(0.12, hair * 0.88))
            var x = frame.minX
            while x <= frame.maxX + 0.5 {
                ctx.move(to: CGPoint(x: x, y: frame.minY))
                ctx.addLine(to: CGPoint(x: x, y: frame.maxY))
                x += dx
            }
            let slope: CGFloat = 0.57735027 // tan(30°)
            let spanY = frame.width * slope
            var startY = frame.minY - spanY
            while startY <= frame.maxY + spanY {
                ctx.move(to: CGPoint(x: frame.minX, y: startY))
                ctx.addLine(to: CGPoint(x: frame.maxX, y: startY + spanY))
                ctx.move(to: CGPoint(x: frame.minX, y: startY))
                ctx.addLine(to: CGPoint(x: frame.maxX, y: startY - spanY))
                startY += dy
            }
            ctx.strokePath()

        case .hexagonal:
            // V109 (#6): Regular flat-top hexagon tessellation starting directly at the edge (no margin).
            let radiusMM: CGFloat = isTinyPreview ? 6.5 : 4.5
            let rx = max(2.8, radiusMM * ptsPerMMX)
            let ry = max(2.8, radiusMM * ptsPerMMY)
            let sqrt3: CGFloat = 1.7320508
            let colStep = rx * 1.5
            let rowStep = ry * sqrt3
            ctx.setStrokeColor(lineColor)
            ctx.setLineWidth(max(0.12, hair * 0.90))
            ctx.setLineJoin(.miter)

            let cols = Int(ceil(frame.width / colStep)) + 2
            let rows = Int(ceil(frame.height / rowStep)) + 2
            for col in -1...cols {
                let cx = frame.minX + CGFloat(col) * colStep
                let yOffset: CGFloat = (col & 1) == 0 ? 0 : rowStep * 0.5
                for row in -1...rows {
                    let cy = frame.minY + CGFloat(row) * rowStep + yOffset
                    // Draw 3 unique edges per hex cell (top-right, bottom-right, bottom) to avoid
                    // double-stroking shared interior edges and keep every hairline razor uniform!
                    let v0 = CGPoint(x: cx + rx, y: cy)
                    let v1 = CGPoint(x: cx + rx * 0.5, y: cy + ry * sqrt3 * 0.5)
                    let v2 = CGPoint(x: cx - rx * 0.5, y: cy + ry * sqrt3 * 0.5)
                    let v5 = CGPoint(x: cx + rx * 0.5, y: cy - ry * sqrt3 * 0.5)
                    ctx.move(to: v5)
                    ctx.addLine(to: v0)
                    ctx.addLine(to: v1)
                    ctx.addLine(to: v2)
                }
            }
            ctx.strokePath()

        case .music:
            let sidePad = frame.width * 0.08
            let topPad = frame.height * 0.09
            let lineGap = max(1.3, 2.1 * ptsPerMMY)
            let staveGap = lineGap * 9.5
            ctx.setStrokeColor(lineColor)
            ctx.setLineWidth(max(0.14, hair * 0.90))
            var baseY = frame.minY + topPad
            while baseY + lineGap * 4 <= frame.maxY - frame.height * 0.06 {
                for l in 0..<5 {
                    let py = baseY + CGFloat(l) * lineGap
                    ctx.move(to: CGPoint(x: frame.minX + sidePad, y: py))
                    ctx.addLine(to: CGPoint(x: frame.maxX - sidePad, y: py))
                }
                ctx.move(to: CGPoint(x: frame.minX + sidePad, y: baseY))
                ctx.addLine(to: CGPoint(x: frame.minX + sidePad, y: baseY + lineGap * 4))
                ctx.move(to: CGPoint(x: frame.maxX - sidePad, y: baseY))
                ctx.addLine(to: CGPoint(x: frame.maxX - sidePad, y: baseY + lineGap * 4))
                baseY += staveGap
            }
            ctx.strokePath()

        case .handwritingPractice:
            // V233 (#6): 5-mm-Karoraster randlos über die ganze Seite (wie .squared
            // „Ohne Rand“), darüber Zeichen-/Schreibfelder mit Schreibzeilen.
            let gridStepMM: CGFloat = 5.0
            ctx.setStrokeColor(lineColor)
            ctx.setLineWidth(hair)
            var gxMM: CGFloat = 0
            while gxMM <= CGFloat(widthMM) + 0.01 {
                let px = frame.minX + gxMM * ptsPerMMX
                ctx.move(to: CGPoint(x: px, y: frame.minY))
                ctx.addLine(to: CGPoint(x: px, y: frame.maxY))
                gxMM += gridStepMM
            }
            var gyMM: CGFloat = 0
            while gyMM <= CGFloat(heightMM) + 0.01 {
                let py = frame.minY + gyMM * ptsPerMMY
                ctx.move(to: CGPoint(x: frame.minX, y: py))
                ctx.addLine(to: CGPoint(x: frame.maxX, y: py))
                gyMM += gridStepMM
            }
            ctx.strokePath()
            // Zeichenfelder (Kästen wie im Storyboard) mit zwei Schreibzeilen im Feld.
            let padX = frame.width * 0.07
            let padY = frame.height * 0.055
            let practiceCols = template.orientation == .landscape ? 3 : 2
            let practiceRows = template.orientation == .landscape ? 2 : 4
            let practiceGapX = frame.width * 0.04
            let practiceGapY = frame.height * 0.03
            let practiceCellW = (frame.width - padX * 2 - practiceGapX * CGFloat(practiceCols - 1)) / CGFloat(practiceCols)
            let practiceCellH = (frame.height - padY * 2 - practiceGapY * CGFloat(practiceRows - 1)) / CGFloat(practiceRows)
            let practiceCornerR = max(1.5, 1.8 * ptsPerMM)
            ctx.setLineWidth(max(0.16, hair * 1.3))
            for r in 0..<practiceRows {
                for c in 0..<practiceCols {
                    let cx = frame.minX + padX + CGFloat(c) * (practiceCellW + practiceGapX)
                    let cy = frame.minY + padY + CGFloat(r) * (practiceCellH + practiceGapY)
                    let box = CGRect(x: cx, y: cy, width: practiceCellW, height: practiceCellH)
                    ctx.addPath(UIBezierPath(roundedRect: box, cornerRadius: practiceCornerR).cgPath)
                    let lineInset = practiceCornerR * 1.6
                    for lineIdx in 0...1 {
                        let ly = cy + practiceCellH * (0.74 + 0.12 * CGFloat(lineIdx))
                        ctx.move(to: CGPoint(x: cx + lineInset, y: ly))
                        ctx.addLine(to: CGPoint(x: cx + practiceCellW - lineInset, y: ly))
                    }
                }
            }
            ctx.strokePath()

        case .storyboard:
            let padX = frame.width * 0.075
            let padY = frame.height * 0.08
            let cols = template.orientation == .landscape ? 3 : 2
            let rows = template.orientation == .landscape ? 2 : 3
            let gapX = frame.width * 0.045
            let gapY = frame.height * 0.05
            let cellW = (frame.width - padX * 2 - gapX * CGFloat(cols - 1)) / CGFloat(cols)
            let cellH = (frame.height - padY * 2 - gapY * CGFloat(rows - 1)) / CGFloat(rows)
            let boxH = min(cellH * 0.66, cellW * (9.0 / 16.0))
            let cornerR = max(1.5, 1.8 * ptsPerMM)
            ctx.setStrokeColor(lineColor)
            ctx.setLineWidth(max(0.16, hair * 1.15))
            for r in 0..<rows {
                for c in 0..<cols {
                    let cx = frame.minX + padX + CGFloat(c) * (cellW + gapX)
                    let cy = frame.minY + padY + CGFloat(r) * (cellH + gapY)
                    let box = CGRect(x: cx, y: cy, width: cellW, height: boxH)
                    ctx.addPath(UIBezierPath(roundedRect: box, cornerRadius: cornerR).cgPath)
                    let captionGap = max(2.5, (cellH - boxH) * 0.42)
                    for lineIdx in 1...2 {
                        let ly = box.maxY + captionGap * CGFloat(lineIdx)
                        if ly <= cy + cellH {
                            ctx.move(to: CGPoint(x: cx, y: ly))
                            ctx.addLine(to: CGPoint(x: cx + cellW, y: ly))
                        }
                    }
                }
            }
            ctx.strokePath()
        }
    }

    static func previewImage(for template: PageTemplateDescriptor,
                             boundingBox: CGSize,
                             scale: CGFloat = 2) -> UIImage {
        let aspect = template.aspectRatio
        let fitW: CGFloat
        let fitH: CGFloat
        if boundingBox.width * aspect <= boundingBox.height {
            fitW = max(16, floor(boundingBox.width))
            fitH = max(16, floor(fitW * aspect))
        } else {
            fitH = max(16, floor(boundingBox.height))
            fitW = max(16, floor(fitH / aspect))
        }
        let size = CGSize(width: fitW, height: fitH)
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(1, min(3, scale))
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { r in
            draw(template: template, in: r.cgContext, frame: CGRect(origin: .zero, size: size))
        }
    }
}

// MARK: - Live Active Paper Sheet Template View

/// V108 (#3, #7): Zero-fade CATiledLayer backing so grid/lined/dotted/staff/imported
/// page templates stay razor-sharp at ALL zoom levels (up to 16x) without ever allocating
/// a huge full-page backing store or flickering during live pan/zoom.
private final class CrispTemplateTiledLayer: CATiledLayer {
    override class func fadeDuration() -> CFTimeInterval { 0 }
}

final class PageTemplateBackgroundView: UIView {
    override class var layerClass: AnyClass { CrispTemplateTiledLayer.self }

    private let stateLock = NSLock()
    private var lockedTemplate: PageTemplateDescriptor = .defaultBlankA5
    private var lockedBounds: CGRect = .zero
    private var lastLayoutSize: CGSize = .zero
    /// V188 (#22): Backing for imported PDF / image templates so switching active page focus
    /// NEVER flashes a stale async `CATiledLayer` tile from a previously visited page. V198 (#1):
    /// the decode itself is now ASYNC + right-sized (it used to run synchronously on the main
    /// thread at every focus change — the scroll jank on imported image pages).
    private let importedImageView = UIImageView()
    private var importedLoadedPixelWidth: CGFloat = 0
    /// V202 (#1): live pinch-zoom factor for decode sizing. The bitmap must grow with the
    /// ZOOM, not just the view bounds — bounds stay constant while the scroll view scales
    /// content, so the V201 `viewPixel * 2.0` decode got stretched ("bei Zoom noch leicht
    /// pixelig"). `refreshImportedImage` multiplies the demand into `targetPixel`.
    var zoomPixelDemand: CGFloat = 1

    /// V202 (#1): called on zoom changes; upgrades the decode ONLY when the demand crossed
    /// a ~15 % step so a pinch never triggers a decode storm (no new lag).
    func noteZoomDemand(_ z: CGFloat) {
        let clamped = max(1, z)
        let old = zoomPixelDemand
        zoomPixelDemand = clamped
        guard template.isImported else { return }
        let crossed = clamped > old * 1.15 || clamped < old * 0.85 || clamped >= 1.15 && old < 1.15
        if crossed && abs(clamped - old) > 0.001 {
            refreshImportedImage()
        }
    }

    var template: PageTemplateDescriptor = .defaultBlankA5 {
        didSet {
            if oldValue != template {
                stateLock.lock()
                lockedTemplate = template
                stateLock.unlock()
                backgroundColor = template.resolvedPaperUIColor
                // Drop any cached tiles belonging to the previously visited page
                // immediately so the old page's image/grid never flashes during async redraw.
                layer.contents = nil
                if template.isImported {
                    // V200 (#1): when the page's background ASSET changes, drop the old
                    // page's bitmap immediately — the V199 "never blank" rule kept the
                    // previously focused page's background visible while the new one
                    // decoded ("Seiten flackern mit alten, fokussierten Hintergründen").
                    // V218 (#10): „hoch und runter scrollt flackert das" — der harte
                    // `image = nil`-Reset erzeugte einen weißen Blitz pro Seitenwechsel.
                    // JETZT: existiert für die NEUE Seite schon eine gecachte Variante,
                    // wird SOFORT hart umgeschaltet (kein Flackern, kein alter Hinter-
                    // grund); erst wenn NICHTS da ist, zeigt die Papierfarbe als ehrliche
                    // Lücke (V200: alte Hintergründe sollen nie stehen bleiben).
                    if oldValue.importedImageID != template.importedImageID {
                        importedLoadedPixelWidth = 0
                        if let best = PageTemplateImageCache.shared.bestCachedVariant(
                            for: template.importedImageID ?? UUID()) {
                            importedImageView.image = best
                            importedLoadedPixelWidth = max(best.size.width * best.scale,
                                                           best.size.height * best.scale)
                        } else {
                            importedImageView.image = nil
                        }
                    }
                    importedImageView.frame = bounds
                    importedImageView.isHidden = false
                    refreshImportedImage()
                } else {
                    importedImageView.image = nil
                    importedLoadedPixelWidth = 0
                    importedImageView.isHidden = true
                    setNeedsDisplay()
                }
            }
        }
    }

    /// V199 (#1): PROGRESSIVE imported-background fill — the same architecture that makes live
    /// strokes instant (they rasterize once into layer caches that STAY). Old code kept ONE
    /// decoded bitmap per asset and evicted/replaced it whenever sidebar (~480 px) and page
    /// view (~2048 px) alternated, and its generation guard dropped in-flight completions on
    /// every layout pass — result: white pages with rare flicker to the right background.
    /// Now: (1) show the BEST ALREADY-CACHED variant immediately (a blurry thumb beats white),
    /// (2) upgrade asynchronously to the screen variant (single-flight in the cache),
    /// (3) layout/size changes NEVER blank an already-visible image.
    private func refreshImportedImage() {
        guard template.isImported, let assetID = template.importedImageID else {
            importedImageView.image = nil
            importedLoadedPixelWidth = 0
            importedImageView.isHidden = true
            return
        }
        let cache = PageTemplateImageCache.shared
        if importedImageView.image == nil, let best = cache.bestCachedVariant(for: assetID) {
            importedImageView.image = best
            importedImageView.frame = bounds
            importedImageView.isHidden = false
            importedLoadedPixelWidth = max(best.size.width * best.scale, best.size.height * best.scale)
        }
        let scale = window?.screen.scale ?? UIScreen.main.scale
        let viewPixel = max(bounds.width, bounds.height) * scale
        // V202 (#1): demand grows with the live zoom … V216 (#1): Cap 3400 (Deckung mit
        // dem Import-Cap) — Decodes über 3400 px waren die Jetsam-Spitzen nach Importen.
        let zoomFactor = max(2.0, zoomPixelDemand * 1.5)
        let targetPixel = max(512, min(3400, viewPixel * zoomFactor))
        cache.bestImage(for: assetID, maxPixel: targetPixel) { [weak self] img in
            guard let self, self.template.importedImageID == assetID else { return }
            guard let img else {
                if self.importedImageView.image == nil {
                    self.importedImageView.isHidden = true
                    self.setNeedsDisplay()
                }
                return
            }
            // V218 (#10): harter Tausch + kurzes Crossfade — „es flackert" beim
            // Scrollen zwischen importierten Seiten war das weiße Aufflackern der
            // Lücke zwischen `image = nil` und dem nächsten Decode.
            let changed = self.importedImageView.image !== img
            self.importedImageView.image = img
            self.importedImageView.frame = self.bounds
            self.importedImageView.isHidden = false
            self.importedLoadedPixelWidth = max(img.size.width * img.scale, img.size.height * img.scale)
            if changed {
                self.importedImageView.alpha = 0.55
                UIView.animate(withDuration: 0.14, delay: 0,
                               options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
                    self.importedImageView.alpha = 1
                }
            }
        }
    }

    override var bounds: CGRect {
        didSet {
            stateLock.lock()
            lockedBounds = bounds
            stateLock.unlock()
            if abs(bounds.width - oldValue.width) > 0.5 ||
               abs(bounds.height - oldValue.height) > 0.5 {
                setNeedsDisplay()
            }
        }
    }

    override var frame: CGRect {
        didSet {
            stateLock.lock()
            lockedBounds = bounds
            stateLock.unlock()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = true
        isUserInteractionEnabled = false
        contentMode = .scaleToFill
        backgroundColor = .white
        if let tiled = layer as? CATiledLayer {
            // V110 (#3): Support sharp vector tiling up to extreme zoom levels on both
            // active AND passive unfocused pages without vanishing hairlines.
            tiled.levelsOfDetail = 6
            tiled.levelsOfDetailBias = 5
            tiled.tileSize = CGSize(width: 512, height: 512)
        }
        importedImageView.contentMode = .scaleToFill
        importedImageView.isUserInteractionEnabled = false
        importedImageView.isHidden = true
        importedImageView.isOpaque = true
        addSubview(importedImageView)
        stateLock.lock()
        lockedBounds = bounds
        stateLock.unlock()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if let screenScale = window?.screen.scale {
            contentScaleFactor = screenScale
            layer.contentsScale = screenScale
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        if !importedImageView.isHidden {
            importedImageView.frame = bounds
        }
        stateLock.lock()
        lockedBounds = bounds
        stateLock.unlock()
        if importedImageView.isHidden && (abs(bounds.width - lastLayoutSize.width) > 0.5 ||
           abs(bounds.height - lastLayoutSize.height) > 0.5) {
            lastLayoutSize = bounds.size
            setNeedsDisplay()
        } else if template.pattern == .importedImage,
                  abs(bounds.width - lastLayoutSize.width) > 0.5 ||
                  abs(bounds.height - lastLayoutSize.height) > 0.5 {
            // V198 (#1): view got (much) bigger — upgrade the decoded backing size if needed.
            lastLayoutSize = bounds.size
            refreshImportedImage()
        }
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        stateLock.lock()
        let tpl = lockedTemplate
        let pageBounds = lockedBounds
        stateLock.unlock()
        guard pageBounds.width > 0.5, pageBounds.height > 0.5 else { return }
        if tpl.pattern == .importedImage {
            // V198 (#1): NEVER touch the image cache synchronously here (scroll-jank fix) —
            // the imported image rides on `importedImageView`; the layer only carries the paper.
            ctx.setFillColor(tpl.resolvedPaperUIColor.cgColor)
            ctx.fill(rect)
            return
        }
        PageTemplateRenderer.draw(template: tpl, in: ctx, frame: pageBounds)
    }
}

// MARK: - Redesigned "Seite hinzufügen" Popover (V106 #13 & #17)

final class AddPagePopoverViewController: UIViewController, BubbleHostedPanel {
    var onInsertTemplate: ((PageTemplateDescriptor, PageInsertPosition) -> Void)?
    var onOpenMoreTemplates: ((PageInsertPosition) -> Void)?
    var onImportSource: ((AddPageImportSource, PageInsertPosition) -> Void)?
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onActivation: ((UIView, Bool) -> Void)?
    // V220 (#2): globales Lade-Overlay für die Zwischenablage-Aktion (count-basiert
    // über den NotebookView-Hook gepaart).
    var onLoadingOverlayChange: ((Bool) -> Void)?

    private let currentTemplate: PageTemplateDescriptor
    private let showsPositionControl: Bool
    private let hasCopiedNotebookPage: Bool
    private var selectedPosition: PageInsertPosition
    private var recommendedCards: [PageTemplateStore.RecommendationCard] = []

    // Header
    private let titleLabel = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)

    // V106 (#17): Genuine native iPadOS Liquid Glass UISegmentedControl (matching PenPalette)
    // V211 (#4): „Die Option Erste Seite soll von der seitlichen Auswahl entfernt werden,
    // es soll es nicht geben." — nur Vor/Nach aktueller + Letzte Seite (Indizes 0–2
    // entsprechen weiterhin den rawValues, da .firstPage (3) hinten steht).
    private let positionSegmented = UISegmentedControl(
        items: PageInsertPosition.allCases.filter { $0 != .firstPage }.map(\.title))

    // V106 (#17): Smooth horizontal ButtonScrollView (dragging on cards always scrolls!)
    private let recommendedTitleLabel = UILabel()
    private let cardsScrollView = ButtonScrollView()
    private var cardViews: [TemplateCardButton] = []

    // V106 (#13 & #17): Uniform PenPalette-style grouped RoundedActionButton rows + B03 icons
    private var actionRows: [RoundedActionButton] = []
    private var actionDividers: [UIView] = []
    private weak var pasteRow: RoundedActionButton?
    /// V228 (#4b): Ergebnis der letzten Hintergrund-Prüfung der
    /// Zwischenablage (der Tap-Guard liest nur noch dieses Flag — keine
    /// synchrone Pasteboard-Enumeration mehr auf dem Main-Thread).
    private var pasteImportableCached = false

    init(currentTemplate: PageTemplateDescriptor,
         showsPositionControl: Bool = true,
         hasCopiedNotebookPage: Bool = false) {
        self.currentTemplate = currentTemplate
        self.showsPositionControl = showsPositionControl
        self.hasCopiedNotebookPage = hasCopiedNotebookPage
        self.selectedPosition = showsPositionControl ? PageTemplateStore.shared.insertPosition : .lastPage
        super.init(nibName: nil, bundle: nil)
        // V107 (#10): Larger popover window so title, Liquid Glass close button, and
        // PenPalette-height 50pt grouped rows (including Zwischenablage) have comfortable breathing room!
        preferredContentSize = CGSize(width: 384, height: showsPositionControl ? 618 : 568)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    required init?(coder: NSCoder) { fatalError("Use init(currentTemplate:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        recommendedCards = PageTemplateStore.shared.recommendedCards(forCurrent: currentTemplate)

        titleLabel.text = "Seite hinzufügen"
        titleLabel.font = AppTheme.futuraDemi(18)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        view.addSubview(titleLabel)

        closeButton.setSymbol(name: "xmark", pointSize: 15, weight: .semibold)
        closeButton.accessibilityLabel = "Schließen"
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        view.addSubview(closeButton)

        // V212 (#4): „Die Option Erste Seite soll es nicht geben" — das Segment zeigt nur
        // 3 Optionen (Filter oben), der Index ist zusätzlich geklammert, damit kein
        // Persistenz-Rest jemals eine vierte Auswahl sichtbar machen kann.
        positionSegmented.selectedSegmentIndex = min(selectedPosition.rawValue, 2)
        positionSegmented.addTarget(self, action: #selector(segmentChanged(_:)), for: .valueChanged)
        positionSegmented.isHidden = !showsPositionControl
        view.addSubview(positionSegmented)

        recommendedTitleLabel.text = "Empfohlen"
        recommendedTitleLabel.font = AppTheme.futuraDemi(13)
        recommendedTitleLabel.textColor = AppTheme.muted
        view.addSubview(recommendedTitleLabel)

        cardsScrollView.showsHorizontalScrollIndicator = false
        cardsScrollView.showsVerticalScrollIndicator = false
        cardsScrollView.alwaysBounceHorizontal = true
        cardsScrollView.delaysContentTouches = true
        cardsScrollView.canCancelContentTouches = true
        view.addSubview(cardsScrollView)

        let scale = UIScreen.main.scale
        for (idx, card) in recommendedCards.enumerated() {
            // V107 (#10): Remove the green border from the current template card (`highlighted: false`).
            let btn = TemplateCardButton(
                title: card.title,
                subtitle: card.subtitle,
                preview: PageTemplateRenderer.previewImage(
                    for: card.template,
                    boundingBox: CGSize(width: 90, height: 108),
                    scale: scale),
                highlighted: false)
            btn.tag = idx
            btn.addTarget(self, action: #selector(cardTapped(_:)), for: .touchUpInside)
            cardsScrollView.addSubview(btn)
            cardViews.append(btn)
        }

        // V107 (#10): Exact PenPaletteViewController grouped RoundedActionButton style & press-scale
        // animations (`usesFullPillCorners = true`, height 50pt, masked outer corners, 1pt dividers).
        let rowDefs: [(title: String, icon: UIImage?, chevron: Bool, action: Selector)] = [
            ("Mehr Vorlagen",
             Self.scaledAsset("G14ChangeTemplateGreen", size: 22)
                ?? UIImage(systemName: "doc.on.doc",
                           withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium))?
                    .withTintColor(AppTheme.penSelection, renderingMode: .alwaysOriginal),
             true, #selector(moreTemplatesTapped(_:))),
            ("Bild",
             Self.scaledAsset("B03ImageGreen", size: 22)
                ?? UIImage(systemName: "photo",
                           withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium))?
                    .withTintColor(AppTheme.penSelection, renderingMode: .alwaysOriginal),
             false, #selector(importImageTapped(_:))),
            ("Dokumente scannen",
             Self.scaledAsset("B03ScanDocumentGreen", size: 22)
                ?? UIImage(systemName: "doc.viewfinder",
                           withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium))?
                    .withTintColor(AppTheme.penSelection, renderingMode: .alwaysOriginal),
             false, #selector(scanDocumentsTapped(_:))),
            ("Foto aufnehmen",
             Self.scaledAsset("B03CameraGreen", size: 22)
                ?? UIImage(systemName: "camera",
                           withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium))?
                    .withTintColor(AppTheme.penSelection, renderingMode: .alwaysOriginal),
             false, #selector(takePhotoTapped(_:))),
            ("Importieren",
             Self.scaledAsset("B03FileGreen", size: 22)
                ?? UIImage(systemName: "square.and.arrow.down",
                           withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium))?
                    .withTintColor(AppTheme.penSelection, renderingMode: .alwaysOriginal),
             false, #selector(importFileTapped(_:))),
            ("Zwischenablage",
             Self.scaledAsset("B01Paste", size: 22)
                ?? UIImage(systemName: "doc.on.clipboard",
                           withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium))?
                    .withTintColor(AppTheme.penSelection, renderingMode: .alwaysOriginal),
             false, #selector(pasteFromClipboardTapped(_:)))
        ]

        for (i, def) in rowDefs.enumerated() {
            let row = RoundedActionButton(title: def.title, icon: def.icon, showsChevron: def.chevron)
            row.usesFullPillCorners = true
            row.animatePressScale = true
            row.restingColor = AppTheme.modeRest
            row.hoverSurfaceColor = AppTheme.pressed.withAlphaComponent(0.75)
            row.pressedSurfaceColor = AppTheme.pressed
            if i == 0 {
                row.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            } else if i + 1 == rowDefs.count {
                row.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            } else {
                row.layer.maskedCorners = []
            }
            row.addTarget(self, action: def.action, for: .touchUpInside)
            if def.action == #selector(pasteFromClipboardTapped(_:)) {
                // V220 (#3): Fenster SOFORT einblenden — die Zeile startet gedimmt und
                // wird nach dem Anzeigen asynchron aktiviert (Clipboard-Check blockiert
                // das Öffnen nie mehr).
                row.isEnabled = false
                row.isUserInteractionEnabled = false
                row.alpha = 0.42
                pasteRow = row
            }
            view.addSubview(row)
            actionRows.append(row)
            if i + 1 < rowDefs.count {
                let div = UIView()
                div.backgroundColor = AppTheme.border
                div.isUserInteractionEnabled = false
                view.addSubview(div)
                actionDividers.append(div)
            }
        }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(refreshPasteAvailabilityNotification),
            name: UIPasteboard.changedNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(refreshPasteAvailabilityNotification),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
        schedulePasteAvailabilityCheck()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        schedulePasteAvailabilityCheck()
    }

    /// V220 (#3): der Clipboard-Check läuft NACHDEM das Fenster sichtbar ist — nie
    /// wieder verzögert er das Einblenden („das Fenster ist laggy").
    private func schedulePasteAvailabilityCheck() {
        DispatchQueue.main.async { [weak self] in
            self?.refreshPasteAvailability()
        }
    }

    @objc private func refreshPasteAvailabilityNotification() {
        refreshPasteAvailability()
    }

    private func refreshPasteAvailability() {
        // V228 (#4b): Die Zwischenablagen-Prüfung läuft im Hintergrund —
        // nie synchron auf dem Main-Thread, damit die App an einer
        // komplexen Zwischenablage nicht hängt. Bis zum Ergebnis bleibt
        // die Zeile deaktiviert/abgedunkelt (siehe Row-Aufbau) und wird
        // erst bei einem Treffer aktiviert.
        let hasCopied = hasCopiedNotebookPage
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let importable = Self.canImportFromPasteboard()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                pasteImportableCached = importable
                let canPaste = hasCopied || importable
                pasteRow?.isEnabled = canPaste
                pasteRow?.isUserInteractionEnabled = canPaste
                pasteRow?.alpha = canPaste ? 1.0 : 0.42
            }
        }
    }

    static func canImportFromPasteboard() -> Bool {
        let pb = UIPasteboard.general
        let items = pb.items
        guard !items.isEmpty else { return pb.hasImages }
        for item in items {
            var hasVideo = false
            var hasGIF = false
            var hasSupported = false
            for key in item.keys {
                guard let ut = UTType(key) else { continue }
                if ut.conforms(to: .movie) || ut.conforms(to: .video) {
                    hasVideo = true
                    break
                }
                if ut.conforms(to: .gif) {
                    hasGIF = true
                    break
                }
                if ut.conforms(to: .pdf) || ut.conforms(to: .image) {
                    hasSupported = true
                }
            }
            if !hasVideo && !hasGIF && hasSupported { return true }
        }
        if pb.hasImages {
            let hasDisallowed = items.contains { item in
                item.keys.contains { key in
                    guard let ut = UTType(key) else { return false }
                    return ut.conforms(to: .gif) || ut.conforms(to: .movie) || ut.conforms(to: .video)
                }
            }
            if !hasDisallowed { return true }
        }
        return false
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        let pad: CGFloat = 16

        closeButton.frame = CGRect(x: w - 52, y: 10, width: 40, height: 40)
        titleLabel.frame = CGRect(x: 56, y: 16, width: max(120, w - 112), height: 28)

        // V214 (#5): [Seite|Vorlage] oben (y=58), darunter das Positions-Segment.
        let segY: CGFloat = 58
        let segH: CGFloat = 36
        positionSegmented.frame = CGRect(x: pad, y: segY, width: w - pad * 2, height: segH)

        let recLabelY = showsPositionControl ? (segY + segH + 14) : segY
        recommendedTitleLabel.frame = CGRect(x: pad + 2, y: recLabelY, width: w - pad * 2, height: 18)

        let cardsY = recLabelY + 20
        let cardsH: CGFloat = 148
        cardsScrollView.frame = CGRect(x: 0, y: cardsY, width: w, height: cardsH)
        let cardGap: CGFloat = 10
        let cardW = floor((w - pad * 2 - cardGap * 2) / 3.0)
        for (i, cv) in cardViews.enumerated() {
            cv.setRestingFrame(CGRect(x: pad + CGFloat(i) * (cardW + cardGap), y: 2, width: cardW, height: cardsH - 4))
        }
        let totalCardsW = pad * 2 + CGFloat(cardViews.count) * cardW + CGFloat(max(0, cardViews.count - 1)) * cardGap
        cardsScrollView.contentSize = CGSize(width: max(w, totalCardsW), height: cardsH)
        cardsScrollView.isScrollEnabled = totalCardsW > w + 1

        let listY = cardsY + cardsH + 12
        let rowH: CGFloat = 50
        let rowW = w - pad * 2
        for (i, row) in actionRows.enumerated() {
            row.setRestingFrame(CGRect(x: pad, y: listY + CGFloat(i) * rowH, width: rowW, height: rowH))
            if i < actionDividers.count {
                actionDividers[i].frame = CGRect(x: pad, y: listY + CGFloat(i + 1) * rowH,
                                                 width: rowW, height: 1)
            }
        }
    }

@objc private func segmentChanged(_ sender: UISegmentedControl) {
        guard let pos = PageInsertPosition(rawValue: sender.selectedSegmentIndex) else { return }
        onActivation?(sender, false)
        selectedPosition = pos
        PageTemplateStore.shared.insertPosition = pos
    }

    @objc private func cardTapped(_ sender: TemplateCardButton) {
        guard recommendedCards.indices.contains(sender.tag) else { return }
        onActivation?(sender, sender.wasPressedByPencil)
        let card = recommendedCards[sender.tag]
        let pos = selectedPosition
        onBubbleDismiss?()
        onInsertTemplate?(card.template, pos)
    }

    @objc private func moreTemplatesTapped(_ sender: RoundedActionButton) {
        onActivation?(sender, sender.wasPressedByPencil)
        let pos = selectedPosition
        onBubbleDismiss?()
        onOpenMoreTemplates?(pos)
    }

    @objc private func importImageTapped(_ sender: RoundedActionButton) {
        onActivation?(sender, sender.wasPressedByPencil)
        let pos = selectedPosition
        onBubbleDismiss?()
        onImportSource?(.photoLibrary, pos)
    }

    @objc private func scanDocumentsTapped(_ sender: RoundedActionButton) {
        onActivation?(sender, sender.wasPressedByPencil)
        let pos = selectedPosition
        onBubbleDismiss?()
        onImportSource?(.scanDocuments, pos)
    }

    @objc private func takePhotoTapped(_ sender: RoundedActionButton) {
        onActivation?(sender, sender.wasPressedByPencil)
        let pos = selectedPosition
        onBubbleDismiss?()
        onImportSource?(.takePhoto, pos)
    }

    @objc private func importFileTapped(_ sender: RoundedActionButton) {
        onActivation?(sender, sender.wasPressedByPencil)
        let pos = selectedPosition
        onBubbleDismiss?()
        onImportSource?(.importFile, pos)
    }

    @objc private func pasteFromClipboardTapped(_ sender: RoundedActionButton) {
        // V228 (#4b): Tap-Guard liest nur das Hintergrund-Ergebnis — keine
        // synchrone Pasteboard-Enumeration beim Tippen.
        guard hasCopiedNotebookPage || pasteImportableCached else {
            refreshPasteAvailability()
            return
        }
        // V220 (#2): "Aktion Zwischenablage lädt ewig OHNE Ladeanzeige" — die gesamte
        // Tap-Kette (Popover-Abbau + Importstart) läuft unter dem globalen Lade-Overlay.
        // Count-basiert gepaart: begin/end in `importPagesFromClipboard` nestet sicher in
        // dieses äußere Paar; der Overlay-Blocker steht ab TAP bis zum Import-Abschluss.
        onLoadingOverlayChange?(true)
        onActivation?(sender, sender.wasPressedByPencil)
        let pos = selectedPosition
        onBubbleDismiss?()
        onImportSource?(.pasteboard, pos)
        onLoadingOverlayChange?(false)
    }

    @objc private func closeTapped() {
        onActivation?(closeButton, closeButton.wasPressedByPencil)
        onBubbleDismiss?()
    }

    fileprivate static func scaledAsset(_ name: String, size: CGFloat) -> UIImage? {
        guard let raw = UIImage(named: name, in: .module, compatibleWith: nil) else { return nil }
        return UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { _ in
            raw.draw(in: CGRect(x: 0, y: 0, width: size, height: size))
        }.withRenderingMode(.alwaysOriginal)
    }
}

