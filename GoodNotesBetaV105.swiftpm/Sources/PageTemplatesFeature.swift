import UIKit

// MARK: - V105 (#22): Multi-Format Page Sizes, Templates, Persistence & Import Helpers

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

    var title: String {
        switch self {
        case .white: return "Weiß"
        case .cream: return "Creme"
        case .dark: return "Dunkel"
        }
    }

    var backgroundColor: UIColor {
        switch self {
        case .white: return .white
        case .cream: return UIColor(red: 0.992, green: 0.978, blue: 0.941, alpha: 1)
        case .dark: return UIColor(red: 0.135, green: 0.145, blue: 0.155, alpha: 1)
        }
    }

    var lineColor: UIColor {
        switch self {
        case .white: return UIColor(red: 0.68, green: 0.75, blue: 0.84, alpha: 0.56)
        case .cream: return UIColor(red: 0.72, green: 0.67, blue: 0.58, alpha: 0.52)
        case .dark: return UIColor(red: 0.55, green: 0.60, blue: 0.66, alpha: 0.34)
        }
    }

    var accentLineColor: UIColor {
        switch self {
        case .white: return UIColor(red: 0.86, green: 0.42, blue: 0.42, alpha: 0.45)
        case .cream: return UIColor(red: 0.82, green: 0.44, blue: 0.38, alpha: 0.42)
        case .dark: return UIColor(red: 0.72, green: 0.45, blue: 0.45, alpha: 0.42)
        }
    }
}

enum PageTemplatePattern: String, Codable, CaseIterable, Hashable {
    case blank
    case dotted
    case squared
    case squaredLarge
    case lined
    case linedWide
    case cornell
    case millimeter
    case music
    case todo
    case importedImage

    static var selectableTemplates: [PageTemplatePattern] {
        [.blank, .dotted, .squared, .squaredLarge, .lined, .linedWide, .cornell, .millimeter, .music, .todo]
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
        case .millimeter: return "Millimeter"
        case .music: return "Notenblatt"
        case .todo: return "To-Do"
        case .importedImage: return "Importiert"
        }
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

    static let defaultBlankA5 = PageTemplateDescriptor(
        paperSize: .a5,
        widthMillimeters: 148,
        heightMillimeters: 210,
        orientation: .portrait,
        pattern: .blank,
        paperColor: .white,
        importedImageID: nil)

    static func standard(size: PagePaperSize,
                         orientation: PageOrientation? = nil,
                         pattern: PageTemplatePattern,
                         paperColor: PagePaperColor = .white) -> PageTemplateDescriptor {
        let orient = orientation ?? size.defaultOrientation
        let dims = size.dimensions(for: orient)
        return PageTemplateDescriptor(
            paperSize: size,
            widthMillimeters: dims.width,
            heightMillimeters: dims.height,
            orientation: orient,
            pattern: pattern,
            paperColor: paperColor,
            importedImageID: nil)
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

    /// Converts raster image pixel dimensions into physical millimeters relative to A5
    /// (at 144 px/inch = 2x Retina 72pt standard so 380x380px -> 6.7cm x 6.7cm,
    /// while preserving exact aspect ratio and sane physical bounds).
    static func importedImage(image: UIImage, physicalMillimeters: CGSize? = nil) -> PageTemplateDescriptor {
        let id = UUID()
        PageTemplateImageCache.shared.store(image, for: id)
        let mmW: Double
        let mmH: Double
        if let physicalMillimeters, physicalMillimeters.width > 1, physicalMillimeters.height > 1 {
            mmW = Double(physicalMillimeters.width)
            mmH = Double(physicalMillimeters.height)
        } else {
            let pxW = max(1, Double(image.size.width * image.scale))
            let pxH = max(1, Double(image.size.height * image.scale))
            // 144 px per inch (2x Retina PDF/pt scale): 25.4 / 144.0 mm per pixel
            var rawW = pxW * 25.4 / 144.0
            var rawH = pxH * 25.4 / 144.0
            // Keep aspect ratio strictly intact while clamping extreme outliers gracefully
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
            importedImageID: id)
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
        pattern.title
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
        return "\(fmt(widthMM / 10.0))cm x \(fmt(heightMM / 10.0))cm"
    }

    /// Compares templates for deduplication in "Empfohlen".
    func matchesForRecommendation(_ other: PageTemplateDescriptor) -> Bool {
        if isImported || other.isImported {
            return importedImageID != nil && importedImageID == other.importedImageID
        }
        return paperSize == other.paperSize &&
               orientation == other.orientation &&
               pattern == other.pattern &&
               paperColor == other.paperColor &&
               abs(widthMillimeters - other.widthMillimeters) < 1.0 &&
               abs(heightMillimeters - other.heightMillimeters) < 1.0
    }
}

// MARK: - Thread-Safe Cache for Imported Page Template Backgrounds

final class PageTemplateImageCache {
    static let shared = PageTemplateImageCache()
    private let lock = NSLock()
    private var images: [UUID: UIImage] = [:]

    func store(_ image: UIImage, for id: UUID) {
        lock.lock()
        images[id] = image
        lock.unlock()
    }

    func image(for id: UUID?) -> UIImage? {
        guard let id else { return nil }
        lock.lock()
        let img = images[id]
        lock.unlock()
        return img
    }
}

// MARK: - Insert Position & Recent Templates Persistence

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

final class PageTemplateStore {
    static let shared = PageTemplateStore()

    private let insertPositionKey = "GoodNotesV105.AddPageInsertPosition"
    private let recentTemplatesKey = "GoodNotesV105.RecentPageTemplates"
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

