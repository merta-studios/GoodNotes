import UIKit
import PhotosUI
import UniformTypeIdentifiers
import PDFKit

// MARK: - V191 (#19): Cover Templates ("Umschlag-Vorlagen") Data Model, Renderer, Store & Picker

enum CoverTemplateKind: String, Codable, CaseIterable, Hashable {
    // Optional no-cover entry
    case noCover
    // Category 1: Botanisch & Natur
    case botanicalLeaves
    case botanicalHills
    case botanicalGinkgo
    case botanicalSunArc
    // Category 2: Geometrie & Bauhaus
    case bauhausArch
    case bauhausDiagonal
    case bauhausGrid
    case bauhausTerrazzo
    // Category 3: Editorial & Klassik
    case editorialLinen
    case editorialFrame
    case editorialBand
    case editorialMinimal
    // V232 (#6): Category 4: Schulheft-Klassiker (echte Schulhefter)
    case schoolLabel
    case schoolMargin
    case schoolSubject
    case schoolGrid
    case schoolSpiral
    case schoolStripe
    // V232 (#6): Category 5: Muster & Motive
    case patternDots
    case patternStars
    case patternWaves
    case patternChecks
    case patternRings
    case patternConfetti
    // User-imported custom cover image / PDF first page
    case customImported

    /// Number of editable color slots (0 for noCover/customImported, 1–3 for standard vector covers).
    var colorSlotCount: Int {
        switch self {
        case .noCover, .customImported:
            return 0
        case .editorialMinimal:
            return 1
        case .botanicalGinkgo, .bauhausDiagonal, .bauhausGrid, .editorialLinen, .editorialFrame:
            return 2
        case .botanicalLeaves, .botanicalHills, .botanicalSunArc, .bauhausArch, .bauhausTerrazzo, .editorialBand,
             .schoolLabel, .schoolMargin, .schoolSubject, .schoolGrid, .schoolSpiral, .schoolStripe,
             .patternDots, .patternStars, .patternWaves, .patternChecks, .patternRings, .patternConfetti:
            // V232 (#6): Maximal 3 Farbeinstellungen pro Vorlage (nie 4).
            return 3
        }
    }

    var colorSlotLabels: [String] {
        switch colorSlotCount {
        case 1: return ["Farbe 1"]
        case 2: return ["Farbe 1", "Farbe 2"]
        case 3: return ["Farbe 1", "Farbe 2", "Farbe 3"]
        default: return []
        }
    }
}

struct CoverTemplateDescriptor: Codable, Equatable, Hashable {
    var id: UUID
    var title: String
    var kind: CoverTemplateKind
    var paperSize: PagePaperSize
    var widthMillimeters: Double
    var heightMillimeters: Double
    var orientation: PageOrientation
    var colorHex1: String
    var colorHex2: String
    var colorHex3: String
    var importedImageID: UUID?

    init(id: UUID = UUID(),
         title: String,
         kind: CoverTemplateKind,
         paperSize: PagePaperSize = .a5,
         widthMillimeters: Double? = nil,
         heightMillimeters: Double? = nil,
         orientation: PageOrientation = .portrait,
         colorHex1: String = "316E28",
         colorHex2: String = "6EC35E",
         colorHex3: String = "F2F5EE",
         importedImageID: UUID? = nil) {
        self.id = id
        self.title = title
        self.kind = kind
        self.paperSize = paperSize
        let dims = paperSize.dimensions(for: orientation)
        self.widthMillimeters = widthMillimeters ?? dims.width
        self.heightMillimeters = heightMillimeters ?? dims.height
        self.orientation = orientation
        self.colorHex1 = colorHex1
        self.colorHex2 = colorHex2
        self.colorHex3 = colorHex3
        self.importedImageID = importedImageID
    }

    var isCustomImported: Bool {
        kind == .customImported && importedImageID != nil
    }

    var isNoCover: Bool {
        kind == .noCover
    }

    /// Standard covers allow editing Size, Format (portrait/landscape), and 1–3 template colors
    /// (NO line thickness, NO margin setting). Custom imported covers lock all settings after import!
    var hasEditableSettings: Bool {
        !isCustomImported && !isNoCover
    }

    var colorSlotCount: Int {
        kind.colorSlotCount
    }

    var physicalSizeMM: (width: Double, height: Double) {
        if paperSize == .custom {
            let lo = max(20.0, min(widthMillimeters, heightMillimeters))
            let hi = max(20.0, max(widthMillimeters, heightMillimeters))
            return orientation == .landscape ? (hi, lo) : (lo, hi)
        }
        return paperSize.dimensions(for: orientation)
    }

    var aspectRatio: CGFloat {
        let s = physicalSizeMM
        guard s.width > 0.1 else { return 210.0 / 148.0 }
        return max(0.35, min(2.6, CGFloat(s.height / s.width)))
    }

    func colorHex(at slot: Int) -> String {
        switch slot {
        case 0: return colorHex1
        case 1: return colorHex2
        default: return colorHex3
        }
    }

    mutating func setColorHex(_ hex: String, at slot: Int) {
        let clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "").uppercased()
        switch slot {
        case 0: colorHex1 = clean
        case 1: colorHex2 = clean
        default: colorHex3 = clean
        }
    }

    static let defaultCover = CoverTemplateDescriptor(
        id: UUID(uuidString: "C0010001-0000-4000-8000-000000000001")!,
        title: "Blattwerk",
        kind: .botanicalLeaves,
        paperSize: .a5,
        orientation: .portrait,
        colorHex1: "316E28",
        colorHex2: "6EC35E",
        colorHex3: "E3E2DD"
    )

    static let noCoverItem = CoverTemplateDescriptor(
        id: UUID(uuidString: "C0000000-0000-4000-8000-000000000000")!,
        title: "Kein Umschlag",
        kind: .noCover,
        paperSize: .a5,
        orientation: .portrait,
        colorHex1: "FFFFFF",
        colorHex2: "E3E2DD",
        colorHex3: "A7A6A1"
    )
}

struct CoverTemplateCategory: Codable, Equatable {
    var id: String
    var title: String
    var items: [CoverTemplateDescriptor]
    var isBuiltIn: Bool
}

// MARK: - Cover Template Persistence & Asset Cache

final class CoverTemplateStore {
    static let shared = CoverTemplateStore()
    static let didChangeNotification = Notification.Name("de.mertastudios.goodnotes.coverTemplatesDidChange")

    private struct PersistedPayload: Codable {
        var version: Int = 1
        var categories: [CoverTemplateCategory]
        var lastUsed: CoverTemplateDescriptor?
        /// V224 (#2): „Empfohlen soll auch Umschläge merken" — zuletzt benutzte
        /// Umschläge (move-to-front, keine Duplikate), wie bei Papier.
        var recentCovers: [CoverTemplateDescriptor]?
    }

    private let fileURL: URL
    private let assetsDirURL: URL
    private let imageCache = NSCache<NSUUID, UIImage>()
    private let previewCache = NSCache<NSString, UIImage>()
    private(set) var categories: [CoverTemplateCategory] = []
    var lastUsedCover: CoverTemplateDescriptor = .defaultCover
    /// V224 (#2): zuletzt benutzte Umschläge — werden in „Seite hinzufügen →
    /// Empfohlen" als Karten gezeigt (Klick fügt sie unverändert ein wie Papier).
    private(set) var recentCovers: [CoverTemplateDescriptor] = []
    /// V224 (#2): wie viele Umschlag-Karten „Empfohlen" höchstens zeigt.
    static let maxPersistedRecents = 10

    private init() {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let libRoot = docs.appendingPathComponent("GoodNotesLibrary", isDirectory: true)
        assetsDirURL = libRoot.appendingPathComponent("Assets", isDirectory: true)
        fileURL = libRoot.appendingPathComponent("cover_templates_v1.json")
        try? fm.createDirectory(at: assetsDirURL, withIntermediateDirectories: true)
        imageCache.countLimit = 48
        imageCache.totalCostLimit = 48 * 1024 * 1024
        previewCache.countLimit = 120
        previewCache.totalCostLimit = 32 * 1024 * 1024
        load()
    }

    /// V234 (#6): Themen-Gruppe eines Umschlag-Kinds für die drei Built-in-
    /// Kategorien: 0 = Natur & Botanik, 1 = Geometrie & Muster,
    /// 2 = Klassik & Schulheft. (`.customImported` fällt in die letzte Gruppe.)
    private static func builtInCategoryIndex(for kind: CoverTemplateKind) -> Int {
        switch kind {
        case .noCover, .botanicalLeaves, .botanicalHills, .botanicalGinkgo, .botanicalSunArc:
            return 0
        case .bauhausArch, .bauhausDiagonal, .bauhausGrid, .bauhausTerrazzo,
             .patternDots, .patternStars, .patternWaves, .patternChecks, .patternRings, .patternConfetti:
            return 1
        case .editorialLinen, .editorialFrame, .editorialBand, .editorialMinimal,
             .schoolLabel, .schoolMargin, .schoolSubject, .schoolGrid, .schoolSpiral, .schoolStripe,
             .customImported:
            return 2
        }
    }

    static func builtInCategories() -> [CoverTemplateCategory] {
        // V234 (#6): Drei Built-in-Kategorien (V233: eine „Standard“-Kategorie,
        // davor fünf Themen-Sektionen). Reihenfolge/IDs der Umschläge bleiben
        // identisch — die flache Factory-Liste wird per `builtInCategoryIndex`
        // auf die Kategorien verteilt; „Kein Umschlag“ bleibt vorderster
        // Eintrag der ersten Kategorie. Nutzer-Kategorien sind davon unberührt
        // (Migration in `load()`).
        let allItems: [CoverTemplateDescriptor] = [
                    .noCoverItem,
                    .defaultCover,
                    CoverTemplateDescriptor(
                        id: UUID(uuidString: "C0010002-0000-4000-8000-000000000002")!,
                        title: "Sanfte Hügel",
                        kind: .botanicalHills,
                        colorHex1: "C1DAF8",
                        colorHex2: "66B6CF",
                        colorHex3: "2C667E"
                    ),
                    CoverTemplateDescriptor(
                        id: UUID(uuidString: "C0010003-0000-4000-8000-000000000003")!,
                        title: "Ginkgo-Fächer",
                        kind: .botanicalGinkgo,
                        colorHex1: "F2E094",
                        colorHex2: "8A5E1D",
                        colorHex3: "FFFFFF"
                    ),
                    CoverTemplateDescriptor(
                        id: UUID(uuidString: "C0010004-0000-4000-8000-000000000004")!,
                        title: "Morgensonne",
                        kind: .botanicalSunArc,
                        colorHex1: "F2CBA4",
                        colorHex2: "E05048",
                        colorHex3: "8F2E27"
                    ),

                    CoverTemplateDescriptor(
                        id: UUID(uuidString: "C0020001-0000-4000-8000-000000000001")!,
                        title: "Bauhaus-Bogen",
                        kind: .bauhausArch,
                        colorHex1: "E3E2DD",
                        colorHex2: "3B5AAA",
                        colorHex3: "EECB4B"
                    ),
                    CoverTemplateDescriptor(
                        id: UUID(uuidString: "C0020002-0000-4000-8000-000000000002")!,
                        title: "Diagonal-Schnitt",
                        kind: .bauhausDiagonal,
                        colorHex1: "1D1B1C",
                        colorHex2: "E78B42",
                        colorHex3: "FFFFFF"
                    ),
                    CoverTemplateDescriptor(
                        id: UUID(uuidString: "C0020003-0000-4000-8000-000000000003")!,
                        title: "Struktur-Raster",
                        kind: .bauhausGrid,
                        colorHex1: "68469D",
                        colorHex2: "DECEF5",
                        colorHex3: "FFFFFF"
                    ),
                    CoverTemplateDescriptor(
                        id: UUID(uuidString: "C0020004-0000-4000-8000-000000000004")!,
                        title: "Terrazzo-Steine",
                        kind: .bauhausTerrazzo,
                        colorHex1: "FFFFFF",
                        colorHex2: "DE72AC",
                        colorHex3: "69A8F8"
                    ),

                    CoverTemplateDescriptor(
                        id: UUID(uuidString: "C0030001-0000-4000-8000-000000000001")!,
                        title: "Leinen-Einband",
                        kind: .editorialLinen,
                        colorHex1: "2C667E",
                        colorHex2: "1D1B1C",
                        colorHex3: "FFFFFF"
                    ),
                    CoverTemplateDescriptor(
                        id: UUID(uuidString: "C0030002-0000-4000-8000-000000000002")!,
                        title: "Etikett-Rahmen",
                        kind: .editorialFrame,
                        colorHex1: "8F2E27",
                        colorHex2: "E3E2DD",
                        colorHex3: "1D1B1C"
                    ),
                    CoverTemplateDescriptor(
                        id: UUID(uuidString: "C0030003-0000-4000-8000-000000000003")!,
                        title: "Farbband",
                        kind: .editorialBand,
                        colorHex1: "5D5C58",
                        colorHex2: "316E28",
                        colorHex3: "EECB4B"
                    ),
                    CoverTemplateDescriptor(
                        id: UUID(uuidString: "C0030004-0000-4000-8000-000000000004")!,
                        title: "Minimal Uni",
                        kind: .editorialMinimal,
                        colorHex1: "3B5AAA",
                        colorHex2: "FFFFFF",
                        colorHex3: "FFFFFF"
                    ),

                    CoverTemplateDescriptor(
                        id: UUID(uuidString: "C0040001-0000-4000-8000-000000000001")!,
                        title: "Namensschild",
                        kind: .schoolLabel,
                        colorHex1: "2F5597",
                        colorHex2: "FFFFFF",
                        colorHex3: "E05048"
                    ),
                    CoverTemplateDescriptor(
                        id: UUID(uuidString: "C0040002-0000-4000-8000-000000000002")!,
                        title: "Randlinie",
                        kind: .schoolMargin,
                        colorHex1: "F5F1E6",
                        colorHex2: "E05048",
                        colorHex3: "9DB8D9"
                    ),
                    CoverTemplateDescriptor(
                        id: UUID(uuidString: "C0040003-0000-4000-8000-000000000003")!,
                        title: "Fachband",
                        kind: .schoolSubject,
                        colorHex1: "316E28",
                        colorHex2: "F2CBA4",
                        colorHex3: "FFFFFF"
                    ),
                    CoverTemplateDescriptor(
                        id: UUID(uuidString: "C0040004-0000-4000-8000-000000000004")!,
                        title: "Karoraster",
                        kind: .schoolGrid,
                        colorHex1: "FFFFFF",
                        colorHex2: "B9CBD8",
                        colorHex3: "E05048"
                    ),
                    CoverTemplateDescriptor(
                        id: UUID(uuidString: "C0040005-0000-4000-8000-000000000005")!,
                        title: "Ringbindung",
                        kind: .schoolSpiral,
                        colorHex1: "E78B42",
                        colorHex2: "5D5C58",
                        colorHex3: "F2CBA4"
                    ),
                    CoverTemplateDescriptor(
                        id: UUID(uuidString: "C0040006-0000-4000-8000-000000000006")!,
                        title: "Streifen",
                        kind: .schoolStripe,
                        colorHex1: "3B5AAA",
                        colorHex2: "FFFFFF",
                        colorHex3: "EECB4B"
                    ),

                    CoverTemplateDescriptor(
                        id: UUID(uuidString: "C0050001-0000-4000-8000-000000000001")!,
                        title: "Punkte",
                        kind: .patternDots,
                        colorHex1: "F2CBA4",
                        colorHex2: "E05048",
                        colorHex3: "316E28"
                    ),
                    CoverTemplateDescriptor(
                        id: UUID(uuidString: "C0050002-0000-4000-8000-000000000002")!,
                        title: "Sterne",
                        kind: .patternStars,
                        colorHex1: "2C3E70",
                        colorHex2: "EECB4B",
                        colorHex3: "FFFFFF"
                    ),
                    CoverTemplateDescriptor(
                        id: UUID(uuidString: "C0050003-0000-4000-8000-000000000003")!,
                        title: "Wellenlinien",
                        kind: .patternWaves,
                        colorHex1: "C1DAF8",
                        colorHex2: "66B6CF",
                        colorHex3: "2C667E"
                    ),
                    CoverTemplateDescriptor(
                        id: UUID(uuidString: "C0050004-0000-4000-8000-000000000004")!,
                        title: "Schachbrett",
                        kind: .patternChecks,
                        colorHex1: "FFFFFF",
                        colorHex2: "1D1B1C",
                        colorHex3: "E05048"
                    ),
                    CoverTemplateDescriptor(
                        id: UUID(uuidString: "C0050005-0000-4000-8000-000000000005")!,
                        title: "Kreise",
                        kind: .patternRings,
                        colorHex1: "F2F5EE",
                        colorHex2: "DE72AC",
                        colorHex3: "69A8F8"
                    ),
                    CoverTemplateDescriptor(
                        id: UUID(uuidString: "C0050006-0000-4000-8000-000000000006")!,
                        title: "Konfetti",
                        kind: .patternConfetti,
                        colorHex1: "FFFFFF",
                        colorHex2: "E78B42",
                        colorHex3: "66B6CF"
                    )
        ]
        return [
            CoverTemplateCategory(
                id: "cover_cat_nature",
                title: "Natur & Botanik",
                items: allItems.filter { builtInCategoryIndex(for: $0.kind) == 0 },
                isBuiltIn: true),
            CoverTemplateCategory(
                id: "cover_cat_geometry",
                title: "Geometrie & Muster",
                items: allItems.filter { builtInCategoryIndex(for: $0.kind) == 1 },
                isBuiltIn: true),
            CoverTemplateCategory(
                id: "cover_cat_classic",
                title: "Klassik & Schulheft",
                items: allItems.filter { builtInCategoryIndex(for: $0.kind) == 2 },
                isBuiltIn: true)
        ]
    }

    private func load() {
        let dec = JSONDecoder()
        if let data = try? Data(contentsOf: fileURL),
           let payload = try? dec.decode(PersistedPayload.self, from: data),
           !payload.categories.isEmpty {
            categories = payload.categories
            lastUsedCover = payload.lastUsed ?? .defaultCover
            recentCovers = payload.recentCovers ?? []
            // V232 (#6): Einmalige Migration — die neuen Built-in-Kategorien
            // (Schulheft-Klassiker/Muster mit 12 weiteren Umschlägen) in den
            // Bestand einhängen. Nur beim Versionswechsel (1 → 2), damit
            // spätere Nutzer-Löschungen nicht wieder auferstehen.
            // V234 (#6): Payload v4 — die Built-in-Kategorien in die drei
            // Factory-Kategorien (Natur & Botanik / Geometrie & Muster /
            // Klassik & Schulheft) aufteilen. Nutzer-Edits an Built-ins
            // (gleiche ID) bleiben erhalten, in eigene Kategorien verschobene
            // Built-ins werden nicht dupliziert, fehlende Factory-Umschläge
            // werden ergänzt. Greift auch für Altbestände aus v1/v2.
            if payload.version < 4 {
                migrateBuiltInCategoriesToThree()
                save()
            }
        } else {
            categories = Self.builtInCategories()
            lastUsedCover = .defaultCover
            recentCovers = []
        }
    }

