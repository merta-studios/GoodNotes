import UIKit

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
    // Fach & Kreativ (4)
    case millimeter
    case isometric
    case music
    case storyboard
    // Custom / Imported
    case importedImage

    static var selectableTemplates: [PageTemplatePattern] {
        [
            .blank, .dotted, .squared, .squaredLarge, .lined, .linedWide,
            .cornell, .twoColumn, .threeColumn, .todo, .meetingNotes,
            .millimeter, .isometric, .music, .storyboard
        ]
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
        case .twoColumn: return "Zweispaltig"
        case .threeColumn: return "Dreispaltig"
        case .todo: return "To-Do"
        case .meetingNotes: return "Besprechung"
        case .millimeter: return "Millimeter"
        case .isometric: return "Isometrisch"
        case .music: return "Notenblatt"
        case .storyboard: return "Storyboard"
        case .importedImage: return "Importiert"
        }
    }
}

// MARK: - Color Hex Helpers for Custom Paper Colors (V106 #18)

private enum PaperHexColor {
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

    static let defaultBlankA5 = PageTemplateDescriptor(
        paperSize: .a5,
        widthMillimeters: 148,
        heightMillimeters: 210,
        orientation: .portrait,
        pattern: .blank,
        paperColor: .white,
        importedImageID: nil,
        customColorHex: nil,
        customTitle: nil)

    static func standard(size: PagePaperSize,
                         orientation: PageOrientation? = nil,
                         pattern: PageTemplatePattern,
                         paperColor: PagePaperColor = .white,
                         customWidthMM: Double? = nil,
                         customHeightMM: Double? = nil,
                         customColorHex: String? = nil) -> PageTemplateDescriptor {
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
            customTitle: nil)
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
        return paperSize == other.paperSize &&
               orientation == other.orientation &&
               pattern == other.pattern &&
               paperColor == other.paperColor &&
               customColorHex == other.customColorHex &&
               abs(widthMillimeters - other.widthMillimeters) < 1.0 &&
               abs(heightMillimeters - other.heightMillimeters) < 1.0
    }
}

// MARK: - Thread-Safe Cache & Disk Persistence for Imported Page Template Images