    private(set) var recentTemplates: [PageTemplateDescriptor] = []

    private init() {
        load()
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: recentTemplatesKey),
              let decoded = try? JSONDecoder().decode([PageTemplateDescriptor].self, from: data) else {
            recentTemplates = []
            return
        }
        // Never allow imported images in recent templates.
        recentTemplates = Array(decoded.filter { !$0.isImported }.prefix(maxPersistedRecents))
    }

    private func save() {
        let filtered = Array(recentTemplates.filter { !$0.isImported }.prefix(maxPersistedRecents))
        if let data = try? JSONEncoder().encode(filtered) {
            UserDefaults.standard.set(data, forKey: recentTemplatesKey)
        }
    }

    /// Records a newly chosen standard template into the persisted recent list (max 11).
    /// Imported backgrounds (Bild / Scannen / Foto / Datei) are intentionally NEVER saved!
    func recordUsed(_ template: PageTemplateDescriptor) {
        guard !template.isImported else { return }
        recentTemplates.removeAll { $0.matchesForRecommendation(template) }
        recentTemplates.insert(template, at: 0)
        if recentTemplates.count > maxPersistedRecents {
            recentTemplates = Array(recentTemplates.prefix(maxPersistedRecents))
        }
        save()
    }

    struct RecommendationCard {
        let title: String
        let subtitle: String
        let template: PageTemplateDescriptor
        let isCurrent: Bool
    }

    /// Builds up to 10 cards for "Empfohlen":
    /// 1. Always "Aktuelle Vorlage" + size subtitle (e.g. "A5" or "6,7cm x 6,7cm")
    /// 2..10. Recently used templates (deduped against current; fallback Kariert & Liniert in current size)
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

        // Initial defaults before user has built up history: Kariert & Liniert in current page size!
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
                importedImageID: nil)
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

// MARK: - Pure Vector + Imported-Image Page Template Renderer

enum PageTemplateRenderer {
    static func draw(template: PageTemplateDescriptor, in ctx: CGContext, frame: CGRect) {
        guard frame.width > 1, frame.height > 1 else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: frame)

        // 1. Base paper sheet color
        ctx.setFillColor(template.paperColor.backgroundColor.cgColor)
        ctx.fill(frame)

        // 2. Imported page-template background (NOT an image stroke object)
        if template.pattern == .importedImage,
           let img = PageTemplateImageCache.shared.image(for: template.importedImageID),
           let cg = img.cgImage {
            // Draw respecting UIImage orientation cleanly via UIGraphics push/draw
            UIGraphicsPushContext(ctx)
            img.draw(in: frame)
            UIGraphicsPopContext()
            _ = cg
            return
        }

        guard template.pattern != .blank else { return }

        let widthMM = max(20.0, template.widthMillimeters)
        let heightMM = max(20.0, template.heightMillimeters)
        let ptsPerMMX = frame.width / CGFloat(widthMM)
        let ptsPerMMY = frame.height / CGFloat(heightMM)
        let ptsPerMM = (ptsPerMMX + ptsPerMMY) * 0.5
        let hair = max(0.45, min(1.3, ptsPerMM * 0.22))
        let lineColor = template.paperColor.lineColor.cgColor
        let accentColor = template.paperColor.accentLineColor.cgColor

        ctx.setShouldAntialias(true)
        ctx.setAllowsAntialiasing(true)