    /// V234 (#6): Verteilt alle Built-in-Umschläge auf die drei Factory-
    /// Kategorien. Nutzer-Versionen (Edits per gleicher ID) gewinnen gegen
    /// Factory-Defaults; Built-ins, die der Nutzer in eigene Kategorien
    /// verschoben hat, bleiben dort (kein Duplikat); Altbestände ohne
    /// Factory-Gegenstück werden der Kategorie ihres Kinds angehängt.
    /// Nutzer-Kategorien und ihre Reihenfolge bleiben unverändert; die drei
    /// Factory-Kategorien nehmen den Platz der ersten alten Built-in-Kategorie
    /// ein.
    private func migrateBuiltInCategoriesToThree() {
        let factory = Self.builtInCategories()
        guard !factory.isEmpty else { return }
        var idsInUserCategories = Set<UUID>()
        for cat in categories where !cat.isBuiltIn {
            for item in cat.items { idsInUserCategories.insert(item.id) }
        }
        var storedByID: [UUID: CoverTemplateDescriptor] = [:]
        var storedOrder: [CoverTemplateDescriptor] = []
        for cat in categories where cat.isBuiltIn {
            for item in cat.items where storedByID[item.id] == nil {
                storedByID[item.id] = item
                storedOrder.append(item)
            }
        }
        var mergedByCategory: [[CoverTemplateDescriptor]] = factory.map { _ in [] }
        var seen = Set<UUID>()
        for (index, factoryCategory) in factory.enumerated() {
            for factoryItem in factoryCategory.items {
                guard seen.insert(factoryItem.id).inserted else { continue }
                if idsInUserCategories.contains(factoryItem.id) { continue }
                mergedByCategory[index].append(storedByID[factoryItem.id] ?? factoryItem)
            }
        }
        for item in storedOrder
        where !seen.contains(item.id) && !idsInUserCategories.contains(item.id) {
            seen.insert(item.id)
            mergedByCategory[Self.builtInCategoryIndex(for: item.kind)].append(item)
        }
        let builtIns = zip(factory, mergedByCategory).map {
            CoverTemplateCategory(
                id: $0.0.id, title: $0.0.title, items: $0.1, isBuiltIn: true)
        }
        var rebuilt: [CoverTemplateCategory] = []
        var insertedBuiltIns = false
        for cat in categories {
            if cat.isBuiltIn {
                if !insertedBuiltIns {
                    rebuilt.append(contentsOf: builtIns)
                    insertedBuiltIns = true
                }
            } else {
                rebuilt.append(cat)
            }
        }
        if !insertedBuiltIns { rebuilt.insert(contentsOf: builtIns, at: 0) }
        categories = rebuilt
    }

    private func save() {
        // V234 (#6): Payload-Version 4 (drei Built-in-Kategorien).
        let payload = PersistedPayload(version: 4, categories: categories,
                                       lastUsed: lastUsedCover,
                                       recentCovers: recentCovers)
        let enc = JSONEncoder()
        if let data = try? enc.encode(payload) {
            try? data.write(to: fileURL, options: .atomic)
        }
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }

    func recordUsed(_ descriptor: CoverTemplateDescriptor) {
        lastUsedCover = descriptor
        // V224 (#2): „immer wenn man … einen Umschlag … bereits verwendet hat, also
        // vorhanden ist, dann soll es nicht dupliziert werden, sondern nach vorne
        // rücken" — Move-to-front DEDUP über die ID.
        recentCovers.removeAll { $0.id == descriptor.id }
        recentCovers.insert(descriptor, at: 0)
        if recentCovers.count > Self.maxPersistedRecents {
            recentCovers = Array(recentCovers.prefix(Self.maxPersistedRecents))
        }
        save()
    }

    func createCategory(title: String) {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let cat = CoverTemplateCategory(
            id: "cover_cat_\(UUID().uuidString.prefix(8))",
            title: clean,
            items: [],
            isBuiltIn: false
        )
        categories.append(cat)
        save()
    }

    /// V211 (#8): „es soll exakt wie das Papierfenster sein" — Kategorien auch im
    /// Umschlag-Fenster per Drag-Handle umsortierbar (wie im Papier-Fenster).
    func moveCategory(from sourceIndex: Int, to destIndex: Int) {
        guard categories.indices.contains(sourceIndex),
              destIndex >= 0, destIndex < categories.count,
              sourceIndex != destIndex else { return }
        let cat = categories.remove(at: sourceIndex)
        categories.insert(cat, at: destIndex)
        save()
    }

    func renameCategory(id: String, to rawTitle: String) {
        let clean = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let idx = categories.firstIndex(where: { $0.id == id }) else { return }
        categories[idx].title = clean
        save()
    }

    /// V212 (#8): „das Vorlagenfenster überall exakt nach dem Papierfenster nachbauen" —
    /// Karten-Reihenfolge wie im Papier-Fenster (Long-Press-Drag).
    func moveTemplate(itemID: String, fromCategory sourceID: String, toCategory destID: String,
                      atIndex destIndex: Int? = nil) {
        guard let sIdx = categories.firstIndex(where: { $0.id == sourceID }),
              let sItem = categories[sIdx].items.firstIndex(where: { $0.id.uuidString == itemID })
        else { return }
        let item = categories[sIdx].items.remove(at: sItem)
        if sourceID == destID {
            let target = max(0, min(categories[sIdx].items.count, destIndex ?? categories[sIdx].items.count))
            categories[sIdx].items.insert(item, at: target)
        } else if let dIdx = categories.firstIndex(where: { $0.id == destID }) {
            let target = max(0, min(categories[dIdx].items.count, destIndex ?? categories[dIdx].items.count))
            categories[dIdx].items.insert(item, at: target)
        } else {
            categories[sIdx].items.insert(item, at: sItem)
        }
        save()
    }

    func renameItem(categoryID: String, itemID: UUID, to rawTitle: String) {
        let clean = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty,
              let cIdx = categories.firstIndex(where: { $0.id == categoryID }),
              let iIdx = categories[cIdx].items.firstIndex(where: { $0.id == itemID }) else { return }
        categories[cIdx].items[iIdx].title = clean
        save()
    }

    func delete(categoryIDs: Set<String>, itemIDsByCategory: [String: Set<UUID>]) {
        for cIdx in categories.indices.reversed() {
            let cid = categories[cIdx].id
            if categoryIDs.contains(cid) {
                categories.remove(at: cIdx)
                continue
            }
            if let removeIDs = itemIDsByCategory[cid], !removeIDs.isEmpty {
                categories[cIdx].items.removeAll { removeIDs.contains($0.id) && !$0.isNoCover }
            }
        }
        if categories.isEmpty {
            categories = Self.builtInCategories()
        }
        previewCache.removeAllObjects()
        save()
    }

    func importCustomCover(image: UIImage,
                           title: String,
                           paperSize: PagePaperSize,
                           widthMM: Double,
                           heightMM: Double,
                           orientation: PageOrientation,
                           intoCategoryID categoryID: String) -> CoverTemplateDescriptor {
        let assetID = UUID()
        storeImportedImage(image, id: assetID)
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let desc = CoverTemplateDescriptor(
            id: UUID(),
            title: clean.isEmpty ? "Eigener Umschlag" : clean,
            kind: .customImported,
            paperSize: paperSize,
            widthMillimeters: widthMM,
            heightMillimeters: heightMM,
            orientation: orientation,
            importedImageID: assetID
        )
        if let idx = categories.firstIndex(where: { $0.id == categoryID }) {
            categories[idx].items.append(desc)
        } else if !categories.isEmpty {
            categories[0].items.append(desc)
        }
        save()
        return desc
    }

    func resetToDefaults() {
        categories = Self.builtInCategories()
        lastUsedCover = .defaultCover
        previewCache.removeAllObjects()
        save()
    }

    func storeImportedImage(_ image: UIImage, id: UUID) {
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        imageCache.setObject(image, forKey: id as NSUUID, cost: max(1, cost))
        DocumentLibraryStore.shared.persistAssetAsync(image, id: id)
        let jpgURL = assetsDirURL.appendingPathComponent("\(id.uuidString).jpg")
        if !FileManager.default.fileExists(atPath: jpgURL.path),
           let data = image.jpegData(compressionQuality: 1.0) {
            // V197 (#4): ORIGINAL quality (was 0.90 — soft covers/backgrounds).
            try? data.write(to: jpgURL, options: .atomic)
        }
    }

    func importedImage(for id: UUID) -> UIImage? {
        if let cached = imageCache.object(forKey: id as NSUUID) {
            return cached
        }
        let jpgURL = assetsDirURL.appendingPathComponent("\(id.uuidString).jpg")
        let pngURL = assetsDirURL.appendingPathComponent("\(id.uuidString).png")
        let loaded = UIImage(contentsOfFile: jpgURL.path) ?? UIImage(contentsOfFile: pngURL.path)
        if let loaded {
            let cost = Int(loaded.size.width * loaded.size.height * loaded.scale * loaded.scale * 4)
            imageCache.setObject(loaded, forKey: id as NSUUID, cost: max(1, cost))
        }
        return loaded
    }

    func cachedPreview(key: String) -> UIImage? {
        previewCache.object(forKey: key as NSString)
    }

    func storePreview(_ image: UIImage, key: String) {
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        previewCache.setObject(image, forKey: key as NSString, cost: max(1, cost))
    }
}

// MARK: - High-Resolution Vector Cover Renderer

enum CoverTemplateRenderer {
    static func previewImage(for descriptor: CoverTemplateDescriptor,
                             boundingBox: CGSize,
                             scale: CGFloat) -> UIImage {
        let aspect = descriptor.aspectRatio
        let maxW = max(24, boundingBox.width)
        let maxH = max(24, boundingBox.height)
        var drawW = maxW
        var drawH = drawW * aspect
        if drawH > maxH {
            drawH = maxH
            drawW = drawH / max(0.2, aspect)
        }
        let s = max(1.0, min(3.0, scale))
        let key = "\(descriptor.kind.rawValue)_\(descriptor.colorHex1)_\(descriptor.colorHex2)_\(descriptor.colorHex3)_\(descriptor.importedImageID?.uuidString ?? "0")_\(Int(round(drawW)))x\(Int(round(drawH)))@\(Int(round(s * 10)))"
        if let cached = CoverTemplateStore.shared.cachedPreview(key: key) {
            return cached
        }
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = s
        fmt.opaque = !descriptor.isNoCover
        let size = CGSize(width: max(12, round(drawW)), height: max(12, round(drawH)))
        let img = UIGraphicsImageRenderer(size: size, format: fmt).image { r in
            draw(descriptor: descriptor, in: r.cgContext, frame: CGRect(origin: .zero, size: size))
        }
        CoverTemplateStore.shared.storePreview(img, key: key)
        return img
    }

    /// Renders a crisp full-resolution cover image for `DocumentLibraryStore.createNotebook`.
    /// Returns `nil` when `descriptor.isNoCover` is true.
    static func renderNotebookCoverImage(for descriptor: CoverTemplateDescriptor,
                                         longEdgePixels: CGFloat = 1400) -> UIImage? {
        if descriptor.isNoCover { return nil }
        let aspect = descriptor.aspectRatio
        let size: CGSize
        if aspect >= 1.0 {
            size = CGSize(width: round(longEdgePixels / aspect), height: round(longEdgePixels))
        } else {
            size = CGSize(width: round(longEdgePixels), height: round(longEdgePixels * aspect))
        }
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1.0
        fmt.opaque = true
        return UIGraphicsImageRenderer(size: size, format: fmt).image { r in
            draw(descriptor: descriptor, in: r.cgContext, frame: CGRect(origin: .zero, size: size))
        }
    }