final class PageTemplateImageCache {
    static let shared = PageTemplateImageCache()
    private let lock = NSLock()
    private var images: [UUID: UIImage] = [:]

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
        lock.lock()
        images[id] = image
        lock.unlock()
        if persistToDisk, let dir = customDirURL, let data = image.pngData() {
            let url = dir.appendingPathComponent("\(id.uuidString).png")
            try? data.write(to: url, options: .atomic)
        }
    }

    func image(for id: UUID?) -> UIImage? {
        guard let id else { return nil }
        lock.lock()
        if let hit = images[id] {
            lock.unlock()
            return hit
        }
        lock.unlock()
        if let dir = customDirURL {
            let url = dir.appendingPathComponent("\(id.uuidString).png")
            if let data = try? Data(contentsOf: url), let img = UIImage(data: data) {
                lock.lock()
                images[id] = img
                lock.unlock()
                return img
            }
        }
        return nil
    }

    func removePersisted(for id: UUID) {
        lock.lock()
        images.removeValue(forKey: id)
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

    var title: String {
        switch self {
        case .beforeCurrent: return "Vor dieser"
        case .afterCurrent: return "Nach dieser"
        case .lastPage: return "Letzte Seite"
        }
    }

    func insertionIndex(activePageIndex: Int, pageCount: Int) -> Int {
        switch self {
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
}

struct TemplateLibraryItem: Codable, Equatable, Hashable {
    let id: String
    var title: String
    var pattern: PageTemplatePattern
    var customImageID: UUID?
    var customWidthMM: Double?
    var customHeightMM: Double?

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
            customHeightMM: nil)
    }

    func descriptor(size: PagePaperSize,
                    orientation: PageOrientation,
                    paperColor: PagePaperColor,
                    customWidthMM: Double,
                    customHeightMM: Double,
                    customColorHex: String?) -> PageTemplateDescriptor {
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
                paperColor: .white,
                importedImageID: imgID,
                customColorHex: nil,
                customTitle: title)
        }
        return PageTemplateDescriptor.standard(
            size: size,
            orientation: orientation,
            pattern: pattern,
            paperColor: paperColor,
            customWidthMM: customWidthMM,
            customHeightMM: customHeightMM,
            customColorHex: customColorHex)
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
            return raw.flatMap(PageInsertPosition.init(rawValue:)) ?? .afterCurrent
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

    func moveTemplate(itemID: String, fromCategory sourceID: String, toCategory destID: String) {
        guard sourceID != destID,
              let sIdx = categories.firstIndex(where: { $0.id == sourceID }),
              let dIdx = categories.firstIndex(where: { $0.id == destID }),
              let iIdx = categories[sIdx].items.firstIndex(where: { $0.id == itemID }) else { return }
        let item = categories[sIdx].items.remove(at: iIdx)
        categories[dIdx].items.append(item)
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
                           toCategory categoryID: String?) -> TemplateLibraryItem {
        let desc = PageTemplateDescriptor.importedImage(image: image, physicalMillimeters: physicalMM)
        let imgID = desc.importedImageID ?? UUID()
        PageTemplateImageCache.shared.store(image, for: imgID, persistToDisk: true)
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let item = TemplateLibraryItem(
            id: "custom-\(imgID.uuidString)",
            title: clean.isEmpty ? "Eigene Vorlage" : clean,
            pattern: .importedImage,
            customImageID: imgID,
            customWidthMM: desc.widthMillimeters,
            customHeightMM: desc.heightMillimeters)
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
    static func draw(template: PageTemplateDescriptor, in ctx: CGContext, frame: CGRect) {
        guard frame.width > 1, frame.height > 1 else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: frame)

        // 1. Base paper sheet color (supports Weiß, Creme, Dunkel, AND custom hex!)
        ctx.setFillColor(template.resolvedPaperUIColor.cgColor)
        ctx.fill(frame)

        // 2. Imported page-template background
        if template.pattern == .importedImage,
           let img = PageTemplateImageCache.shared.image(for: template.importedImageID) {
            UIGraphicsPushContext(ctx)
            img.draw(in: frame)
            UIGraphicsPopContext()
            return
        }

        guard template.pattern != .blank else { return }

        let widthMM = max(20.0, template.widthMillimeters)
        let heightMM = max(20.0, template.heightMillimeters)
        let ptsPerMMX = frame.width / CGFloat(widthMM)
        let ptsPerMMY = frame.height / CGFloat(heightMM)
        let ptsPerMM = (ptsPerMMX + ptsPerMMY) * 0.5
        // V106 (#18): Crisp, razor-thin realistic paper hairlines across both full pages & card previews!
        let isTinyPreview = frame.width < 150
        let hair = isTinyPreview
            ? max(0.32, min(0.55, ptsPerMM * 0.14))
            : max(0.42, min(0.95, ptsPerMM * 0.145))
        let baseLine = template.resolvedLineUIColor
        let lineColor = baseLine.cgColor
        let softLineColor = baseLine.withAlphaComponent(baseLine.cgColor.alpha * 0.55).cgColor
        let accentColor = template.resolvedAccentLineUIColor.cgColor

        ctx.setShouldAntialias(true)
        ctx.setAllowsAntialiasing(true)
        ctx.setLineCap(.butt)

        switch template.pattern {
        case .blank, .importedImage:
            break

        case .dotted:
            let stepMM: CGFloat = 5.0
            let marginMM: CGFloat = 6.0
            let r = isTinyPreview
                ? max(0.38, min(0.65, ptsPerMM * 0.18))
                : max(0.50, min(1.05, ptsPerMM * 0.19))
            ctx.setFillColor(baseLine.withAlphaComponent(min(0.62, baseLine.cgColor.alpha * 1.25)).cgColor)
            var yMM = marginMM
            while yMM <= CGFloat(heightMM) - marginMM + 0.01 {
                var xMM = marginMM
                let py = frame.minY + yMM * ptsPerMMY
                while xMM <= CGFloat(widthMM) - marginMM + 0.01 {
                    let px = frame.minX + xMM * ptsPerMMX
                    ctx.fillEllipse(in: CGRect(x: px - r, y: py - r, width: r * 2, height: r * 2))
                    xMM += stepMM
                }
                yMM += stepMM
            }

        case .squared, .squaredLarge:
            let stepMM: CGFloat = template.pattern == .squared ? 5.0 : 7.0
            let marginMM: CGFloat = 5.0
            ctx.setStrokeColor(lineColor)
            ctx.setLineWidth(hair)
            let startX = frame.minX + marginMM * ptsPerMMX
            let endX = frame.maxX - marginMM * ptsPerMMX
            let startY = frame.minY + marginMM * ptsPerMMY
            let endY = frame.maxY - marginMM * ptsPerMMY
            var xMM = marginMM
            while xMM <= CGFloat(widthMM) - marginMM + 0.01 {
                let px = frame.minX + xMM * ptsPerMMX
                ctx.move(to: CGPoint(x: px, y: startY))
                ctx.addLine(to: CGPoint(x: px, y: endY))
                xMM += stepMM
            }
            var yMM = marginMM
            while yMM <= CGFloat(heightMM) - marginMM + 0.01 {
                let py = frame.minY + yMM * ptsPerMMY
                ctx.move(to: CGPoint(x: startX, y: py))
                ctx.addLine(to: CGPoint(x: endX, y: py))
                yMM += stepMM
            }
            ctx.strokePath()

        case .lined, .linedWide:
            let stepMM: CGFloat = template.pattern == .lined ? 7.0 : 9.0
            let topMarginMM: CGFloat = min(20.0, CGFloat(heightMM) * 0.11)
            let sideMarginMM: CGFloat = min(10.0, CGFloat(widthMM) * 0.07)
            ctx.setStrokeColor(lineColor)
            ctx.setLineWidth(hair)
            var yMM = topMarginMM
            while yMM <= CGFloat(heightMM) - 8.0 {
                let py = frame.minY + yMM * ptsPerMMY
                ctx.move(to: CGPoint(x: frame.minX + sideMarginMM * ptsPerMMX, y: py))
                ctx.addLine(to: CGPoint(x: frame.maxX - sideMarginMM * ptsPerMMX, y: py))
                yMM += stepMM
            }
            ctx.strokePath()
            // Subtle classic left notebook margin line
            let marginX = frame.minX + min(22.0, CGFloat(widthMM) * 0.14) * ptsPerMMX
            ctx.setStrokeColor(accentColor)
            ctx.setLineWidth(max(0.4, hair * 1.15))
            ctx.move(to: CGPoint(x: marginX, y: frame.minY))
            ctx.addLine(to: CGPoint(x: marginX, y: frame.maxY))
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
            ctx.setStrokeColor(accentColor)
            ctx.setLineWidth(max(0.55, hair * 1.45))
            ctx.move(to: CGPoint(x: frame.minX + sidePad, y: headerY))
            ctx.addLine(to: CGPoint(x: frame.maxX - sidePad, y: headerY))
            ctx.move(to: CGPoint(x: frame.minX + sidePad, y: summaryY))
            ctx.addLine(to: CGPoint(x: frame.maxX - sidePad, y: summaryY))
            ctx.move(to: CGPoint(x: cueX, y: headerY))
            ctx.addLine(to: CGPoint(x: cueX, y: summaryY))
            ctx.strokePath()

        case .twoColumn:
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
            // Subtle center vertical hairline
            ctx.setStrokeColor(accentColor)
            ctx.setLineWidth(max(0.45, hair * 1.2))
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
            ctx.setStrokeColor(accentColor)
            ctx.setLineWidth(max(0.5, hair * 1.35))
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
            // Header divider rule
            let headerY = frame.minY + max(8, (topMarginMM - 5.5) * ptsPerMMY)
            ctx.setStrokeColor(accentColor)
            ctx.setLineWidth(max(0.5, hair * 1.35))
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
            // Header box + accent split line
            ctx.setStrokeColor(accentColor)
            ctx.setLineWidth(max(0.55, hair * 1.35))
            let headerRect = CGRect(x: frame.minX + pad, y: headerTop,
                                    width: frame.width - pad * 2, height: headerBottom - headerTop)
            ctx.addPath(UIBezierPath(roundedRect: headerRect, cornerRadius: max(2, 2.5 * ptsPerMM)).cgPath)
            ctx.move(to: CGPoint(x: splitX, y: headerBottom + max(3, 3 * ptsPerMMY)))
            ctx.addLine(to: CGPoint(x: splitX, y: bottomY))
            ctx.strokePath()
            // Left ruled notes + right action checkboxes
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
            let marginMM: CGFloat = 6.0
            let startX = frame.minX + marginMM * ptsPerMMX
            let endX = frame.maxX - marginMM * ptsPerMMX
            let startY = frame.minY + marginMM * ptsPerMMY
            let endY = frame.maxY - marginMM * ptsPerMMY
            let show1mm = ptsPerMM >= 2.2
            let fineStep: CGFloat = show1mm ? 1.0 : (isTinyPreview ? 5.0 : 2.5)
            ctx.setStrokeColor(softLineColor)
            ctx.setLineWidth(max(0.24, hair * 0.55))
            var xMM = marginMM
            while xMM <= CGFloat(widthMM) - marginMM + 0.01 {
                let px = frame.minX + xMM * ptsPerMMX
                ctx.move(to: CGPoint(x: px, y: startY))
                ctx.addLine(to: CGPoint(x: px, y: endY))
                xMM += fineStep
            }
            var yMM = marginMM
            while yMM <= CGFloat(heightMM) - marginMM + 0.01 {
                let py = frame.minY + yMM * ptsPerMMY
                ctx.move(to: CGPoint(x: startX, y: py))
                ctx.addLine(to: CGPoint(x: endX, y: py))
                yMM += fineStep
            }
            ctx.strokePath()
            // Major 10mm grid
            ctx.setStrokeColor(lineColor)
            ctx.setLineWidth(max(0.48, hair * 1.15))
            xMM = marginMM
            while xMM <= CGFloat(widthMM) - marginMM + 0.01 {
                let px = frame.minX + xMM * ptsPerMMX
                ctx.move(to: CGPoint(x: px, y: startY))
                ctx.addLine(to: CGPoint(x: px, y: endY))
                xMM += 10.0
            }
            yMM = marginMM
            while yMM <= CGFloat(heightMM) - marginMM + 0.01 {
                let py = frame.minY + yMM * ptsPerMMY
                ctx.move(to: CGPoint(x: startX, y: py))
                ctx.addLine(to: CGPoint(x: endX, y: py))
                yMM += 10.0
            }
            ctx.strokePath()

        case .isometric:
            let marginMM: CGFloat = 6.0
            let innerRect = CGRect(
                x: frame.minX + marginMM * ptsPerMMX,
                y: frame.minY + marginMM * ptsPerMMY,
                width: max(4, frame.width - marginMM * 2 * ptsPerMMX),
                height: max(4, frame.height - marginMM * 2 * ptsPerMMY))
            ctx.saveGState()
            ctx.clip(to: innerRect)
            let sideMM: CGFloat = isTinyPreview ? 10.0 : 7.0
            let dx = max(3.5, sideMM * ptsPerMMX * 0.8660254) // cos(30°)
            let dy = max(2.0, sideMM * ptsPerMMY)
            ctx.setStrokeColor(lineColor)
            ctx.setLineWidth(max(0.30, hair * 0.88))
            // Vertical lines
            var x = innerRect.minX
            while x <= innerRect.maxX + 0.5 {
                ctx.move(to: CGPoint(x: x, y: innerRect.minY))
                ctx.addLine(to: CGPoint(x: x, y: innerRect.maxY))
                x += dx
            }
            // +30° & -30° diagonals
            let slope = 0.57735027 // tan(30°)
            let spanY = innerRect.width * slope
            var startY = innerRect.minY - spanY
            while startY <= innerRect.maxY + spanY {
                ctx.move(to: CGPoint(x: innerRect.minX, y: startY))
                ctx.addLine(to: CGPoint(x: innerRect.maxX, y: startY + spanY))
                ctx.move(to: CGPoint(x: innerRect.minX, y: startY))
                ctx.addLine(to: CGPoint(x: innerRect.maxX, y: startY - spanY))
                startY += dy
            }
            ctx.strokePath()
            ctx.restoreGState()

        case .music:
            let sidePad = frame.width * 0.08
            let topPad = frame.height * 0.09
            let lineGap = max(1.3, 2.1 * ptsPerMMY)
            let staveGap = lineGap * 9.5
            ctx.setStrokeColor(lineColor)
            ctx.setLineWidth(max(0.35, hair * 0.90))
            var baseY = frame.minY + topPad
            while baseY + lineGap * 4 <= frame.maxY - frame.height * 0.06 {
                for l in 0..<5 {
                    let py = baseY + CGFloat(l) * lineGap
                    ctx.move(to: CGPoint(x: frame.minX + sidePad, y: py))
                    ctx.addLine(to: CGPoint(x: frame.maxX - sidePad, y: py))
                }
                // Crisp start & end vertical barlines
                ctx.move(to: CGPoint(x: frame.minX + sidePad, y: baseY))
                ctx.addLine(to: CGPoint(x: frame.minX + sidePad, y: baseY + lineGap * 4))
                ctx.move(to: CGPoint(x: frame.maxX - sidePad, y: baseY))
                ctx.addLine(to: CGPoint(x: frame.maxX - sidePad, y: baseY + lineGap * 4))
                baseY += staveGap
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
            ctx.setLineWidth(max(0.45, hair * 1.15))
            for r in 0..<rows {
                for c in 0..<cols {
                    let cx = frame.minX + padX + CGFloat(c) * (cellW + gapX)
                    let cy = frame.minY + padY + CGFloat(r) * (cellH + gapY)
                    let box = CGRect(x: cx, y: cy, width: cellW, height: boxH)
                    ctx.addPath(UIBezierPath(roundedRect: box, cornerRadius: cornerR).cgPath)
                    // Two caption lines underneath each frame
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

final class PageTemplateBackgroundView: UIView {
    var template: PageTemplateDescriptor = .defaultBlankA5 {
        didSet {
            if oldValue != template {
                backgroundColor = template.resolvedPaperUIColor
                setNeedsDisplay()
            }
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = true
        isUserInteractionEnabled = false
        contentMode = .redraw
        backgroundColor = .white
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        PageTemplateRenderer.draw(template: template, in: ctx, frame: bounds)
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

    private let currentTemplate: PageTemplateDescriptor
    private var selectedPosition: PageInsertPosition = PageTemplateStore.shared.insertPosition
    private var recommendedCards: [PageTemplateStore.RecommendationCard] = []

    // Header
    private let titleLabel = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)

    // V106 (#17): Genuine native iPadOS Liquid Glass UISegmentedControl (matching PenPalette)
    private let positionSegmented = UISegmentedControl(items: PageInsertPosition.allCases.map(\.title))

    // V106 (#17): Smooth horizontal ButtonScrollView (dragging on cards always scrolls!)
    private let recommendedTitleLabel = UILabel()
    private let cardsScrollView = ButtonScrollView()
    private var cardViews: [TemplateCardButton] = []

    // V106 (#13 & #17): Uniform PenPalette-style grouped RoundedActionButton rows + B03 icons
    private var actionRows: [RoundedActionButton] = []
    private var actionDividers: [UIView] = []

    init(currentTemplate: PageTemplateDescriptor) {
        self.currentTemplate = currentTemplate
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 344, height: 486)
    }

    required init?(coder: NSCoder) { fatalError("Use init(currentTemplate:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        recommendedCards = PageTemplateStore.shared.recommendedCards(forCurrent: currentTemplate)

        titleLabel.text = "Seite hinzufügen"
        titleLabel.font = AppTheme.futuraDemi(17)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        view.addSubview(titleLabel)

        closeButton.accessibilityLabel = "Schließen"
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        view.addSubview(closeButton)

        positionSegmented.selectedSegmentIndex = selectedPosition.rawValue
        positionSegmented.addTarget(self, action: #selector(segmentChanged(_:)), for: .valueChanged)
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
            let btn = TemplateCardButton(
                title: card.title,
                subtitle: card.subtitle,
                preview: PageTemplateRenderer.previewImage(
                    for: card.template,
                    boundingBox: CGSize(width: 84, height: 102),
                    scale: scale),
                highlighted: card.isCurrent)
            btn.tag = idx
            btn.addTarget(self, action: #selector(cardTapped(_:)), for: .touchUpInside)
            cardsScrollView.addSubview(btn)
            cardViews.append(btn)
        }

        // V106 (#13 & #17): B03 icons + PenPalette RoundedActionButton grouped style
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
             false, #selector(importFileTapped(_:)))
        ]

        for (i, def) in rowDefs.enumerated() {
            let row = RoundedActionButton(title: def.title, icon: def.icon, showsChevron: def.chevron)
            row.usesFullPillCorners = false
            if i == 0 {
                row.customCornerRadius = 14
                row.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            } else if i + 1 == rowDefs.count {
                row.customCornerRadius = 14
                row.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            } else {
                row.customCornerRadius = 0
                row.layer.maskedCorners = []
            }
            row.addTarget(self, action: def.action, for: .touchUpInside)
            view.addSubview(row)
            actionRows.append(row)
            if i + 1 < rowDefs.count {
                let div = UIView()
                div.backgroundColor = AppTheme.border.withAlphaComponent(0.55)
                div.isUserInteractionEnabled = false
                view.addSubview(div)
                actionDividers.append(div)
            }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        let pad: CGFloat = 14

        closeButton.frame = CGRect(x: w - 48, y: 6, width: 40, height: 40)
        titleLabel.frame = CGRect(x: 50, y: 12, width: max(80, w - 100), height: 28)

        let segY: CGFloat = 50
        let segH: CGFloat = 34
        positionSegmented.frame = CGRect(x: pad, y: segY, width: w - pad * 2, height: segH)

        let recLabelY = segY + segH + 12
        recommendedTitleLabel.frame = CGRect(x: pad + 2, y: recLabelY, width: w - pad * 2, height: 18)

        let cardsY = recLabelY + 20
        let cardsH: CGFloat = 142
        cardsScrollView.frame = CGRect(x: 0, y: cardsY, width: w, height: cardsH)
        let cardGap: CGFloat = 8
        let cardW = floor((w - pad * 2 - cardGap * 2) / 3.0)
        for (i, cv) in cardViews.enumerated() {
            cv.frame = CGRect(x: pad + CGFloat(i) * (cardW + cardGap), y: 2, width: cardW, height: cardsH - 4)
        }
        let totalCardsW = pad * 2 + CGFloat(cardViews.count) * cardW + CGFloat(max(0, cardViews.count - 1)) * cardGap
        cardsScrollView.contentSize = CGSize(width: max(w, totalCardsW), height: cardsH)
        cardsScrollView.isScrollEnabled = totalCardsW > w + 1

        let listY = cardsY + cardsH + 10
        let rowH: CGFloat = 42
        let rowW = w - pad * 2
        for (i, row) in actionRows.enumerated() {
            row.frame = CGRect(x: pad, y: listY + CGFloat(i) * rowH, width: rowW, height: rowH)
            if i < actionDividers.count {
                actionDividers[i].frame = CGRect(x: pad + 44, y: listY + CGFloat(i + 1) * rowH - 0.5,
                                                 width: rowW - 44, height: 0.6)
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

// MARK: - Soft-Shadow Template Card Button (V106 #17 & #18)

private final class TemplateCardButton: AccessoryButton {
    private let previewShadowWrap = UIView()
    private let previewImageView = UIImageView()
    private let titleLbl = UILabel()
    private let subtitleLbl = UILabel()
    let deleteBadge = UIButton(type: .system)
    let moveLeftBadge = UIButton(type: .system)
    let moveRightBadge = UIButton(type: .system)

    var onDeleteTapped: (() -> Void)?
    var onMoveLeftTapped: (() -> Void)?
    var onMoveRightTapped: (() -> Void)?

    var isSelectedCard: Bool = false {
        didSet { updateBorder() }
    }

    var isEditingCard: Bool = false {
        didSet { updateEditingBadges() }
    }

    var canMoveLeft: Bool = false {
        didSet { moveLeftBadge.isEnabled = canMoveLeft; moveLeftBadge.alpha = canMoveLeft ? 1 : 0.35 }
    }

    var canMoveRight: Bool = false {
        didSet { moveRightBadge.isEnabled = canMoveRight; moveRightBadge.alpha = canMoveRight ? 1 : 0.35 }
    }

    init(title: String, subtitle: String?, preview: UIImage, highlighted: Bool = false) {
        self.isSelectedCard = highlighted
        super.init(frame: .zero)
        restingColor = .clear
        hoverSurfaceColor = AppTheme.hover.withAlphaComponent(0.55)
        pressedSurfaceColor = AppTheme.pressed
        layer.cornerRadius = 12
        animatePressScale = true

        previewShadowWrap.isUserInteractionEnabled = false
        previewShadowWrap.backgroundColor = .clear
        previewShadowWrap.layer.shadowColor = UIColor.black.cgColor
        previewShadowWrap.layer.shadowOpacity = 0.14
        previewShadowWrap.layer.shadowRadius = 7
        previewShadowWrap.layer.shadowOffset = CGSize(width: 0, height: 3)
        addSubview(previewShadowWrap)

        previewImageView.image = preview
        previewImageView.contentMode = .scaleAspectFit
        previewImageView.layer.cornerRadius = 6
        previewImageView.clipsToBounds = true
        previewImageView.isUserInteractionEnabled = false
        previewShadowWrap.addSubview(previewImageView)

        titleLbl.text = title
        titleLbl.font = AppTheme.futuraDemi(11.5)
        titleLbl.textColor = AppTheme.ink
        titleLbl.textAlignment = .center
        titleLbl.lineBreakMode = .byTruncatingTail
        titleLbl.isUserInteractionEnabled = false
        addSubview(titleLbl)

        subtitleLbl.text = subtitle
        subtitleLbl.font = AppTheme.futuraMedium(10.5)
        subtitleLbl.textColor = AppTheme.muted
        subtitleLbl.textAlignment = .center
        subtitleLbl.lineBreakMode = .byTruncatingTail
        subtitleLbl.isHidden = (subtitle == nil || subtitle?.isEmpty == true)
        subtitleLbl.isUserInteractionEnabled = false
        addSubview(subtitleLbl)

        configureBadge(deleteBadge, systemName: "minus.circle.fill", tint: .systemRed, bg: .white)
        deleteBadge.accessibilityLabel = "Vorlage entfernen"
        deleteBadge.addTarget(self, action: #selector(deleteBadgePressed), for: .touchUpInside)
        addSubview(deleteBadge)

        configureBadge(moveLeftBadge, systemName: "chevron.left", tint: AppTheme.ink, bg: AppTheme.surface)
        moveLeftBadge.accessibilityLabel = "Nach links verschieben"
        moveLeftBadge.addTarget(self, action: #selector(moveLeftPressed), for: .touchUpInside)
        addSubview(moveLeftBadge)

        configureBadge(moveRightBadge, systemName: "chevron.right", tint: AppTheme.ink, bg: AppTheme.surface)
        moveRightBadge.accessibilityLabel = "Nach rechts verschieben"
        moveRightBadge.addTarget(self, action: #selector(moveRightPressed), for: .touchUpInside)
        addSubview(moveRightBadge)

        updateBorder()
        updateEditingBadges()
    }

    required init?(coder: NSCoder) { fatalError("Use init(title:subtitle:preview:)") }

    private func configureBadge(_ btn: UIButton, systemName: String, tint: UIColor, bg: UIColor) {
        let cfg = UIImage.SymbolConfiguration(pointSize: 12, weight: .bold)
        btn.setImage(UIImage(systemName: systemName, withConfiguration: cfg), for: .normal)
        btn.tintColor = tint
        btn.backgroundColor = bg
        btn.layer.cornerRadius = 11
        btn.layer.shadowColor = UIColor.black.cgColor
        btn.layer.shadowOpacity = 0.16
        btn.layer.shadowRadius = 3
        btn.layer.shadowOffset = CGSize(width: 0, height: 1)
        btn.isHidden = true
    }

    func updatePreview(_ image: UIImage) {
        previewImageView.image = image
        setNeedsLayout()
    }

    func updateTitle(_ title: String) {
        titleLbl.text = title
    }

    private func updateBorder() {
        let dark = traitCollection.userInterfaceStyle == .dark
        if isSelectedCard {
            previewImageView.layer.borderWidth = 2.2
            previewImageView.layer.borderColor = AppTheme.penSelection.cgColor
            previewShadowWrap.layer.shadowOpacity = dark ? 0.34 : 0.18
        } else {
            // V106 (#17 & #18): Clean hairline edge + soft paper drop shadow (no thick ugly border!)
            previewImageView.layer.borderWidth = 0.5
            previewImageView.layer.borderColor = dark
                ? UIColor.white.withAlphaComponent(0.14).cgColor
                : UIColor.black.withAlphaComponent(0.08).cgColor
            previewShadowWrap.layer.shadowOpacity = dark ? 0.30 : 0.14
        }
    }

    private func updateEditingBadges() {
        deleteBadge.isHidden = !isEditingCard
        moveLeftBadge.isHidden = !isEditingCard
        moveRightBadge.isHidden = !isEditingCard
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateBorder()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let h = bounds.height
        let hasSub = !subtitleLbl.isHidden
        let textH: CGFloat = hasSub ? 32 : 20
        let previewArea = CGRect(x: 6, y: 6, width: max(12, w - 12), height: max(20, h - textH - 12))
        if let img = previewImageView.image, img.size.width > 0, img.size.height > 0 {
            let ratio = img.size.width / img.size.height
            let fitW: CGFloat
            let fitH: CGFloat
            if previewArea.width / max(1, previewArea.height) > ratio {
                fitH = previewArea.height
                fitW = fitH * ratio
            } else {
                fitW = previewArea.width
                fitH = fitW / ratio
            }
            let fitted = CGRect(
                x: previewArea.minX + (previewArea.width - fitW) * 0.5,
                y: previewArea.minY + (previewArea.height - fitH) * 0.5,
                width: fitW, height: fitH)
            previewShadowWrap.frame = fitted
            previewImageView.frame = previewShadowWrap.bounds
            previewShadowWrap.layer.shadowPath = UIBezierPath(
                roundedRect: previewShadowWrap.bounds, cornerRadius: 6).cgPath
        } else {
            previewShadowWrap.frame = previewArea
            previewImageView.frame = previewShadowWrap.bounds
            previewShadowWrap.layer.shadowPath = nil
        }

        let titleY = previewArea.maxY + 5
        titleLbl.frame = CGRect(x: 2, y: titleY, width: w - 4, height: 15)
        if hasSub {
            subtitleLbl.frame = CGRect(x: 2, y: titleY + 15, width: w - 4, height: 14)
        }

        deleteBadge.frame = CGRect(x: max(2, previewShadowWrap.frame.minX - 6),
                                   y: max(2, previewShadowWrap.frame.minY - 6),
                                   width: 22, height: 22)
        let arrowY = min(previewArea.maxY - 22, previewShadowWrap.frame.maxY - 18)
        moveLeftBadge.frame = CGRect(x: max(2, previewShadowWrap.frame.minX - 4),
                                     y: arrowY, width: 22, height: 22)
        moveRightBadge.frame = CGRect(x: min(w - 24, previewShadowWrap.frame.maxX - 18),
                                      y: arrowY, width: 22, height: 22)
    }

    @objc private func deleteBadgePressed() { onDeleteTapped?() }
    @objc private func moveLeftPressed() { onMoveLeftTapped?() }
    @objc private func moveRightPressed() { onMoveRightTapped?() }
}

// MARK: - Redesigned Full-Featured "Mehr Vorlagen" Modal (V106 #18)

final class MoreTemplatesOverlayView: UIView, UITextFieldDelegate, UIColorPickerViewControllerDelegate {
    var onConfirm: ((PageTemplateDescriptor) -> Void)?
    var onDismiss: (() -> Void)?
    /// Called when the user requests importing a custom template image/PDF into a category.
    /// Parameters: `(source: AddPageImportSource, categoryID: String)`
    var onRequestImportTemplate: ((AddPageImportSource, String) -> Void)?
    /// Host view controller used to present native alerts & UIColorPickerViewController.
    weak var hostViewController: UIViewController?

    private var selectedSize: PagePaperSize
    private var customWidthMM: Double
    private var customHeightMM: Double
    private var selectedOrientation: PageOrientation
    private var selectedColor: PagePaperColor
    private var customColorHex: String
    private var selectedItem: TemplateLibraryItem
    private var isEditingTemplates = false

    // Chrome
    private let backdropView = UIView()
    private let panel = UIView()
    private let headerBar = UIView()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let resetButton = UIButton(type: .system)
    private let titleLabel = UILabel()
    private let editButton = UIButton(type: .system)
    private let confirmButton = UIButton(type: .system)
    private let doneEditButton = UIButton(type: .system)
    private let headerDivider = UIView()

    // Scrollable Body
    private let bodyScrollView = ButtonScrollView()

    // Top Hero Section: Large Live Preview + "Papier Einstellungen:"
    private let heroContainer = UIView()
    private let heroPreviewShadowWrap = UIView()
    private let heroPreviewImageView = UIImageView()
    private let heroPreviewTitleLabel = UILabel()
    private let heroPreviewMetaLabel = UILabel()

    private let settingsHeaderLabel = UILabel()
    private let sizeRowButton = RoundedActionButton(title: "Größe", value: "A5", showsChevron: true)
    private let sizeMenuOverlayButton = UIButton(type: .system)
    private let customSizeContainer = UIView()
    private let customWidthLabel = UILabel()
    private let customWidthField = UITextField()
    private let customTimesLabel = UILabel()
    private let customHeightLabel = UILabel()
    private let customHeightField = UITextField()

    private let orientationRowCard = UIView()
    private let orientationLabel = UILabel()
    private let orientationSegmented = UISegmentedControl(items: PageOrientation.allCases.map(\.title))

    private let colorRowCard = UIView()
    private let colorLabel = UILabel()
    private var colorSwatchButtons: [UIButton] = []
    private let customColorSwatchButton = UIButton(type: .custom)

    private let sectionsDivider = UIView()

    // Dynamic Categories Container
    private let categoriesContainer = UIView()
    private let addCategoryButton = RoundedActionButton(
        title: "Neue Kategorie hinzufügen",
        icon: UIImage(systemName: "folder.badge.plus",
                      withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))?
            .withTintColor(AppTheme.penSelection, renderingMode: .alwaysOriginal))
    private var categorySectionViews: [UIView] = []
    private var cardLookup: [(item: TemplateLibraryItem, card: TemplateCardButton)] = []

    init(initialTemplate: PageTemplateDescriptor) {
        self.customColorHex = initialTemplate.customColorHex ?? PageTemplateStore.shared.lastCustomPaperColorHex
        if initialTemplate.isImported {
            self.selectedSize = .custom
            self.customWidthMM = initialTemplate.effectiveWidthMM
            self.customHeightMM = initialTemplate.effectiveHeightMM
            self.selectedOrientation = initialTemplate.orientation
            self.selectedColor = .white
            if let existing = PageTemplateStore.shared.categories
                .flatMap(\.items)
                .first(where: { $0.customImageID == initialTemplate.importedImageID }) {
                self.selectedItem = existing
            } else {
                self.selectedItem = .builtIn(.blank)
                self.selectedSize = .a5
                self.customWidthMM = 148
                self.customHeightMM = 210
            }
        } else {
            self.selectedSize = initialTemplate.paperSize
            self.customWidthMM = initialTemplate.effectiveWidthMM
            self.customHeightMM = initialTemplate.effectiveHeightMM
            self.selectedOrientation = initialTemplate.orientation
            self.selectedColor = initialTemplate.paperColor
            self.selectedItem = .builtIn(initialTemplate.pattern == .importedImage ? .blank : initialTemplate.pattern)
        }
        super.init(frame: .zero)
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError("Use init(initialTemplate:)") }

    /// Called by `NotebookView` after importing a photo/PDF as a custom template!
    func didImportCustomTemplate(_ item: TemplateLibraryItem) {
        selectedItem = item
        rebuildCategorySections()
        refreshHeroAndControls()
        setNeedsLayout()
        layoutIfNeeded()
    }

    private var currentDescriptor: PageTemplateDescriptor {
        selectedItem.descriptor(
            size: selectedSize,
            orientation: selectedOrientation,
            paperColor: selectedColor,
            customWidthMM: customWidthMM,
            customHeightMM: customHeightMM,
            customColorHex: customColorHex)
    }

    private func setupUI() {
        backgroundColor = .clear

        // V106 (#18): Dim backdrop NEVER closes the modal on outside tap — only X or Checkmark closes!
        backdropView.backgroundColor = UIColor.black.withAlphaComponent(0.46)
        backdropView.isUserInteractionEnabled = true
        let outsideTap = UITapGestureRecognizer(target: self, action: #selector(backdropTappedBounce))
        backdropView.addGestureRecognizer(outsideTap)
        addSubview(backdropView)

        panel.backgroundColor = AppTheme.surface
        panel.layer.cornerRadius = 26
        panel.layer.borderWidth = 0.8
        panel.layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
        panel.layer.shadowColor = UIColor.black.cgColor
        panel.layer.shadowOpacity = 0.28
        panel.layer.shadowRadius = 30
        panel.layer.shadowOffset = CGSize(width: 0, height: 14)
        panel.clipsToBounds = true
        addSubview(panel)

        // Header Bar
        headerBar.backgroundColor = .clear
        panel.addSubview(headerBar)

        closeButton.accessibilityLabel = "Schließen"
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        headerBar.addSubview(closeButton)

        configureGlassPillButton(resetButton, title: "Zurücksetzen", image: nil,
                                 bg: AppTheme.hover, fg: .systemRed)
        resetButton.isHidden = true
        resetButton.addTarget(self, action: #selector(resetTapped), for: .touchUpInside)
        headerBar.addSubview(resetButton)

        titleLabel.text = "Mehr Vorlagen"
        titleLabel.font = AppTheme.futuraDemi(18.5)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        headerBar.addSubview(titleLabel)

        configureGlassPillButton(editButton, title: "Bearbeiten", image: nil,
                                 bg: AppTheme.hover, fg: AppTheme.ink)
        editButton.addTarget(self, action: #selector(toggleEditModeTapped), for: .touchUpInside)
        headerBar.addSubview(editButton)

        let checkImg = UIImage(
            systemName: "checkmark",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .bold))
        configureGlassPillButton(confirmButton, title: nil, image: checkImg,
                                 bg: UIColor.systemBlue, fg: .white)
        confirmButton.accessibilityLabel = "Vorlage anwenden"
        confirmButton.addTarget(self, action: #selector(confirmTapped), for: .touchUpInside)
        headerBar.addSubview(confirmButton)

        configureGlassPillButton(doneEditButton, title: "Fertig", image: nil,
                                 bg: UIColor.systemBlue, fg: .white)
        doneEditButton.isHidden = true
        doneEditButton.addTarget(self, action: #selector(toggleEditModeTapped), for: .touchUpInside)
        headerBar.addSubview(doneEditButton)

        headerDivider.backgroundColor = AppTheme.border
        panel.addSubview(headerDivider)

        // Body scroll view
        bodyScrollView.showsVerticalScrollIndicator = true
        bodyScrollView.alwaysBounceVertical = true
        bodyScrollView.delaysContentTouches = true
        bodyScrollView.canCancelContentTouches = true
        bodyScrollView.keyboardDismissMode = .onDrag
        panel.addSubview(bodyScrollView)

        // Hero Preview + Papier Einstellungen
        heroContainer.backgroundColor = AppTheme.hover.withAlphaComponent(0.35)
        heroContainer.layer.cornerRadius = 18
        bodyScrollView.addSubview(heroContainer)

        heroPreviewShadowWrap.backgroundColor = .clear
        heroPreviewShadowWrap.layer.shadowColor = UIColor.black.cgColor
        heroPreviewShadowWrap.layer.shadowOpacity = 0.16
        heroPreviewShadowWrap.layer.shadowRadius = 10
        heroPreviewShadowWrap.layer.shadowOffset = CGSize(width: 0, height: 4)
        heroContainer.addSubview(heroPreviewShadowWrap)

        heroPreviewImageView.contentMode = .scaleAspectFit
        heroPreviewImageView.layer.cornerRadius = 8
        heroPreviewImageView.clipsToBounds = true
        heroPreviewImageView.layer.borderWidth = 0.6
        heroPreviewImageView.layer.borderColor = UIColor.black.withAlphaComponent(0.10).cgColor
        heroPreviewShadowWrap.addSubview(heroPreviewImageView)

        heroPreviewTitleLabel.font = AppTheme.futuraDemi(14)
        heroPreviewTitleLabel.textColor = AppTheme.ink
        heroPreviewTitleLabel.textAlignment = .center
        heroContainer.addSubview(heroPreviewTitleLabel)

        heroPreviewMetaLabel.font = AppTheme.futuraMedium(11.5)
        heroPreviewMetaLabel.textColor = AppTheme.muted
        heroPreviewMetaLabel.textAlignment = .center
        heroContainer.addSubview(heroPreviewMetaLabel)

        settingsHeaderLabel.text = "Papier Einstellungen:"
        settingsHeaderLabel.font = AppTheme.futuraDemi(14.5)
        settingsHeaderLabel.textColor = AppTheme.ink
        heroContainer.addSubview(settingsHeaderLabel)

        // Size selector row (PenPalette RoundedActionButton with native UIMenu overlay)
        sizeRowButton.usesFullPillCorners = false
        sizeRowButton.customCornerRadius = 12
        sizeRowButton.isUserInteractionEnabled = false
        heroContainer.addSubview(sizeRowButton)
        sizeMenuOverlayButton.backgroundColor = .clear
        sizeMenuOverlayButton.showsMenuAsPrimaryAction = true
        sizeMenuOverlayButton.menu = buildSizeMenu()
        heroContainer.addSubview(sizeMenuOverlayButton)

        // Inline custom cm fields (shown when Papiergröße == Benutzerdefiniert)
        customSizeContainer.backgroundColor = AppTheme.modeRest
        customSizeContainer.layer.cornerRadius = 12
        heroContainer.addSubview(customSizeContainer)

        customWidthLabel.text = "B (cm)"
        customWidthLabel.font = AppTheme.futuraMedium(12)
        customWidthLabel.textColor = AppTheme.muted
        customSizeContainer.addSubview(customWidthLabel)

        configureCmTextField(customWidthField)
        customSizeContainer.addSubview(customWidthField)

        customTimesLabel.text = "×"
        customTimesLabel.font = AppTheme.futuraDemi(14)
        customTimesLabel.textColor = AppTheme.muted
        customTimesLabel.textAlignment = .center
        customSizeContainer.addSubview(customTimesLabel)

        customHeightLabel.text = "H (cm)"
        customHeightLabel.font = AppTheme.futuraMedium(12)
        customHeightLabel.textColor = AppTheme.muted
        customSizeContainer.addSubview(customHeightLabel)

        configureCmTextField(customHeightField)
        customSizeContainer.addSubview(customHeightField)

        // Orientation row (native UISegmentedControl inside PenPalette-style card)
        orientationRowCard.backgroundColor = AppTheme.modeRest
        orientationRowCard.layer.cornerRadius = 12
        heroContainer.addSubview(orientationRowCard)

        orientationLabel.text = "Ausrichtung"
        orientationLabel.font = AppTheme.futuraMedium(14)
        orientationLabel.textColor = AppTheme.ink
        orientationRowCard.addSubview(orientationLabel)

        orientationSegmented.selectedSegmentIndex = PageOrientation.allCases.firstIndex(of: selectedOrientation) ?? 0
        orientationSegmented.addTarget(self, action: #selector(orientationChanged(_:)), for: .valueChanged)
        orientationRowCard.addSubview(orientationSegmented)

        // Paper Color row (Weiß, Creme, Dunkel + Benutzerdefiniert color picker)
        colorRowCard.backgroundColor = AppTheme.modeRest
        colorRowCard.layer.cornerRadius = 12
        heroContainer.addSubview(colorRowCard)

        colorLabel.text = "Papierfarbe"
        colorLabel.font = AppTheme.futuraMedium(14)
        colorLabel.textColor = AppTheme.ink
        colorRowCard.addSubview(colorLabel)

        for (i, col) in PagePaperColor.presetSwatches.enumerated() {
            let btn = UIButton(type: .custom)
            btn.backgroundColor = col.backgroundColor
            btn.layer.cornerRadius = 14
            btn.layer.borderWidth = 1.4
            btn.tag = i
            btn.accessibilityLabel = col.title
            btn.addTarget(self, action: #selector(presetColorTapped(_:)), for: .touchUpInside)
            colorRowCard.addSubview(btn)
            colorSwatchButtons.append(btn)
        }

        // Custom color swatch button with rainbow/eyedropper ring
        customColorSwatchButton.layer.cornerRadius = 14
        customColorSwatchButton.layer.borderWidth = 1.6
        let wheelIcon = UIImage(systemName: "paintpalette.fill",
                                withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
        customColorSwatchButton.setImage(wheelIcon, for: .normal)
        customColorSwatchButton.accessibilityLabel = "Eigene Papierfarbe wählen"
        customColorSwatchButton.addTarget(self, action: #selector(customColorTapped), for: .touchUpInside)
        colorRowCard.addSubview(customColorSwatchButton)

        sectionsDivider.backgroundColor = AppTheme.border.withAlphaComponent(0.7)
        bodyScrollView.addSubview(sectionsDivider)

        bodyScrollView.addSubview(categoriesContainer)

        addCategoryButton.usesFullPillCorners = false
        addCategoryButton.customCornerRadius = 12
        addCategoryButton.addTarget(self, action: #selector(addCategoryTapped), for: .touchUpInside)
        bodyScrollView.addSubview(addCategoryButton)

        rebuildCategorySections()
        refreshHeroAndControls()
    }

    private func configureGlassPillButton(_ btn: UIButton,
                                          title: String?,
                                          image: UIImage?,
                                          bg: UIColor,
                                          fg: UIColor) {
        #if compiler(>=6.0)
        if #available(iOS 26.0, *) {
            var glass = UIButton.Configuration.glass()
            glass.title = title
            glass.image = image
            glass.cornerStyle = .capsule
            glass.baseBackgroundColor = bg
            glass.baseForegroundColor = fg
            glass.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: title != nil ? 14 : 0,
                                                          bottom: 6, trailing: title != nil ? 14 : 0)
            if title != nil {
                glass.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                    var out = incoming
                    out.font = AppTheme.futuraDemi(14)
                    return out
                }
            }
            btn.configuration = glass
            btn.isPointerInteractionEnabled = true
            return
        }
        #endif
        var filled = UIButton.Configuration.filled()
        filled.title = title
        filled.image = image
        filled.cornerStyle = .capsule
        filled.baseBackgroundColor = bg
        filled.baseForegroundColor = fg
        filled.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: title != nil ? 14 : 0,
                                                       bottom: 6, trailing: title != nil ? 14 : 0)
        if title != nil {
            filled.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = AppTheme.futuraDemi(14)
                return out
            }
        }
        btn.configuration = filled
        btn.isPointerInteractionEnabled = true
    }

    private func configureCmTextField(_ field: UITextField) {
        field.font = AppTheme.futuraDemi(13.5)
        field.textColor = AppTheme.ink
        field.backgroundColor = AppTheme.surface
        field.layer.cornerRadius = 8
        field.layer.borderWidth = 0.8
        field.layer.borderColor = AppTheme.border.cgColor
        field.textAlignment = .center
        field.keyboardType = .decimalPad
        field.returnKeyType = .done
        field.delegate = self
        field.addTarget(self, action: #selector(customDimensionEdited), for: .editingChanged)
    }

    private func buildSizeMenu() -> UIMenu {
        var actions: [UIAction] = []
        for preset in PagePaperSize.standardPresets {
            let dims = preset.dimensions(for: selectedOrientation)
            let subtitle = PageTemplateDescriptor.formatCentimeters(widthMM: dims.width, heightMM: dims.height)
            let act = UIAction(
                title: preset.title,
                subtitle: subtitle,
                state: selectedSize == preset ? .on : .off
            ) { [weak self] _ in
                guard let self else { return }
                self.selectedSize = preset
                if preset == .widescreen { self.selectedOrientation = .landscape }
                let d = preset.dimensions(for: self.selectedOrientation)
                self.customWidthMM = d.width
                self.customHeightMM = d.height
                self.refreshHeroAndControls()
                self.refreshAllCategoryPreviews()
                self.setNeedsLayout()
            }
            actions.append(act)
        }
        let customAct = UIAction(
            title: PagePaperSize.custom.title,
            subtitle: PageTemplateDescriptor.formatCentimeters(widthMM: customWidthMM, heightMM: customHeightMM),
            state: selectedSize == .custom ? .on : .off
        ) { [weak self] _ in
            guard let self else { return }
            self.selectedSize = .custom
            self.refreshHeroAndControls()
            self.refreshAllCategoryPreviews()
            self.setNeedsLayout()
        }
        actions.append(customAct)
        return UIMenu(title: "Papiergröße", children: actions)
    }

    // MARK: Category Section Builder

    private func rebuildCategorySections() {
        for v in categorySectionViews { v.removeFromSuperview() }
        categorySectionViews.removeAll()
        cardLookup.removeAll()

        let cats = PageTemplateStore.shared.categories
        let scale = UIScreen.main.scale

        for (cIdx, cat) in cats.enumerated() {
            let section = UIView()
            section.tag = cIdx
            categoriesContainer.addSubview(section)
            categorySectionViews.append(section)

            // Category header row
            let header = UIView()
            header.tag = 100
            section.addSubview(header)

            let catLabel = UILabel()
            catLabel.text = cat.name
            catLabel.font = AppTheme.futuraDemi(15.5)
            catLabel.textColor = AppTheme.ink
            catLabel.tag = 101
            header.addSubview(catLabel)

            // Import custom template button (menu: Aus Fotos / Aus Dateien)
            let importBtn = UIButton(type: .system)
            var impCfg = UIButton.Configuration.plain()
            impCfg.title = "Importieren"
            impCfg.image = UIImage(systemName: "plus.circle.fill",
                                   withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
            impCfg.imagePadding = 5
            impCfg.baseForegroundColor = AppTheme.penSelection
            impCfg.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 6)
            impCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = AppTheme.futuraDemi(12.5)
                return out
            }
            importBtn.configuration = impCfg
            importBtn.showsMenuAsPrimaryAction = true
            let catID = cat.id
            importBtn.menu = UIMenu(title: "Vorlage importieren", children: [
                UIAction(title: "Aus Fotos", image: UIImage(systemName: "photo")) { [weak self] _ in
                    self?.onRequestImportTemplate?(.photoLibrary, catID)
                },
                UIAction(title: "Aus Dateien (PDF / Bild)", image: UIImage(systemName: "doc")) { [weak self] _ in
                    self?.onRequestImportTemplate?(.importFile, catID)
                }
            ])
            importBtn.tag = 102
            header.addSubview(importBtn)

            // Edit Mode controls on category header: Rename, Up, Down, Delete
            let editControls = UIStackView()
            editControls.axis = .horizontal
            editControls.spacing = 6
            editControls.alignment = .center
            editControls.isHidden = !isEditingTemplates
            editControls.tag = 103
            header.addSubview(editControls)

            let renameBtn = makeMiniIconButton("pencil", tint: AppTheme.ink)
            renameBtn.accessibilityLabel = "Kategorie umbenennen"
            renameBtn.addAction(UIAction { [weak self] _ in
                self?.promptRenameCategory(catID: catID, currentName: cat.name)
            }, for: .touchUpInside)
            editControls.addArrangedSubview(renameBtn)

            let upBtn = makeMiniIconButton("arrow.up", tint: AppTheme.ink)
            upBtn.isEnabled = cIdx > 0
            upBtn.alpha = cIdx > 0 ? 1 : 0.35
            upBtn.addAction(UIAction { [weak self] _ in
                PageTemplateStore.shared.moveCategory(id: catID, delta: -1)
                self?.rebuildCategorySections()
                self?.setNeedsLayout()
            }, for: .touchUpInside)
            editControls.addArrangedSubview(upBtn)

            let downBtn = makeMiniIconButton("arrow.down", tint: AppTheme.ink)
            downBtn.isEnabled = cIdx + 1 < cats.count
            downBtn.alpha = cIdx + 1 < cats.count ? 1 : 0.35
            downBtn.addAction(UIAction { [weak self] _ in
                PageTemplateStore.shared.moveCategory(id: catID, delta: 1)
                self?.rebuildCategorySections()
                self?.setNeedsLayout()
            }, for: .touchUpInside)
            editControls.addArrangedSubview(downBtn)

            let delCatBtn = makeMiniIconButton("trash", tint: .systemRed)
            delCatBtn.accessibilityLabel = "Kategorie löschen"
            delCatBtn.addAction(UIAction { [weak self] _ in
                self?.confirmDeleteCategory(catID: catID, name: cat.name)
            }, for: .touchUpInside)
            editControls.addArrangedSubview(delCatBtn)

            // Grid container
            let grid = UIView()
            grid.tag = 200
            section.addSubview(grid)

            if cat.items.isEmpty {
                let emptyLbl = UILabel()
                emptyLbl.text = "Keine Vorlagen in dieser Kategorie — tippe auf „Importieren“."
                emptyLbl.font = AppTheme.futuraMedium(12.5)
                emptyLbl.textColor = AppTheme.muted
                emptyLbl.numberOfLines = 2
                emptyLbl.tag = 299
                grid.addSubview(emptyLbl)
            } else {
                for (iIdx, item) in cat.items.enumerated() {
                    let desc = item.descriptor(
                        size: selectedSize,
                        orientation: selectedOrientation,
                        paperColor: selectedColor,
                        customWidthMM: customWidthMM,
                        customHeightMM: customHeightMM,
                        customColorHex: customColorHex)
                    let card = TemplateCardButton(
                        title: item.title,
                        subtitle: nil,
                        preview: PageTemplateRenderer.previewImage(
                            for: desc,
                            boundingBox: CGSize(width: 112, height: 128),
                            scale: scale),
                        highlighted: item.id == selectedItem.id)
                    card.isEditingCard = isEditingTemplates
                    card.canMoveLeft = iIdx > 0
                    card.canMoveRight = iIdx + 1 < cat.items.count
                    let itemID = item.id
                    card.onDeleteTapped = { [weak self] in
                        PageTemplateStore.shared.deleteTemplate(itemID: itemID, inCategory: catID)
                        self?.rebuildCategorySections()
                        self?.setNeedsLayout()
                    }
                    card.onMoveLeftTapped = { [weak self] in
                        PageTemplateStore.shared.moveTemplate(itemID: itemID, inCategory: catID, delta: -1)
                        self?.rebuildCategorySections()
                        self?.setNeedsLayout()
                    }
                    card.onMoveRightTapped = { [weak self] in
                        PageTemplateStore.shared.moveTemplate(itemID: itemID, inCategory: catID, delta: 1)
                        self?.rebuildCategorySections()
                        self?.setNeedsLayout()
                    }
                    card.addAction(UIAction { [weak self] _ in
                        guard let self else { return }
                        if self.isEditingTemplates {
                            self.promptRenameTemplate(itemID: itemID, categoryID: catID, currentTitle: item.title)
                        } else {
                            self.selectedItem = item
                            self.refreshHeroAndControls()
                        }
                    }, for: .touchUpInside)
                    grid.addSubview(card)
                    cardLookup.append((item, card))
                }
            }
        }
    }

    private func makeMiniIconButton(_ symbol: String, tint: UIColor) -> UIButton {
        let btn = UIButton(type: .system)
        let cfg = UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        btn.setImage(UIImage(systemName: symbol, withConfiguration: cfg), for: .normal)
        btn.tintColor = tint
        btn.backgroundColor = AppTheme.hover
        btn.layer.cornerRadius = 13
        btn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            btn.widthAnchor.constraint(equalToConstant: 26),
            btn.heightAnchor.constraint(equalToConstant: 26)
        ])
        return btn
    }

    // MARK: Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        backdropView.frame = bounds

        // V106 (#18): Larger spacious modal (never cramped!), adapting cleanly to Split View
        let safeW = bounds.width - safeAreaInsets.left - safeAreaInsets.right - 36
        let safeH = bounds.height - safeAreaInsets.top - safeAreaInsets.bottom - 36
        let modalW = max(320, min(820, safeW))
        let modalH = max(420, min(720, safeH))
        panel.frame = CGRect(
            x: floor((bounds.width - modalW) * 0.5),
            y: floor((bounds.height - modalH) * 0.5),
            width: modalW,
            height: modalH)

        // Header bar (2 distinct clean states!)
        let headerH: CGFloat = 60
        headerBar.frame = CGRect(x: 0, y: 0, width: modalW, height: headerH)
        closeButton.frame = CGRect(x: 12, y: 9, width: 42, height: 42)
        resetButton.sizeToFit()
        let resetW = max(108, ceil(resetButton.bounds.width) + 4)
        resetButton.frame = CGRect(x: 14, y: 12, width: resetW, height: 36)

        confirmButton.frame = CGRect(x: modalW - 54, y: 9, width: 42, height: 42)
        editButton.sizeToFit()
        let editW = max(98, ceil(editButton.bounds.width) + 4)
        editButton.frame = CGRect(x: confirmButton.frame.minX - editW - 8, y: 12, width: editW, height: 36)

        doneEditButton.sizeToFit()
        let doneW = max(78, ceil(doneEditButton.bounds.width) + 4)
        doneEditButton.frame = CGRect(x: modalW - doneW - 14, y: 12, width: doneW, height: 36)

        let titleInset = max(editW + 66, resetW + 24)
        let titleW = max(100, modalW - titleInset * 2)
        titleLabel.frame = CGRect(x: floor((modalW - titleW) * 0.5), y: 15, width: titleW, height: 30)
        headerDivider.frame = CGRect(x: 0, y: headerH, width: modalW, height: 0.75)

        // Body ScrollView
        let pad: CGFloat = 18
        bodyScrollView.frame = CGRect(x: 0, y: headerH + 1, width: modalW, height: max(80, modalH - headerH - 1))
        let contentW = modalW - pad * 2
        let wideHero = contentW >= 540
        let showCustomDims = (selectedSize == .custom) && !selectedItem.isCustomImported

        // Hero Preview + "Papier Einstellungen:" layout
        let heroPad: CGFloat = 14
        let settingsRowH: CGFloat = 42
        let settingsRowGap: CGFloat = 8
        let customDimsH: CGFloat = showCustomDims ? 44 : 0
        let settingsBlockH: CGFloat = 22 + 8 + settingsRowH + (showCustomDims ? (settingsRowGap + customDimsH) : 0)
            + settingsRowGap + settingsRowH + settingsRowGap + settingsRowH

        let heroH: CGFloat
        if wideHero {
            heroH = max(214, settingsBlockH + heroPad * 2)
        } else {
            heroH = 176 + 12 + settingsBlockH + heroPad * 2
        }
        heroContainer.frame = CGRect(x: pad, y: 14, width: contentW, height: heroH)

        let previewRegion: CGRect
        let settingsX: CGFloat
        let settingsW: CGFloat
        var settingsY: CGFloat
        if wideHero {
            let previewColW = min(210, floor(contentW * 0.34))
            previewRegion = CGRect(x: heroPad, y: heroPad,
                                   width: previewColW - heroPad,
                                   height: heroH - heroPad * 2 - 38)
            settingsX = previewColW + 14
            settingsW = contentW - settingsX - heroPad
            settingsY = heroPad
        } else {
            previewRegion = CGRect(x: heroPad, y: heroPad,
                                   width: contentW - heroPad * 2,
                                   height: 126)
            settingsX = heroPad
            settingsW = contentW - heroPad * 2
            settingsY = heroPad + 126 + 44
        }

        // Fit Hero Preview inside previewRegion preserving exact paper aspect ratio
        if let img = heroPreviewImageView.image, img.size.width > 0, img.size.height > 0 {
            let ratio = img.size.width / img.size.height
            let fitW: CGFloat
            let fitH: CGFloat
            if previewRegion.width / max(1, previewRegion.height) > ratio {
                fitH = previewRegion.height
                fitW = fitH * ratio
            } else {
                fitW = previewRegion.width
                fitH = fitW / ratio
            }
            heroPreviewShadowWrap.frame = CGRect(
                x: previewRegion.minX + (previewRegion.width - fitW) * 0.5,
                y: previewRegion.minY + (previewRegion.height - fitH) * 0.5,
                width: fitW, height: fitH)
            heroPreviewImageView.frame = heroPreviewShadowWrap.bounds
            heroPreviewShadowWrap.layer.shadowPath = UIBezierPath(
                roundedRect: heroPreviewShadowWrap.bounds, cornerRadius: 8).cgPath
        }
        heroPreviewTitleLabel.frame = CGRect(x: previewRegion.minX, y: previewRegion.maxY + 6,
                                             width: previewRegion.width, height: 18)
        heroPreviewMetaLabel.frame = CGRect(x: previewRegion.minX, y: previewRegion.maxY + 24,
                                            width: previewRegion.width, height: 15)

        // Papier Einstellungen rows
        settingsHeaderLabel.frame = CGRect(x: settingsX + 2, y: settingsY, width: settingsW, height: 22)
        settingsY += 28

        sizeRowButton.frame = CGRect(x: settingsX, y: settingsY, width: settingsW, height: settingsRowH)
        sizeMenuOverlayButton.frame = sizeRowButton.frame
        settingsY += settingsRowH + settingsRowGap

        customSizeContainer.isHidden = !showCustomDims
        if showCustomDims {
            customSizeContainer.frame = CGRect(x: settingsX, y: settingsY, width: settingsW, height: customDimsH)
            let innerPad: CGFloat = 10
            let lblW: CGFloat = 46
            let timesW: CGFloat = 20
            let fieldW = max(48, floor((settingsW - innerPad * 2 - lblW * 2 - timesW - 12) * 0.5))
            customWidthLabel.frame = CGRect(x: innerPad, y: 0, width: lblW, height: customDimsH)
            customWidthField.frame = CGRect(x: customWidthLabel.frame.maxX + 2, y: 7, width: fieldW, height: 30)
            customTimesLabel.frame = CGRect(x: customWidthField.frame.maxX + 4, y: 0, width: timesW, height: customDimsH)
            customHeightLabel.frame = CGRect(x: customTimesLabel.frame.maxX + 4, y: 0, width: lblW, height: customDimsH)
            customHeightField.frame = CGRect(x: customHeightLabel.frame.maxX + 2, y: 7, width: fieldW, height: 30)
            settingsY += customDimsH + settingsRowGap
        }

        orientationRowCard.frame = CGRect(x: settingsX, y: settingsY, width: settingsW, height: settingsRowH)
        let segW = min(210, max(150, settingsW * 0.56))
        orientationLabel.frame = CGRect(x: 13, y: 0, width: max(60, settingsW - segW - 22), height: settingsRowH)
        orientationSegmented.frame = CGRect(x: settingsW - segW - 8, y: 5, width: segW, height: 32)
        settingsY += settingsRowH + settingsRowGap

        colorRowCard.frame = CGRect(x: settingsX, y: settingsY, width: settingsW, height: settingsRowH)
        let swatchDiam: CGFloat = 28
        let swatchGap: CGFloat = 9
        let totalSwatches = colorSwatchButtons.count + 1
        let swatchesW = CGFloat(totalSwatches) * swatchDiam + CGFloat(totalSwatches - 1) * swatchGap
        colorLabel.frame = CGRect(x: 13, y: 0, width: max(60, settingsW - swatchesW - 24), height: settingsRowH)
        var sx = settingsW - swatchesW - 10
        for btn in colorSwatchButtons {
            btn.frame = CGRect(x: sx, y: (settingsRowH - swatchDiam) * 0.5, width: swatchDiam, height: swatchDiam)
            sx += swatchDiam + swatchGap
        }
        customColorSwatchButton.frame = CGRect(x: sx, y: (settingsRowH - swatchDiam) * 0.5,
                                               width: swatchDiam, height: swatchDiam)

        // Divider + Category Sections
        var y = heroContainer.frame.maxY + 14
        sectionsDivider.frame = CGRect(x: pad, y: y, width: contentW, height: 0.75)
        y += 14

        let cols = contentW >= 620 ? 5 : (contentW >= 460 ? 4 : 3)
        let cardGap: CGFloat = 10
        let cellW = floor((contentW - cardGap * CGFloat(cols - 1)) / CGFloat(cols))
        let cellH = max(112, min(142, floor(cellW * 1.06)))

        var catY: CGFloat = 0
        for section in categorySectionViews {
            guard let header = section.viewWithTag(100),
                  let titleLbl = header.viewWithTag(101) as? UILabel,
                  let importBtn = header.viewWithTag(102),
                  let editControls = header.viewWithTag(103),
                  let grid = section.viewWithTag(200) else { continue }

            let headerRowH: CGFloat = 32
            header.frame = CGRect(x: 0, y: 0, width: contentW, height: headerRowH)
            if isEditingTemplates {
                editControls.isHidden = false
                importBtn.isHidden = true
                let ctrlW: CGFloat = 4 * 26 + 3 * 6
                editControls.frame = CGRect(x: contentW - ctrlW, y: 3, width: ctrlW, height: 26)
                titleLbl.frame = CGRect(x: 2, y: 0, width: max(60, contentW - ctrlW - 10), height: headerRowH)
            } else {
                editControls.isHidden = true
                importBtn.isHidden = false
                importBtn.sizeToFit()
                let impW = ceil(importBtn.bounds.width)
                importBtn.frame = CGRect(x: contentW - impW, y: 2, width: impW, height: 28)
                titleLbl.frame = CGRect(x: 2, y: 0, width: max(60, contentW - impW - 10), height: headerRowH)
            }

            let cards = grid.subviews.compactMap { $0 as? TemplateCardButton }
            let gridH: CGFloat
            if cards.isEmpty {
                gridH = 40
                grid.viewWithTag(299)?.frame = CGRect(x: 4, y: 4, width: contentW - 8, height: 34)
            } else {
                for (i, card) in cards.enumerated() {
                    let c = i % cols
                    let r = i / cols
                    card.frame = CGRect(
                        x: CGFloat(c) * (cellW + cardGap),
                        y: CGFloat(r) * (cellH + cardGap),
                        width: cellW, height: cellH)
                }
                let rows = Int(ceil(Double(cards.count) / Double(cols)))
                gridH = CGFloat(rows) * cellH + CGFloat(max(0, rows - 1)) * cardGap
            }
            grid.frame = CGRect(x: 0, y: headerRowH + 6, width: contentW, height: gridH)

            let secH = headerRowH + 6 + gridH
            section.frame = CGRect(x: 0, y: catY, width: contentW, height: secH)
            catY += secH + 18
        }
        categoriesContainer.frame = CGRect(x: pad, y: y, width: contentW, height: max(20, catY))
        y += categoriesContainer.frame.height

        addCategoryButton.isHidden = !isEditingTemplates
        if isEditingTemplates {
            addCategoryButton.frame = CGRect(x: pad, y: y, width: contentW, height: 42)
            y += 56
        } else {
            y += 14
        }
        bodyScrollView.contentSize = CGSize(width: modalW, height: y)
    }

    // MARK: State Refresh

    private func refreshHeroAndControls() {
        let desc = currentDescriptor
        let scale = UIScreen.main.scale
        heroPreviewImageView.image = PageTemplateRenderer.previewImage(
            for: desc,
            boundingBox: CGSize(width: 190, height: 170),
            scale: scale)
        heroPreviewTitleLabel.text = desc.displayTitle
        let orientText = desc.orientation.title
        let dimsText = PageTemplateDescriptor.formatCentimeters(
            widthMM: desc.effectiveWidthMM, heightMM: desc.effectiveHeightMM)
        heroPreviewMetaLabel.text = "\(desc.paperSize == .custom ? dimsText : desc.paperSize.title) · \(orientText)"

        let sizeValue = selectedSize == .custom
            ? "Eigen (\(dimsText))"
            : selectedSize.title
        sizeRowButton.setValueText(sizeValue)
        sizeMenuOverlayButton.menu = buildSizeMenu()

        let settingsEnabled = !selectedItem.isCustomImported
        sizeRowButton.alpha = settingsEnabled ? 1 : 0.45
        sizeMenuOverlayButton.isEnabled = settingsEnabled
        orientationRowCard.alpha = settingsEnabled ? 1 : 0.45
        orientationSegmented.isEnabled = settingsEnabled
        colorRowCard.alpha = settingsEnabled ? 1 : 0.45

        if !customWidthField.isFirstResponder {
            customWidthField.text = String(format: "%.1f", customWidthMM / 10.0)
                .replacingOccurrences(of: ".", with: ",")
        }
        if !customHeightField.isFirstResponder {
            customHeightField.text = String(format: "%.1f", customHeightMM / 10.0)
                .replacingOccurrences(of: ".", with: ",")
        }

        orientationSegmented.selectedSegmentIndex = PageOrientation.allCases.firstIndex(of: selectedOrientation) ?? 0

        for (i, btn) in colorSwatchButtons.enumerated() {
            let col = PagePaperColor.presetSwatches[i]
            let active = (col == selectedColor)
            btn.layer.borderWidth = active ? 2.6 : 1.2
            btn.layer.borderColor = active
                ? AppTheme.penSelection.cgColor
                : AppTheme.border.resolvedColor(with: traitCollection).cgColor
        }
        let customBg = PaperHexColor.color(fromHex: customColorHex) ?? UIColor(red: 0.92, green: 0.95, blue: 0.98, alpha: 1)
        customColorSwatchButton.backgroundColor = customBg
        customColorSwatchButton.tintColor = PaperHexColor.isDark(customBg) ? .white : AppTheme.ink
        customColorSwatchButton.layer.borderWidth = selectedColor == .custom ? 2.6 : 1.4
        customColorSwatchButton.layer.borderColor = selectedColor == .custom
            ? AppTheme.penSelection.cgColor
            : AppTheme.border.resolvedColor(with: traitCollection).cgColor

        for pair in cardLookup {
            pair.card.isSelectedCard = (pair.item.id == selectedItem.id)
        }
        setNeedsLayout()
    }

    private func refreshAllCategoryPreviews() {
        let scale = UIScreen.main.scale
        for pair in cardLookup where !pair.item.isCustomImported {
            let desc = pair.item.descriptor(
                size: selectedSize,
                orientation: selectedOrientation,
                paperColor: selectedColor,
                customWidthMM: customWidthMM,
                customHeightMM: customHeightMM,
                customColorHex: customColorHex)
            pair.card.updatePreview(PageTemplateRenderer.previewImage(
                for: desc,
                boundingBox: CGSize(width: 112, height: 128),
                scale: scale))
        }
    }

    // MARK: Presentation

    func presentAnimated(in host: UIView) {
        frame = host.bounds
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.addSubview(self)
        setNeedsLayout()
        layoutIfNeeded()
        backdropView.alpha = 0
        panel.alpha = 0
        panel.transform = CGAffineTransform(scaleX: 0.93, y: 0.93)
        UIView.animate(withDuration: 0.28, delay: 0,
                       usingSpringWithDamping: 0.86, initialSpringVelocity: 0.16,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.backdropView.alpha = 1
            self.panel.alpha = 1
            self.panel.transform = .identity
        }
    }

    func dismissAnimated(completion: (() -> Void)? = nil) {
        endEditing(true)
        UIView.animate(withDuration: 0.18, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseIn]) {
            self.backdropView.alpha = 0
            self.panel.alpha = 0
            self.panel.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
        } completion: { _ in
            self.removeFromSuperview()
            completion?()
        }
    }

    // MARK: Actions

    @objc private func backdropTappedBounce() {
        // V106 (#18): NEVER dismiss on tapping outside the modal! Only give subtle focus feedback.
        endEditing(true)
        UIView.animate(withDuration: 0.09, animations: {
            self.panel.transform = CGAffineTransform(scaleX: 1.012, y: 1.012)
        }) { _ in
            UIView.animate(withDuration: 0.16, delay: 0,
                           usingSpringWithDamping: 0.72, initialSpringVelocity: 0.2) {
                self.panel.transform = .identity
            }
        }
    }

    @objc private func closeTapped() {
        dismissAnimated { [weak self] in self?.onDismiss?() }
    }

    @objc private func confirmTapped() {
        let descriptor = currentDescriptor
        dismissAnimated { [weak self] in
            self?.onConfirm?(descriptor)
        }
    }

    @objc private func toggleEditModeTapped() {
        isEditingTemplates.toggle()
        closeButton.isHidden = isEditingTemplates
        editButton.isHidden = isEditingTemplates
        confirmButton.isHidden = isEditingTemplates
        resetButton.isHidden = !isEditingTemplates
        doneEditButton.isHidden = !isEditingTemplates
        titleLabel.text = isEditingTemplates ? "Vorlagen bearbeiten" : "Mehr Vorlagen"
        rebuildCategorySections()
        setNeedsLayout()
    }

    @objc private func resetTapped() {
        guard let presenter = resolvedPresenter else {
            PageTemplateStore.shared.resetCategoriesToDefault()
            rebuildCategorySections()
            setNeedsLayout()
            return
        }
        let alert = UIAlertController(
            title: "Vorlagen zurücksetzen?",
            message: "Alle Kategorien und Standardvorlagen werden auf den Ursprungszustand zurückgesetzt.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Zurücksetzen", style: .destructive) { [weak self] _ in
            PageTemplateStore.shared.resetCategoriesToDefault()
            self?.selectedItem = .builtIn(.blank)
            self?.rebuildCategorySections()
            self?.refreshHeroAndControls()
            self?.setNeedsLayout()
        })
        presenter.present(alert, animated: true)
    }

    @objc private func orientationChanged(_ sender: UISegmentedControl) {
        guard PageOrientation.allCases.indices.contains(sender.selectedSegmentIndex) else { return }
        selectedOrientation = PageOrientation.allCases[sender.selectedSegmentIndex]
        if selectedSize == .custom {
            let lo = min(customWidthMM, customHeightMM)
            let hi = max(customWidthMM, customHeightMM)
            if selectedOrientation == .portrait {
                customWidthMM = lo; customHeightMM = hi
            } else {
                customWidthMM = hi; customHeightMM = lo
            }
        } else {
            let d = selectedSize.dimensions(for: selectedOrientation)
            customWidthMM = d.width; customHeightMM = d.height
        }
        refreshHeroAndControls()
        refreshAllCategoryPreviews()
    }

    @objc private func presetColorTapped(_ sender: UIButton) {
        guard PagePaperColor.presetSwatches.indices.contains(sender.tag) else { return }
        selectedColor = PagePaperColor.presetSwatches[sender.tag]
        refreshHeroAndControls()
        refreshAllCategoryPreviews()
    }

    @objc private func customColorTapped() {
        guard let presenter = resolvedPresenter else { return }
        let picker = UIColorPickerViewController()
        picker.supportsAlpha = false
        picker.selectedColor = PaperHexColor.color(fromHex: customColorHex) ?? .white
        picker.delegate = self
        picker.modalPresentationStyle = .popover
        if let pop = picker.popoverPresentationController {
            pop.sourceView = customColorSwatchButton
            pop.sourceRect = customColorSwatchButton.bounds
            pop.permittedArrowDirections = [.up, .down, .any]
        }
        presenter.present(picker, animated: true)
    }

    func colorPickerViewController(_ viewController: UIColorPickerViewController,
                                   didSelect color: UIColor,
                                   continuously: Bool) {
        applyPickedCustomColor(color)
    }

    private func applyPickedCustomColor(_ color: UIColor) {
        let hex = PaperHexColor.hexString(from: color)
        customColorHex = hex
        PageTemplateStore.shared.lastCustomPaperColorHex = hex
        selectedColor = .custom
        refreshHeroAndControls()
        refreshAllCategoryPreviews()
    }

    @objc private func customDimensionEdited() {
        func parseCM(_ text: String?) -> Double? {
            guard let t = text?.replacingOccurrences(of: ",", with: "."),
                  let v = Double(t), v >= 2.0, v <= 60.0 else { return nil }
            return v * 10.0
        }
        var changed = false
        if let w = parseCM(customWidthField.text) {
            customWidthMM = w; changed = true
        }
        if let h = parseCM(customHeightField.text) {
            customHeightMM = h; changed = true
        }
        if changed {
            selectedOrientation = customWidthMM > customHeightMM ? .landscape : .portrait
            refreshHeroAndControls()
            refreshAllCategoryPreviews()
        }
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    // MARK: Alerts for Category / Template Management

    private var resolvedPresenter: UIViewController? {
        if let hostViewController { return hostViewController }
        var r: UIResponder? = next
        while let curr = r {
            if let vc = curr as? UIViewController { return vc }
            r = curr.next
        }
        return window?.rootViewController
    }

    @objc private func addCategoryTapped() {
        guard let presenter = resolvedPresenter else { return }
        let alert = UIAlertController(title: "Neue Kategorie", message: nil, preferredStyle: .alert)
        alert.addTextField { tf in tf.placeholder = "Name der Kategorie" }
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Hinzufügen", style: .default) { [weak self] _ in
            let name = alert.textFields?.first?.text ?? ""
            PageTemplateStore.shared.addCategory(name: name)
            self?.rebuildCategorySections()
            self?.setNeedsLayout()
        })
        presenter.present(alert, animated: true)
    }

    private func promptRenameCategory(catID: String, currentName: String) {
        guard let presenter = resolvedPresenter else { return }
        let alert = UIAlertController(title: "Kategorie umbenennen", message: nil, preferredStyle: .alert)
        alert.addTextField { tf in tf.text = currentName }
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Speichern", style: .default) { [weak self] _ in
            let name = alert.textFields?.first?.text ?? ""
            PageTemplateStore.shared.renameCategory(id: catID, to: name)
            self?.rebuildCategorySections()
            self?.setNeedsLayout()
        })
        presenter.present(alert, animated: true)
    }

    private func confirmDeleteCategory(catID: String, name: String) {
        guard let presenter = resolvedPresenter else {
            PageTemplateStore.shared.deleteCategory(id: catID)
            rebuildCategorySections()
            setNeedsLayout()
            return
        }
        let alert = UIAlertController(
            title: "„\(name)“ löschen?",
            message: "Diese Kategorie und die darin enthaltenen Vorlagen werden entfernt.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Löschen", style: .destructive) { [weak self] _ in
            PageTemplateStore.shared.deleteCategory(id: catID)
            self?.rebuildCategorySections()
            self?.setNeedsLayout()
        })
        presenter.present(alert, animated: true)
    }

    private func promptRenameTemplate(itemID: String, categoryID: String, currentTitle: String) {
        guard let presenter = resolvedPresenter else { return }
        let alert = UIAlertController(title: "Vorlage umbenennen", message: nil, preferredStyle: .alert)
        alert.addTextField { tf in tf.text = currentTitle }
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Speichern", style: .default) { [weak self] _ in
            let name = alert.textFields?.first?.text ?? ""
            PageTemplateStore.shared.renameTemplate(itemID: itemID, inCategory: categoryID, to: name)
            self?.rebuildCategorySections()
            self?.setNeedsLayout()
        })
        presenter.present(alert, animated: true)
    }
}