        switch template.pattern {
        case .blank, .importedImage:
            break

        case .dotted:
            let stepMM: CGFloat = 5.0
            let marginMM: CGFloat = 6.0
            let r = max(0.55, min(1.5, ptsPerMM * 0.28))
            ctx.setFillColor(lineColor)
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

        case .cornell:
            let headerY = frame.minY + frame.height * 0.12
            let summaryY = frame.minY + frame.height * 0.84
            let cueX = frame.minX + frame.width * 0.30
            let sidePad = frame.width * 0.05
            // Ruled notes lines inside right notes region
            ctx.setStrokeColor(lineColor)
            ctx.setLineWidth(hair)
            let stepPts = max(5, 7.0 * ptsPerMMY)
            var y = headerY + stepPts
            while y < summaryY - 2 {
                ctx.move(to: CGPoint(x: cueX + 4, y: y))
                ctx.addLine(to: CGPoint(x: frame.maxX - sidePad, y: y))
                y += stepPts
            }
            ctx.strokePath()
            // Accent dividers for Cornell sections
            ctx.setStrokeColor(accentColor)
            ctx.setLineWidth(max(0.8, hair * 1.6))
            ctx.move(to: CGPoint(x: frame.minX + sidePad, y: headerY))
            ctx.addLine(to: CGPoint(x: frame.maxX - sidePad, y: headerY))
            ctx.move(to: CGPoint(x: frame.minX + sidePad, y: summaryY))
            ctx.addLine(to: CGPoint(x: frame.maxX - sidePad, y: summaryY))
            ctx.move(to: CGPoint(x: cueX, y: headerY))
            ctx.addLine(to: CGPoint(x: cueX, y: summaryY))
            ctx.strokePath()

        case .millimeter:
            let marginMM: CGFloat = 6.0
            let startX = frame.minX + marginMM * ptsPerMMX
            let endX = frame.maxX - marginMM * ptsPerMMX
            let startY = frame.minY + marginMM * ptsPerMMY
            let endY = frame.maxY - marginMM * ptsPerMMY
            let show1mm = ptsPerMM >= 2.1
            // Fine 1mm/2mm grid
            let fineStep: CGFloat = show1mm ? 1.0 : 2.5
            ctx.setStrokeColor(template.paperColor.lineColor.withAlphaComponent(0.24).cgColor)
            ctx.setLineWidth(max(0.3, hair * 0.55))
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
            ctx.setStrokeColor(template.paperColor.lineColor.withAlphaComponent(0.62).cgColor)
            ctx.setLineWidth(max(0.6, hair * 1.15))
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

        case .music:
            let sidePad = frame.width * 0.08
            let topPad = frame.height * 0.09
            let lineGap = max(1.6, 2.2 * ptsPerMMY)
            let staveGap = lineGap * 9.5
            ctx.setStrokeColor(lineColor)
            ctx.setLineWidth(max(0.45, hair * 0.95))
            var baseY = frame.minY + topPad
            while baseY + lineGap * 4 <= frame.maxY - frame.height * 0.06 {
                for l in 0..<5 {
                    let py = baseY + CGFloat(l) * lineGap
                    ctx.move(to: CGPoint(x: frame.minX + sidePad, y: py))
                    ctx.addLine(to: CGPoint(x: frame.maxX - sidePad, y: py))
                }
                baseY += staveGap
            }
            ctx.strokePath()

        case .todo:
            let stepMM: CGFloat = 9.0
            let topMarginMM: CGFloat = min(18.0, CGFloat(heightMM) * 0.10)
            let leftMarginMM: CGFloat = min(11.0, CGFloat(widthMM) * 0.08)
            let boxSize = max(3.5, 4.2 * ptsPerMM)
            ctx.setStrokeColor(lineColor)
            ctx.setLineWidth(max(0.5, hair))
            var yMM = topMarginMM
            while yMM <= CGFloat(heightMM) - 9.0 {
                let py = frame.minY + yMM * ptsPerMMY
                let bx = frame.minX + leftMarginMM * ptsPerMMX
                let boxRect = CGRect(x: bx, y: py - boxSize * 0.82, width: boxSize, height: boxSize)
                let boxPath = UIBezierPath(roundedRect: boxRect, cornerRadius: max(1, boxSize * 0.24))
                ctx.addPath(boxPath.cgPath)
                let lineStart = boxRect.maxX + max(3, 2.6 * ptsPerMMX)
                ctx.move(to: CGPoint(x: lineStart, y: py))
                ctx.addLine(to: CGPoint(x: frame.maxX - leftMarginMM * ptsPerMMX, y: py))
                yMM += stepMM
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

// MARK: - Redesigned "Seite hinzufügen" Popover (V105 #22)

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

    // PenPalette-style 3-segment control ("Vor dieser" | "Nach dieser" | "Letzte Seite")
    private let segmentTrack = UIView()
    private let segmentPill = UIView()
    private var segmentButtons: [AccessoryButton] = []

    // "Empfohlen" horizontal card strip (3 equal visible cards, up to 10 total)
    private let recommendedTitleLabel = UILabel()
    private let cardsScrollView = UIScrollView()
    private var cardViews: [TemplateCardButton] = []

    // PenPalette-Settings-style 5-row list
    private let actionsContainer = UIView()
    private var actionRows: [AccessoryButton] = []
    private var actionDividers: [UIView] = []

    init(currentTemplate: PageTemplateDescriptor) {
        self.currentTemplate = currentTemplate
        super.init(nibName: nil, bundle: nil)
        // Roughly the size of the Images popover (~344 x 476)
        preferredContentSize = CGSize(width: 344, height: 478)
    }

    required init?(coder: NSCoder) { fatalError("Use init(currentTemplate:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        recommendedCards = PageTemplateStore.shared.recommendedCards(forCurrent: currentTemplate)

        titleLabel.text = "Seite hinzufügen"
        titleLabel.font = AppTheme.futuraDemi(16.5)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        view.addSubview(titleLabel)

        closeButton.accessibilityLabel = "Schließen"
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        view.addSubview(closeButton)

        // PenPalette-style segmented track + sliding elevated pill
        segmentTrack.backgroundColor = AppTheme.hover
        segmentTrack.layer.cornerRadius = 11
        view.addSubview(segmentTrack)

        segmentPill.backgroundColor = AppTheme.surface
        segmentPill.layer.cornerRadius = 8.5
        segmentPill.layer.shadowColor = UIColor.black.cgColor
        segmentPill.layer.shadowOpacity = 0.11
        segmentPill.layer.shadowRadius = 4
        segmentPill.layer.shadowOffset = CGSize(width: 0, height: 1.5)
        segmentTrack.addSubview(segmentPill)

        for pos in PageInsertPosition.allCases {
            let btn = AccessoryButton(frame: .zero)
            btn.highlightsSurface = false
            btn.setTitle(pos.title, for: .normal)
            btn.titleLabel?.font = AppTheme.futuraMedium(12.5)
            btn.titleLabel?.adjustsFontSizeToFitWidth = true
            btn.titleLabel?.minimumScaleFactor = 0.85
            btn.tag = pos.rawValue
            btn.addTarget(self, action: #selector(segmentTapped(_:)), for: .touchUpInside)
            segmentTrack.addSubview(btn)
            segmentButtons.append(btn)
        }
        updateSegmentColors()

        // "Empfohlen" section
        recommendedTitleLabel.text = "Empfohlen"
        recommendedTitleLabel.font = AppTheme.futuraDemi(13)
        recommendedTitleLabel.textColor = AppTheme.muted
        view.addSubview(recommendedTitleLabel)

        cardsScrollView.showsHorizontalScrollIndicator = false
        cardsScrollView.showsVerticalScrollIndicator = false
        cardsScrollView.alwaysBounceHorizontal = true
        cardsScrollView.delaysContentTouches = false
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

        // PenPalette-Settings-style grouped 5-row action list
        actionsContainer.backgroundColor = AppTheme.hover.withAlphaComponent(0.55)
        actionsContainer.layer.cornerRadius = 15
        actionsContainer.clipsToBounds = true
        view.addSubview(actionsContainer)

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
             UIImage(systemName: "doc.viewfinder",
                     withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium))?
                .withTintColor(AppTheme.penSelection, renderingMode: .alwaysOriginal),
             false, #selector(scanDocumentsTapped(_:))),
            ("Foto aufnehmen",
             UIImage(systemName: "camera",
                     withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium))?
                .withTintColor(AppTheme.penSelection, renderingMode: .alwaysOriginal),
             false, #selector(takePhotoTapped(_:))),
            ("Importieren",
             UIImage(systemName: "square.and.arrow.down",
                     withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium))?
                .withTintColor(AppTheme.penSelection, renderingMode: .alwaysOriginal),
             false, #selector(importFileTapped(_:)))
        ]

        for (i, def) in rowDefs.enumerated() {
            let row = Self.makeSettingsRowButton(title: def.title, icon: def.icon, showsChevron: def.chevron)
            row.addTarget(self, action: def.action, for: .touchUpInside)
            actionsContainer.addSubview(row)
            actionRows.append(row)
            if i + 1 < rowDefs.count {
                let div = UIView()
                div.backgroundColor = AppTheme.border
                actionsContainer.addSubview(div)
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

        // Segmented control
        let segY: CGFloat = 50
        let segH: CGFloat = 34
        segmentTrack.frame = CGRect(x: pad, y: segY, width: w - pad * 2, height: segH)
        let segW = (segmentTrack.bounds.width - 6) / CGFloat(max(1, segmentButtons.count))
        for (i, btn) in segmentButtons.enumerated() {
            btn.frame = CGRect(x: 3 + CGFloat(i) * segW, y: 3, width: segW, height: segH - 6)
        }
        positionSegmentPill(animated: false)

        // "Empfohlen" header + 3-equal-card horizontal strip
        let recLabelY = segY + segH + 12
        recommendedTitleLabel.frame = CGRect(x: pad + 2, y: recLabelY, width: w - pad * 2, height: 18)

        let cardsY = recLabelY + 22
        let cardsH: CGFloat = 138
        cardsScrollView.frame = CGRect(x: pad, y: cardsY, width: w - pad * 2, height: cardsH)
        let cardGap: CGFloat = 8
        let cardW = floor((cardsScrollView.bounds.width - cardGap * 2) / 3.0)
        for (i, cv) in cardViews.enumerated() {
            cv.frame = CGRect(x: CGFloat(i) * (cardW + cardGap), y: 0, width: cardW, height: cardsH)
        }
        let totalCardsW = CGFloat(cardViews.count) * cardW + CGFloat(max(0, cardViews.count - 1)) * cardGap
        cardsScrollView.contentSize = CGSize(width: max(cardsScrollView.bounds.width, totalCardsW), height: cardsH)
        cardsScrollView.isScrollEnabled = totalCardsW > cardsScrollView.bounds.width + 1

        // 5-row grouped option list
        let listY = cardsY + cardsH + 12
        let rowH: CGFloat = 41
        let listH = CGFloat(actionRows.count) * rowH
        actionsContainer.frame = CGRect(x: pad, y: listY, width: w - pad * 2, height: listH)
        for (i, row) in actionRows.enumerated() {
            row.frame = CGRect(x: 0, y: CGFloat(i) * rowH, width: actionsContainer.bounds.width, height: rowH)
            if i < actionDividers.count {
                actionDividers[i].frame = CGRect(x: 44, y: CGFloat(i + 1) * rowH - 0.5,
                                                 width: actionsContainer.bounds.width - 44, height: 0.6)
            }
        }
    }

    private func positionSegmentPill(animated: Bool) {
        let idx = selectedPosition.rawValue
        guard segmentButtons.indices.contains(idx) else { return }
        let target = segmentButtons[idx].frame
        let apply = { self.segmentPill.frame = target }
        if animated {
            UIView.animate(withDuration: 0.22, delay: 0,
                           usingSpringWithDamping: 0.86, initialSpringVelocity: 0.15,
                           options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: apply)
        } else {
            apply()
        }
    }

    private func updateSegmentColors() {
        for (i, btn) in segmentButtons.enumerated() {
            let active = (i == selectedPosition.rawValue)
            btn.setTitleColor(active ? AppTheme.ink : AppTheme.muted, for: .normal)
            btn.titleLabel?.font = active ? AppTheme.futuraDemi(12.5) : AppTheme.futuraMedium(12.5)
        }
    }

    @objc private func segmentTapped(_ sender: AccessoryButton) {
        guard let pos = PageInsertPosition(rawValue: sender.tag) else { return }
        onActivation?(sender, sender.wasPressedByPencil)
        selectedPosition = pos
        PageTemplateStore.shared.insertPosition = pos
        updateSegmentColors()
        positionSegmentPill(animated: true)
    }

    @objc private func cardTapped(_ sender: TemplateCardButton) {
        guard recommendedCards.indices.contains(sender.tag) else { return }
        onActivation?(sender, sender.wasPressedByPencil)
        let card = recommendedCards[sender.tag]
        let pos = selectedPosition
        onBubbleDismiss?()
        onInsertTemplate?(card.template, pos)
    }

    @objc private func moreTemplatesTapped(_ sender: AccessoryButton) {
        onActivation?(sender, sender.wasPressedByPencil)
        let pos = selectedPosition
        onBubbleDismiss?()
        onOpenMoreTemplates?(pos)
    }

    @objc private func importImageTapped(_ sender: AccessoryButton) {
        onActivation?(sender, sender.wasPressedByPencil)
        let pos = selectedPosition
        onBubbleDismiss?()
        onImportSource?(.photoLibrary, pos)
    }

    @objc private func scanDocumentsTapped(_ sender: AccessoryButton) {
        onActivation?(sender, sender.wasPressedByPencil)
        let pos = selectedPosition
        onBubbleDismiss?()
        onImportSource?(.scanDocuments, pos)
    }

    @objc private func takePhotoTapped(_ sender: AccessoryButton) {
        onActivation?(sender, sender.wasPressedByPencil)
        let pos = selectedPosition
        onBubbleDismiss?()
        onImportSource?(.takePhoto, pos)
    }

    @objc private func importFileTapped(_ sender: AccessoryButton) {
        onActivation?(sender, sender.wasPressedByPencil)
        let pos = selectedPosition
        onBubbleDismiss?()
        onImportSource?(.importFile, pos)
    }

    @objc private func closeTapped() {
        onActivation?(closeButton, closeButton.wasPressedByPencil)
        onBubbleDismiss?()
    }

    private static func scaledAsset(_ name: String, size: CGFloat) -> UIImage? {
        guard let raw = UIImage(named: name, in: .module, compatibleWith: nil) else { return nil }
        return UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { _ in
            raw.draw(in: CGRect(x: 0, y: 0, width: size, height: size))
        }.withRenderingMode(.alwaysOriginal)
    }

    private static func makeSettingsRowButton(title: String, icon: UIImage?, showsChevron: Bool) -> AccessoryButton {
        let btn = AccessoryButton(frame: .zero)
        btn.restingColor = .clear
        btn.hoverSurfaceColor = AppTheme.hover
        btn.pressedSurfaceColor = AppTheme.pressed
        btn.layer.cornerRadius = 0
        var cfg = UIButton.Configuration.plain()
        cfg.title = title
        cfg.image = icon
        cfg.imagePadding = 11
        cfg.baseForegroundColor = AppTheme.ink
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 13, bottom: 0, trailing: 28)
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = AppTheme.futuraMedium(14.5)
            return out
        }
        btn.configuration = cfg
        btn.contentHorizontalAlignment = .leading
        if showsChevron {
            let chev = UIImageView(image: UIImage(
                systemName: "chevron.right",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)))
            chev.tintColor = AppTheme.muted
            chev.isUserInteractionEnabled = false
            chev.translatesAutoresizingMaskIntoConstraints = false
            btn.addSubview(chev)
            NSLayoutConstraint.activate([
                chev.trailingAnchor.constraint(equalTo: btn.trailingAnchor, constant: -14),
                chev.centerYAnchor.constraint(equalTo: btn.centerYAnchor)
            ])
        }
        return btn
    }
}

/// Interactive visual template card used in "Empfohlen" and "Mehr Vorlagen".
private final class TemplateCardButton: AccessoryButton {
    private let previewContainer = UIView()
    private let previewImageView = UIImageView()
    private let titleLbl = UILabel()
    private let subtitleLbl = UILabel()
    var isSelectedCard: Bool = false {
        didSet { updateBorder() }
    }