    static func draw(descriptor: CoverTemplateDescriptor, in ctx: CGContext, frame: CGRect) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: frame)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.interpolationQuality = .high

        let w = frame.width
        let h = frame.height
        let m = min(w, h)
        let c1 = PenPalette.color(descriptor.colorHex1)
        let c2 = PenPalette.color(descriptor.colorHex2)
        let c3 = PenPalette.color(descriptor.colorHex3)

        switch descriptor.kind {
        case .noCover:
            ctx.setFillColor(UIColor(white: 0.96, alpha: 1).cgColor)
            ctx.fill(frame)
            ctx.setStrokeColor(UIColor(white: 0.78, alpha: 1).cgColor)
            ctx.setLineWidth(max(1.2, m * 0.015))
            ctx.setLineDash(phase: 0, lengths: [max(3, m * 0.04), max(2.5, m * 0.03)])
            ctx.stroke(frame.insetBy(dx: m * 0.08, dy: m * 0.08))
            ctx.setLineDash(phase: 0, lengths: [])
            let r = m * 0.14
            let center = CGPoint(x: frame.midX, y: frame.midY)
            ctx.setStrokeColor(UIColor(white: 0.56, alpha: 1).cgColor)
            ctx.setLineWidth(max(1.5, m * 0.02))
            ctx.strokeEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
            ctx.move(to: CGPoint(x: center.x - r * 0.72, y: center.y + r * 0.72))
            ctx.addLine(to: CGPoint(x: center.x + r * 0.72, y: center.y - r * 0.72))
            ctx.strokePath()
            return

        case .customImported:
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fill(frame)
            if let aid = descriptor.importedImageID,
               let img = CoverTemplateStore.shared.importedImage(for: aid) {
                let imgRatio = img.size.width / max(1, img.size.height)
                let boxRatio = w / max(1, h)
                var drawRect = frame
                if imgRatio > boxRatio {
                    let rw = h * imgRatio
                    drawRect = CGRect(x: frame.minX - (rw - w) * 0.5, y: frame.minY, width: rw, height: h)
                } else {
                    let rh = w / max(0.01, imgRatio)
                    drawRect = CGRect(x: frame.minX, y: frame.minY - (rh - h) * 0.5, width: w, height: rh)
                }
                img.draw(in: drawRect)
            }
            drawSpineCrease(in: ctx, frame: frame, subtle: true)
            return

        case .botanicalLeaves:
            ctx.setFillColor(c1.cgColor)
            ctx.fill(frame)
            // Organic corner botanical fronds
            drawLeafCluster(in: ctx, origin: CGPoint(x: frame.minX + w * 0.14, y: frame.maxY - h * 0.06),
                            angle: -0.62, scale: m * 0.56, leafColor: c2, veinColor: c3)
            drawLeafCluster(in: ctx, origin: CGPoint(x: frame.maxX - w * 0.08, y: frame.minY + h * 0.14),
                            angle: 2.38, scale: m * 0.44, leafColor: c2.withAlphaComponent(0.85), veinColor: c3)
            // Soft minimal label pill in upper-middle
            let pillW = w * 0.54
            let pillH = max(8, h * 0.09)
            let pill = UIBezierPath(roundedRect: CGRect(
                x: frame.midX - pillW * 0.5, y: frame.minY + h * 0.36,
                width: pillW, height: pillH
            ), cornerRadius: pillH * 0.25)
            ctx.setFillColor(c3.withAlphaComponent(0.92).cgColor)
            ctx.addPath(pill.cgPath)
            ctx.fillPath()

        case .botanicalHills:
            ctx.setFillColor(c1.cgColor)
            ctx.fill(frame)
            // Soft sun circle
            let sunR = m * 0.14
            ctx.setFillColor(UIColor.white.withAlphaComponent(0.72).cgColor)
            ctx.fillEllipse(in: CGRect(x: frame.minX + w * 0.64 - sunR, y: frame.minY + h * 0.20 - sunR,
                                       width: sunR * 2, height: sunR * 2))
            // Distant ridge
            let p1 = UIBezierPath()
            p1.move(to: CGPoint(x: frame.minX, y: frame.minY + h * 0.56))
            p1.addCurve(to: CGPoint(x: frame.maxX, y: frame.minY + h * 0.50),
                        controlPoint1: CGPoint(x: frame.minX + w * 0.34, y: frame.minY + h * 0.39),
                        controlPoint2: CGPoint(x: frame.minX + w * 0.68, y: frame.minY + h * 0.64))
            p1.addLine(to: CGPoint(x: frame.maxX, y: frame.maxY))
            p1.addLine(to: CGPoint(x: frame.minX, y: frame.maxY))
            p1.close()
            ctx.setFillColor(c2.withAlphaComponent(0.78).cgColor)
            ctx.addPath(p1.cgPath)
            ctx.fillPath()
            // Mid ridge
            let p2 = UIBezierPath()
            p2.move(to: CGPoint(x: frame.minX, y: frame.minY + h * 0.66))
            p2.addCurve(to: CGPoint(x: frame.maxX, y: frame.minY + h * 0.70),
                        controlPoint1: CGPoint(x: frame.minX + w * 0.28, y: frame.minY + h * 0.78),
                        controlPoint2: CGPoint(x: frame.minX + w * 0.65, y: frame.minY + h * 0.52))
            p2.addLine(to: CGPoint(x: frame.maxX, y: frame.maxY))
            p2.addLine(to: CGPoint(x: frame.minX, y: frame.maxY))
            p2.close()
            ctx.setFillColor(c2.cgColor)
            ctx.addPath(p2.cgPath)
            ctx.fillPath()
            // Foreground ridge
            let p3 = UIBezierPath()
            p3.move(to: CGPoint(x: frame.minX, y: frame.minY + h * 0.80))
            p3.addCurve(to: CGPoint(x: frame.maxX, y: frame.minY + h * 0.82),
                        controlPoint1: CGPoint(x: frame.minX + w * 0.36, y: frame.minY + h * 0.69),
                        controlPoint2: CGPoint(x: frame.minX + w * 0.72, y: frame.minY + h * 0.90))
            p3.addLine(to: CGPoint(x: frame.maxX, y: frame.maxY))
            p3.addLine(to: CGPoint(x: frame.minX, y: frame.maxY))
            p3.close()
            ctx.setFillColor(c3.cgColor)
            ctx.addPath(p3.cgPath)
            ctx.fillPath()

        case .botanicalGinkgo:
            ctx.setFillColor(c1.cgColor)
            ctx.fill(frame)
            let placements: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
                (0.28, 0.26, -0.35, 0.21),
                (0.72, 0.22, 0.50, 0.17),
                (0.54, 0.52, -0.12, 0.24),
                (0.26, 0.78, 0.42, 0.18),
                (0.76, 0.76, -0.55, 0.20)
            ]
            for (fx, fy, ang, sz) in placements {
                drawGinkgoFan(in: ctx,
                              center: CGPoint(x: frame.minX + w * fx, y: frame.minY + h * fy),
                              radius: m * sz, angle: ang, color: c2)
            }

        case .botanicalSunArc:
            ctx.setFillColor(c1.cgColor)
            ctx.fill(frame)
            let sr = m * 0.28
            ctx.setFillColor(c2.cgColor)
            ctx.fillEllipse(in: CGRect(x: frame.midX - sr, y: frame.minY + h * 0.48 - sr,
                                       width: sr * 2, height: sr * 2))
            // Crisp horizon & concentric wave bands
            ctx.setFillColor(c3.cgColor)
            ctx.fill(CGRect(x: frame.minX, y: frame.minY + h * 0.54, width: w, height: h * 0.46))
            ctx.setStrokeColor(c1.withAlphaComponent(0.38).cgColor)
            ctx.setLineWidth(max(1, m * 0.012))
            for i in 0..<5 {
                let y = frame.minY + h * (0.62 + CGFloat(i) * 0.075)
                let wave = UIBezierPath()
                wave.move(to: CGPoint(x: frame.minX + w * 0.12, y: y))
                wave.addCurve(to: CGPoint(x: frame.maxX - w * 0.12, y: y),
                              controlPoint1: CGPoint(x: frame.minX + w * 0.36, y: y - h * 0.024),
                              controlPoint2: CGPoint(x: frame.minX + w * 0.64, y: y + h * 0.024))
                ctx.addPath(wave.cgPath)
                ctx.strokePath()
            }

        case .bauhausArch:
            ctx.setFillColor(c1.cgColor)
            ctx.fill(frame)
            let archW = w * 0.64
            let archH = h * 0.62
            let archRect = CGRect(x: frame.minX + w * 0.18, y: frame.maxY - archH, width: archW, height: archH)
            let arch = UIBezierPath()
            arch.move(to: CGPoint(x: archRect.minX, y: archRect.maxY))
            arch.addLine(to: CGPoint(x: archRect.minX, y: archRect.minY + archW * 0.5))
            arch.addArc(withCenter: CGPoint(x: archRect.midX, y: archRect.minY + archW * 0.5),
                        radius: archW * 0.5, startAngle: .pi, endAngle: 0, clockwise: true)
            arch.addLine(to: CGPoint(x: archRect.maxX, y: archRect.maxY))
            arch.close()
            ctx.setFillColor(c2.cgColor)
            ctx.addPath(arch.cgPath)
            ctx.fillPath()
            // Floating accent circle & hairline bar
            let cr = m * 0.16
            ctx.setFillColor(c3.cgColor)
            ctx.fillEllipse(in: CGRect(x: frame.minX + w * 0.58 - cr, y: frame.minY + h * 0.28 - cr,
                                       width: cr * 2, height: cr * 2))
            ctx.fill(CGRect(x: frame.minX + w * 0.18, y: frame.minY + h * 0.16,
                            width: w * 0.24, height: max(2.5, m * 0.028)))

        case .bauhausDiagonal:
            ctx.setFillColor(c1.cgColor)
            ctx.fill(frame)
            let tri = UIBezierPath()
            tri.move(to: CGPoint(x: frame.minX, y: frame.minY + h * 0.34))
            tri.addLine(to: CGPoint(x: frame.maxX, y: frame.minY + h * 0.08))
            tri.addLine(to: CGPoint(x: frame.maxX, y: frame.maxY))
            tri.addLine(to: CGPoint(x: frame.minX, y: frame.maxY))
            tri.close()
            ctx.setFillColor(c2.cgColor)
            ctx.addPath(tri.cgPath)
            ctx.fillPath()
            // Subtle inner parallel stripe
            let stripe = UIBezierPath()
            stripe.move(to: CGPoint(x: frame.minX, y: frame.minY + h * 0.72))
            stripe.addLine(to: CGPoint(x: frame.maxX, y: frame.minY + h * 0.46))
            ctx.setStrokeColor(c1.withAlphaComponent(0.32).cgColor)
            ctx.setLineWidth(max(2, m * 0.035))
            ctx.addPath(stripe.cgPath)
            ctx.strokePath()

        case .bauhausGrid:
            ctx.setFillColor(c1.cgColor)
            ctx.fill(frame)
            let step = max(8, m * 0.115)
            ctx.setStrokeColor(c2.withAlphaComponent(0.45).cgColor)
            ctx.setLineWidth(max(0.8, m * 0.008))
            var x = frame.minX + step
            while x < frame.maxX {
                ctx.move(to: CGPoint(x: x, y: frame.minY))
                ctx.addLine(to: CGPoint(x: x, y: frame.maxY))
                x += step
            }
            var y = frame.minY + step
            while y < frame.maxY {
                ctx.move(to: CGPoint(x: frame.minX, y: y))
                ctx.addLine(to: CGPoint(x: frame.maxX, y: y))
                y += step
            }
            ctx.strokePath()
            // Highlighted geometric grid plaque
            let box = CGRect(x: frame.minX + w * 0.16, y: frame.minY + h * 0.24,
                             width: w * 0.68, height: h * 0.22)
            ctx.setFillColor(c2.cgColor)
            ctx.addPath(UIBezierPath(roundedRect: box, cornerRadius: m * 0.03).cgPath)
            ctx.fillPath()

        case .bauhausTerrazzo:
            ctx.setFillColor(c1.cgColor)
            ctx.fill(frame)
            let chips: [(CGFloat, CGFloat, CGFloat, CGFloat, Int)] = [
                (0.18, 0.14, 0.14, 0.3, 0), (0.68, 0.12, 0.16, -0.4, 1),
                (0.42, 0.26, 0.11, 1.1, 1), (0.84, 0.34, 0.13, 0.6, 0),
                (0.16, 0.44, 0.15, -0.8, 1), (0.58, 0.48, 0.14, 0.2, 0),
                (0.32, 0.64, 0.17, -0.3, 0), (0.78, 0.66, 0.14, 0.9, 1),
                (0.18, 0.84, 0.13, 0.5, 0), (0.54, 0.85, 0.16, -0.6, 1),
                (0.86, 0.88, 0.11, 1.3, 0), (0.38, 0.10, 0.08, 0.7, 0)
            ]
            for (fx, fy, sz, rot, ci) in chips {
                ctx.saveGState()
                ctx.translateBy(x: frame.minX + w * fx, y: frame.minY + h * fy)
                ctx.rotate(by: rot)
                let r = m * sz * 0.5
                let poly = UIBezierPath()
                poly.move(to: CGPoint(x: -r, y: -r * 0.35))
                poly.addLine(to: CGPoint(x: r * 0.15, y: -r))
                poly.addLine(to: CGPoint(x: r, y: -r * 0.15))
                poly.addLine(to: CGPoint(x: r * 0.62, y: r * 0.85))
                poly.addLine(to: CGPoint(x: -r * 0.55, y: r * 0.68))
                poly.close()
                ctx.setFillColor((ci == 0 ? c2 : c3).cgColor)
                ctx.addPath(poly.cgPath)
                ctx.fillPath()
                ctx.restoreGState()
            }

        case .editorialLinen:
            ctx.setFillColor(c1.cgColor)
            ctx.fill(frame)
            // Bookbinding left cloth spine strip
            let spineW = w * 0.19
            ctx.setFillColor(c2.cgColor)
            ctx.fill(CGRect(x: frame.minX, y: frame.minY, width: spineW, height: h))
            // Subtle woven sheen lines
            ctx.setStrokeColor(UIColor.white.withAlphaComponent(0.08).cgColor)
            ctx.setLineWidth(max(0.6, m * 0.005))
            var y = frame.minY + max(4, m * 0.025)
            while y < frame.maxY {
                ctx.move(to: CGPoint(x: frame.minX + spineW, y: y))
                ctx.addLine(to: CGPoint(x: frame.maxX, y: y))
                y += max(4, m * 0.03)
            }
            ctx.strokePath()
            // Elastic closure band on right
            ctx.setFillColor(c2.withAlphaComponent(0.82).cgColor)
            ctx.fill(CGRect(x: frame.maxX - w * 0.11, y: frame.minY, width: w * 0.032, height: h))

        case .editorialFrame:
            ctx.setFillColor(c1.cgColor)
            ctx.fill(frame)
            let inset = m * 0.085
            let border = UIBezierPath(roundedRect: frame.insetBy(dx: inset, dy: inset),
                                      cornerRadius: m * 0.025)
            ctx.setStrokeColor(c2.cgColor)
            ctx.setLineWidth(max(1.2, m * 0.012))
            ctx.addPath(border.cgPath)
            ctx.strokePath()
            // Classic centered paper label card
            let lblW = w * 0.58
            let lblH = h * 0.24
            let lblRect = CGRect(x: frame.midX - lblW * 0.5, y: frame.minY + h * 0.24,
                                 width: lblW, height: lblH)
            ctx.setFillColor(c2.cgColor)
            ctx.addPath(UIBezierPath(roundedRect: lblRect, cornerRadius: m * 0.02).cgPath)
            ctx.fillPath()
            // Subtle ruled lines inside label
            ctx.setStrokeColor(c1.withAlphaComponent(0.32).cgColor)
            ctx.setLineWidth(max(0.8, m * 0.007))
            for i in 1...2 {
                let ly = lblRect.minY + lblH * CGFloat(i) / 3.0
                ctx.move(to: CGPoint(x: lblRect.minX + lblW * 0.14, y: ly))
                ctx.addLine(to: CGPoint(x: lblRect.maxX - lblW * 0.14, y: ly))
            }
            ctx.strokePath()

        case .editorialBand:
            ctx.setFillColor(c1.cgColor)
            ctx.fill(frame)
            let bandY = frame.minY + h * 0.27
            let bandH = h * 0.24
            ctx.setFillColor(c2.cgColor)
            ctx.fill(CGRect(x: frame.minX, y: bandY, width: w, height: bandH))
            let lineH = max(1.5, m * 0.016)
            ctx.setFillColor(c3.cgColor)
            ctx.fill(CGRect(x: frame.minX, y: bandY - lineH * 1.8, width: w, height: lineH))
            ctx.fill(CGRect(x: frame.minX, y: bandY + bandH + lineH * 0.8, width: w, height: lineH))

        case .editorialMinimal:
            ctx.setFillColor(c1.cgColor)
            ctx.fill(frame)
            // Subtle top-to-bottom light gradient for rich tactile finish
            let colors = [UIColor.white.withAlphaComponent(0.10).cgColor,
                          UIColor.black.withAlphaComponent(0.10).cgColor] as CFArray
            if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                ctx.drawLinearGradient(grad,
                                       start: CGPoint(x: frame.minX, y: frame.minY),
                                       end: CGPoint(x: frame.maxX, y: frame.maxY),
                                       options: [])
            }

        // V232 (#6): Schulheft-Klassiker — wie echte Schulhefter mit
        // Namens-/Fach-Etikett, Randlinie, Raster, Ringbindung, Streifen.
        case .schoolLabel:
            ctx.setFillColor(c1.cgColor)
            ctx.fill(frame)
            // White name-label sticker with soft shadow + ruled lines
            let lblW = w * 0.72
            let lblH = h * 0.30
            let lbl = CGRect(x: frame.midX - lblW * 0.5, y: frame.minY + h * 0.30,
                             width: lblW, height: lblH)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: m * 0.012), blur: m * 0.03,
                          color: UIColor.black.withAlphaComponent(0.28).cgColor)
            ctx.setFillColor(c2.cgColor)
            ctx.addPath(UIBezierPath(roundedRect: lbl, cornerRadius: m * 0.02).cgPath)
            ctx.fillPath()
            ctx.restoreGState()
            ctx.setStrokeColor(c1.withAlphaComponent(0.40).cgColor)
            ctx.setLineWidth(max(0.8, m * 0.007))
            for i in 1...3 {
                let ly = lbl.minY + lblH * CGFloat(i) / 4.0
                ctx.move(to: CGPoint(x: lbl.minX + lblW * 0.10, y: ly))
                ctx.addLine(to: CGPoint(x: lbl.maxX - lblW * 0.10, y: ly))
            }
            ctx.strokePath()
            // Accent band along the bottom edge
            ctx.setFillColor(c3.cgColor)
            ctx.fill(CGRect(x: frame.minX, y: frame.maxY - h * 0.07, width: w, height: h * 0.07))
            ctx.setFillColor(UIColor.white.withAlphaComponent(0.45).cgColor)
            ctx.fill(CGRect(x: frame.minX, y: frame.maxY - h * 0.07 - max(1.5, m * 0.012),
                            width: w, height: max(1.5, m * 0.012)))

        case .schoolMargin:
            ctx.setFillColor(c1.cgColor)
            ctx.fill(frame)
            // Horizontal ruling like lined exercise-book paper
            ctx.setStrokeColor(c3.withAlphaComponent(0.55).cgColor)
            ctx.setLineWidth(max(0.7, m * 0.006))
            let ruling = CGMutablePath()
            var ry = frame.minY + h * 0.16
            while ry < frame.maxY - h * 0.04 {
                ruling.move(to: CGPoint(x: frame.minX, y: ry))
                ruling.addLine(to: CGPoint(x: frame.maxX, y: ry))
                ry += h * 0.062
            }
            ctx.addPath(ruling)
            ctx.strokePath()
            // Red double margin rule on the left
            let mx = frame.minX + w * 0.16
            ctx.setStrokeColor(c2.cgColor)
            ctx.setLineWidth(max(1, m * 0.009))
            ctx.move(to: CGPoint(x: mx, y: frame.minY))
            ctx.addLine(to: CGPoint(x: mx, y: frame.maxY))
            ctx.setLineWidth(max(0.6, m * 0.005))
            let mx2 = mx + m * 0.022
            ctx.move(to: CGPoint(x: mx2, y: frame.minY))
            ctx.addLine(to: CGPoint(x: mx2, y: frame.maxY))
            ctx.strokePath()
            // Header line near the top
            ctx.setStrokeColor(c3.withAlphaComponent(0.80).cgColor)
            ctx.setLineWidth(max(0.8, m * 0.007))
            ctx.move(to: CGPoint(x: frame.minX, y: frame.minY + h * 0.10))
            ctx.addLine(to: CGPoint(x: frame.maxX, y: frame.minY + h * 0.10))
            ctx.strokePath()

        case .schoolSubject:
            ctx.setFillColor(c1.cgColor)
            ctx.fill(frame)
            // Subject band across the top with a label box inside
            let bandH = h * 0.24
            ctx.setFillColor(c2.cgColor)
            ctx.fill(CGRect(x: frame.minX, y: frame.minY, width: w, height: bandH))
            let subLblW = w * 0.62
            let subLblH = bandH * 0.52
            let subLbl = CGRect(x: frame.midX - subLblW * 0.5,
                                y: frame.minY + (bandH - subLblH) * 0.5,
                                width: subLblW, height: subLblH)
            ctx.setFillColor(c3.cgColor)
            ctx.addPath(UIBezierPath(roundedRect: subLbl, cornerRadius: m * 0.015).cgPath)
            ctx.fillPath()
            ctx.setStrokeColor(c1.withAlphaComponent(0.35).cgColor)
            ctx.setLineWidth(max(0.8, m * 0.007))
            let subLy = subLbl.midY + subLblH * 0.08
            ctx.move(to: CGPoint(x: subLbl.minX + subLblW * 0.08, y: subLy))
            ctx.addLine(to: CGPoint(x: subLbl.maxX - subLblW * 0.08, y: subLy))
            ctx.strokePath()
            // Echo line under the band + matching bottom strip
            ctx.setFillColor(c2.cgColor)
            ctx.fill(CGRect(x: frame.minX, y: frame.minY + bandH, width: w, height: max(1.5, m * 0.014)))
            ctx.fill(CGRect(x: frame.minX, y: frame.maxY - h * 0.05, width: w, height: h * 0.05))

        case .schoolGrid:
            ctx.setFillColor(c1.cgColor)
            ctx.fill(frame)
            // Graph-paper raster
            let gstep = max(6, m * 0.085)
            ctx.setStrokeColor(c2.withAlphaComponent(0.60).cgColor)
            ctx.setLineWidth(max(0.7, m * 0.006))
            let grid = CGMutablePath()
            var gx = frame.minX + gstep
            while gx < frame.maxX {
                grid.move(to: CGPoint(x: gx, y: frame.minY))
                grid.addLine(to: CGPoint(x: gx, y: frame.maxY))
                gx += gstep
            }
            var gy = frame.minY + gstep
            while gy < frame.maxY {
                grid.move(to: CGPoint(x: frame.minX, y: gy))
                grid.addLine(to: CGPoint(x: frame.maxX, y: gy))
                gy += gstep
            }
            ctx.addPath(grid)
            ctx.strokePath()
            // Accent margin + header
            ctx.setStrokeColor(c3.withAlphaComponent(0.85).cgColor)
            ctx.setLineWidth(max(1, m * 0.009))
            let gmx = frame.minX + w * 0.14
            ctx.move(to: CGPoint(x: gmx, y: frame.minY))
            ctx.addLine(to: CGPoint(x: gmx, y: frame.maxY))
            ctx.move(to: CGPoint(x: frame.minX, y: frame.minY + h * 0.09))
            ctx.addLine(to: CGPoint(x: frame.maxX, y: frame.minY + h * 0.09))
            ctx.strokePath()

        case .schoolSpiral:
            ctx.setFillColor(c1.cgColor)
            ctx.fill(frame)
            // Reinforced left strip with punched holes + coil rings
            let stripW = w * 0.10
            ctx.setFillColor(c3.cgColor)
            ctx.fill(CGRect(x: frame.minX, y: frame.minY, width: stripW, height: h))
            let holeR = max(2.5, m * 0.020)
            for i in 0..<9 {
                let fy = CGFloat(i + 1) / 10.0
                let center = CGPoint(x: frame.minX + stripW * 0.5, y: frame.minY + h * fy)
                ctx.setFillColor(UIColor.black.withAlphaComponent(0.30).cgColor)
                ctx.fillEllipse(in: CGRect(x: center.x - holeR, y: center.y - holeR,
                                           width: holeR * 2, height: holeR * 2))
                ctx.setStrokeColor(c2.cgColor)
                ctx.setLineWidth(max(1.2, m * 0.012))
                ctx.setLineCap(.round)
                ctx.addArc(center: center, radius: holeR * 1.9,
                           startAngle: -0.6, endAngle: .pi * 1.5, clockwise: false)
                ctx.strokePath()
            }
            ctx.setLineCap(.butt)
            ctx.setFillColor(c2.cgColor)
            ctx.fill(CGRect(x: frame.minX, y: frame.maxY - h * 0.06, width: w, height: h * 0.06))

        case .schoolStripe:
            ctx.setFillColor(c1.cgColor)
            ctx.fill(frame)
            // Classic triple-stripe group, vertically centered
            ctx.setFillColor(c2.cgColor)
            ctx.fill(CGRect(x: frame.minX, y: frame.minY + h * 0.34, width: w, height: h * 0.085))
            ctx.setFillColor(c3.cgColor)
            ctx.fill(CGRect(x: frame.minX, y: frame.minY + h * 0.445, width: w, height: h * 0.035))
            ctx.setFillColor(c2.withAlphaComponent(0.85).cgColor)
            ctx.fill(CGRect(x: frame.minX, y: frame.minY + h * 0.495, width: w, height: h * 0.017))
            // Small accent block top-left like a printed grade/company mark
            ctx.setFillColor(c3.cgColor)
            ctx.fill(CGRect(x: frame.minX + w * 0.09, y: frame.minY + h * 0.09,
                            width: w * 0.30, height: h * 0.022))

        // V232 (#6): Muster & Motive.
        case .patternDots:
            ctx.setFillColor(c1.cgColor)
            ctx.fill(frame)
            let dstep = m * 0.17
            let dr = m * 0.042
            ctx.setFillColor(c2.withAlphaComponent(0.85).cgColor)
            var drow = 0
            var dy = frame.minY + dstep * 0.6
            while dy < frame.maxY {
                let off = (drow % 2 == 0) ? 0 : dstep * 0.5
                var dx = frame.minX + dstep * 0.6 + off
                while dx < frame.maxX {
                    ctx.fillEllipse(in: CGRect(x: dx - dr, y: dy - dr, width: dr * 2, height: dr * 2))
                    dx += dstep
                }
                dy += dstep
                drow += 1
            }
            ctx.setFillColor(c3.cgColor)
            let accents: [(CGFloat, CGFloat)] = [(0.24, 0.30), (0.68, 0.18), (0.80, 0.52), (0.36, 0.74), (0.58, 0.86)]
            for (fx, fy) in accents {
                let cx = frame.minX + w * fx
                let cy = frame.minY + h * fy
                let ar = dr * 1.5
                ctx.fillEllipse(in: CGRect(x: cx - ar, y: cy - ar, width: ar * 2, height: ar * 2))
            }

        case .patternStars:
            ctx.setFillColor(c1.cgColor)
            ctx.fill(frame)
            let stars: [(CGFloat, CGFloat, CGFloat, CGFloat, Int)] = [
                (0.22, 0.18, 0.10, 0.4, 0), (0.74, 0.14, 0.08, -0.3, 1),
                (0.52, 0.34, 0.13, 0.9, 0), (0.16, 0.48, 0.07, 1.4, 1),
                (0.84, 0.44, 0.11, 0.2, 0), (0.36, 0.62, 0.09, -0.7, 1),
                (0.68, 0.68, 0.07, 1.1, 0), (0.24, 0.84, 0.12, 0.6, 0),
                (0.78, 0.86, 0.09, -0.5, 1), (0.48, 0.86, 0.06, 0.1, 1)
            ]
            for (fx, fy, sz, rot, ci) in stars {
                drawStar5(in: ctx,
                          center: CGPoint(x: frame.minX + w * fx, y: frame.minY + h * fy),
                          radius: m * sz, rotation: rot, color: ci == 0 ? c2 : c3)
            }

        case .patternWaves:
            ctx.setFillColor(c1.cgColor)
            ctx.fill(frame)
            for i in 0..<7 {
                let baseY = frame.minY + h * (0.14 + CGFloat(i) * 0.115)
                let amp = m * 0.020
                let wave = UIBezierPath()
                let steps = 24
                for s in 0...steps {
                    let fx = CGFloat(s) / CGFloat(steps)
                    let x = frame.minX + w * fx
                    let y = baseY + sin(fx * .pi * 4) * amp
                    if s == 0 {
                        wave.move(to: CGPoint(x: x, y: y))
                    } else {
                        wave.addLine(to: CGPoint(x: x, y: y))
                    }
                }
                let main = (i % 2 == 0)
                ctx.setStrokeColor(main ? c2.cgColor : c3.withAlphaComponent(0.75).cgColor)
                ctx.setLineWidth(main ? max(2, m * 0.022) : max(1.2, m * 0.012))
                ctx.setLineCap(.round)
                ctx.addPath(wave.cgPath)
                ctx.strokePath()
            }
            ctx.setLineCap(.butt)

        case .patternChecks:
            ctx.setFillColor(c1.cgColor)
            ctx.fill(frame)
            let cols = 8
            let rows = 11
            let cw = w / CGFloat(cols)
            let chh = h / CGFloat(rows)
            ctx.setFillColor(c2.cgColor)
            for r in 0..<rows {
                for c in 0..<cols where (r + c) % 2 == 0 {
                    ctx.fill(CGRect(x: frame.minX + CGFloat(c) * cw,
                                    y: frame.minY + CGFloat(r) * chh,
                                    width: cw, height: chh))
                }
            }
            ctx.setFillColor(c3.cgColor)
            ctx.fill(CGRect(x: frame.minX, y: frame.maxY - h * 0.055, width: w, height: h * 0.055))

        case .patternRings:
            ctx.setFillColor(c1.cgColor)
            ctx.fill(frame)
            let clusters: [(CGFloat, CGFloat, CGFloat)] = [
                (0.30, 0.28, 0.20), (0.72, 0.22, 0.13), (0.62, 0.58, 0.16), (0.26, 0.78, 0.11)
            ]
            for (ci, (fx, fy, sz)) in clusters.enumerated() {
                let center = CGPoint(x: frame.minX + w * fx, y: frame.minY + h * fy)
                let baseR = m * sz
                for ring in 0..<3 {
                    let rr = baseR * (1.0 - CGFloat(ring) * 0.28)
                    ctx.setStrokeColor((ring % 2 == 0 ? c2 : c3).withAlphaComponent(0.90).cgColor)
                    ctx.setLineWidth(max(1.5, m * 0.016))
                    ctx.strokeEllipse(in: CGRect(x: center.x - rr, y: center.y - rr,
                                                 width: rr * 2, height: rr * 2))
                }
                ctx.setFillColor((ci % 2 == 0 ? c3 : c2).cgColor)
                let dotR = max(2, m * 0.02)
                ctx.fillEllipse(in: CGRect(x: center.x - dotR, y: center.y - dotR,
                                           width: dotR * 2, height: dotR * 2))
            }

        case .patternConfetti:
            ctx.setFillColor(c1.cgColor)
            ctx.fill(frame)
            // Deterministic confetti (seeded LCG) — Vorschaubild und echter
            // Umschlag sind identisch, kein Würfeln pro Render.
            var seed: UInt64 = 0x9E3779B97F4A7C15
            func nextRand() -> CGFloat {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                return CGFloat((seed >> 33) % 10000) / 10000.0
            }
            for i in 0..<46 {
                let fx = nextRand()
                let fy = nextRand()
                let rot = nextRand() * .pi
                let isDot = (i % 3 == 0)
                let color = (i % 2 == 0) ? c2 : c3
                let cx = frame.minX + w * fx
                let cy = frame.minY + h * fy
                ctx.saveGState()
                ctx.translateBy(x: cx, y: cy)
                ctx.rotate(by: rot)
                ctx.setFillColor(color.withAlphaComponent(0.90).cgColor)
                if isDot {
                    let r = max(1.5, m * 0.016)
                    ctx.fillEllipse(in: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))
                } else {
                    let cw2 = m * 0.045
                    let ch2 = m * 0.016
                    ctx.fill(CGRect(x: -cw2 / 2, y: -ch2 / 2, width: cw2, height: ch2))
                }
                ctx.restoreGState()
            }
        }

        drawSpineCrease(in: ctx, frame: frame, subtle: false)
    }

    private static func drawSpineCrease(in ctx: CGContext, frame: CGRect, subtle: Bool) {
        let creaseX = frame.minX + frame.width * 0.065
        ctx.setFillColor(UIColor.black.withAlphaComponent(subtle ? 0.08 : 0.14).cgColor)
        ctx.fill(CGRect(x: frame.minX, y: frame.minY, width: frame.width * 0.022, height: frame.height))
        ctx.setStrokeColor(UIColor.black.withAlphaComponent(subtle ? 0.10 : 0.18).cgColor)
        ctx.setLineWidth(max(0.8, frame.width * 0.006))
        ctx.move(to: CGPoint(x: creaseX, y: frame.minY))
        ctx.addLine(to: CGPoint(x: creaseX, y: frame.maxY))
        ctx.strokePath()
        ctx.setStrokeColor(UIColor.white.withAlphaComponent(subtle ? 0.08 : 0.16).cgColor)
        ctx.move(to: CGPoint(x: creaseX + max(1, frame.width * 0.008), y: frame.minY))
        ctx.addLine(to: CGPoint(x: creaseX + max(1, frame.width * 0.008), y: frame.maxY))
        ctx.strokePath()
    }

    private static func drawLeafCluster(in ctx: CGContext, origin: CGPoint, angle: CGFloat,
                                        scale: CGFloat, leafColor: UIColor, veinColor: UIColor) {
        ctx.saveGState()
        ctx.translateBy(x: origin.x, y: origin.y)
        ctx.rotate(by: angle)
        // Central curved stem
        ctx.setStrokeColor(veinColor.withAlphaComponent(0.75).cgColor)
        ctx.setLineWidth(max(1, scale * 0.022))
        ctx.setLineCap(.round)
        ctx.move(to: .zero)
        ctx.addQuadCurve(to: CGPoint(x: scale, y: 0), control: CGPoint(x: scale * 0.5, y: -scale * 0.08))
        ctx.strokePath()
        let offsets: [(CGFloat, CGFloat, CGFloat)] = [
            (0.24, -0.78, 0.34), (0.30, 0.78, 0.34),
            (0.54, -0.68, 0.30), (0.60, 0.68, 0.30),
            (0.80, -0.52, 0.24), (0.84, 0.52, 0.24),
            (0.98, 0.0, 0.22)
        ]
        for (t, leafAng, len) in offsets {
            ctx.saveGState()
            ctx.translateBy(x: scale * t, y: -scale * 0.04 * sin(t * .pi))
            ctx.rotate(by: leafAng)
            let L = scale * len
            let W = L * 0.42
            let leaf = UIBezierPath()
            leaf.move(to: .zero)
            leaf.addQuadCurve(to: CGPoint(x: L, y: 0), controlPoint: CGPoint(x: L * 0.46, y: -W))
            leaf.addQuadCurve(to: .zero, controlPoint: CGPoint(x: L * 0.46, y: W))
            leaf.close()
            ctx.setFillColor(leafColor.cgColor)
            ctx.addPath(leaf.cgPath)
            ctx.fillPath()
            ctx.setStrokeColor(veinColor.withAlphaComponent(0.55).cgColor)
            ctx.setLineWidth(max(0.6, scale * 0.011))
            ctx.move(to: .zero)
            ctx.addLine(to: CGPoint(x: L * 0.78, y: 0))
            ctx.strokePath()
            ctx.restoreGState()
        }
        ctx.restoreGState()
    }

    private static func drawGinkgoFan(in ctx: CGContext, center: CGPoint, radius: CGFloat,
                                      angle: CGFloat, color: UIColor) {
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: angle)
        // Stem
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(max(1, radius * 0.06))
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: 0, y: radius * 0.85))
        ctx.addLine(to: .zero)
        ctx.strokePath()
        // Two-lobed ginkgo fan
        let fan = UIBezierPath()
        fan.move(to: .zero)
        fan.addLine(to: CGPoint(x: -radius * 0.88, y: -radius * 0.56))
        fan.addQuadCurve(to: CGPoint(x: -radius * 0.06, y: -radius * 0.96),
                         controlPoint: CGPoint(x: -radius * 0.58, y: -radius * 1.14))
        fan.addLine(to: CGPoint(x: 0, y: -radius * 0.66))
        fan.addLine(to: CGPoint(x: radius * 0.06, y: -radius * 0.96))
        fan.addQuadCurve(to: CGPoint(x: radius * 0.88, y: -radius * 0.56),
                         controlPoint: CGPoint(x: radius * 0.58, y: -radius * 1.14))
        fan.close()
        ctx.setFillColor(color.withAlphaComponent(0.86).cgColor)
        ctx.addPath(fan.cgPath)
        ctx.fillPath()
        ctx.restoreGState()
    }

    /// V232 (#6): Fünfzackiger Stern für das Muster „Sterne".
    private static func drawStar5(in ctx: CGContext, center: CGPoint, radius: CGFloat,
                                  rotation: CGFloat, color: UIColor) {
        let star = UIBezierPath()
        for i in 0..<10 {
            let r = (i % 2 == 0) ? radius : radius * 0.45
            let a = rotation - .pi / 2 + CGFloat(i) * .pi / 5
            let p = CGPoint(x: center.x + r * cos(a), y: center.y + r * sin(a))
            if i == 0 {
                star.move(to: p)
            } else {
                star.addLine(to: p)
            }
        }
        star.close()
        ctx.setFillColor(color.cgColor)
        ctx.addPath(star.cgPath)
        ctx.fillPath()
    }
}

// MARK: - Lasso-Identical 72-Sector Rainbow Circle Helper (shared by Cover & Folder pickers)

enum SharedRainbowCircleRenderer {
    /// V191 (#5/#19): Exact match of `SelectionControls.swift` Lasso multi-color circle:
    /// 72 radial hue wedges (saturation 0.88, brightness 0.95) with a crisp 1.2pt systemGray ring.
    static func makeImage(diameter: CGFloat, scale: CGFloat = 2.0) -> UIImage {
        let size = CGSize(width: diameter, height: diameter)
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = max(1.0, scale)
        fmt.opaque = false
        return UIGraphicsImageRenderer(size: size, format: fmt).image { r in
            let ctx = r.cgContext
            let c = CGPoint(x: diameter * 0.5, y: diameter * 0.5)
            let radius = max(2, diameter * 0.5 - 1.0)
            for step in 0..<72 {
                let a = CGFloat(step) * .pi / 36
                let b = CGFloat(step + 1) * .pi / 36
                ctx.setFillColor(UIColor(hue: CGFloat(step) / 72.0,
                                         saturation: 0.88,
                                         brightness: 0.95,
                                         alpha: 1.0).cgColor)
                ctx.move(to: c)
                ctx.addArc(center: c, radius: radius,
                           startAngle: a, endAngle: b + 0.01, clockwise: false)
                ctx.fillPath()
            }
            ctx.setStrokeColor(UIColor.systemGray.cgColor)
            ctx.setLineWidth(1.2)
            ctx.strokeEllipse(in: CGRect(x: 1, y: 1, width: diameter - 2, height: diameter - 2))
        }
    }
}

// MARK: - Cover Templates Picker Overlay (Matches MoreTemplatesOverlayView Style & Editability)