    init(title: String, subtitle: String?, preview: UIImage, highlighted: Bool = false) {
        self.isSelectedCard = highlighted
        super.init(frame: .zero)
        restingColor = .clear
        hoverSurfaceColor = AppTheme.hover.withAlphaComponent(0.65)
        pressedSurfaceColor = AppTheme.pressed
        layer.cornerRadius = 12
        animatePressScale = true

        previewContainer.isUserInteractionEnabled = false
        previewContainer.backgroundColor = .clear
        addSubview(previewContainer)

        previewImageView.image = preview
        previewImageView.contentMode = .scaleAspectFit
        previewImageView.layer.cornerRadius = 6
        previewImageView.clipsToBounds = true
        previewImageView.layer.borderWidth = 1
        previewImageView.isUserInteractionEnabled = false
        previewContainer.addSubview(previewImageView)

        previewContainer.layer.shadowColor = UIColor.black.cgColor
        previewContainer.layer.shadowOpacity = 0.14
        previewContainer.layer.shadowRadius = 5
        previewContainer.layer.shadowOffset = CGSize(width: 0, height: 2)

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

        updateBorder()
    }

    required init?(coder: NSCoder) { fatalError("Use init(title:subtitle:preview:)") }

    func updatePreview(_ image: UIImage) {
        previewImageView.image = image
        setNeedsLayout()
    }