final class CoverTemplatesOverlayView: UIView, UITextFieldDelegate, UIColorPickerViewControllerDelegate,
                                       PHPickerViewControllerDelegate, UIDocumentPickerDelegate {
    var onConfirm: ((CoverTemplateDescriptor) -> Void)?
    var onDismiss: (() -> Void)?
    var onEmbeddedBack: ((CoverTemplateDescriptor) -> Void)?
    var onEmbeddedClose: (() -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?
    weak var hostViewController: UIViewController?

    var isEmbeddedInModal: Bool = false {
        didSet { updateChromeMode() }
    }
    var closesOverlayOnExitEditMode: Bool = false

    private enum Mode { case browse, edit, importPreview }
    private var mode: Mode = .browse
    private var selectedCover: CoverTemplateDescriptor
    private var activeColorPickerSlot: Int?

    // Edit-mode multi-selection
    private var selectedCategoryIDs: Set<String> = []
    private var selectedItemsByCategory: [String: Set<UUID>] = [:]

    // Import draft (size & format chosen DURING import, locked afterward!)
    private struct ImportDraft {
        let image: UIImage
        let categoryID: String
        var title: String
        var paperSize: PagePaperSize
        var orientation: PageOrientation
    }
    private var pendingImportCategoryID: String?
    private var importDraft: ImportDraft?

    // Chrome
    private let backdropView = UIView()
    private let panel = UIView()
    private let headerBar = UIView()
    private let headerDivider = UIView()
    private let titleLabel = UILabel()
    private let leftButton = GlassCloseButton(frame: .zero)
    private let backButton = GlassBackButton(frame: .zero)
    private let rightButton = GlassCloseButton(frame: .zero)
    private let editDoneButton = GlassCloseButton(frame: .zero)
    private let deleteButton = UIButton(type: .system)
    private let importConfirmButton = UIButton(type: .system)

    // Scroll content
    private let bodyScroll = UIScrollView()
    private let heroGraySection = UIView()
    private let previewShadowWrap = UIView()
    private let previewImageView = UIImageView()
    private let lockedNoticeLabel = UILabel()
    private let settingsCard = UIView()
    private var settingRows: [UIView] = []
    private var colorPaletteExpandedSlot: Int?
    private let colorPaletteTray = UIView()
    private var colorSwatchButtons: [UIControl] = []

    // V213 (#6): seitliche Auswahl „Seite"/"Vorlage" — EXAKT wie im Papierfenster
    // (Apple-UISegmentedControl, y 14 über dem Hero, zentriert). „Seite" wechselt zur
    // Papier-Seite (`onSwitchToPaperSide`), „Vorlage" bleibt hier.
    private let sideSegment = UISegmentedControl(items: ["Papier", "Umschlag"])
    /// V213 (#6): Wechsel zur Seiten-/Papier-Seite (im Erstellen-Fenster: Picker tauschen).
    var onSwitchToPaperSide: (() -> Void)?
    private let listSection = UIView()
    // V215 (#8): Captions EXAKT wie im Papierfenster (futuraMedium(12.5), muted,
    // zentriert): „Umschlag" (oben), „Umschlag Einstellungen:" (rechts), Bottom-
    // Type-Label (unter der Vorschau auf capY).
    private let topCaptionLabel = UILabel()
    private let settingsTopLabel = UILabel()
    private let bottomTypeLabel = UILabel()
    private let sectionHeaderLabel = UILabel()
    private let editToggleButton = UIButton(type: .system)
    private let categoriesStack = UIView()
    private var categoryViews: [(category: CoverTemplateCategory, header: UIView, scroll: UIScrollView, cards: [CoverCardControl], importCard: CoverImportTileButton?)] = []

    // Edit footer
    private let editFooter = UIView()
    private let addCategoryBtn = RoundedActionButton(frame: .zero)
    private let footerDivider = UIView()
    private let resetBtn = RoundedActionButton(frame: .zero)

    // Import preview screen
    private let importScroll = UIScrollView()
    private let importImageWrap = UIView()
    private let importImageView = UIImageView()
    private let importNameField = UITextField()
    private let importSizeSegment = UISegmentedControl(items: ["A4", "A5", "A6", "Letter", "Quadrat"])
    private let importOrientSegment = UISegmentedControl(items: ["Hochformat", "Querformat"])
    private let importHintLabel = UILabel()
    private let importSizes: [PagePaperSize] = [.a4, .a5, .a6, .letter, .square]

    // Size picker inline popover inside overlay
    private var pickerSheetBackdrop: UIView?
    private var pickerSheetCard: UIView?

    init(initialCover: CoverTemplateDescriptor) {
        self.selectedCover = initialCover
        super.init(frame: .zero)
        buildUI()
        rebuildCategories()
        rebuildSettingsRows()
        refreshPreview()
    }

    required init?(coder: NSCoder) { fatalError("Use init(initialCover:)") }

    func startInDirectEditMode() {
        closesOverlayOnExitEditMode = true
        setMode(.edit, animated: false)
    }

    func activeSelectedCover() -> CoverTemplateDescriptor {
        selectedCover
    }

    @objc private func sideSegmentChanged(_ sender: UISegmentedControl) {
        if sender.selectedSegmentIndex == 0 {
            // V213 (#6): „Seite" — zur Papier-/Seite-Seite wechseln.
            sender.selectedSegmentIndex = 1
            HomePencilHaptics.tap(in: sender)
            onSwitchToPaperSide?()
        }
    }

    /// V220 (#11): dieselbe Aspect-Fit-Mathematik wie `layoutFittedPreview` im
    /// Papier-Fenster (MoreTemplatesOverlayView) — gleiche Fläche, gleiche Fit-Regel,
    /// nur auf das Umschlag-Seitenverhältnis gerechnet.
    private func fitCoverPreview(in area: CGRect, aspect: CGFloat) {
        let ratio = max(0.2, aspect)
        let fitW: CGFloat
        let fitH: CGFloat
        if area.width / max(1, area.height) > ratio {
            fitH = area.height
            fitW = fitH * ratio
        } else {
            fitW = area.width
            fitH = fitW / ratio
        }
        previewShadowWrap.frame = CGRect(
            x: area.minX + (area.width - fitW) * 0.5,
            y: area.minY + (area.height - fitH) * 0.5,
            width: round(fitW), height: round(fitH))
        previewImageView.frame = previewShadowWrap.bounds
    }

    /// V213 (#7): „es soll exakt wie das Papierfenster sein" — DIESELBE zentrierte
    /// Fenster-Überblendung wie alle anderen Fenster (reiner Opazitäts-Fade, KEIN
    /// Scale-Transform, 0.22/0.16 EaseOut/EaseIn). Vorher: Spring 0.28 + 0.94-Scale.
    func presentAnimated() {
        layoutIfNeeded()
        backdropView.alpha = 0
        panel.alpha = 0
        panel.transform = .identity
        UIView.animate(withDuration: 0.24, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
            self.backdropView.alpha = 1
            self.panel.alpha = 1
        }
    }

    /// V213 (#7): Spiegel-Schließen — dieselbe einheitliche Überblendung wie alle Fenster.
    func dismissAnimated(completion: @escaping () -> Void) {
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseIn]) {
            self.backdropView.alpha = 0
            self.panel.alpha = 0
        } completion: { _ in
            self.removeFromSuperview()
            completion()
        }
    }

    // MARK: - UI Setup

    private func buildUI() {
        backgroundColor = .clear

        backdropView.backgroundColor = UIColor.black.withAlphaComponent(0.36)
        addSubview(backdropView)

        panel.backgroundColor = AppTheme.surface
        panel.layer.cornerRadius = 28
        panel.layer.cornerCurve = .continuous
        panel.clipsToBounds = true
        addSubview(panel)

        headerBar.backgroundColor = AppTheme.surface
        panel.addSubview(headerBar)

        headerDivider.backgroundColor = AppTheme.border
        headerBar.addSubview(headerDivider)

        titleLabel.text = "Umschlag"
        titleLabel.font = AppTheme.futuraDemi(18)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        headerBar.addSubview(titleLabel)

        leftButton.setSymbol(name: "xmark", pointSize: 13.5, weight: .semibold)
        leftButton.accessibilityLabel = "Schließen"
        leftButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        headerBar.addSubview(leftButton)

        backButton.accessibilityLabel = "Zurück"
        backButton.addTarget(self, action: #selector(backTapped), for: .touchUpInside)
        backButton.isHidden = true
        headerBar.addSubview(backButton)

        rightButton.setSymbol(name: "checkmark", pointSize: 13.5, weight: .bold)
        rightButton.applyTintedGlass(background: AppTheme.penSelection, foreground: .white)
        rightButton.accessibilityLabel = "Übernehmen"
        rightButton.addTarget(self, action: #selector(rightTapped), for: .touchUpInside)
        headerBar.addSubview(rightButton)

        editDoneButton.setSymbol(name: "checkmark", pointSize: 13.5, weight: .bold)
        editDoneButton.applyTintedGlass(background: AppTheme.penSelection, foreground: .white)
        editDoneButton.accessibilityLabel = "Fertig"
        editDoneButton.isHidden = true
        editDoneButton.addTarget(self, action: #selector(exitEditTapped), for: .touchUpInside)
        headerBar.addSubview(editDoneButton)

        var delCfg = UIButton.Configuration.filled()
        delCfg.baseBackgroundColor = .systemRed
        delCfg.baseForegroundColor = .white
        delCfg.title = "Löschen"
        delCfg.cornerStyle = .capsule
        delCfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14)
        deleteButton.configuration = delCfg
        deleteButton.isHidden = true
        deleteButton.addTarget(self, action: #selector(deleteSelectedTapped), for: .touchUpInside)
        headerBar.addSubview(deleteButton)

        var impCfg = UIButton.Configuration.filled()
        impCfg.baseBackgroundColor = AppTheme.penSelection
        impCfg.baseForegroundColor = .white
        impCfg.title = "Importieren"
        impCfg.cornerStyle = .capsule
        importConfirmButton.configuration = impCfg
        importConfirmButton.isHidden = true
        importConfirmButton.addTarget(self, action: #selector(confirmImportTapped), for: .touchUpInside)
        headerBar.addSubview(importConfirmButton)

        bodyScroll.backgroundColor = .clear
        bodyScroll.showsHorizontalScrollIndicator = false
        bodyScroll.alwaysBounceVertical = true
        bodyScroll.keyboardDismissMode = .interactive
        panel.addSubview(bodyScroll)

        heroGraySection.backgroundColor = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(white: 0.13, alpha: 1)
                : UIColor(red: 0.945, green: 0.952, blue: 0.948, alpha: 1)
        }
        bodyScroll.addSubview(heroGraySection)

        previewShadowWrap.layer.shadowColor = UIColor.black.cgColor
        previewShadowWrap.layer.shadowOpacity = 0.18
        previewShadowWrap.layer.shadowRadius = 12
        previewShadowWrap.layer.shadowOffset = CGSize(width: 0, height: 6)
        heroGraySection.addSubview(previewShadowWrap)

        previewImageView.contentMode = .scaleToFill
        previewImageView.layer.cornerRadius = 10
        // V205 (#8): links eckig/rechts gerundet wie die Home-Tiles.
        previewImageView.layer.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        // V205-alt (V204 all4): [.layerMinXMinYCorner, .layerMaxXMinYCorner,
        //                         .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        previewImageView.layer.cornerCurve = .continuous
        previewImageView.clipsToBounds = true
        previewShadowWrap.addSubview(previewImageView)

        lockedNoticeLabel.font = AppTheme.futuraMedium(13.5)
        lockedNoticeLabel.textColor = .secondaryLabel
        lockedNoticeLabel.textAlignment = .center
        // V215 (#8): Captions wie im Papierfenster.
        for cap in [topCaptionLabel, settingsTopLabel, bottomTypeLabel] {
            cap.font = AppTheme.futuraMedium(12.5)
            cap.textColor = AppTheme.muted
            cap.textAlignment = .center
            cap.isHidden = true
            bodyScroll.addSubview(cap)
        }
        lockedNoticeLabel.numberOfLines = 0
        lockedNoticeLabel.isHidden = true
        heroGraySection.addSubview(lockedNoticeLabel)

        settingsCard.backgroundColor = AppTheme.modeRest
        settingsCard.layer.cornerRadius = 18
        settingsCard.layer.cornerCurve = .continuous
        settingsCard.clipsToBounds = true
        heroGraySection.addSubview(settingsCard)

        colorPaletteTray.backgroundColor = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(white: 0.16, alpha: 1)
                : UIColor(white: 0.985, alpha: 1)
        }
        colorPaletteTray.layer.cornerRadius = 16
        colorPaletteTray.layer.cornerCurve = .continuous
        colorPaletteTray.layer.borderWidth = 0.8
        colorPaletteTray.layer.borderColor = AppTheme.border.cgColor
        colorPaletteTray.isHidden = true
        heroGraySection.addSubview(colorPaletteTray)

        listSection.backgroundColor = AppTheme.surface
        bodyScroll.addSubview(listSection)

        // V213 (#6): Apple-UISegmentedControl „Seite"/"Vorlage" — Optik/Position wie im
        // Papierfenster (y 14 über dem Hero, zentriert, 32 pt). „Seite" wechselt zur
        // Papier-/Seite-Seite, „Vorlage" bleibt im Umschlag-Fenster.
        sideSegment.selectedSegmentIndex = 1
        sideSegment.addTarget(self, action: #selector(sideSegmentChanged(_:)), for: .valueChanged)
        // V214 (#5): nicht im „Notizbuch erstellen"-Kontext (isModal) — dort gehört
        // keine Seiten-/Vorlage-Auswahl hin.
        // V219 (#9): „das Segment im Umschlag-Menü ist da wo es nicht sein soll …
        // erstellt-Flow OHNE Seitenauswahl" — im Erstellen-Flow ist das
        // Papier/Umschlag-Segment WEG, überall sonst bleibt es (V216 G5).
        sideSegment.isHidden = isEmbeddedInModal
        bodyScroll.addSubview(sideSegment)

        sectionHeaderLabel.text = "Umschlag-Vorlagen"
        sectionHeaderLabel.font = AppTheme.futuraDemi(17)
        sectionHeaderLabel.textColor = AppTheme.ink
        listSection.addSubview(sectionHeaderLabel)

        var editCfg = UIButton.Configuration.plain()
        editCfg.title = "Bearbeiten"
        editCfg.baseForegroundColor = AppTheme.penSelection
        editCfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 10)
        editToggleButton.configuration = editCfg
        editToggleButton.addTarget(self, action: #selector(enterEditTapped), for: .touchUpInside)
        listSection.addSubview(editToggleButton)

        listSection.addSubview(categoriesStack)

        editFooter.backgroundColor = .clear
        editFooter.isHidden = true
        listSection.addSubview(editFooter)

        addCategoryBtn.setLabel("Kategorie erstellen", destructive: false)
        addCategoryBtn.usesFullPillCorners = false
        addCategoryBtn.customCornerRadius = 18
        addCategoryBtn.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        addCategoryBtn.showsArrow = false
        addCategoryBtn.addTarget(self, action: #selector(createCategoryTapped), for: .touchUpInside)
        editFooter.addSubview(addCategoryBtn)

        footerDivider.backgroundColor = AppTheme.border
        editFooter.addSubview(footerDivider)

        resetBtn.setLabel("Kategorien und Umschläge zurücksetzen", destructive: true)
        resetBtn.usesFullPillCorners = false
        resetBtn.customCornerRadius = 18
        resetBtn.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        resetBtn.showsArrow = false
        resetBtn.addTarget(self, action: #selector(resetDefaultsTapped), for: .touchUpInside)
        editFooter.addSubview(resetBtn)

        // Import preview screen
        importScroll.backgroundColor = AppTheme.surface
        importScroll.isHidden = true
        panel.addSubview(importScroll)

        importImageWrap.layer.shadowColor = UIColor.black.cgColor
        importImageWrap.layer.shadowOpacity = 0.20
        importImageWrap.layer.shadowRadius = 12
        importImageWrap.layer.shadowOffset = CGSize(width: 0, height: 6)
        importScroll.addSubview(importImageWrap)

        importImageView.contentMode = .scaleAspectFill
        importImageView.layer.cornerRadius = 10
        importImageView.layer.cornerCurve = .continuous
        importImageView.clipsToBounds = true
        importImageWrap.addSubview(importImageView)

        importNameField.backgroundColor = AppTheme.modeRest
        importNameField.layer.cornerRadius = 14
        importNameField.layer.cornerCurve = .continuous
        importNameField.font = AppTheme.futuraDemi(15.5)
        importNameField.textColor = AppTheme.ink
        importNameField.placeholder = "Name des Umschlags"
        importNameField.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 1))
        importNameField.leftViewMode = .always
        importNameField.rightView = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 1))
        importNameField.rightViewMode = .always
        importNameField.delegate = self
        importNameField.returnKeyType = .done
        importScroll.addSubview(importNameField)

        importSizeSegment.selectedSegmentIndex = 1 // A5
        importSizeSegment.addTarget(self, action: #selector(importConfigChanged), for: .valueChanged)
        importScroll.addSubview(importSizeSegment)

        importOrientSegment.selectedSegmentIndex = 0 // Hochformat
        importOrientSegment.addTarget(self, action: #selector(importConfigChanged), for: .valueChanged)
        importScroll.addSubview(importOrientSegment)

        importHintLabel.text = "Größe und Format werden beim Import festgelegt und sind später gesperrt."
        importHintLabel.font = AppTheme.futuraMedium(12.5)
        importHintLabel.textColor = .secondaryLabel
        importHintLabel.textAlignment = .center
        importHintLabel.numberOfLines = 0
        importScroll.addSubview(importHintLabel)

        updateChromeMode()
    }

    private func updateChromeMode() {
        backdropView.isHidden = isEmbeddedInModal
        panel.layer.cornerRadius = isEmbeddedInModal ? 0 : 28
        if isEmbeddedInModal {
            rightButton.setSymbol(name: "xmark", pointSize: 13.5, weight: .semibold)
            rightButton.clearTintedGlassIfSupported()
            rightButton.accessibilityLabel = "Schließen"
        } else {
            rightButton.setSymbol(name: "checkmark", pointSize: 13.5, weight: .bold)
            rightButton.applyTintedGlass(background: AppTheme.penSelection, foreground: .white)
            rightButton.accessibilityLabel = "Übernehmen"
        }
        updateHeaderVisibility()
        setNeedsLayout()
    }

    private func updateHeaderVisibility() {
        switch mode {
        case .browse:
            titleLabel.text = "Umschlag"
            leftButton.isHidden = isEmbeddedInModal
            backButton.isHidden = !isEmbeddedInModal
            rightButton.isHidden = false
            editDoneButton.isHidden = true
            deleteButton.isHidden = true
            importConfirmButton.isHidden = true
            heroGraySection.isHidden = false
            editToggleButton.isHidden = false
            editFooter.isHidden = true
            bodyScroll.isHidden = false
            importScroll.isHidden = true
        case .edit:
            titleLabel.text = "Umschläge bearbeiten"
            leftButton.isHidden = true
            backButton.isHidden = true
            rightButton.isHidden = true
            editDoneButton.isHidden = false
            let delCount = totalSelectedEditCount()
            deleteButton.isHidden = false
            deleteButton.isEnabled = delCount > 0
            deleteButton.alpha = delCount > 0 ? 1.0 : 0.42
            var cfg = deleteButton.configuration
            cfg?.title = delCount > 0 ? "Löschen (\(delCount))" : "Löschen"
            deleteButton.configuration = cfg
            importConfirmButton.isHidden = true
            heroGraySection.isHidden = true
            editToggleButton.isHidden = true
            editFooter.isHidden = false
            bodyScroll.isHidden = false
            importScroll.isHidden = true
        case .importPreview:
            titleLabel.text = "Umschlag importieren"
            leftButton.isHidden = true
            backButton.isHidden = false
            rightButton.isHidden = true
            editDoneButton.isHidden = true
            deleteButton.isHidden = true
            importConfirmButton.isHidden = false
            bodyScroll.isHidden = true
            importScroll.isHidden = false
        }
    }

    private func setMode(_ newMode: Mode, animated: Bool) {
        mode = newMode
        if newMode != .edit {
            selectedCategoryIDs.removeAll()
            selectedItemsByCategory.removeAll()
        }
        colorPaletteExpandedSlot = nil
        colorPaletteTray.isHidden = true
        updateHeaderVisibility()
        rebuildCategories()
        let changes = {
            self.setNeedsLayout()
            self.layoutIfNeeded()
        }
        if animated {
            // V213 (#7): flaches EaseOut wie im Papierfenster (kein Spring).
            UIView.animate(withDuration: 0.24, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut],
                           animations: changes)
        } else {
            changes()
        }
    }

    private func totalSelectedEditCount() -> Int {
        selectedCategoryIDs.count + selectedItemsByCategory.values.reduce(0) { $0 + $1.count }
    }

    // MARK: - Settings Rows (Size, Format, 1–3 Colors ONLY — NO thickness, NO margin!)

    private func rebuildSettingsRows() {
        for v in settingRows { v.removeFromSuperview() }
        settingRows.removeAll()
        for sub in settingsCard.subviews { sub.removeFromSuperview() }

        guard selectedCover.hasEditableSettings else {
            settingsCard.isHidden = true
            colorPaletteExpandedSlot = nil
            colorPaletteTray.isHidden = true
            if selectedCover.isCustomImported {
                lockedNoticeLabel.text = "Eigener Umschlag · \(selectedCover.paperSize.title), \(selectedCover.orientation.title)\n(Größe & Format beim Import festgelegt)"
                lockedNoticeLabel.isHidden = false
            } else {
                lockedNoticeLabel.text = "Das Notizbuch beginnt direkt mit der ersten Papierseite."
                lockedNoticeLabel.isHidden = false
            }
            setNeedsLayout()
            return
        }

        settingsCard.isHidden = false
        lockedNoticeLabel.isHidden = true

        // 1. Größe
        let sizeRow = makeDisclosureRow(title: "Größe", value: selectedCover.paperSize.title, tag: 100,
                                        action: #selector(sizeRowTapped))
        settingsCard.addSubview(sizeRow)
        settingRows.append(sizeRow)

        // 2. Format (Hochformat / Querformat)
        let formatRow = makeDisclosureRow(title: "Format", value: selectedCover.orientation.title, tag: 101,
                                          action: #selector(formatRowTapped))
        settingsCard.addSubview(formatRow)
        settingRows.append(formatRow)

        // 3. 1–3 vorlagenabhängige Farben (NO line thickness, NO margin!)
        let slotLabels = selectedCover.kind.colorSlotLabels
        for (slot, label) in slotLabels.enumerated() {
            let row = makeColorRow(title: label,
                                   hex: selectedCover.colorHex(at: slot),
                                   slot: slot,
                                   expanded: colorPaletteExpandedSlot == slot)
            settingsCard.addSubview(row)
            settingRows.append(row)
        }

        if let slot = colorPaletteExpandedSlot, slot < slotLabels.count {
            rebuildColorPaletteTray(forSlot: slot)
            colorPaletteTray.isHidden = false
        } else {
            colorPaletteExpandedSlot = nil
            colorPaletteTray.isHidden = true
        }
        setNeedsLayout()
    }

    private func makeDisclosureRow(title: String, value: String, tag: Int, action: Selector) -> UIControl {
        let ctrl = UIControl()
        ctrl.tag = tag
        ctrl.addTarget(self, action: action, for: .touchUpInside)
        let tl = UILabel()
        tl.tag = 1
        tl.text = title
        tl.font = AppTheme.futuraDemi(15.5)
        tl.textColor = AppTheme.ink
        tl.isUserInteractionEnabled = false
        ctrl.addSubview(tl)

        let vl = UILabel()
        vl.tag = 2
        vl.text = value
        vl.font = AppTheme.futuraMedium(14.5)
        vl.textColor = .secondaryLabel
        vl.textAlignment = .right
        vl.isUserInteractionEnabled = false
        ctrl.addSubview(vl)

        let chev = UIImageView(image: UIImage(systemName: "chevron.up.chevron.down",
                                              withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)))
        chev.tag = 3
        chev.tintColor = .tertiaryLabel
        chev.contentMode = .scaleAspectFit
        chev.isUserInteractionEnabled = false
        ctrl.addSubview(chev)
        return ctrl
    }

    private func makeColorRow(title: String, hex: String, slot: Int, expanded: Bool) -> UIControl {
        let ctrl = UIControl()
        ctrl.tag = 200 + slot
        ctrl.addTarget(self, action: #selector(colorRowTapped(_:)), for: .touchUpInside)
        let tl = UILabel()
        tl.tag = 1
        tl.text = title
        tl.font = AppTheme.futuraDemi(15.5)
        tl.textColor = AppTheme.ink
        tl.isUserInteractionEnabled = false
        ctrl.addSubview(tl)

        let dot = UIView()
        dot.tag = 4
        dot.backgroundColor = PenPalette.color(hex)
        dot.layer.cornerRadius = 12
        dot.layer.borderWidth = 1.3
        dot.layer.borderColor = UIColor.systemGray.withAlphaComponent(0.55).cgColor
        dot.isUserInteractionEnabled = false
        ctrl.addSubview(dot)

        let chev = UIImageView(image: UIImage(systemName: expanded ? "chevron.up" : "chevron.down",
                                              withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)))
        chev.tag = 3
        chev.tintColor = .tertiaryLabel
        chev.contentMode = .scaleAspectFit
        chev.isUserInteractionEnabled = false
        ctrl.addSubview(chev)
        return ctrl
    }

    private func rebuildColorPaletteTray(forSlot slot: Int) {
        for sub in colorPaletteTray.subviews { sub.removeFromSuperview() }
        // V218 (#16): „kein Sprechblasen Fenster" — die Palette ist jetzt eine echte
        // Sprechblase (weiße Karte mit Pfeil zur Farbzeile, App-Fenster-Look).
        colorPaletteTray.backgroundColor = AppTheme.surface
        colorPaletteTray.layer.cornerRadius = 16
        colorPaletteTray.layer.cornerCurve = .continuous
        colorPaletteTray.layer.shadowColor = UIColor.black.cgColor
        colorPaletteTray.layer.shadowOpacity = 0.18
        colorPaletteTray.layer.shadowRadius = 16
        colorPaletteTray.layer.shadowOffset = CGSize(width: 0, height: 8)
        colorSwatchButtons.removeAll()
        let activeHex = selectedCover.colorHex(at: slot).uppercased()
        let isStandard = PenPalette.standard.contains(activeHex)

        // Built-in `PenPalette.standard` (exact same rule as Folder color picker) + Apple Color Picker rainbow circle!
        for hex in PenPalette.standard {
            let btn = UIControl()
            btn.accessibilityLabel = hex
            btn.layer.cornerRadius = 15
            btn.backgroundColor = PenPalette.color(hex)
            let isSel = (hex.uppercased() == activeHex)
            btn.layer.borderWidth = isSel ? 2.6 : 1.0
            btn.layer.borderColor = isSel ? AppTheme.penSelection.cgColor : UIColor.systemGray3.cgColor
            btn.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                // V218 (#16): „wenn man da eine Farbe antippt springt alles komplett
                // neu" — der Neuaufbau (`rebuildSettingsRows`) war die Ursache. JETZT
                // IN PLACE: Punkt, Ring-Status, Vorschau — ohne jedes Neu-Layout.
                self.selectedCover.setColorHex(hex, at: slot)
                self.applyColorSelectionInPlace(hex, slot: slot)
                UISelectionFeedbackGenerator().selectionChanged()
            }, for: .touchUpInside)
            colorPaletteTray.addSubview(btn)
            colorSwatchButtons.append(btn)
        }

        // Custom color swatch — exact Lasso 72-sector rainbow circle!
        let rainbowBtn = UIControl()
        rainbowBtn.accessibilityLabel = "Eigene Farbe wählen"
        rainbowBtn.layer.cornerRadius = 15
        rainbowBtn.clipsToBounds = false
        let iv = UIImageView(image: SharedRainbowCircleRenderer.makeImage(diameter: 30, scale: max(2, traitCollection.displayScale)))
        iv.frame = CGRect(x: 0, y: 0, width: 30, height: 30)
        iv.isUserInteractionEnabled = false
        iv.tag = 99
        rainbowBtn.addSubview(iv)
        if !isStandard {
            rainbowBtn.layer.borderWidth = 2.6
            rainbowBtn.layer.borderColor = AppTheme.penSelection.cgColor
        }
        rainbowBtn.addAction(UIAction { [weak self] _ in
            self?.presentSystemColorPicker(forSlot: slot)
        }, for: .touchUpInside)
        colorPaletteTray.addSubview(rainbowBtn)
        colorSwatchButtons.append(rainbowBtn)
    }

    private func presentSystemColorPicker(forSlot slot: Int) {
        guard let host = hostViewController ?? window?.rootViewController else { return }
        activeColorPickerSlot = slot
        let picker = UIColorPickerViewController()
        picker.supportsAlpha = false
        picker.selectedColor = PenPalette.color(selectedCover.colorHex(at: slot))
        picker.delegate = self
        var top = host
        while let presented = top.presentedViewController { top = presented }
        top.present(picker, animated: true)
    }

    func colorPickerViewControllerDidSelectColor(_ viewController: UIColorPickerViewController) {
        guard let slot = activeColorPickerSlot else { return }
        let hex = Self.hexString(from: viewController.selectedColor)
        selectedCover.setColorHex(hex, at: slot)
        // V218 (#16): auch hier KEIN Neuaufbau — nur die sichtbaren Zustände ziehen nach.
        applyColorSelectionInPlace(hex, slot: slot)
    }

    /// V218 (#16): Farb-Auswahl SOFORT sichtbar machen — Punkt der Zeile, Ring der
    /// Swatches, Regenbogen-Ring + Vorschau. KEIN `rebuildSettingsRows` (das war das
    /// „alles springt komplett neu" + die hässlichen Animationen).
    private func applyColorSelectionInPlace(_ hex: String, slot: Int) {
        if let row = settingRows.first(where: { $0.tag == 200 + slot }),
           let dot = row.viewWithTag(4) as? UIView {
            dot.backgroundColor = PenPalette.color(hex)
        }
        let activeHex = hex.uppercased()
        let isStandard = PenPalette.standard.contains(activeHex)
        for b in colorSwatchButtons {
            guard let lbl = b.accessibilityLabel else { continue }
            if lbl.count == 6 {
                let isSel = (lbl.uppercased() == activeHex)
                b.layer.borderWidth = isSel ? 2.6 : 1.0
                b.layer.borderColor = isSel
                    ? AppTheme.penSelection.cgColor : UIColor.systemGray3.cgColor
            } else {
                // Regenbogen-Swatch: nur bei NICHT-Standard-Farbe markiert.
                b.layer.borderWidth = isStandard ? 1.0 : 2.6
                b.layer.borderColor = isStandard
                    ? UIColor.systemGray3.cgColor : AppTheme.penSelection.cgColor
            }
        }
        refreshPreview()
        refreshActiveCardPreview()
    }

    func colorPickerViewControllerDidFinish(_ viewController: UIColorPickerViewController) {
        colorPickerViewControllerDidSelectColor(viewController)
        activeColorPickerSlot = nil
    }

    private static func hexString(from color: UIColor) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)).getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "%02X%02X%02X",
                      Int((max(0, min(1, r)) * 255).rounded()),
                      Int((max(0, min(1, g)) * 255).rounded()),
                      Int((max(0, min(1, b)) * 255).rounded()))
    }

    // MARK: - Categories List

    private func rebuildCategories() {
        for sub in categoriesStack.subviews { sub.removeFromSuperview() }
        categoryViews.removeAll()
        let editing = (mode == .edit)
        let scale = max(2.0, traitCollection.displayScale)

        for cat in CoverTemplateStore.shared.categories {
            let header = UIView()
            categoriesStack.addSubview(header)

            if editing {
                let check = UIButton(type: .system)
                check.tag = 10
                let isSel = selectedCategoryIDs.contains(cat.id)
                check.setImage(UIImage(systemName: isSel ? "checkmark.circle.fill" : "circle",
                                       withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)),
                               for: .normal)
                check.tintColor = isSel ? AppTheme.penSelection : .tertiaryLabel
                check.addAction(UIAction { [weak self] _ in
                    guard let self else { return }
                    if self.selectedCategoryIDs.contains(cat.id) {
                        self.selectedCategoryIDs.remove(cat.id)
                    } else {
                        self.selectedCategoryIDs.insert(cat.id)
                    }
                    self.updateHeaderVisibility()
                    self.rebuildCategories()
                    self.setNeedsLayout()
                }, for: .touchUpInside)
                header.addSubview(check)
            }

            let lbl = UILabel()
            lbl.tag = 11
            lbl.text = cat.title
            lbl.font = AppTheme.futuraDemi(15.5)
            lbl.textColor = AppTheme.ink
            header.addSubview(lbl)

            if editing {
                let ren = UIButton(type: .system)
                ren.tag = 12
                ren.setImage(UIImage(systemName: "pencil",
                                     withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)),
                             for: .normal)
                ren.tintColor = AppTheme.penSelection
                ren.addAction(UIAction { [weak self] _ in
                    self?.promptRenameCategory(cat)
                }, for: .touchUpInside)
                header.addSubview(ren)
            }

            let scroll = UIScrollView()
            scroll.showsHorizontalScrollIndicator = false
            scroll.alwaysBounceHorizontal = false
            categoriesStack.addSubview(scroll)

            var cards: [CoverCardControl] = []
            // V207 (#6c): „Kein Umschlag" taucht NIRGENDS mehr auf — komplett ausgefiltert.
            for item in cat.items where !item.isNoCover {
                let card = CoverCardControl(title: item.title)
                card.itemID = item.id
                let previewDesc = (item.id == selectedCover.id && !editing) ? selectedCover : item
                card.updatePreview(CoverTemplateRenderer.previewImage(
                    for: previewDesc, boundingBox: CGSize(width: 96, height: 124), scale: scale))
                if editing {
                    let itemSel = selectedItemsByCategory[cat.id]?.contains(item.id) ?? false
                    card.configureSelection(selected: itemSel, editing: !item.isNoCover)
                    card.showsRename = !item.isNoCover
                    card.onRename = { [weak self] in
                        self?.promptRenameItem(categoryID: cat.id, item: item)
                    }
                } else {
                    card.configureSelection(selected: item.id == selectedCover.id, editing: false)
                    card.showsRename = false
                }
                card.addAction(UIAction { [weak self] _ in
                    guard let self else { return }
                    if self.mode == .edit {
                        guard !item.isNoCover else { return }
                        var set = self.selectedItemsByCategory[cat.id] ?? []
                        if set.contains(item.id) { set.remove(item.id) } else { set.insert(item.id) }
                        self.selectedItemsByCategory[cat.id] = set
                        self.updateHeaderVisibility()
                        self.rebuildCategories()
                        self.setNeedsLayout()
                    } else {
                        var next = item
                        // Preserve currently chosen size & orientation across standard vector covers
                        if next.hasEditableSettings && self.selectedCover.hasEditableSettings {
                            next.paperSize = self.selectedCover.paperSize
                            next.orientation = self.selectedCover.orientation
                            let d = next.paperSize.dimensions(for: next.orientation)
                            next.widthMillimeters = d.width
                            next.heightMillimeters = d.height
                        }
                        self.selectedCover = next
                        self.colorPaletteExpandedSlot = nil
                        self.rebuildSettingsRows()
                        self.refreshPreview()
                        for entry in self.categoryViews {
                            for c in entry.cards {
                                c.configureSelection(selected: c.itemID == next.id, editing: false)
                            }
                        }
                        UISelectionFeedbackGenerator().selectionChanged()
                    }
                }, for: .touchUpInside)
                scroll.addSubview(card)
                cards.append(card)
            }

            var impCard: CoverImportTileButton?
            if editing {
                let tile = CoverImportTileButton()
                tile.addAction(UIAction { [weak self] _ in
                    self?.promptImportSource(forCategoryID: cat.id)
                }, for: .touchUpInside)
                scroll.addSubview(tile)
                impCard = tile
            }
            categoryViews.append((cat, header, scroll, cards, impCard))
        }
    }

    private func refreshPreview() {
        let img = CoverTemplateRenderer.previewImage(
            for: selectedCover,
            boundingBox: CGSize(width: 240, height: 280),
            scale: max(2.0, traitCollection.displayScale)
        )
        // V213 (#7): Hero-Vorschau weich überblenden — wie im Papierfenster (vorher
        // harter Bild-Swap = „hässliche Animationen").
        UIView.transition(with: previewImageView, duration: 0.18,
                          options: [.transitionCrossDissolve, .beginFromCurrentState,
                                    .allowUserInteraction]) {
            self.previewImageView.image = img
        }
        setNeedsLayout()
    }

    private func refreshActiveCardPreview() {
        let scale = max(2.0, traitCollection.displayScale)
        let img = CoverTemplateRenderer.previewImage(
            for: selectedCover, boundingBox: CGSize(width: 96, height: 124), scale: scale)
        for entry in categoryViews {
            for card in entry.cards where card.itemID == selectedCover.id {
                card.updatePreview(img)
            }
        }
    }

    // MARK: - Actions

    @objc private func closeTapped() {
        dismissAnimated { [weak self] in self?.onDismiss?() }
    }

    @objc private func backTapped() {
        if mode == .importPreview {
            importDraft = nil
            setMode(.edit, animated: true)
            return
        }
        CoverTemplateStore.shared.recordUsed(selectedCover)
        onEmbeddedBack?(selectedCover)
    }

    @objc private func rightTapped() {
        if isEmbeddedInModal {
            onEmbeddedClose?()
        } else {
            CoverTemplateStore.shared.recordUsed(selectedCover)
            let desc = selectedCover
            dismissAnimated { [weak self] in
                self?.onConfirm?(desc)
                self?.onDismiss?()
            }
        }
    }

    @objc private func enterEditTapped() {
        setMode(.edit, animated: true)
    }

    @objc private func exitEditTapped() {
        if closesOverlayOnExitEditMode {
            dismissAnimated { [weak self] in self?.onDismiss?() }
        } else {
            setMode(.browse, animated: true)
        }
    }

    @objc private func sizeRowTapped() {
        let options: [(String, () -> Void)] = PagePaperSize.standardPresets.map { preset in
            let mark = (preset == selectedCover.paperSize) ? "✓ " : ""
            return (mark + preset.title, { [weak self] in
                guard let self else { return }
                self.selectedCover.paperSize = preset
                let dims = preset.dimensions(for: self.selectedCover.orientation)
                self.selectedCover.widthMillimeters = dims.width
                self.selectedCover.heightMillimeters = dims.height
                self.rebuildSettingsRows()
                self.refreshPreview()
            })
        }
        presentOptionSheet(title: "Größe", options: options)
    }

    @objc private func formatRowTapped() {
        let options: [(String, () -> Void)] = PageOrientation.allCases.map { orient in
            let mark = (orient == selectedCover.orientation) ? "✓ " : ""
            return (mark + orient.title, { [weak self] in
                guard let self else { return }
                self.selectedCover.orientation = orient
                let dims = self.selectedCover.paperSize.dimensions(for: orient)
                self.selectedCover.widthMillimeters = dims.width
                self.selectedCover.heightMillimeters = dims.height
                self.rebuildSettingsRows()
                self.refreshPreview()
            })
        }
        presentOptionSheet(title: "Format", options: options)
    }

    @objc private func colorRowTapped(_ sender: UIControl) {
        // V216 (G6): „wenn man auf eine Farbe klickt muss sich ein eigenes Fenster
        // öffnen wie ALLE anderen Farbpaletten der App auch … alles springt neu und
        // rutscht auf einmal" — jetzt das Sprechblasen-Popover (Pfeil am Reiter),
        // EXAKT wie die Papierfenster-Palette; KEIN Layout-Sprung mehr.
        let slot = sender.tag - 200
        guard let host = hostViewController ?? window?.rootViewController else { return }
        let pop = UIViewController()
        pop.preferredContentSize = CGSize(width: 264, height: 168)
        let card = UIView(frame: CGRect(x: 0, y: 0, width: 264, height: 168))
        card.backgroundColor = .clear
        pop.view.addSubview(card)
        let activeHex = selectedCover.colorHex(at: slot).uppercased()
        let cols = 6
        let side: CGFloat = 32
        let gap: CGFloat = 12
        let startX: CGFloat = 14
        let startY: CGFloat = 16
        for (i, hex) in PenPalette.standard.enumerated() {
            let btn = UIControl(frame: CGRect(
                x: startX + CGFloat(i % cols) * (side + gap),
                y: startY + CGFloat(i / cols) * (side + gap),
                width: side, height: side))
            btn.layer.cornerRadius = side * 0.5
            btn.backgroundColor = PenPalette.color(hex)
            let isSel = (hex.uppercased() == activeHex)
            btn.layer.borderWidth = isSel ? 2.6 : 1.0
            btn.layer.borderColor = isSel ? AppTheme.penSelection.cgColor : UIColor.systemGray3.cgColor
            btn.addAction(UIAction { [weak self, weak pop] _ in
                guard let self else { return }
                self.selectedCover.setColorHex(hex, at: slot)
                self.rebuildSettingsRows()
                self.refreshPreview()
                self.refreshActiveCardPreview()
                UISelectionFeedbackGenerator().selectionChanged()
                pop?.dismiss(animated: true)
            }, for: .touchUpInside)
            card.addSubview(btn)
        }
        // Regenbogen-Kreis wie überall (eigene Farbe).
        let rainbow = UIControl(frame: CGRect(x: startX + CGFloat(cols) * (side + gap),
                                             y: startY, width: side, height: side))
        let iv = UIImageView(image: SharedRainbowCircleRenderer.makeImage(
            diameter: side, scale: max(2, traitCollection.displayScale)))
        iv.frame = rainbow.bounds
        iv.isUserInteractionEnabled = false
        rainbow.addSubview(iv)
        if PenPalette.standard.firstIndex(where: { $0.uppercased() == activeHex }) == nil {
            rainbow.layer.borderWidth = 2.6
            rainbow.layer.borderColor = AppTheme.penSelection.cgColor
            rainbow.layer.cornerRadius = side * 0.5
        }
        rainbow.addAction(UIAction { [weak self, weak pop] _ in
            pop?.dismiss(animated: true) {
                self?.presentSystemColorPicker(forSlot: slot)
            }
        }, for: .touchUpInside)
        card.addSubview(rainbow)

        pop.modalPresentationStyle = .popover
        if let p = pop.popoverPresentationController {
            p.sourceView = sender
            p.sourceRect = sender.bounds
            p.permittedArrowDirections = [.left, .right]
        }
        var top: UIViewController = host
        while let presented = top.presentedViewController { top = presented }
        top.present(pop, animated: true)
    }

    private func presentOptionSheet(title: String, options: [(String, () -> Void)]) {
        dismissOptionSheet()
        let bg = UIView(frame: bounds)
        bg.backgroundColor = UIColor.black.withAlphaComponent(0.26)
        let tap = UITapGestureRecognizer(target: self, action: #selector(dismissOptionSheet))
        bg.addGestureRecognizer(tap)
        addSubview(bg)
        pickerSheetBackdrop = bg

        let cardW = min(280, bounds.width - 56)
        let rowH: CGFloat = 44
        let cardH = 44 + CGFloat(options.count) * rowH + 10
        let card = UIView(frame: CGRect(
            x: round((bounds.width - cardW) * 0.5),
            y: round((bounds.height - cardH) * 0.5),
            width: cardW, height: cardH
        ))
        card.backgroundColor = AppTheme.surface
        card.layer.cornerRadius = 20
        card.layer.cornerCurve = .continuous
        card.layer.shadowColor = UIColor.black.cgColor
        card.layer.shadowOpacity = 0.22
        card.layer.shadowRadius = 18
        card.layer.shadowOffset = CGSize(width: 0, height: 8)

        let tl = UILabel(frame: CGRect(x: 16, y: 0, width: cardW - 32, height: 44))
        tl.text = title
        tl.font = AppTheme.futuraDemi(15.5)
        tl.textColor = AppTheme.ink
        tl.textAlignment = .center
        card.addSubview(tl)

        let topDiv = UIView(frame: CGRect(x: 0, y: 43.5, width: cardW, height: 0.6))
        topDiv.backgroundColor = AppTheme.border
        card.addSubview(topDiv)

        for (i, opt) in options.enumerated() {
            let btn = UIButton(type: .system)
            btn.frame = CGRect(x: 0, y: 44 + CGFloat(i) * rowH, width: cardW, height: rowH)
            btn.setTitle(opt.0, for: .normal)
            btn.titleLabel?.font = opt.0.hasPrefix("✓") ? AppTheme.futuraDemi(15) : AppTheme.futuraMedium(15)
            btn.setTitleColor(opt.0.hasPrefix("✓") ? AppTheme.penSelection : AppTheme.ink, for: .normal)
            btn.addAction(UIAction { [weak self] _ in
                self?.dismissOptionSheet()
                opt.1()
            }, for: .touchUpInside)
            card.addSubview(btn)
            if i + 1 < options.count {
                let d = UIView(frame: CGRect(x: 0, y: btn.frame.maxY - 0.5, width: cardW, height: 0.6))
                d.backgroundColor = AppTheme.border
                card.addSubview(d)
            }
        }
        addSubview(card)
        pickerSheetCard = card
        bg.alpha = 0
        card.alpha = 0
        card.transform = .identity
        // V213 (#7): einheitliche Überblendung (Fade, kein Scale/Spring).
        UIView.animate(withDuration: 0.22, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
            bg.alpha = 1
            card.alpha = 1
        }
    }

    @objc private func dismissOptionSheet() {
        pickerSheetBackdrop?.removeFromSuperview()
        pickerSheetCard?.removeFromSuperview()
        pickerSheetBackdrop = nil
        pickerSheetCard = nil
    }

    @objc private func createCategoryTapped() {
        promptTextAlert(title: "Kategorie erstellen", placeholder: "Name der Kategorie", initial: "") { [weak self] text in
            CoverTemplateStore.shared.createCategory(title: text)
            self?.rebuildCategories()
            self?.setNeedsLayout()
        }
    }

    private func promptRenameCategory(_ cat: CoverTemplateCategory) {
        promptTextAlert(title: "Kategorie umbenennen", placeholder: "Name", initial: cat.title) { [weak self] text in
            CoverTemplateStore.shared.renameCategory(id: cat.id, to: text)
            self?.rebuildCategories()
            self?.setNeedsLayout()
        }
    }

    private func promptRenameItem(categoryID: String, item: CoverTemplateDescriptor) {
        promptTextAlert(title: "Umschlag umbenennen", placeholder: "Name", initial: item.title) { [weak self] text in
            CoverTemplateStore.shared.renameItem(categoryID: categoryID, itemID: item.id, to: text)
            if self?.selectedCover.id == item.id {
                self?.selectedCover.title = text
            }
            self?.rebuildCategories()
            self?.setNeedsLayout()
        }
    }

    @objc private func deleteSelectedTapped() {
        guard totalSelectedEditCount() > 0 else { return }
        CoverTemplateStore.shared.delete(categoryIDs: selectedCategoryIDs, itemIDsByCategory: selectedItemsByCategory)
        selectedCategoryIDs.removeAll()
        selectedItemsByCategory.removeAll()
        updateHeaderVisibility()
        rebuildCategories()
        setNeedsLayout()
    }

    @objc private func resetDefaultsTapped() {
        guard let host = topPresenter() else { return }
        let alert = UIAlertController(
            title: "Umschläge zurücksetzen?",
            message: "Alle Standard-Kategorien und Umschlag-Vorlagen werden wiederhergestellt.",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Zurücksetzen", style: .destructive) { [weak self] _ in
            CoverTemplateStore.shared.resetToDefaults()
            self?.selectedCover = .defaultCover
            self?.selectedCategoryIDs.removeAll()
            self?.selectedItemsByCategory.removeAll()
            self?.updateHeaderVisibility()
            self?.rebuildCategories()
            self?.rebuildSettingsRows()
            self?.refreshPreview()
        })
        host.present(alert, animated: true)
    }

    // MARK: - Custom Cover Import (Photos / Files / PDF)

    private func promptImportSource(forCategoryID categoryID: String) {
        pendingImportCategoryID = categoryID
        presentOptionSheet(title: "Umschlag importieren", options: [
            ("Aus Fotos wählen", { [weak self] in self?.openPhotoPicker() }),
            ("Aus Dateien / PDF wählen", { [weak self] in self?.openDocumentPicker() })
        ])
    }

    private func openPhotoPicker() {
        guard let host = topPresenter() else { return }
        var cfg = PHPickerConfiguration()
        cfg.filter = .images
        cfg.selectionLimit = 1
        let picker = PHPickerViewController(configuration: cfg)
        picker.delegate = self
        host.present(picker, animated: true)
    }

    private func openDocumentPicker() {
        guard let host = topPresenter() else { return }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.image, .pdf], asCopy: true)
        picker.delegate = self
        host.present(picker, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let item = results.first?.itemProvider, item.canLoadObject(ofClass: UIImage.self) else { return }
        item.loadObject(ofClass: UIImage.self) { [weak self] obj, _ in
            guard let img = obj as? UIImage else { return }
            DispatchQueue.main.async {
                self?.beginImportDraft(image: img, suggestedTitle: "Eigener Umschlag")
            }
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        let title = url.deletingPathExtension().lastPathComponent
        if url.pathExtension.lowercased() == "pdf",
           let doc = PDFDocument(url: url),
           let page = doc.page(at: 0) {
            let bounds = page.bounds(for: .mediaBox)
            // V197 (#4): ORIGINAL quality (was a fixed 1400 px raster — visibly soft).
            let scale: CGFloat = min(12.0, 6144.0 / max(1, max(bounds.width, bounds.height)))
            let size = CGSize(width: max(60, round(bounds.width * scale)),
                              height: max(60, round(bounds.height * scale)))
            let img = UIGraphicsImageRenderer(size: size).image { r in
                UIColor.white.setFill()
                r.fill(CGRect(origin: .zero, size: size))
                let ctx = r.cgContext
                ctx.translateBy(x: 0, y: size.height)
                ctx.scaleBy(x: scale, y: -scale)
                ctx.translateBy(x: -bounds.minX, y: -bounds.minY)
                page.draw(with: .mediaBox, to: ctx)
            }
            beginImportDraft(image: img, suggestedTitle: title)
        } else if let img = UIImage(contentsOfFile: url.path) {
            beginImportDraft(image: img, suggestedTitle: title)
        }
    }

    private func beginImportDraft(image: UIImage, suggestedTitle: String) {
        let catID = pendingImportCategoryID ?? CoverTemplateStore.shared.categories.first?.id ?? "cover_cat_nature"
        let isWide = image.size.width > image.size.height * 1.05
        importDraft = ImportDraft(
            image: image,
            categoryID: catID,
            title: suggestedTitle,
            paperSize: .a5,
            orientation: isWide ? .landscape : .portrait
        )
        importImageView.image = image
        importNameField.text = suggestedTitle
        importSizeSegment.selectedSegmentIndex = 1
        importOrientSegment.selectedSegmentIndex = isWide ? 1 : 0
        setMode(.importPreview, animated: true)
    }

    @objc private func importConfigChanged() {
        guard var draft = importDraft else { return }
        let sIdx = max(0, min(importSizes.count - 1, importSizeSegment.selectedSegmentIndex))
        draft.paperSize = importSizes[sIdx]
        draft.orientation = (importOrientSegment.selectedSegmentIndex == 1) ? .landscape : .portrait
        importDraft = draft
        setNeedsLayout()
    }

    @objc private func confirmImportTapped() {
        guard let draft = importDraft else { return }
        let dims = draft.paperSize.dimensions(for: draft.orientation)
        let title = (importNameField.text ?? draft.title).trimmingCharacters(in: .whitespacesAndNewlines)
        let created = CoverTemplateStore.shared.importCustomCover(
            image: draft.image,
            title: title.isEmpty ? "Eigener Umschlag" : title,
            paperSize: draft.paperSize,
            widthMM: dims.width,
            heightMM: dims.height,
            orientation: draft.orientation,
            intoCategoryID: draft.categoryID
        )
        importDraft = nil
        selectedCover = created
        rebuildSettingsRows()
        refreshPreview()
        setMode(.edit, animated: true)
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    private func promptTextAlert(title: String, placeholder: String, initial: String,
                                 onSave: @escaping (String) -> Void) {
        guard let host = topPresenter() else { return }
        let alert = UIAlertController(title: title, message: nil, preferredStyle: .alert)
        alert.addTextField { tf in
            tf.placeholder = placeholder
            tf.text = initial
            tf.autocapitalizationType = .words
        }
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Speichern", style: .default) { _ in
            let text = alert.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !text.isEmpty { onSave(text) }
        })
        host.present(alert, animated: true)
    }

    private func topPresenter() -> UIViewController? {
        guard var top = hostViewController ?? window?.rootViewController else { return nil }
        while let presented = top.presentedViewController { top = presented }
        return top
    }

    // MARK: - Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        backdropView.frame = bounds
        let panelW = isEmbeddedInModal ? bounds.width : min(bounds.width - 36, 760)
        let panelH = isEmbeddedInModal ? bounds.height : min(bounds.height - 40, 740)
        panel.frame = isEmbeddedInModal
            ? bounds
            : CGRect(x: round((bounds.width - panelW) * 0.5),
                     y: round((bounds.height - panelH) * 0.5),
                     width: panelW, height: panelH)

        let headerH: CGFloat = 58
        headerBar.frame = CGRect(x: 0, y: 0, width: panelW, height: headerH)
        headerDivider.frame = CGRect(x: 0, y: headerH - 0.6, width: panelW, height: 0.6)
        let btnSide: CGFloat = 38
        let btnY = (headerH - btnSide) * 0.5
        leftButton.frame = CGRect(x: 14, y: btnY, width: btnSide, height: btnSide)
        backButton.frame = CGRect(x: 14, y: btnY, width: btnSide, height: btnSide)
        editDoneButton.frame = CGRect(x: 14, y: btnY, width: btnSide, height: btnSide)
        rightButton.frame = CGRect(x: panelW - 14 - btnSide, y: btnY, width: btnSide, height: btnSide)
        let delW: CGFloat = max(106, ceil(deleteButton.sizeThatFits(CGSize(width: 180, height: btnSide)).width) + 4)
        deleteButton.frame = CGRect(x: panelW - 14 - delW, y: btnY, width: delW, height: btnSide)
        importConfirmButton.frame = CGRect(x: panelW - 14 - 118, y: btnY, width: 118, height: btnSide)
        titleLabel.frame = CGRect(x: 68, y: 0, width: max(80, panelW - 136), height: headerH)

        let contentRect = CGRect(x: 0, y: headerH, width: panelW, height: max(1, panelH - headerH))
        bodyScroll.frame = contentRect
        importScroll.frame = contentRect

        if mode == .importPreview {
            layoutImportPreview(width: panelW, height: contentRect.height)
            return
        }

        let sidePad: CGFloat = 22
        // V213 (#6): Segment „Seite"/"Vorlage" wie im Papierfenster (y 14, 32 pt).
        // V219 (#9): Segment nur außerhalb des Erstellen-Flows.
        sideSegment.isHidden = isEmbeddedInModal
        var segShift: CGFloat = 0
        let segW2: CGFloat = min(300, panelW - sidePad * 2)
        sideSegment.frame = CGRect(x: round((panelW - segW2) * 0.5), y: 14,
                                   width: segW2, height: 32)
        // V215 (#7): „beim Notizbuch erstellen beim Umschlag ist nicht mehr alles auf
        // der richtigen Höhe" — im Embedded-Modus ist das Segment UNSICHTBAR, es darf
        // auch KEINEN Versatz erzeugen.
        segShift = isEmbeddedInModal ? 0 : (14 + 32 + 12)
        var cursorY: CGFloat = segShift

        if mode == .browse {
            let isCompact = panelW < 520
            // V215 (#8): Zeilenhöhe 46 wie im Papierfenster.
            let rowH: CGFloat = 46
            let rowsH = selectedCover.hasEditableSettings ? CGFloat(settingRows.count) * rowH : 0
            let aspect = selectedCover.aspectRatio

            // Tray height if a color row is expanded
            var trayH: CGFloat = 0
            let swatchSide: CGFloat = 30
            let swatchGap: CGFloat = 10
            let trayW = isCompact ? (panelW - sidePad * 2) : max(200, (panelW - sidePad * 2 - 22) * 0.56)
            if !colorPaletteTray.isHidden && !colorSwatchButtons.isEmpty {
                let cols = max(1, Int(floor((trayW - 24 + swatchGap) / (swatchSide + swatchGap))))
                let numRows = Int(ceil(Double(colorSwatchButtons.count) / Double(cols)))
                trayH = 12 * 2 + CGFloat(numRows) * swatchSide + CGFloat(max(0, numRows - 1)) * swatchGap
            }

            // V215 (#8): „Umschlag-Fenster EXAKT nach dem Papierfenster" — dasselbe
            // Skelett: graue Sektion mit FESTER Höhe (kein springendes heroH), Caption
            // „Umschlag" oben, „Umschlag Einstellungen:" über den Zeilen, Bottom-Type-
            // Label unter der Vorschau auf capY — alles futuraMedium(12.5)/muted.
            // V215 (#8): „Umschlag-Fenster EXAKT nach dem Papierfenster".
            // V220 (#11): „alle Abstände, Fenstergröße, Breite, Höhe … auf der richtigen
            // Höhe wie bei dem Papier Teil", „Text ist zu tief/unten", „Einstellungen
            // auch auf der richtigen Höhe" — graue Sektion und ALLE Blöcke rechnen
            // jetzt mit den Formeln des Papier-Fensters (MoreTemplatesOverlayView):
            //   kompakt: topCapY = 16 + segShift, zentrierter 150×162-Block, unteres
            //   Einstellungen-Band vertikal mittig, grayH = max(564, topCapY + 222 + band);
            //   breit: Zweispalter leftColW = min(244, panelW * 0.36), Vorschau 176×204,
            //   capY-Zentrierung beider Spalten, grayH = max(382, max(260, 22 + rowsTotalH) + 48).
            // Der grayY-40-Versatz (Ursache „Text ist zu tief/unten") ist weg.
            let rowsTotalH = rowsH + (trayH > 0 ? 10 + trayH : 0)

            topCaptionLabel.text = "Umschlag"
            topCaptionLabel.isHidden = false
            bottomTypeLabel.text = selectedCover.title
            bottomTypeLabel.isHidden = false
            settingsTopLabel.text = "Umschlag Einstellungen:"
            settingsTopLabel.isHidden = false

            if isCompact {
                let topCapY: CGFloat = 16 + segShift
                let settingsBlockH = selectedCover.hasEditableSettings ? (22 + rowsTotalH) : 0
                let settingsBandH = max(120, settingsBlockH + 24)
                let grayH: CGFloat = max(564, topCapY + 18 + 8 + 162 + 8 + 18 + 10 + settingsBandH)
                heroGraySection.frame = CGRect(x: 0, y: 0, width: panelW, height: grayH)
                let blockH: CGFloat = 18 + 8 + 162 + 8 + 18
                let settingsBandTop = topCapY + blockH
                    + max(0, round((grayH - topCapY - blockH - settingsBandH) * 0.5))
                let blockY = topCapY + max(0, round((settingsBandTop - 10 - topCapY - blockH) * 0.5))
                topCaptionLabel.frame = CGRect(x: sidePad, y: blockY,
                                               width: panelW - sidePad * 2, height: 18)
                let previewArea = CGRect(x: (panelW - 150) * 0.5, y: blockY + 26,
                                         width: 150, height: 162)
                fitCoverPreview(in: previewArea, aspect: aspect)
                bottomTypeLabel.frame = CGRect(x: sidePad, y: previewArea.maxY + 8,
                                               width: panelW - sidePad * 2, height: 18)
                let setY = round(settingsBandTop + (settingsBandH - settingsBlockH) * 0.5)
                if selectedCover.hasEditableSettings {
                    settingsTopLabel.frame = CGRect(x: sidePad, y: setY,
                                                    width: panelW - sidePad * 2, height: 18)
                    settingsCard.frame = CGRect(x: sidePad, y: setY + 22,
                                                width: panelW - sidePad * 2, height: rowsH)
                    layoutSettingsCardRows(rowH: rowH)
                    if trayH > 0 {
                        colorPaletteTray.frame = CGRect(x: sidePad,
                                                        y: settingsCard.frame.maxY + 10,
                                                        width: panelW - sidePad * 2, height: trayH)
                        layoutColorSwatches(in: colorPaletteTray.bounds,
                                            side: swatchSide, gap: swatchGap)
                    }
                } else {
                    settingsTopLabel.frame = CGRect(x: sidePad, y: setY,
                                                    width: panelW - sidePad * 2, height: 0)
                    lockedNoticeLabel.frame = CGRect(
                        x: sidePad, y: round(settingsBandTop + (settingsBandH - 54) * 0.5),
                        width: panelW - sidePad * 2, height: 54)
                }
            } else {
                let leftColW = min(244, round(panelW * 0.36))
                let rightX = sidePad + leftColW + 18
                let rightW = panelW - rightX - sidePad
                let grayH: CGFloat = max(382, max(260, 22 + rowsTotalH) + 48)
                heroGraySection.frame = CGRect(x: 0, y: 0, width: panelW, height: grayH)
                let previewBoxW = min(176, leftColW - 24)
                let previewBoxH: CGFloat = 204
                let leftBlockH: CGFloat = 20 + 8 + previewBoxH + 10 + 18
                let rightBlockH: CGFloat = max(28, 22 + rowsTotalH)
                let capY = segShift + round((grayH - segShift - max(leftBlockH, rightBlockH)) * 0.5)
                topCaptionLabel.frame = CGRect(x: sidePad, y: capY, width: leftColW, height: 20)
                let previewArea = CGRect(
                    x: sidePad + (leftColW - previewBoxW) * 0.5,
                    y: capY + 28,
                    width: previewBoxW, height: previewBoxH)
                fitCoverPreview(in: previewArea, aspect: aspect)
                bottomTypeLabel.frame = CGRect(
                    x: sidePad, y: previewArea.maxY + 10, width: leftColW, height: 18)
                if selectedCover.hasEditableSettings {
                    let settingsBlockH2 = 22 + rowsTotalH
                    let rightTopY2 = segShift + round((grayH - segShift - settingsBlockH2) * 0.5)
                    settingsTopLabel.frame = CGRect(x: rightX, y: rightTopY2,
                                                    width: rightW, height: 18)
                    settingsCard.frame = CGRect(x: rightX, y: rightTopY2 + 22,
                                                width: rightW, height: rowsH)
                    layoutSettingsCardRows(rowH: rowH)
                    if trayH > 0 {
                        colorPaletteTray.frame = CGRect(x: rightX,
                                                        y: settingsCard.frame.maxY + 10,
                                                        width: rightW, height: trayH)
                        layoutColorSwatches(in: colorPaletteTray.bounds,
                                            side: swatchSide, gap: swatchGap)
                    }
                } else {
                    // V219 (#9/#10): auch der Hinweis sitzt höhenmittig.
                    settingsTopLabel.frame = CGRect(x: rightX, y: 0, width: rightW, height: 0)
                    lockedNoticeLabel.frame = CGRect(x: rightX, y: round((grayH - 54) * 0.5),
                                                     width: rightW, height: 54)
                }
            }
            previewShadowWrap.layer.shadowPath = UIBezierPath(roundedRect: previewShadowWrap.bounds, cornerRadius: 10).cgPath
            cursorY = heroGraySection.frame.maxY
        }

        var ly: CGFloat = 16
        sectionHeaderLabel.frame = CGRect(x: sidePad, y: ly, width: panelW - sidePad * 2 - 110, height: 28)
        let editW = ceil(editToggleButton.sizeThatFits(CGSize(width: 140, height: 28)).width)
        editToggleButton.frame = CGRect(x: panelW - sidePad - editW, y: ly - 2, width: editW, height: 32)
        ly += 34

        let cardW: CGFloat = 104
        let cardH: CGFloat = 152
        let cardGap: CGFloat = 12
        var catY: CGFloat = 0
        for entry in categoryViews {
            let hdrH: CGFloat = 34
            entry.header.frame = CGRect(x: 0, y: catY, width: panelW, height: hdrH)
            var hx = sidePad
            if let chk = entry.header.viewWithTag(10) {
                chk.frame = CGRect(x: hx - 4, y: (hdrH - 30) * 0.5, width: 30, height: 30)
                hx += 32
            }
            if let lbl = entry.header.viewWithTag(11) as? UILabel {
                let fit = ceil(lbl.sizeThatFits(CGSize(width: panelW - hx - 60, height: hdrH)).width)
                lbl.frame = CGRect(x: hx, y: 0, width: min(panelW - hx - 54, fit + 4), height: hdrH)
                if let ren = entry.header.viewWithTag(12) {
                    ren.frame = CGRect(x: lbl.frame.maxX + 4, y: (hdrH - 28) * 0.5, width: 28, height: 28)
                }
            }
            entry.scroll.frame = CGRect(x: 0, y: catY + hdrH, width: panelW, height: cardH)
            var cx = sidePad
            for card in entry.cards {
                card.frame = CGRect(x: cx, y: 2, width: cardW, height: cardH - 4)
                cx += cardW + cardGap
            }
            if let imp = entry.importCard {
                imp.frame = CGRect(x: cx, y: 2, width: cardW, height: cardH - 4)
                cx += cardW + cardGap
            }
            let totalW = max(panelW, cx - cardGap + sidePad)
            entry.scroll.contentSize = CGSize(width: totalW, height: cardH)
            entry.scroll.isScrollEnabled = totalW > panelW + 1
            catY += hdrH + cardH + 10
        }
        categoriesStack.frame = CGRect(x: 0, y: ly, width: panelW, height: catY)
        ly += catY

        if mode == .edit {
            let fw = panelW - sidePad * 2
            editFooter.frame = CGRect(x: sidePad, y: ly + 8, width: fw, height: 96)
            addCategoryBtn.setRestingFrame(CGRect(x: 0, y: 0, width: fw, height: 48))
            footerDivider.frame = CGRect(x: 0, y: 47.6, width: fw, height: 0.7)
            resetBtn.setRestingFrame(CGRect(x: 0, y: 48, width: fw, height: 48))
            ly += 126
        } else {
            ly += 20
        }

        let listH = max(contentRect.height - cursorY, ly)
        listSection.frame = CGRect(x: 0, y: cursorY, width: panelW, height: listH)
        bodyScroll.contentSize = CGSize(width: panelW, height: cursorY + listH)
        // V213 (#6): Segment liegt über Hero UND Liste („komplett weg"-Falle).
        bodyScroll.bringSubviewToFront(sideSegment)
    }

    private func layoutSettingsCardRows(rowH: CGFloat) {
        let w = settingsCard.bounds.width
        for sub in settingsCard.subviews where sub.tag == 999 { sub.removeFromSuperview() }
        for (i, row) in settingRows.enumerated() {
            row.frame = CGRect(x: 0, y: CGFloat(i) * rowH, width: w, height: rowH)
            row.viewWithTag(1)?.frame = CGRect(x: 16, y: 0, width: w * 0.52, height: rowH)
            row.viewWithTag(3)?.frame = CGRect(x: w - 28, y: (rowH - 14) * 0.5, width: 14, height: 14)
            row.viewWithTag(2)?.frame = CGRect(x: w * 0.45, y: 0, width: w * 0.55 - 36, height: rowH)
            row.viewWithTag(4)?.frame = CGRect(x: w - 60, y: (rowH - 24) * 0.5, width: 24, height: 24)
            if i + 1 < settingRows.count {
                // V191 (#11): Edge-to-edge divider across full option row width.
                let div = UIView(frame: CGRect(x: 0, y: row.frame.maxY - 0.5, width: w, height: 0.6))
                div.tag = 999
                div.backgroundColor = AppTheme.border
                settingsCard.addSubview(div)
            }
        }
    }

    private func layoutColorSwatches(in rect: CGRect, side: CGFloat, gap: CGFloat) {
        let pad: CGFloat = 12
        let cols = max(1, Int(floor((rect.width - pad * 2 + gap) / (side + gap))))
        let rowW = CGFloat(cols) * side + CGFloat(max(0, cols - 1)) * gap
        let startX = round((rect.width - rowW) * 0.5)
        for (idx, btn) in colorSwatchButtons.enumerated() {
            let r = idx / cols
            let c = idx % cols
            btn.frame = CGRect(x: startX + CGFloat(c) * (side + gap),
                               y: pad + CGFloat(r) * (side + gap),
                               width: side, height: side)
            btn.viewWithTag(99)?.frame = btn.bounds
        }
    }

    private func layoutImportPreview(width: CGFloat, height: CGFloat) {
        let pad: CGFloat = 24
        let dims = importDraft.map { $0.paperSize.dimensions(for: $0.orientation) } ?? (148, 210)
        let aspect = max(0.35, min(2.4, CGFloat(dims.1 / max(1, dims.0))))
        let maxW = min(220, width - pad * 2)
        let maxH: CGFloat = 250
        var fw = maxW, fh = fw * aspect
        if fh > maxH { fh = maxH; fw = fh / aspect }
        importImageWrap.frame = CGRect(x: round((width - fw) * 0.5), y: 24, width: round(fw), height: round(fh))
        importImageView.frame = importImageWrap.bounds
        importImageWrap.layer.shadowPath = UIBezierPath(roundedRect: importImageWrap.bounds, cornerRadius: 10).cgPath

        let fieldW = min(420, width - pad * 2)
        let fx = round((width - fieldW) * 0.5)
        importNameField.frame = CGRect(x: fx, y: importImageWrap.frame.maxY + 24, width: fieldW, height: 44)
        importSizeSegment.frame = CGRect(x: fx, y: importNameField.frame.maxY + 14, width: fieldW, height: 36)
        importOrientSegment.frame = CGRect(x: fx, y: importSizeSegment.frame.maxY + 12, width: fieldW, height: 36)
        importHintLabel.frame = CGRect(x: fx, y: importOrientSegment.frame.maxY + 16, width: fieldW, height: 40)
        importScroll.contentSize = CGSize(width: width, height: max(height + 1, importHintLabel.frame.maxY + 28))
    }
}