    private func updateBorder() {
        previewImageView.layer.borderWidth = isSelectedCard ? 2.2 : 0.8
        previewImageView.layer.borderColor = isSelectedCard
            ? AppTheme.penSelection.cgColor
            : AppTheme.border.resolvedColor(with: traitCollection).cgColor
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let h = bounds.height
        let hasSub = !subtitleLbl.isHidden
        let textH: CGFloat = hasSub ? 32 : 20
        let previewArea = CGRect(x: 6, y: 6, width: max(12, w - 12), height: max(20, h - textH - 10))
        previewContainer.frame = previewArea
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
            previewImageView.frame = CGRect(
                x: (previewArea.width - fitW) * 0.5,
                y: (previewArea.height - fitH) * 0.5,
                width: fitW, height: fitH)
        } else {
            previewImageView.frame = previewContainer.bounds
        }
        let titleY = previewArea.maxY + 4
        titleLbl.frame = CGRect(x: 2, y: titleY, width: w - 4, height: 15)
        if hasSub {
            subtitleLbl.frame = CGRect(x: 2, y: titleY + 15, width: w - 4, height: 14)
        }
    }
}

// MARK: - Centered Square "Mehr Vorlagen" Modal (V105 #22)

final class MoreTemplatesOverlayView: UIView {
    var onConfirm: ((PageTemplateDescriptor) -> Void)?
    var onDismiss: (() -> Void)?

    private var selectedSize: PagePaperSize
    private var selectedOrientation: PageOrientation
    private var selectedColor: PagePaperColor
    private var selectedPattern: PageTemplatePattern

    private let backdropView = UIView()
    private let panel = UIView()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let titleLabel = UILabel()
    private let confirmButton = UIButton(type: .system)
    private let confirmGlass = UIVisualEffectView(effect: nil)
    private let headerDivider = UIView()

    // Paper size chips
    private let sizeScrollView = UIScrollView()
    private var sizeChips: [AccessoryButton] = []

    // Orientation segmented toggle + Paper color swatches
    private let orientationTrack = UIView()
    private let orientationPill = UIView()
    private var orientationButtons: [AccessoryButton] = []
    private var colorButtons: [UIButton] = []

    // Template preview grid
    private let gridScrollView = UIScrollView()
    private var templateCards: [(PageTemplatePattern, TemplateCardButton)] = []

    init(initialTemplate: PageTemplateDescriptor) {
        if initialTemplate.isImported || initialTemplate.paperSize == .custom {
            self.selectedSize = .a5
            self.selectedOrientation = initialTemplate.orientation
            self.selectedColor = .white
            self.selectedPattern = .blank
        } else {
            self.selectedSize = initialTemplate.paperSize
            self.selectedOrientation = initialTemplate.orientation
            self.selectedColor = initialTemplate.paperColor
            self.selectedPattern = initialTemplate.pattern == .importedImage ? .blank : initialTemplate.pattern
        }
        super.init(frame: .zero)
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError("Use init(initialTemplate:)") }

    private var currentDescriptor: PageTemplateDescriptor {
        PageTemplateDescriptor.standard(
            size: selectedSize,
            orientation: selectedOrientation,
            pattern: selectedPattern,
            paperColor: selectedColor)
    }

    private func setupUI() {
        backgroundColor = .clear

        // Full-window dim backdrop blocking touches behind modal
        backdropView.backgroundColor = UIColor.black.withAlphaComponent(0.42)
        let tap = UITapGestureRecognizer(target: self, action: #selector(backdropTapped))
        backdropView.addGestureRecognizer(tap)
        addSubview(backdropView)

        panel.backgroundColor = AppTheme.surface
        panel.layer.cornerRadius = 26
        panel.layer.borderWidth = 0.8
        panel.layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
        panel.layer.shadowColor = UIColor.black.cgColor
        panel.layer.shadowOpacity = 0.28
        panel.layer.shadowRadius = 28
        panel.layer.shadowOffset = CGSize(width: 0, height: 14)
        panel.clipsToBounds = false
        addSubview(panel)

        // Top-left Liquid Glass X button
        closeButton.accessibilityLabel = "Schließen"
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        panel.addSubview(closeButton)

        // Centered Title
        titleLabel.text = "Mehr Vorlagen"
        titleLabel.font = AppTheme.futuraDemi(17.5)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        panel.addSubview(titleLabel)

        // Top-right Blue Liquid Glass Checkmark button
        if #available(iOS 26.0, *) {
            let glass = UIGlassEffect(style: .regular)
            glass.tintColor = UIColor.systemBlue.withAlphaComponent(0.86)
            glass.isInteractive = true
            confirmGlass.effect = glass
        } else {
            confirmGlass.effect = UIBlurEffect(style: .systemChromeMaterial)
            confirmGlass.contentView.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.90)
        }
        confirmGlass.clipsToBounds = true
        confirmGlass.layer.cornerRadius = 20
        confirmGlass.isUserInteractionEnabled = false
        confirmButton.addSubview(confirmGlass)