private extension GlassCloseButton {
    func clearTintedGlassIfSupported() {
        applyTintedGlass(
            background: UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor.white.withAlphaComponent(0.14)
                    : UIColor.black.withAlphaComponent(0.06)
            },
            foreground: AppTheme.ink
        )
    }
}

private final class CoverCardControl: UIControl {
    var itemID: UUID = UUID()
    var onRename: (() -> Void)?
    var showsRename: Bool = false { didSet { renameBtn.isHidden = !showsRename; setNeedsLayout() } }

    private let shadowWrap = UIView()
    private let imageView = UIImageView()
    // V207 (#6b): previewDepth (Innen-Schatten-Gradient) ENTFERNEN.
    private let badgeView = UIImageView()
    private let titleLabel = UILabel()
    private let renameBtn = UIButton(type: .system)

    init(title: String) {
        super.init(frame: .zero)
        shadowWrap.isUserInteractionEnabled = false
        // V214 (#6): „es sollte exakt wie das Papierfenster sein" — die Papierfenster-
        // Karten (TemplateCardButton) sind SCHATTENLOS („Schatten NUR am Umschlag"
        // galt fürs Hero); Kacheln = klar, runde Ecken, kein Rahmen.
        shadowWrap.layer.shadowOpacity = 0
        addSubview(shadowWrap)

        imageView.contentMode = .scaleToFill
        imageView.layer.cornerRadius = 6
        imageView.layer.cornerCurve = .continuous
        imageView.clipsToBounds = true
        shadowWrap.addSubview(imageView)

        badgeView.contentMode = .scaleAspectFit
        badgeView.isUserInteractionEnabled = false
        badgeView.isHidden = true
        addSubview(badgeView)

        titleLabel.text = title
        titleLabel.font = AppTheme.futuraDemi(11.5)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.isUserInteractionEnabled = false
        addSubview(titleLabel)

        renameBtn.setImage(UIImage(systemName: "pencil",
                                   withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)),
                           for: .normal)
        renameBtn.tintColor = AppTheme.muted
        renameBtn.isHidden = true
        renameBtn.addTarget(self, action: #selector(renTapped), for: .touchUpInside)
        addSubview(renameBtn)
    }