        let checkImg = UIImage(
            systemName: "checkmark",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .bold))
        confirmButton.setImage(checkImg, for: .normal)
        confirmButton.tintColor = .white
        confirmButton.layer.cornerRadius = 20
        confirmButton.layer.shadowColor = UIColor.systemBlue.cgColor
        confirmButton.layer.shadowOpacity = 0.32
        confirmButton.layer.shadowRadius = 8
        confirmButton.layer.shadowOffset = CGSize(width: 0, height: 3)
        confirmButton.accessibilityLabel = "Vorlage anwenden"
        confirmButton.addTarget(self, action: #selector(confirmTapped), for: .touchUpInside)
        panel.addSubview(confirmButton)

        headerDivider.backgroundColor = AppTheme.border
        panel.addSubview(headerDivider)

        // Paper sizes horizontal chip strip
        sizeScrollView.showsHorizontalScrollIndicator = false
        sizeScrollView.showsVerticalScrollIndicator = false
        panel.addSubview(sizeScrollView)
        for (i, sz) in PagePaperSize.standardPresets.enumerated() {
            let chip = AccessoryButton(frame: .zero)
            chip.setTitle(sz.title, for: .normal)
            chip.titleLabel?.font = AppTheme.futuraDemi(13)
            chip.layer.cornerRadius = 15
            chip.tag = i
            chip.addTarget(self, action: #selector(sizeChipTapped(_:)), for: .touchUpInside)
            sizeScrollView.addSubview(chip)
            sizeChips.append(chip)
        }

        // Orientation toggle + Paper color swatches
        orientationTrack.backgroundColor = AppTheme.hover
        orientationTrack.layer.cornerRadius = 10
        panel.addSubview(orientationTrack)
        orientationPill.backgroundColor = AppTheme.surface
        orientationPill.layer.cornerRadius = 8
        orientationPill.layer.shadowColor = UIColor.black.cgColor
        orientationPill.layer.shadowOpacity = 0.10
        orientationPill.layer.shadowRadius = 3
        orientationPill.layer.shadowOffset = CGSize(width: 0, height: 1)
        orientationTrack.addSubview(orientationPill)
        for (i, orient) in PageOrientation.allCases.enumerated() {
            let btn = AccessoryButton(frame: .zero)
            btn.highlightsSurface = false
            btn.setTitle(orient.title, for: .normal)
            btn.titleLabel?.font = AppTheme.futuraMedium(12.5)
            btn.tag = i
            btn.addTarget(self, action: #selector(orientationTapped(_:)), for: .touchUpInside)
            orientationTrack.addSubview(btn)
            orientationButtons.append(btn)
        }

        for (i, col) in PagePaperColor.allCases.enumerated() {
            let btn = UIButton(type: .custom)
            btn.backgroundColor = col.backgroundColor
            btn.layer.cornerRadius = 14
            btn.layer.borderWidth = 1.5
            btn.tag = i
            btn.accessibilityLabel = col.title
            btn.addTarget(self, action: #selector(paperColorTapped(_:)), for: .touchUpInside)
            panel.addSubview(btn)
            colorButtons.append(btn)
        }

        // Scrollable 3-column template preview grid
        gridScrollView.showsVerticalScrollIndicator = true
        gridScrollView.alwaysBounceVertical = true
        panel.addSubview(gridScrollView)
        for pat in PageTemplatePattern.selectableTemplates {
            let desc = PageTemplateDescriptor.standard(
                size: selectedSize,
                orientation: selectedOrientation,
                pattern: pat,
                paperColor: selectedColor)
            let card = TemplateCardButton(
                title: pat.title,
                subtitle: nil,
                preview: PageTemplateRenderer.previewImage(
                    for: desc,
                    boundingBox: CGSize(width: 112, height: 126),
                    scale: UIScreen.main.scale),
                highlighted: pat == selectedPattern)
            card.addTarget(self, action: #selector(templateCardTapped(_:)), for: .touchUpInside)
            gridScrollView.addSubview(card)
            templateCards.append((pat, card))
        }

        refreshControlStyles(animated: false)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdropView.frame = bounds
        let safeW = bounds.width - safeAreaInsets.left - safeAreaInsets.right - 36
        let safeH = bounds.height - safeAreaInsets.top - safeAreaInsets.bottom - 44
        // Centered square modal!
        let side = max(300, min(560, min(safeW, safeH)))
        panel.frame = CGRect(
            x: floor((bounds.width - side) * 0.5),
            y: floor((bounds.height - side) * 0.5),
            width: side,
            height: side)

        let pad: CGFloat = 16
        closeButton.frame = CGRect(x: 12, y: 10, width: 42, height: 42)
        confirmButton.frame = CGRect(x: side - 52, y: 11, width: 40, height: 40)
        confirmGlass.frame = confirmButton.bounds
        if let imgView = confirmButton.imageView {
            confirmButton.bringSubviewToFront(imgView)
        }
        titleLabel.frame = CGRect(x: 60, y: 16, width: side - 120, height: 30)
        headerDivider.frame = CGRect(x: 0, y: 60, width: side, height: 0.75)

        // Row 1: Paper Size Chips
        let sizeY: CGFloat = 70
        sizeScrollView.frame = CGRect(x: pad, y: sizeY, width: side - pad * 2, height: 34)
        var cx: CGFloat = 0
        for chip in sizeChips {
            let tw = chip.titleLabel?.sizeThatFits(CGSize(width: 160, height: 30)).width ?? 40
            let cw = max(46, ceil(tw) + 22)
            chip.frame = CGRect(x: cx, y: 2, width: cw, height: 30)
            cx += cw + 8
        }
        sizeScrollView.contentSize = CGSize(width: max(sizeScrollView.bounds.width, cx - 8), height: 34)

        // Row 2: Orientation + Paper Colors
        let row2Y = sizeY + 42
        let colorSpacing: CGFloat = 8
        let colorDiam: CGFloat = 28
        let colorsTotalW = CGFloat(colorButtons.count) * colorDiam + CGFloat(max(0, colorButtons.count - 1)) * colorSpacing
        let orientW = max(160, side - pad * 2 - colorsTotalW - 14)
        orientationTrack.frame = CGRect(x: pad, y: row2Y, width: orientW, height: 32)
        let oBtnW = (orientW - 6) * 0.5
        for (i, btn) in orientationButtons.enumerated() {
            btn.frame = CGRect(x: 3 + CGFloat(i) * oBtnW, y: 3, width: oBtnW, height: 26)
        }
        positionOrientationPill(animated: false)

        let colorsStartX = side - pad - colorsTotalW
        for (i, btn) in colorButtons.enumerated() {
            btn.frame = CGRect(
                x: colorsStartX + CGFloat(i) * (colorDiam + colorSpacing),
                y: row2Y + 2,
                width: colorDiam,
                height: colorDiam)
        }

        // Row 3: Template Grid (3 columns)
        let gridY = row2Y + 42
        gridScrollView.frame = CGRect(x: pad, y: gridY, width: side - pad * 2, height: max(80, side - gridY - pad))
        let cols = 3
        let gap: CGFloat = 10
        let cellW = floor((gridScrollView.bounds.width - gap * CGFloat(cols - 1)) / CGFloat(cols))
        let cellH: CGFloat = max(116, min(146, floor(cellW * 0.98)))
        for (i, pair) in templateCards.enumerated() {
            let col = i % cols
            let row = i / cols
            pair.1.frame = CGRect(
                x: CGFloat(col) * (cellW + gap),
                y: CGFloat(row) * (cellH + gap),
                width: cellW,
                height: cellH)
        }
        let rows = Int(ceil(Double(templateCards.count) / Double(cols)))
        let totalGridH = CGFloat(rows) * cellH + CGFloat(max(0, rows - 1)) * gap + 4
        gridScrollView.contentSize = CGSize(width: gridScrollView.bounds.width, height: totalGridH)
    }

    func presentAnimated(in host: UIView) {
        frame = host.bounds
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.addSubview(self)
        setNeedsLayout()
        layoutIfNeeded()
        backdropView.alpha = 0
        panel.alpha = 0
        panel.transform = CGAffineTransform(scaleX: 0.92, y: 0.92)
        UIView.animate(withDuration: 0.28, delay: 0,
                       usingSpringWithDamping: 0.86, initialSpringVelocity: 0.16,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.backdropView.alpha = 1
            self.panel.alpha = 1
            self.panel.transform = .identity
        }
    }

    func dismissAnimated(completion: (() -> Void)? = nil) {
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

    private func positionOrientationPill(animated: Bool) {
        let idx = PageOrientation.allCases.firstIndex(of: selectedOrientation) ?? 0
        guard orientationButtons.indices.contains(idx) else { return }
        let target = orientationButtons[idx].frame
        let apply = { self.orientationPill.frame = target }
        if animated {
            UIView.animate(withDuration: 0.2, delay: 0,
                           usingSpringWithDamping: 0.86, initialSpringVelocity: 0.1,
                           options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: apply)
        } else {
            apply()
        }
    }

    private func refreshControlStyles(animated: Bool) {
        let presets = PagePaperSize.standardPresets
        for (i, chip) in sizeChips.enumerated() where presets.indices.contains(i) {
            let active = presets[i] == selectedSize
            chip.restingColor = active ? AppTheme.penSelection : AppTheme.hover
            chip.hoverSurfaceColor = active ? AppTheme.penSelection.withAlphaComponent(0.9) : AppTheme.pressed
            chip.setTitleColor(active ? .white : AppTheme.ink, for: .normal)
            chip.backgroundColor = chip.restingColor
        }
        for (i, btn) in orientationButtons.enumerated() {
            let active = PageOrientation.allCases[i] == selectedOrientation
            btn.setTitleColor(active ? AppTheme.ink : AppTheme.muted, for: .normal)
            btn.titleLabel?.font = active ? AppTheme.futuraDemi(12.5) : AppTheme.futuraMedium(12.5)
        }
        positionOrientationPill(animated: animated)

        for (i, btn) in colorButtons.enumerated() {
            let col = PagePaperColor.allCases[i]
            let active = col == selectedColor
            btn.layer.borderWidth = active ? 2.5 : 1.2
            btn.layer.borderColor = active
                ? AppTheme.penSelection.cgColor
                : AppTheme.border.resolvedColor(with: traitCollection).cgColor
        }
        for (pat, card) in templateCards {
            card.isSelectedCard = (pat == selectedPattern)
        }
    }

    private func refreshTemplatePreviews() {
        let scale = UIScreen.main.scale
        for (pat, card) in templateCards {
            let desc = PageTemplateDescriptor.standard(
                size: selectedSize,
                orientation: selectedOrientation,
                pattern: pat,
                paperColor: selectedColor)
            card.updatePreview(PageTemplateRenderer.previewImage(
                for: desc,
                boundingBox: CGSize(width: 112, height: 126),
                scale: scale))
        }
    }

    @objc private func sizeChipTapped(_ sender: AccessoryButton) {
        let presets = PagePaperSize.standardPresets
        guard presets.indices.contains(sender.tag) else { return }
        selectedSize = presets[sender.tag]
        if selectedSize == .widescreen { selectedOrientation = .landscape }
        refreshControlStyles(animated: true)
        refreshTemplatePreviews()
    }

    @objc private func orientationTapped(_ sender: AccessoryButton) {
        guard PageOrientation.allCases.indices.contains(sender.tag) else { return }
        selectedOrientation = PageOrientation.allCases[sender.tag]
        refreshControlStyles(animated: true)
        refreshTemplatePreviews()
    }

    @objc private func paperColorTapped(_ sender: UIButton) {
        guard PagePaperColor.allCases.indices.contains(sender.tag) else { return }
        selectedColor = PagePaperColor.allCases[sender.tag]
        refreshControlStyles(animated: true)
        refreshTemplatePreviews()
    }

    @objc private func templateCardTapped(_ sender: TemplateCardButton) {
        guard let pair = templateCards.first(where: { $0.1 === sender }) else { return }
        selectedPattern = pair.0
        refreshControlStyles(animated: true)
    }

    @objc private func closeTapped() {
        dismissAnimated { [weak self] in self?.onDismiss?() }
    }

    @objc private func backdropTapped() {
        dismissAnimated { [weak self] in self?.onDismiss?() }
    }

    @objc private func confirmTapped() {
        let descriptor = currentDescriptor
        dismissAnimated { [weak self] in
            self?.onConfirm?(descriptor)
        }
    }
}