    required init?(coder: NSCoder) { fatalError("Use init(title:)") }

    override var isHighlighted: Bool {
        didSet {
            // V214 (#6): Druck-Feedback EXAKT wie die Papierfenster-Karten
            // (AccessoryButton `animatePressScale`: Scale 0,97 + Pressed-Tönung, 0,16 s).
            UIView.animate(withDuration: 0.16, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.transform = self.isHighlighted
                    ? CGAffineTransform(scaleX: 0.97, y: 0.97) : .identity
                self.backgroundColor = self.isHighlighted
                    ? AppTheme.pressed : .clear
            }
        }
    }

    func updatePreview(_ image: UIImage) {
        imageView.image = image
        setNeedsLayout()
    }

    func configureSelection(selected: Bool, editing: Bool) {
        if editing {
            badgeView.isHidden = false
            badgeView.image = UIImage(systemName: selected ? "checkmark.circle.fill" : "circle",
                                      withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .semibold))
            badgeView.tintColor = selected ? AppTheme.penSelection : .white
            imageView.layer.borderWidth = selected ? 2.5 : 0.6
            imageView.layer.borderColor = selected ? AppTheme.penSelection.cgColor : UIColor.black.withAlphaComponent(0.12).cgColor
        } else {
            badgeView.isHidden = !selected
            badgeView.image = UIImage(systemName: "checkmark.circle.fill",
                                      withConfiguration: UIImage.SymbolConfiguration(pointSize: 24, weight: .bold))
            badgeView.tintColor = AppTheme.penSelection
            imageView.layer.borderWidth = selected ? 2.5 : 0.6
            imageView.layer.borderColor = selected ? AppTheme.penSelection.cgColor : UIColor.black.withAlphaComponent(0.12).cgColor
        }
    }

    @objc private func renTapped() { onRename?() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let previewArea = CGRect(x: 4, y: 4, width: w - 8, height: bounds.height - 30)
        if let sz = imageView.image?.size, sz.width > 0, sz.height > 0 {
            let ratio = sz.width / sz.height
            var fw = previewArea.width
            var fh = fw / ratio
            if fh > previewArea.height {
                fh = previewArea.height
                fw = fh * ratio
            }
            shadowWrap.frame = CGRect(
                x: round(previewArea.minX + (previewArea.width - fw) * 0.5),
                y: round(previewArea.minY + (previewArea.height - fh) * 0.5),
                width: round(fw), height: round(fh)
            )
        } else {
            shadowWrap.frame = previewArea
        }
        imageView.frame = shadowWrap.bounds
        shadowWrap.layer.shadowPath = UIBezierPath(
            roundedRect: shadowWrap.bounds,
            byRoundingCorners: [.topRight, .bottomRight],
            cornerRadii: CGSize(width: 8.5, height: 8.5)).cgPath
        badgeView.frame = CGRect(x: round(shadowWrap.frame.midX - 14),
                                 y: round(shadowWrap.frame.maxY - 34),
                                 width: 28, height: 28)
        let ty = previewArea.maxY + 5
        if showsRename {
            titleLabel.frame = CGRect(x: 0, y: ty, width: w - 22, height: 18)
            renameBtn.frame = CGRect(x: w - 22, y: ty - 2, width: 22, height: 22)
        } else {
            titleLabel.frame = CGRect(x: 0, y: ty, width: w, height: 18)
        }
    }
}

private final class CoverImportTileButton: UIControl {
    private let dashLayer = CAShapeLayer()
    private let plusView = UIImageView()
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        dashLayer.fillColor = AppTheme.penSelection.withAlphaComponent(0.08).cgColor
        dashLayer.strokeColor = AppTheme.penSelection.cgColor
        dashLayer.lineWidth = 1.6
        dashLayer.lineDashPattern = [5, 4]
        layer.addSublayer(dashLayer)

        plusView.image = UIImage(systemName: "plus",
                                 withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .semibold))
        plusView.tintColor = AppTheme.penSelection
        plusView.contentMode = .scaleAspectFit
        plusView.isUserInteractionEnabled = false
        addSubview(plusView)

        label.text = "Importieren"
        label.font = AppTheme.futuraDemi(11.5)
        label.textColor = AppTheme.penSelection
        label.textAlignment = .center
        label.isUserInteractionEnabled = false
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let box = CGRect(x: 10, y: 10, width: bounds.width - 20, height: bounds.height - 38)
        dashLayer.path = UIBezierPath(roundedRect: box, cornerRadius: 10).cgPath
        plusView.frame = CGRect(x: round(box.midX - 14), y: round(box.midY - 14), width: 28, height: 28)
        label.frame = CGRect(x: 0, y: box.maxY + 6, width: bounds.width, height: 18)
    }
}
