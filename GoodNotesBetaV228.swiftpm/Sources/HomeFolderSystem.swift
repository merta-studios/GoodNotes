import UIKit

// MARK: - V188–V189 (#10, #16, #17, #18, #22): Home Folder Model, Persistence, Graphic, Modal, Cell & Action Menu

// MARK: - V189 (#10): Centralized Apple Pencil Pro Haptics Helper for Home Screen

@MainActor
enum HomePencilHaptics {
    private static var lastHoverTime: CFTimeInterval = 0

    static func tap(in view: UIView, at point: CGPoint? = nil, strong: Bool = false) {
        let loc = point ?? CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        if #available(iOS 17.5, *), AppSettingsStore.shared.pencilProHapticsEnabled {
            let gen = UICanvasFeedbackGenerator(view: view)
            if strong {
                gen.pathCompleted(at: loc)
            } else {
                gen.alignmentOccurred(at: loc)
            }
        }
        let sel = UISelectionFeedbackGenerator()
        sel.selectionChanged()
    }

    static func hoverEntered(in view: UIView, at point: CGPoint? = nil) {
        guard AppSettingsStore.shared.pencilProHapticsEnabled else { return }
        let now = CACurrentMediaTime()
        guard now - lastHoverTime >= 0.055 else { return }
        lastHoverTime = now
        if #available(iOS 17.5, *) {
            let loc = point ?? CGPoint(x: view.bounds.midX, y: view.bounds.midY)
            UICanvasFeedbackGenerator(view: view).alignmentOccurred(at: loc)
        }
    }

    static func confirmImpact(in view: UIView, at point: CGPoint? = nil) {
        let loc = point ?? CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        if #available(iOS 17.5, *), AppSettingsStore.shared.pencilProHapticsEnabled {
            UICanvasFeedbackGenerator(view: view).pathCompleted(at: loc)
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }
}

/// Sort order inside the Home Screen Filter menu. Persisted across launches & returns to Home.
/// V189 (#22): Applied ONLY when opening the Home Screen — never re-sorts live while editing.
enum HomeDocumentSort: String, CaseIterable {
    case lastModified = "Letzte Änderung"
    case oldest = "Älteste"
    case alphabet = "Alphabet"
    case kind = "Art"

    private static let defaultsKey = "goodnotes.home.sortOrder"

    static var persisted: HomeDocumentSort {
        get {
            guard let raw = UserDefaults.standard.string(forKey: defaultsKey),
                  let val = HomeDocumentSort(rawValue: raw) else {
                return .lastModified
            }
            return val
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey)
        }
    }
}

/// Persisted folder metadata (V188–V189: folders + favorite state only; no notebooks persisted yet).
struct HomeFolderItem: Codable, Equatable, Identifiable {
    let id: UUID
    var name: String
    var colorHex: String
    var iconName: String?
    var parentID: UUID?
    var isFavorite: Bool
    let createdAt: Date
    var updatedAt: Date

    static let defaultColorHex = "6EC35E" // Built-in standard palette green
    static let maxNameLength = 50

    init(id: UUID,
         name: String,
         colorHex: String,
         iconName: String?,
         parentID: UUID?,
         isFavorite: Bool = false,
         createdAt: Date,
         updatedAt: Date) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
        self.iconName = iconName
        self.parentID = parentID
        self.isFavorite = isFavorite
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, colorHex, iconName, parentID, isFavorite, createdAt, updatedAt
    }

    /// Backwards-compatible decoding so V188 `home_folders_v1.json` files without `isFavorite` load cleanly.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        colorHex = try c.decode(String.self, forKey: .colorHex)
        iconName = try c.decodeIfPresent(String.self, forKey: .iconName)
        parentID = try c.decodeIfPresent(UUID.self, forKey: .parentID)
        isFavorite = try c.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
    }
}

/// V191 (#20): Built-in 21-item folder icon catalogue (`7 columns × 3 rows`):
/// slot 0 = no icon + all 20 Blattwerk `B05*` template icons (with SF Symbol fallback for legacy folders).
enum HomeFolderIconCatalog {
    static let items: [String?] = [
        nil,
        "B05BuchOffen",
        "B05Doktorhut",
        "B05Aktentasche",
        "B05Dokument",
        "B05Code",
        "B05Atom",
        "B05Reagenzglas",
        "B05Taschenrechner",
        "B05Balkendiagramm",
        "B05Zirkel",
        "B05Globus",
        "B05Noten",
        "B05Palette",
        "B05Apfel",
        "B05Mond",
        "B05Smiley",
        "B05Gebaeude",
        "B05Banknote",
        "B05Waage",
        "B05Zahnrad",
    ]

    static func image(for name: String, traits: UITraitCollection, fallbackPointSize: CGFloat) -> UIImage? {
        if let asset = UIImage(named: name, in: .module, compatibleWith: traits) {
            return asset.withRenderingMode(.alwaysTemplate)
        }
        let cfg = UIImage.SymbolConfiguration(pointSize: fallbackPointSize, weight: .semibold)
        return UIImage(systemName: name, withConfiguration: cfg)?.withRenderingMode(.alwaysTemplate)
    }
}

/// V191 (#12): Drag payload when dragging multiple selected folders/documents together in `Auswählen` mode.
final class HomeDraggedBatch {
    let folderIDs: Set<UUID>
    let documentIDs: Set<UUID>
    init(folderIDs: Set<UUID>, documentIDs: Set<UUID>) {
        self.folderIDs = folderIDs
        self.documentIDs = documentIDs
    }
}

// MARK: - Persistent JSON Folder Store (Application Support) + Deep Copy/Paste Clipboard

@MainActor
final class HomeFolderStore {
    static let shared = HomeFolderStore()

    private struct CopiedFolderNode {
        let name: String
        let colorHex: String
        let iconName: String?
        let isFavorite: Bool
        let children: [CopiedFolderNode]
    }

    private(set) var allFolders: [HomeFolderItem] = []
    private var copiedSubtree: CopiedFolderNode?
    private let fileURL: URL

    var hasCopiedFolder: Bool { copiedSubtree != nil }
    var copiedFolderName: String? { copiedSubtree?.name }

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let dir = base.appendingPathComponent("GoodNotesAdvanced", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("home_folders_v1.json")
        load()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else {
            allFolders = []
            return
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([HomeFolderItem].self, from: data) {
            allFolders = decoded
        } else {
            allFolders = []
        }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(allFolders) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    static func sanitizedName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count <= HomeFolderItem.maxNameLength { return trimmed }
        return String(trimmed.prefix(HomeFolderItem.maxNameLength))
    }

    func folder(withID id: UUID) -> HomeFolderItem? {
        allFolders.first(where: { $0.id == id })
    }

    func childCount(of id: UUID) -> Int {
        allFolders.filter { $0.parentID == id }.count
    }

    /// V189 (#18): Returns the ancestor chain from root-level folder down to `folderID` (e.g. `[Physik, Theorie]`).
    func breadcrumbPath(for folderID: UUID?) -> [HomeFolderItem] {
        var chain: [HomeFolderItem] = []
        var visited: Set<UUID> = []
        var cursor = folderID
        while let cid = cursor, !visited.contains(cid), let item = folder(withID: cid) {
            visited.insert(cid)
            chain.append(item)
            cursor = item.parentID
        }
        return chain.reversed()
    }

    func folders(in parentID: UUID?, sortedBy sort: HomeDocumentSort) -> [HomeFolderItem] {
        let subset = allFolders.filter { $0.parentID == parentID }
        return Self.sortItems(subset, by: sort)
    }

    static func sortItems(_ subset: [HomeFolderItem], by sort: HomeDocumentSort) -> [HomeFolderItem] {
        switch sort {
        case .lastModified:
            return subset.sorted {
                if $0.updatedAt != $1.updatedAt { return $0.updatedAt > $1.updatedAt }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        case .oldest:
            return subset.sorted {
                if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        case .alphabet:
            return subset.sorted {
                let cmp = $0.name.localizedCaseInsensitiveCompare($1.name)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return $0.createdAt < $1.createdAt
            }
        case .kind:
            return subset.sorted {
                let cmp = $0.name.localizedCaseInsensitiveCompare($1.name)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return $0.updatedAt > $1.updatedAt
            }
        }
    }

    @discardableResult
    func createFolder(name: String,
                      colorHex: String,
                      iconName: String?,
                      parentID: UUID?) -> HomeFolderItem {
        let now = Date()
        let clean = Self.sanitizedName(name)
        let item = HomeFolderItem(
            id: UUID(),
            name: clean.isEmpty ? "Ordner" : clean,
            colorHex: colorHex.uppercased().replacingOccurrences(of: "#", with: ""),
            iconName: iconName,
            parentID: parentID,
            isFavorite: false,
            createdAt: now,
            updatedAt: now
        )
        allFolders.append(item)
        touchParent(parentID, at: now)
        save()
        return item
    }

    func updateFolder(id: UUID, name: String, colorHex: String, iconName: String?) {
        guard let idx = allFolders.firstIndex(where: { $0.id == id }) else { return }
        let clean = Self.sanitizedName(name)
        guard !clean.isEmpty else { return }
        let now = Date()
        allFolders[idx].name = clean
        allFolders[idx].colorHex = colorHex.uppercased().replacingOccurrences(of: "#", with: "")
        allFolders[idx].iconName = iconName
        allFolders[idx].updatedAt = now
        save()
    }

    func renameFolder(id: UUID, to rawName: String) {
        guard let idx = allFolders.firstIndex(where: { $0.id == id }) else { return }
        let clean = Self.sanitizedName(rawName)
        guard !clean.isEmpty, clean != allFolders[idx].name else { return }
        allFolders[idx].name = clean
        allFolders[idx].updatedAt = Date()
        save()
    }

    /// V189 (#22): Persistently toggles favorite status without changing display order live.
    @discardableResult
    func toggleFavorite(id: UUID) -> Bool? {
        guard let idx = allFolders.firstIndex(where: { $0.id == id }) else { return nil }
        let next = !allFolders[idx].isFavorite
        allFolders[idx].isFavorite = next
        save()
        return next
    }

    /// V189 (#18): Snapshots a folder and its full nested subtree into the in-memory clipboard.
    func copyFolder(id: UUID) {
        var visited: Set<UUID> = []
        copiedSubtree = buildSnapshot(for: id, visited: &visited)
    }

    private func buildSnapshot(for id: UUID, visited: inout Set<UUID>) -> CopiedFolderNode? {
        guard !visited.contains(id), let item = folder(withID: id) else { return nil }
        visited.insert(id)
        let kids = allFolders.filter { $0.parentID == id }
        let childNodes = kids.compactMap { buildSnapshot(for: $0.id, visited: &visited) }
        return CopiedFolderNode(
            name: item.name,
            colorHex: item.colorHex,
            iconName: item.iconName,
            isFavorite: item.isFavorite,
            children: childNodes
        )
    }

    /// V189 (#18): Deep-pastes the copied folder (including all nested subfolders) inside `targetParentID`.
    /// Because a snapshot was captured at copy time, pasting a folder into itself or a descendant is safe.
    @discardableResult
    func pasteCopiedFolder(into targetParentID: UUID?) -> HomeFolderItem? {
        guard let rootNode = copiedSubtree else { return nil }
        if let target = targetParentID, folder(withID: target) == nil { return nil }
        let now = Date()
        let existingNames = Set(allFolders.filter { $0.parentID == targetParentID }.map { $0.name.lowercased() })
        let uniqueName = makeUniquePasteName(base: rootNode.name, existingLowercased: existingNames)
        let pastedRoot = materialize(node: rootNode, overrideName: uniqueName, parentID: targetParentID, timestamp: now)
        touchParent(targetParentID, at: now)
        save()
        return pastedRoot
    }

    private func makeUniquePasteName(base: String, existingLowercased: Set<String>) -> String {
        if !existingLowercased.contains(base.lowercased()) {
            return Self.sanitizedName(base)
        }
        let copy1 = Self.sanitizedName("\(base) Kopie")
        if !existingLowercased.contains(copy1.lowercased()) { return copy1 }
        var n = 2
        while n < 1000 {
            let candidate = Self.sanitizedName("\(base) Kopie \(n)")
            if !existingLowercased.contains(candidate.lowercased()) { return candidate }
            n += 1
        }
        return copy1
    }

    @discardableResult
    private func materialize(node: CopiedFolderNode,
                             overrideName: String?,
                             parentID: UUID?,
                             timestamp: Date) -> HomeFolderItem {
        let item = HomeFolderItem(
            id: UUID(),
            name: Self.sanitizedName(overrideName ?? node.name),
            colorHex: node.colorHex,
            iconName: node.iconName,
            parentID: parentID,
            isFavorite: node.isFavorite,
            createdAt: timestamp,
            updatedAt: timestamp
        )
        allFolders.append(item)
        for child in node.children {
            materialize(node: child, overrideName: nil, parentID: item.id, timestamp: timestamp)
        }
        return item
    }

    /// Moves all direct child folders of `id` up into `folder.parentID` ("Inhalte raus").
    @discardableResult
    func unpackFolderContents(id: UUID) -> [UUID] {
        guard let folder = folder(withID: id) else { return [] }
        let destinationParent = folder.parentID
        let now = Date()
        var movedIDs: [UUID] = []
        for i in allFolders.indices where allFolders[i].parentID == id {
            allFolders[i].parentID = destinationParent
            allFolders[i].updatedAt = now
            movedIDs.append(allFolders[i].id)
        }
        // V190 (#13): Also move any notebooks inside this folder up to `destinationParent`!
        let docsInFolder = DocumentLibraryStore.shared.activeDocuments(in: id)
        for doc in docsInFolder {
            DocumentLibraryStore.shared.moveDocument(id: doc.id, toParent: destinationParent)
        }
        if !movedIDs.isEmpty || !docsInFolder.isEmpty {
            if let selfIdx = allFolders.firstIndex(where: { $0.id == id }) {
                allFolders[selfIdx].updatedAt = now
            }
            touchParent(destinationParent, at: now)
            save()
        }
        return movedIDs
    }

    /// Deletes a folder and all nested descendant folders, moving contained notebooks to Trash.
    func deleteFolderRecursively(id: UUID) {
        let parentOfDeleted = folder(withID: id)?.parentID
        var toRemove: Set<UUID> = [id]
        var added = true
        while added {
            added = false
            for f in allFolders {
                if let p = f.parentID, toRemove.contains(p), !toRemove.contains(f.id) {
                    toRemove.insert(f.id)
                    added = true
                }
            }
        }
        allFolders.removeAll { toRemove.contains($0.id) }
        DocumentLibraryStore.shared.moveDocumentsToTrash(inFolderIDs: toRemove)
        touchParent(parentOfDeleted, at: Date())
        save()
    }

    func canMoveFolder(id: UUID, into targetParentID: UUID?) -> Bool {
        guard let moving = folder(withID: id) else { return false }
        if moving.parentID == targetParentID { return false }
        if targetParentID == id { return false }
        var cursor = targetParentID
        var guardSteps = allFolders.count + 2
        while let cid = cursor, guardSteps > 0 {
            guardSteps -= 1
            if cid == id { return false }
            cursor = folder(withID: cid)?.parentID
        }
        return true
    }

    @discardableResult
    func moveFolder(id: UUID, into targetParentID: UUID?) -> Bool {
        guard canMoveFolder(id: id, into: targetParentID),
              let idx = allFolders.firstIndex(where: { $0.id == id }) else { return false }
        let now = Date()
        let oldParent = allFolders[idx].parentID
        allFolders[idx].parentID = targetParentID
        allFolders[idx].updatedAt = now
        touchParent(oldParent, at: now)
        touchParent(targetParentID, at: now)
        save()
        return true
    }

    func totalDescendantCount(of id: UUID) -> Int {
        var visited: Set<UUID> = [id]
        var added = true
        while added {
            added = false
            for f in allFolders {
                if let p = f.parentID, visited.contains(p), !visited.contains(f.id) {
                    visited.insert(f.id)
                    added = true
                }
            }
        }
        return max(0, visited.count - 1)
    }

    private func touchParent(_ parentID: UUID?, at date: Date) {
        guard let parentID, let idx = allFolders.firstIndex(where: { $0.id == parentID }) else { return }
        allFolders[idx].updatedAt = date
    }
}

// MARK: - V189 (#17): Clean 3D Gradient Folder Graphic View
// • White sheet-lip line & top white gloss line removed above the front rectangle.
// • Front rectangle bottom-left & bottom-right corners use the EXACT same corner curve
//   as the back shape so bottom corners align 100% seamlessly with zero mismatch.
// • Centered folder icon is black at 25% opacity (`UIColor.black.withAlphaComponent(0.25)`).

final class HomeFolderGraphicView: UIView {
    /// V228 (#8b): Direkte Touch-Rückmeldung an die Zelle — der Press-Zustand
    /// (grauer Hintergrund) darf nicht von Gesture-Recognizer-/Control-
    /// Besonderheiten abhängen (Icon steckt in einer UIControl mit
    /// Drag-Interaktion; gerade mit Apple Pencil blieb das Grau aus).
    var onTouchBegan: (() -> Void)?
    var onTouchEnded: (() -> Void)?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        onTouchBegan?()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        onTouchEnded?()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        onTouchEnded?()
    }

    var colorHex: String = HomeFolderItem.defaultColorHex {
        didSet { updateColors() }
    }
    var iconName: String? {
        didSet { updateIcon() }
    }

    private let shadowLayer = CALayer()
    private let backGradient = CAGradientLayer()
    private let backMask = CAShapeLayer()
    private let backBorderLayer = CAShapeLayer()
    private let frontGradient = CAGradientLayer()
    private let frontMask = CAShapeLayer()
    private let frontBorderLayer = CAShapeLayer()
    private let iconView = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false

        shadowLayer.shadowColor = UIColor.black.cgColor
        shadowLayer.shadowOpacity = 0.16
        shadowLayer.shadowRadius = 7
        shadowLayer.shadowOffset = CGSize(width: 0, height: 4)
        layer.addSublayer(shadowLayer)

        backGradient.startPoint = CGPoint(x: 0.5, y: 0.0)
        backGradient.endPoint = CGPoint(x: 0.5, y: 1.0)
        backGradient.mask = backMask
        layer.addSublayer(backGradient)

        backBorderLayer.fillColor = UIColor.clear.cgColor
        backBorderLayer.lineWidth = 0.75
        layer.addSublayer(backBorderLayer)

        frontGradient.startPoint = CGPoint(x: 0.45, y: 0.0)
        frontGradient.endPoint = CGPoint(x: 0.55, y: 1.0)
        frontGradient.mask = frontMask
        layer.addSublayer(frontGradient)

        frontBorderLayer.fillColor = UIColor.clear.cgColor
        frontBorderLayer.lineWidth = 0.75
        layer.addSublayer(frontBorderLayer)

        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        iconView.tintColor = UIColor.black.withAlphaComponent(0.25)
        addSubview(iconView)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateColors()
        }
        updateColors()
        updateIcon()
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    private static func relativeLuminance(_ color: UIColor) -> CGFloat {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.299 * r + 0.587 * g + 0.114 * b
    }

    private static func shiftedColor(_ color: UIColor, brightnessDelta: CGFloat, saturationDelta: CGFloat = 0) -> UIColor {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        if color.getHue(&h, saturation: &s, brightness: &b, alpha: &a) {
            let newS = s < 0.02 ? s : max(0, min(1, s + saturationDelta))
            let newB = max(0, min(1, b + brightnessDelta))
            return UIColor(hue: h, saturation: newS, brightness: newB, alpha: a)
        }
        var r: CGFloat = 0, g: CGFloat = 0, bl: CGFloat = 0
        color.getRed(&r, green: &g, blue: &bl, alpha: &a)
        return UIColor(
            red: max(0, min(1, r + brightnessDelta)),
            green: max(0, min(1, g + brightnessDelta)),
            blue: max(0, min(1, bl + brightnessDelta)),
            alpha: a
        )
    }

    private func updateColors() {
        let base = PenPalette.color(colorHex)
        let lum = Self.relativeLuminance(base)
        let dark = traitCollection.userInterfaceStyle == .dark

        let backTop: UIColor
        let backBot: UIColor
        let frontTop: UIColor
        let frontMid: UIColor
        let frontBot: UIColor

        if lum > 0.88 {
            backTop = Self.shiftedColor(base, brightnessDelta: -0.14)
            backBot = Self.shiftedColor(base, brightnessDelta: -0.22)
            frontTop = base
            frontMid = Self.shiftedColor(base, brightnessDelta: -0.025)
            frontBot = Self.shiftedColor(base, brightnessDelta: -0.085)
        } else if lum < 0.18 {
            backTop = Self.shiftedColor(base, brightnessDelta: -0.05)
            backBot = Self.shiftedColor(base, brightnessDelta: -0.10)
            frontTop = Self.shiftedColor(base, brightnessDelta: 0.16)
            frontMid = Self.shiftedColor(base, brightnessDelta: 0.06)
            frontBot = Self.shiftedColor(base, brightnessDelta: -0.04)
        } else {
            backTop = Self.shiftedColor(base, brightnessDelta: -0.14, saturationDelta: 0.08)
            backBot = Self.shiftedColor(base, brightnessDelta: -0.25, saturationDelta: 0.12)
            frontTop = Self.shiftedColor(base, brightnessDelta: 0.13, saturationDelta: -0.06)
            frontMid = base
            frontBot = Self.shiftedColor(base, brightnessDelta: -0.13, saturationDelta: 0.10)
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backGradient.colors = [backTop.cgColor, backBot.cgColor]
        frontGradient.colors = [frontTop.cgColor, frontMid.cgColor, frontBot.cgColor]
        frontGradient.locations = [0.0, 0.48, 1.0]

        let rimStroke: UIColor
        if lum > 0.85 {
            rimStroke = dark ? UIColor.white.withAlphaComponent(0.24) : UIColor.black.withAlphaComponent(0.14)
        } else if lum < 0.20 {
            rimStroke = UIColor.white.withAlphaComponent(dark ? 0.22 : 0.14)
        } else {
            rimStroke = UIColor.black.withAlphaComponent(dark ? 0.20 : 0.08)
        }
        backBorderLayer.strokeColor = rimStroke.cgColor
        frontBorderLayer.strokeColor = rimStroke.cgColor
        shadowLayer.shadowOpacity = dark ? 0.36 : (lum > 0.88 ? 0.12 : 0.17)
        CATransaction.commit()

        // V190 (#9): Light folder -> translucent black icon; dark folder -> translucent white icon!
        iconView.tintColor = resolvedIconTintColor(forLuminance: lum)
    }

    private func resolvedIconTintColor(forLuminance lum: CGFloat? = nil) -> UIColor {
        let luminance: CGFloat
        if let lum {
            luminance = lum
        } else {
            let base = PenPalette.color(colorHex)
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
            base.getRed(&r, green: &g, blue: &b, alpha: &a)
            luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
        }
        return luminance < 0.36
            ? UIColor.white.withAlphaComponent(0.32)
            : UIColor.black.withAlphaComponent(0.25)
    }

    private func updateIcon() {
        guard let name = iconName, !name.isEmpty else {
            iconView.image = nil
            iconView.isHidden = true
            return
        }
        iconView.image = HomeFolderIconCatalog.image(for: name, traits: traitCollection, fallbackPointSize: 32)
        iconView.isHidden = false
        iconView.tintColor = resolvedIconTintColor()
        setNeedsLayout()
    }

    /// Helper building a rectangle whose top corners use `topR` and bottom corners use `botR`
    /// with the EXACT same quadratic Bézier arc math as `backPath`, so the front & back bottom
    /// corners overlap identically with zero corner mismatch.
    private static func quadRoundedRect(_ rect: CGRect, topR: CGFloat, botR: CGFloat) -> UIBezierPath {
        let p = UIBezierPath()
        let x0 = rect.minX, x1 = rect.maxX, y0 = rect.minY, y1 = rect.maxY
        p.move(to: CGPoint(x: x0, y: y0 + topR))
        p.addQuadCurve(to: CGPoint(x: x0 + topR, y: y0), controlPoint: CGPoint(x: x0, y: y0))
        p.addLine(to: CGPoint(x: x1 - topR, y: y0))
        p.addQuadCurve(to: CGPoint(x: x1, y: y0 + topR), controlPoint: CGPoint(x: x1, y: y0))
        p.addLine(to: CGPoint(x: x1, y: y1 - botR))
        p.addQuadCurve(to: CGPoint(x: x1 - botR, y: y1), controlPoint: CGPoint(x: x1, y: y1))
        p.addLine(to: CGPoint(x: x0 + botR, y: y1))
        p.addQuadCurve(to: CGPoint(x: x0, y: y1 - botR), controlPoint: CGPoint(x: x0, y: y1))
        p.close()
        return p
    }

    /// Returns the exact inner folder artwork frame within `bounds` (used for star badge alignment).
    func artworkFrame(forBounds b: CGRect) -> CGRect {
        let targetAspect: CGFloat = 1.24
        let fw: CGFloat
        let fh: CGFloat
        if b.width / max(1, b.height) > targetAspect {
            fh = b.height
            fw = fh * targetAspect
        } else {
            fw = b.width
            fh = fw / targetAspect
        }
        return CGRect(x: (b.width - fw) * 0.5, y: (b.height - fh) * 0.5, width: fw, height: fh)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let h = bounds.height
        guard w > 8, h > 8 else { return }

        let rect = artworkFrame(forBounds: bounds)
        let ox = rect.minX, oy = rect.minY, fw = rect.width, fh = rect.height
        let r = min(fw, fh) * 0.145
        let tabR = r * 0.80
        let tabW = fw * 0.415
        let shoulderW = fw * 0.095
        let tabDrop = fh * 0.145
        let frontTopY = oy + fh * 0.215
        let botY = rect.maxY

        // 1. Back panel + raised left rounded tab with smooth S-curve shoulder.
        let backPath = UIBezierPath()
        backPath.move(to: CGPoint(x: ox, y: oy + tabR))
        backPath.addQuadCurve(to: CGPoint(x: ox + tabR, y: oy),
                              controlPoint: CGPoint(x: ox, y: oy))
        backPath.addLine(to: CGPoint(x: ox + tabW - tabR * 0.7, y: oy))
        backPath.addCurve(
            to: CGPoint(x: ox + tabW + shoulderW, y: oy + tabDrop),
            controlPoint1: CGPoint(x: ox + tabW + shoulderW * 0.22, y: oy),
            controlPoint2: CGPoint(x: ox + tabW + shoulderW * 0.34, y: oy + tabDrop)
        )
        backPath.addLine(to: CGPoint(x: rect.maxX - r, y: oy + tabDrop))
        backPath.addQuadCurve(to: CGPoint(x: rect.maxX, y: oy + tabDrop + r),
                              controlPoint: CGPoint(x: rect.maxX, y: oy + tabDrop))
        backPath.addLine(to: CGPoint(x: rect.maxX, y: botY - r))
        backPath.addQuadCurve(to: CGPoint(x: rect.maxX - r, y: botY),
                              controlPoint: CGPoint(x: rect.maxX, y: botY))
        backPath.addLine(to: CGPoint(x: ox + r, y: botY))
        backPath.addQuadCurve(to: CGPoint(x: ox, y: botY - r),
                              controlPoint: CGPoint(x: ox, y: botY))
        backPath.close()

        // 2. V189 (#17): Front flap body sharing the EXACT same bottom corner curves (`botR = r`)
        //    and ZERO white sheet-lip line or specular top bar above it.
        let frontRect = CGRect(x: ox, y: frontTopY, width: fw, height: botY - frontTopY)
        let topCornerR = r * 0.78
        let frontPath = Self.quadRoundedRect(frontRect, topR: topCornerR, botR: r)
        let localFrontPath = Self.quadRoundedRect(
            CGRect(origin: .zero, size: frontRect.size),
            topR: topCornerR,
            botR: r
        )

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shadowLayer.frame = bounds
        shadowLayer.shadowPath = backPath.cgPath
        shadowLayer.shadowRadius = max(5, fh * 0.11)
        shadowLayer.shadowOffset = CGSize(width: 0, height: max(2.5, fh * 0.055))

        backGradient.frame = bounds
        backMask.frame = bounds
        backMask.path = backPath.cgPath
        backBorderLayer.frame = bounds
        backBorderLayer.path = backPath.cgPath

        frontGradient.frame = frontRect
        frontMask.frame = frontGradient.bounds
        frontMask.path = localFrontPath.cgPath

        frontBorderLayer.frame = bounds
        frontBorderLayer.path = frontPath.cgPath
        CATransaction.commit()

        if !iconView.isHidden {
            let iconSide = round(frontRect.height * 0.36)
            iconView.frame = CGRect(
                x: round(frontRect.midX - iconSide * 0.5),
                y: round(frontRect.midY - iconSide * 0.5 + 1),
                width: iconSide,
                height: iconSide
            )
        }
    }
}

// MARK: - V189 (#16): Standard App Modal for Creating / Editing a Folder
// • Sized like standard app modals (`ExportPagesModalOverlayView`: up to 620×620).
// • Standard app modal fade animation (0.22s easeOut / 0.16s easeIn, zero scale jump).
// • Does NOT dismiss when tapping the outer backdrop (closable only via ✕ or ✓).
// • Native `UISegmentedControl` with horizontal slide between "Farbe" and "Icon".
// • Exact non-editable `PenPaletteViewController` color swatches (`PenPalette.standard`).
// • Square icon choice buttons (7 columns × 3 rows).

final class HomeFolderEditorModalOverlay: UIView, UITextFieldDelegate, UIColorPickerViewControllerDelegate {
    enum Mode {
        case create
        case edit(HomeFolderItem)
    }

    var onSave: ((String, String, String?) -> Void)?
    var onCancel: (() -> Void)?
    weak var presenterViewController: UIViewController?

    private let mode: Mode
    private var selectedColorHex: String
    private var selectedIconName: String?

    private let backdropView = UIView()
    private let panel = UIView()
    private let panelClip = UIView()
    private let headerBar = UIView()
    private let headerDivider = UIView()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let titleLabel = UILabel()
    private let confirmButton = GlassCloseButton(frame: .zero)

    private let previewFolder = HomeFolderGraphicView()
    private let nameField = UITextField()
    private let segmentControl = UISegmentedControl(items: ["Farbe", "Icon"])

    private let pageWindow = UIView()
    private let contentHolder = UIView()
    private let colorPage = UIView()
    private let iconPage = UIView()

    private var colorSwatches: [(hex: String, button: PenSwatchButton)] = []
    private let customColorButton = HomeMiniRainbowSwatchButton()
    private var iconButtons: [(icon: String?, button: HomeSquareIconChoiceButton)] = []

    private var keyboardInset: CGFloat = 0

    init(frame: CGRect, mode: Mode) {
        self.mode = mode
        switch mode {
        case .create:
            self.selectedColorHex = HomeFolderItem.defaultColorHex
            self.selectedIconName = nil
        case .edit(let item):
            self.selectedColorHex = item.colorHex.uppercased()
            self.selectedIconName = item.iconName
        }
        super.init(frame: frame)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        backgroundColor = .clear

        // V189 (#16): Backdrop intentionally has NO tap-to-dismiss gesture (matching all app modals).
        backdropView.backgroundColor = UIColor.black.withAlphaComponent(0.32)
        addSubview(backdropView)

        panel.layer.cornerRadius = 26
        panel.layer.cornerCurve = .continuous
        panel.layer.shadowColor = UIColor.black.cgColor
        panel.layer.shadowOpacity = 0.24
        panel.layer.shadowRadius = 28
        panel.layer.shadowOffset = CGSize(width: 0, height: 12)
        addSubview(panel)

        panelClip.layer.cornerRadius = 26
        panelClip.layer.cornerCurve = .continuous
        panelClip.clipsToBounds = true
        panel.addSubview(panelClip)

        panelClip.addSubview(headerBar)
        headerDivider.isUserInteractionEnabled = false
        headerBar.addSubview(headerDivider)

        closeButton.setSymbol(name: "xmark", pointSize: 13.5, weight: .semibold)
        closeButton.accessibilityLabel = "Abbrechen"
        closeButton.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
        headerBar.addSubview(closeButton)

        titleLabel.font = AppTheme.futuraDemi(18)
        titleLabel.textAlignment = .center
        switch mode {
        case .create: titleLabel.text = "Ordner erstellen"
        case .edit:   titleLabel.text = "Ordner anpassen"
        }
        headerBar.addSubview(titleLabel)

        confirmButton.setSymbol(name: "checkmark", pointSize: 13.5, weight: .bold)
        confirmButton.applyTintedGlass(background: AppTheme.penSelection, foreground: .white)
        confirmButton.accessibilityLabel = "Fertig"
        confirmButton.addTarget(self, action: #selector(confirmTapped), for: .touchUpInside)
        headerBar.addSubview(confirmButton)

        previewFolder.colorHex = selectedColorHex
        previewFolder.iconName = selectedIconName
        panelClip.addSubview(previewFolder)

        nameField.font = AppTheme.futuraDemi(16)
        nameField.placeholder = "Ordnername"
        nameField.textAlignment = .center
        nameField.returnKeyType = .done
        nameField.clearButtonMode = .whileEditing
        nameField.autocapitalizationType = .sentences
        nameField.layer.cornerRadius = 13
        nameField.layer.cornerCurve = .continuous
        nameField.layer.borderWidth = 1.0
        nameField.delegate = self
        nameField.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 1))
        nameField.leftViewMode = .always
        nameField.addTarget(self, action: #selector(nameChanged), for: .editingChanged)
        if case .edit(let item) = mode {
            nameField.text = item.name
        }
        panelClip.addSubview(nameField)

        segmentControl.selectedSegmentIndex = 0
        segmentControl.addTarget(self, action: #selector(segmentChanged), for: .valueChanged)
        panelClip.addSubview(segmentControl)

        pageWindow.clipsToBounds = true
        panelClip.addSubview(pageWindow)
        pageWindow.addSubview(contentHolder)
        contentHolder.addSubview(colorPage)
        contentHolder.addSubview(iconPage)

        buildColorSwatches()
        buildIconGrid()

        // Tap inside non-interactive panel area dismisses keyboard only (never closes modal!).
        let kbDismiss = UITapGestureRecognizer(target: self, action: #selector(endTextEditing))
        kbDismiss.cancelsTouchesInView = false
        panelClip.addGestureRecognizer(kbDismiss)

        NotificationCenter.default.addObserver(
            self, selector: #selector(keyboardWillChange(_:)),
            name: UIResponder.keyboardWillChangeFrameNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(keyboardWillHide(_:)),
            name: UIResponder.keyboardWillHideNotification, object: nil
        )

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.refreshTheme()
        }
        refreshTheme()
        syncSelectionStates()
        updateConfirmEnabled()
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:mode:)") }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func buildColorSwatches() {
        // V189 (#16): Exact non-editable default `PenPalette.standard` swatches styled
        // identically to `PenPaletteViewController` (`PenSwatchButton` 37×37, dot 23×23).
        for (index, rawHex) in PenPalette.standard.enumerated() {
            let hex = rawHex.uppercased()
            let swatch = PenSwatchButton(frame: CGRect(x: 0, y: 0, width: 37, height: 37))
            swatch.tag = index
            swatch.layer.cornerRadius = 18.5
            swatch.hoverSurfaceColor = AppTheme.hover.withAlphaComponent(0.16)
            let dot = UIView(frame: CGRect(x: 7, y: 7, width: 23, height: 23))
            dot.isUserInteractionEnabled = false
            dot.backgroundColor = PenPalette.color(hex)
            dot.layer.cornerRadius = 11.5
            dot.layer.borderWidth = 0.7
            dot.layer.borderColor = UIColor.black.withAlphaComponent(0.2).cgColor
            swatch.addSubview(dot)
            swatch.dot = dot
            swatch.accessibilityLabel = "Farbe \(index + 1)"
            swatch.addTarget(self, action: #selector(colorSwatchTapped(_:)), for: .touchUpInside)
            colorPage.addSubview(swatch)
            colorSwatches.append((hex, swatch))
        }

        customColorButton.accessibilityLabel = "Eigene Farbe wählen"
        customColorButton.addTarget(self, action: #selector(openCustomColorPicker), for: .touchUpInside)
        colorPage.addSubview(customColorButton)
    }

    private func buildIconGrid() {
        for (index, symbol) in HomeFolderIconCatalog.items.enumerated() {
            let btn = HomeSquareIconChoiceButton(symbolName: symbol)
            btn.tag = index
            btn.accessibilityLabel = symbol == nil ? "Kein Icon" : "Icon \(index)"
            btn.addTarget(self, action: #selector(iconButtonTapped(_:)), for: .touchUpInside)
            iconPage.addSubview(btn)
            iconButtons.append((symbol, btn))
        }
    }

    private func refreshTheme() {
        let dark = traitCollection.userInterfaceStyle == .dark
        backdropView.backgroundColor = UIColor.black.withAlphaComponent(dark ? 0.52 : 0.30)
        panelClip.backgroundColor = AppTheme.surface.resolvedColor(with: traitCollection)
        panel.layer.shadowOpacity = dark ? 0.45 : 0.22
        headerBar.backgroundColor = .clear
        headerDivider.backgroundColor = AppTheme.border.resolvedColor(with: traitCollection)
        titleLabel.textColor = AppTheme.ink.resolvedColor(with: traitCollection)
        nameField.textColor = AppTheme.ink.resolvedColor(with: traitCollection)
        nameField.backgroundColor = dark
            ? UIColor.white.withAlphaComponent(0.08)
            : UIColor.black.withAlphaComponent(0.045)
        nameField.layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
        nameField.attributedPlaceholder = NSAttributedString(
            string: "Ordnername",
            attributes: [.foregroundColor: AppTheme.muted.resolvedColor(with: traitCollection)]
        )
        for (_, btn) in iconButtons {
            btn.refreshTheme()
        }
    }

    private func syncSelectionStates() {
        let current = selectedColorHex.uppercased()
        var matchedStandard = false
        for (hex, swatch) in colorSwatches {
            let match = (hex == current)
            if match { matchedStandard = true }
            swatch.isActiveSwatch = match
        }
        customColorButton.customColor = matchedStandard ? nil : PenPalette.color(current)
        customColorButton.isSelectedSwatch = !matchedStandard

        for (icon, btn) in iconButtons {
            btn.isSelectedChoice = (icon == selectedIconName)
        }
        previewFolder.colorHex = current
        previewFolder.iconName = selectedIconName
    }

    private func updateConfirmEnabled() {
        let valid = !HomeFolderStore.sanitizedName(nameField.text ?? "").isEmpty
        confirmButton.isEnabled = valid
        confirmButton.alpha = valid ? 1.0 : 0.42
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdropView.frame = bounds

        // V189 (#16): Standard app modal size matching `ExportPagesModalOverlayView` (up to 620×620).
        let w = bounds.width
        let h = bounds.height
        let side = max(320, round(min(min(w - 48, h - 56), 620)))
        let panelW = min(w - 36, side)
        let panelH = min(h - 44, side)
        let centeredY = round((h - panelH) * 0.5)
        let kbMaxY = keyboardInset > 0 ? max(18, h - keyboardInset - panelH - 12) : centeredY
        let panelY = min(centeredY, kbMaxY)
        panel.frame = CGRect(x: round((w - panelW) * 0.5), y: panelY, width: panelW, height: panelH)
        panelClip.frame = panel.bounds

        let headerH: CGFloat = 58
        headerBar.frame = CGRect(x: 0, y: 0, width: panelW, height: headerH)
        headerDivider.frame = CGRect(x: 0, y: headerH - 0.5, width: panelW, height: 0.5)
        let btnSide: CGFloat = 38
        let btnY = round((headerH - btnSide) * 0.5)
        closeButton.frame = CGRect(x: 14, y: btnY, width: btnSide, height: btnSide)
        confirmButton.frame = CGRect(x: panelW - 14 - btnSide, y: btnY, width: btnSide, height: btnSide)
        titleLabel.frame = CGRect(x: 64, y: 0, width: panelW - 128, height: headerH)

        let compact = panelH < 490
        let padX: CGFloat = 28
        let innerW = panelW - padX * 2

        let previewH: CGFloat = compact ? 92 : 124
        let previewW: CGFloat = round(previewH * 1.24)
        let previewY: CGFloat = headerH + (compact ? 14 : 24)
        previewFolder.frame = CGRect(x: round((panelW - previewW) * 0.5), y: previewY,
                                     width: previewW, height: previewH)

        let fieldH: CGFloat = 44
        let fieldW = min(innerW, 380)
        // V190 (#8): Position title input and segment control slightly further down.
        let fieldY = previewFolder.frame.maxY + (compact ? 22 : 34)
        nameField.frame = CGRect(x: round((panelW - fieldW) * 0.5), y: fieldY, width: fieldW, height: fieldH)

        let segH: CGFloat = 34
        let segW = min(innerW, 380)
        let segY = nameField.frame.maxY + (compact ? 18 : 28)
        segmentControl.frame = CGRect(x: round((panelW - segW) * 0.5), y: segY, width: segW, height: segH)

        let pageTop = segmentControl.frame.maxY + (compact ? 12 : 18)
        let pageH = max(140, panelH - pageTop - 22)
        pageWindow.frame = CGRect(x: 0, y: pageTop, width: panelW, height: pageH)

        let pageOffsetX: CGFloat = segmentControl.selectedSegmentIndex == 0 ? 0 : -panelW
        contentHolder.frame = CGRect(x: pageOffsetX, y: 0, width: panelW * 2, height: pageH)
        colorPage.frame = CGRect(x: 0, y: 0, width: panelW, height: pageH)
        iconPage.frame = CGRect(x: panelW, y: 0, width: panelW, height: pageH)

        layoutColorPage(width: panelW, height: pageH)
        layoutIconPage(width: panelW, height: pageH)
    }

    private func layoutColorPage(width: CGFloat, height: CGFloat) {
        // Exact `PenPaletteViewController` swatch proportions: 8 columns, 37×37 hit button, 23×23 dot!
        let columns = 8
        let swatchSize: CGFloat = 37
        let rowStep: CGFloat = 48
        let gridW = min(width - 48, 368)
        let gap = max(2, (gridW - CGFloat(columns) * swatchSize) / CGFloat(columns - 1))
        let totalItems = colorSwatches.count + 1
        let rows = Int(ceil(Double(totalItems) / Double(columns)))
        let totalH = CGFloat(rows - 1) * rowStep + swatchSize
        let startX = round((width - gridW) * 0.5)
        let startY = max(8, round((height - totalH) * 0.42))

        for (index, entry) in colorSwatches.enumerated() {
            let r = index / columns
            let c = index % columns
            entry.button.frame = CGRect(
                x: startX + CGFloat(c) * (swatchSize + gap),
                y: startY + CGFloat(r) * rowStep,
                width: swatchSize,
                height: swatchSize
            )
        }
        let customIdx = colorSwatches.count
        let cr = customIdx / columns
        let cc = customIdx % columns
        customColorButton.frame = CGRect(
            x: startX + CGFloat(cc) * (swatchSize + gap),
            y: startY + CGFloat(cr) * rowStep,
            width: swatchSize,
            height: swatchSize
        )
    }

    private func layoutIconPage(width: CGFloat, height: CGFloat) {
        // V189 (#16): Strictly SQUARE icon buttons (`7 columns × 3 rows`).
        let columns = 7
        let rows = Int(ceil(Double(iconButtons.count) / Double(columns)))
        let gap: CGFloat = 10
        let maxGridW = min(width - 52, 420)
        let maxGridH = max(120, height - 20)
        let sideByW = floor((maxGridW - CGFloat(columns - 1) * gap) / CGFloat(columns))
        let sideByH = floor((maxGridH - CGFloat(rows - 1) * gap) / CGFloat(rows))
        let side = max(36, min(52, min(sideByW, sideByH)))
        let totalW = CGFloat(columns) * side + CGFloat(columns - 1) * gap
        let totalH = CGFloat(rows) * side + CGFloat(rows - 1) * gap
        let startX = round((width - totalW) * 0.5)
        let startY = max(8, round((height - totalH) * 0.42))

        for (index, entry) in iconButtons.enumerated() {
            let r = index / columns
            let c = index % columns
            entry.button.frame = CGRect(
                x: startX + CGFloat(c) * (side + gap),
                y: startY + CGFloat(r) * (side + gap),
                width: side,
                height: side
            )
        }
    }

    /// Standard app modal opacity fade (matching `ExportPagesModalOverlayView` & `MoreTemplatesOverlayView`).
    func presentAnimated() {
        setNeedsLayout()
        layoutIfNeeded()
        backdropView.alpha = 0
        panel.alpha = 0
        panel.transform = .identity
        UIView.animate(withDuration: 0.22, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
            self.backdropView.alpha = 1
            self.panel.alpha = 1
        }
    }

    func dismissAnimated(completion: (() -> Void)? = nil) {
        endEditing(true)
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseIn]) {
            self.backdropView.alpha = 0
            self.panel.alpha = 0
        } completion: { _ in
            self.removeFromSuperview()
            completion?()
        }
    }

    // MARK: - Actions

    @objc private func endTextEditing() {
        endEditing(true)
    }

    @objc private func nameChanged() {
        if let txt = nameField.text, txt.count > HomeFolderItem.maxNameLength {
            nameField.text = String(txt.prefix(HomeFolderItem.maxNameLength))
        }
        updateConfirmEnabled()
    }

    @objc private func segmentChanged() {
        HomePencilHaptics.tap(in: segmentControl)
        let targetX: CGFloat = segmentControl.selectedSegmentIndex == 0 ? 0 : -panel.bounds.width
        // V190 (#8): Slower, calmer slide transition between Farbe and Icon.
        UIView.animate(withDuration: 0.48, delay: 0,
                       usingSpringWithDamping: 0.92, initialSpringVelocity: 0.04,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.contentHolder.frame.origin.x = targetX
        }
    }

    @objc private func colorSwatchTapped(_ sender: PenSwatchButton) {
        guard colorSwatches.indices.contains(sender.tag) else { return }
        selectedColorHex = colorSwatches[sender.tag].hex
        syncSelectionStates()
        HomePencilHaptics.tap(in: sender)
    }

    @objc private func openCustomColorPicker() {
        HomePencilHaptics.tap(in: customColorButton)
        endEditing(true)
        guard let host = presenterViewController else { return }
        let picker = UIColorPickerViewController()
        picker.supportsAlpha = false
        picker.selectedColor = PenPalette.color(selectedColorHex)
        picker.delegate = self
        if let pop = picker.popoverPresentationController {
            pop.sourceView = customColorButton
            pop.sourceRect = customColorButton.bounds
        }
        host.present(picker, animated: true)
    }

    func colorPickerViewControllerDidSelectColor(_ viewController: UIColorPickerViewController) {
        selectedColorHex = Self.hexString(from: viewController.selectedColor)
        syncSelectionStates()
    }

    func colorPickerViewController(_ viewController: UIColorPickerViewController,
                                   didSelect color: UIColor,
                                   continuously: Bool) {
        selectedColorHex = Self.hexString(from: color)
        syncSelectionStates()
    }

    private static func hexString(from color: UIColor) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        let ri = max(0, min(255, Int(round(r * 255))))
        let gi = max(0, min(255, Int(round(g * 255))))
        let bi = max(0, min(255, Int(round(b * 255))))
        return String(format: "%02X%02X%02X", ri, gi, bi)
    }

    @objc private func iconButtonTapped(_ sender: HomeSquareIconChoiceButton) {
        guard iconButtons.indices.contains(sender.tag) else { return }
        selectedIconName = iconButtons[sender.tag].icon
        syncSelectionStates()
        HomePencilHaptics.tap(in: sender)
    }

    @objc private func cancelTapped() {
        HomePencilHaptics.tap(in: closeButton)
        onCancel?()
    }

    @objc private func confirmTapped() {
        let clean = HomeFolderStore.sanitizedName(nameField.text ?? "")
        guard !clean.isEmpty else { return }
        HomePencilHaptics.confirmImpact(in: confirmButton)
        onSave?(clean, selectedColorHex, selectedIconName)
    }

    func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
        let current = textField.text ?? ""
        guard let swiftRange = Range(range, in: current) else { return true }
        let updated = current.replacingCharacters(in: swiftRange, with: string)
        return updated.count <= HomeFolderItem.maxNameLength
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    @objc private func keyboardWillChange(_ note: Notification) {
        guard let rect = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let local = convert(rect, from: nil)
        let overlap = max(0, bounds.height - local.minY)
        keyboardInset = overlap
        UIView.animate(withDuration: 0.24) {
            self.setNeedsLayout()
            self.layoutIfNeeded()
        }
    }

    @objc private func keyboardWillHide(_ note: Notification) {
        keyboardInset = 0
        UIView.animate(withDuration: 0.24) {
            self.setNeedsLayout()
            self.layoutIfNeeded()
        }
    }
}

/// 37×37 custom color wheel button with exact 23×23 conical rainbow dot matching
/// the Lasso multi-color selection bar (`SelectionControls.swift`, 72-step hue sweep).
private final class HomeMiniRainbowSwatchButton: UIControl {
    var customColor: UIColor? { didSet { refresh() } }
    var isSelectedSwatch: Bool = false { didSet { refresh() } }
    private var isHovered = false

    private let ringLayer = CAShapeLayer()
    private let wheelImageView = UIImageView()
    private let dotOverlay = UIView()

    private static func makeRainbowImage(scale: CGFloat) -> UIImage {
        // V191 (#5): Exact pixel-for-pixel match with Lasso multi-color circle (`SelectionControls.swift:389`).
        SharedRainbowCircleRenderer.makeImage(diameter: 28, scale: max(2.0, scale))
            .withRenderingMode(.alwaysOriginal)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        layer.cornerRadius = 18.5

        ringLayer.fillColor = UIColor.clear.cgColor
        ringLayer.strokeColor = AppTheme.penSelection.cgColor
        ringLayer.lineWidth = 2.2
        ringLayer.isHidden = true
        layer.addSublayer(ringLayer)

        wheelImageView.image = Self.makeRainbowImage(scale: traitCollection.displayScale)
        wheelImageView.contentMode = .scaleAspectFit
        wheelImageView.isUserInteractionEnabled = false
        addSubview(wheelImageView)

        dotOverlay.isUserInteractionEnabled = false
        dotOverlay.layer.borderWidth = 2.0
        dotOverlay.layer.borderColor = UIColor.white.cgColor
        dotOverlay.isHidden = true
        addSubview(dotOverlay)

        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:))))
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override var isHighlighted: Bool { didSet { refresh() } }

    override func layoutSubviews() {
        super.layoutSubviews()
        let dotRect = CGRect(x: (bounds.width - 28) * 0.5, y: (bounds.height - 28) * 0.5, width: 28, height: 28)
        wheelImageView.bounds = CGRect(origin: .zero, size: dotRect.size)
        wheelImageView.center = CGPoint(x: bounds.midX, y: bounds.midY)
        dotOverlay.isHidden = true
        ringLayer.path = UIBezierPath(roundedRect: dotRect.insetBy(dx: -3, dy: -3), cornerRadius: 17).cgPath
    }

    @objc private func handleHover(_ g: UIHoverGestureRecognizer) {
        let now = (g.state == .began || g.state == .changed)
        if now && !isHovered { HomePencilHaptics.hoverEntered(in: self) }
        isHovered = now
        refresh()
    }

    private func refresh() {
        ringLayer.isHidden = !(isSelectedSwatch || isHovered)
        // V191 (#5): Keep pure 72-sector Lasso rainbow circle uncovered (no inner dot!).
        dotOverlay.isHidden = true
        if let c = customColor, isSelectedSwatch {
            ringLayer.strokeColor = c.cgColor
        } else {
            ringLayer.strokeColor = UIColor.systemGray2.cgColor
        }
        backgroundColor = isHovered ? AppTheme.hover.withAlphaComponent(0.16) : .clear
        let sc: CGFloat = isHighlighted ? 1.25 : 1.0
        UIView.animate(withDuration: 0.14, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.wheelImageView.transform = CGAffineTransform(scaleX: sc, y: sc)
            self.dotOverlay.transform = CGAffineTransform(scaleX: sc, y: sc)
        }
    }
}

/// Strictly square icon selection button inside `HomeFolderEditorModalOverlay`.
private final class HomeSquareIconChoiceButton: UIControl {
    private let symbolName: String?
    private let iconView = UIImageView()
    private var isHovered = false
    var isSelectedChoice: Bool = false { didSet { refreshTheme() } }

    /// V190 (#8): Custom red prohibition sign ("Kein Icon").
    private static let redProhibitionImage: UIImage = {
        let size = CGSize(width: 28, height: 28)
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 3.0
        fmt.opaque = false
        return UIGraphicsImageRenderer(size: size, format: fmt).image { renderer in
            let cg = renderer.cgContext
            let red = UIColor(red: 0.89, green: 0.18, blue: 0.18, alpha: 1.0)
            let center = CGPoint(x: 14, y: 14)
            let r: CGFloat = 9.6
            let lw: CGFloat = 2.5

            // Subtle warm red disc tint inside the prohibition ring
            cg.setFillColor(red.withAlphaComponent(0.10).cgColor)
            cg.fillEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))

            // Outer ring
            cg.setStrokeColor(red.cgColor)
            cg.setLineWidth(lw)
            cg.setLineCap(.round)
            cg.strokeEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))

            // Crisp diagonal prohibition bar (top-left -> bottom-right)
            let d = r * 0.7071
            cg.move(to: CGPoint(x: center.x - d, y: center.y - d))
            cg.addLine(to: CGPoint(x: center.x + d, y: center.y + d))
            cg.strokePath()
        }.withRenderingMode(.alwaysOriginal)
    }()

    init(symbolName: String?) {
        self.symbolName = symbolName
        super.init(frame: .zero)
        layer.cornerRadius = 12
        layer.cornerCurve = .continuous

        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false
        if let name = symbolName {
            iconView.image = HomeFolderIconCatalog.image(for: name, traits: traitCollection, fallbackPointSize: 18)
        } else {
            iconView.image = Self.redProhibitionImage
        }
        addSubview(iconView)

        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:))))
        refreshTheme()
    }

    required init?(coder: NSCoder) { fatalError("Use init(symbolName:)") }

    override var isHighlighted: Bool {
        didSet {
            refreshTheme()
            UIView.animate(withDuration: 0.12, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.92, y: 0.92) : .identity
            }
        }
    }

    @objc private func handleHover(_ g: UIHoverGestureRecognizer) {
        let now = (g.state == .began || g.state == .changed)
        if now && !isHovered { HomePencilHaptics.hoverEntered(in: self) }
        isHovered = now
        refreshTheme()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let iconSide = round(min(bounds.width, bounds.height) * 0.50)
        iconView.frame = CGRect(
            x: round((bounds.width - iconSide) * 0.5),
            y: round((bounds.height - iconSide) * 0.5),
            width: iconSide,
            height: iconSide
        )
    }

    func refreshTheme() {
        let dark = traitCollection.userInterfaceStyle == .dark
        if isSelectedChoice {
            backgroundColor = AppTheme.penSelection.withAlphaComponent(dark ? 0.28 : 0.16)
            layer.borderWidth = 1.8
            layer.borderColor = AppTheme.penSelection.cgColor
            iconView.tintColor = AppTheme.penSelection
        } else if isHighlighted {
            backgroundColor = (dark ? UIColor.white : UIColor.black).withAlphaComponent(dark ? 0.18 : 0.11)
            layer.borderWidth = 0
            iconView.tintColor = AppTheme.ink.resolvedColor(with: traitCollection)
        } else if isHovered {
            backgroundColor = (dark ? UIColor.white : UIColor.black).withAlphaComponent(dark ? 0.12 : 0.07)
            layer.borderWidth = 0
            iconView.tintColor = AppTheme.ink.resolvedColor(with: traitCollection)
        } else {
            backgroundColor = (dark ? UIColor.white : UIColor.black).withAlphaComponent(dark ? 0.06 : 0.04)
            layer.borderWidth = 0
            iconView.tintColor = symbolName == nil
                ? AppTheme.muted.resolvedColor(with: traitCollection)
                : AppTheme.ink.resolvedColor(with: traitCollection).withAlphaComponent(0.82)
        }
    }
}

// MARK: - V189 (#10, #18, #22): Interactive Folder Grid Cell
// • Instant darken on touch-down (no lag).
// • Drag & Drop attaches ONLY to `graphicView` (folder icon only!).
// • Folder name + exact `PagesSidebarView` light down-chevron sit lower as ONE combined tap target.
// • Zero separate chevron animation.
// • Top-right favorite star badge (`B02FavoriteStarOpenBlack`/`White` -> `B02FavoriteStarYellow`).

final class HomeFolderCellView: UIView, UIDragInteractionDelegate, UIDropInteractionDelegate {
    static let dragTypeIdentifier = "de.mertastudios.goodnotes.homefolder.id"

    private(set) var folder: HomeFolderItem
    var onOpen: ((HomeFolderItem) -> Void)?
    var onTapMenu: ((HomeFolderItem, UIView) -> Void)?
    var onToggleFavorite: ((HomeFolderItem) -> Void)?
    var canAcceptDrop: ((UUID, UUID) -> Bool)?
    var onDropFolder: ((UUID, UUID) -> Void)?
    var canAcceptDocumentDrop: ((UUID, UUID) -> Bool)?
    var onDropDocument: ((UUID, UUID) -> Void)?
    /// V191 (#12): Selection mode state, toggle callback, and batch drag/drop hooks.
    var isSelectionMode: Bool = false {
        // V203 (#3b): entering/leaving selection mode shows every badge at once — the
        // per-cell spring bounce made the whole grid flicker ("Beim Öffnen flackert die
        // Auswahl noch immer ... sie soll bleiben"). Toggling a single selection keeps
        // its bounce via `isMultiSelected`.
        didSet { updateSelectionBadge(animated: false) }
    }
    var isMultiSelected: Bool = false {
        didSet { updateSelectionBadge(animated: true) }
    }
    var onToggleSelect: ((HomeFolderItem) -> Void)?
    var makeMultiDragItems: ((HomeFolderItem, UIDragSession) -> [UIDragItem]?)?
    var onMultiDragSessionChanged: ((Bool) -> Void)?
    var canAcceptBatchDrop: ((HomeDraggedBatch, UUID) -> Bool)?
    var onDropBatch: ((HomeDraggedBatch, UUID) -> Void)?

    private let iconHighlightView = UIView()
    private let iconTapControl = UIControl()
    private let graphicView = HomeFolderGraphicView()

    /// V189 (#22) / V191 (#7): Top-right favorite star button — ZERO hover/tap animation!
    private let favoriteButton = UIButton(type: .custom)
    private let favoriteIconView = UIImageView()
    private let selectBadgeView = UIImageView()
    // V199 (#6f): checked state uses the EXACT Mehr-Vorlagen checkmark design
    // (green circle + white ring + glow + white check, `SelectionCircleBadge` browse style).
    private let selectionCheckBadge = SelectionCircleBadge()

    /// V189 (#18): Single combined tap target holding folder name + exact sidebar down-chevron.
    private let metaControl = UIControl()
    private let nameLabel = UILabel()
    private let chevronImageView = UIImageView()

    private var isIconHovered = false
    private var isIconPressed = false
    private var isMetaHovered = false
    private var isMetaPressed = false
    /// V204 (#2a): die Meta-Markierung (Pfeil+Name) bleibt nach dem Tippen sichtbar —
    /// bei Finger UND Apple Pencil — und geht erst beim Wegtippen (Menü zu) weg.
    private var metaMarkPinned = false
    private var isDropTargetActive = false
    // V199 (#5a): ONE clear grey press background over the whole item — instant on touch-down
    // ("SOFORT bei allem"), gone the moment the action fires ("nicht bis das Dokument offen ist").
    private let cellPressOverlay = UIView()

    init(folder: HomeFolderItem) {
        self.folder = folder
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false

        cellPressOverlay.isUserInteractionEnabled = false
        cellPressOverlay.alpha = 0
        cellPressOverlay.layer.cornerRadius = 14
        cellPressOverlay.layer.cornerCurve = .continuous
        cellPressOverlay.backgroundColor = UIColor.black.withAlphaComponent(0.11)
        addSubview(cellPressOverlay)

        iconHighlightView.layer.cornerRadius = 18
        iconHighlightView.layer.cornerCurve = .continuous
        iconHighlightView.isUserInteractionEnabled = false
        iconHighlightView.backgroundColor = .clear
        addSubview(iconHighlightView)

        iconTapControl.backgroundColor = .clear
        iconTapControl.addTarget(self, action: #selector(iconTouchDown), for: [.touchDown, .touchDragEnter])
        iconTapControl.addTarget(self, action: #selector(iconTouchUp), for: [.touchUpOutside, .touchCancel, .touchDragExit])
        iconTapControl.addTarget(self, action: #selector(iconTapped), for: .touchUpInside)
        iconTapControl.addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleIconHover(_:))))
        iconTapControl.accessibilityLabel = "Ordner \(folder.name)"
        addSubview(iconTapControl)

        // V189 (#18): Dragging works strictly on the folder icon itself!
        graphicView.isUserInteractionEnabled = true
        graphicView.colorHex = folder.colorHex
        graphicView.iconName = folder.iconName
        // Pass regular taps inside `graphicView` straight through to `iconTapControl`.
        let tapGraphic = UITapGestureRecognizer(target: self, action: #selector(iconTapped))
        let pressGraphic = UILongPressGestureRecognizer(target: self, action: #selector(handleGraphicPress(_:)))
        pressGraphic.minimumPressDuration = 0.0
        pressGraphic.cancelsTouchesInView = false
        pressGraphic.delegate = self
        graphicView.addGestureRecognizer(tapGraphic)
        graphicView.addGestureRecognizer(pressGraphic)
        graphicView.addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleIconHover(_:))))
        // V228 (#8b): Sofortiges Grau bei Touch-Down/-Up direkt auf dem Icon —
        // unabhängig davon, ob Control-Events oder Recognizer auf der
        // verschachtelten Icon-Ansicht (in UIControl + Drag-Interaktion)
        // überhaupt feuern. Gleicher Effekt wie bei den Notizbuch-Zellen.
        graphicView.onTouchBegan = { [weak self] in self?.iconTouchDown() }
        graphicView.onTouchEnded = { [weak self] in self?.iconTouchUp() }
        let drag = UIDragInteraction(delegate: self)
        drag.isEnabled = true
        graphicView.addInteraction(drag)
        iconTapControl.addSubview(graphicView)

        // V189 (#22): Favorite star button in top-right corner of the item.
        favoriteButton.backgroundColor = .clear
        favoriteButton.layer.cornerRadius = 14
        favoriteButton.layer.cornerCurve = .continuous
        favoriteButton.accessibilityLabel = folder.isFavorite ? "Aus Favoriten entfernen" : "Zu Favoriten hinzufügen"
        favoriteButton.addTarget(self, action: #selector(favoriteTapped), for: .touchUpInside)
        favoriteButton.addTarget(self, action: #selector(favoritePressChanged),
                                 for: [.touchDown, .touchDragEnter, .touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
        // V191 (#7): Zero hover gesture/animation on Home Screen favorite stars!
        favoriteIconView.contentMode = .scaleAspectFit
        favoriteIconView.isUserInteractionEnabled = false
        favoriteButton.addSubview(favoriteIconView)
        addSubview(favoriteButton)

        selectBadgeView.contentMode = .scaleAspectFit
        selectBadgeView.isUserInteractionEnabled = false
        selectBadgeView.isHidden = true
        addSubview(selectBadgeView)
        selectionCheckBadge.browseSelectedStyle = true
        selectionCheckBadge.isUserInteractionEnabled = false
        selectionCheckBadge.isHidden = true
        addSubview(selectionCheckBadge)

        // V189 (#18): Combined name + exact `PagesSidebarView` light down-chevron target slightly lower.
        metaControl.backgroundColor = .clear
        metaControl.layer.cornerRadius = 8
        metaControl.layer.cornerCurve = .continuous
        metaControl.accessibilityLabel = "Optionen für \(folder.name)"
        metaControl.addTarget(self, action: #selector(metaTouchDown), for: [.touchDown, .touchDragEnter])
        metaControl.addTarget(self, action: #selector(metaTouchUp), for: [.touchUpOutside, .touchCancel, .touchDragExit])
        metaControl.addTarget(self, action: #selector(metaTapped), for: .touchUpInside)
        metaControl.addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleMetaHover(_:))))
        addSubview(metaControl)

        nameLabel.text = folder.name
        nameLabel.font = AppTheme.futuraDemi(13.5)
        nameLabel.textAlignment = .center
        nameLabel.numberOfLines = 2
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.isUserInteractionEnabled = false
        metaControl.addSubview(nameLabel)

        // Exact `PagesSidebarView` downward chevron (`pointSize: 10.5, weight: .light`), NO separate animation!
        let chevronCfg = UIImage.SymbolConfiguration(pointSize: 10.5, weight: .light)
        chevronImageView.image = UIImage(systemName: "chevron.down", withConfiguration: chevronCfg)?
            .withRenderingMode(.alwaysTemplate)
        chevronImageView.contentMode = .scaleAspectFit
        chevronImageView.isUserInteractionEnabled = false
        metaControl.addSubview(chevronImageView)

        // Drop target spans the full cell so dragging another folder onto it feels effortless.
        let drop = UIDropInteraction(delegate: self)
        addInteraction(drop)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.refreshTheme()
        }
        refreshTheme()
    }

    required init?(coder: NSCoder) { fatalError("Use init(folder:)") }

    func update(with updated: HomeFolderItem) {
        self.folder = updated
        graphicView.colorHex = updated.colorHex
        graphicView.iconName = updated.iconName
        nameLabel.text = updated.name
        iconTapControl.accessibilityLabel = "Ordner \(updated.name)"
        metaControl.accessibilityLabel = "Optionen für \(updated.name)"
        favoriteButton.accessibilityLabel = updated.isFavorite ? "Aus Favoriten entfernen" : "Zu Favoriten hinzufügen"
        refreshFavoriteArtwork()
        setNeedsLayout()
    }

    func refreshTheme() {
        let dark = traitCollection.userInterfaceStyle == .dark
        nameLabel.textColor = dark ? UIColor(white: 0.96, alpha: 1) : UIColor(white: 0.12, alpha: 1)
        chevronImageView.tintColor = (isMetaHovered || isMetaPressed)
            ? AppTheme.penSelection
            : AppTheme.muted.resolvedColor(with: traitCollection)
        refreshFavoriteArtwork()
        updateIconAppearance(animated: false)
        updateMetaAppearance(animated: false)
    }

    private func refreshFavoriteArtwork() {
        // V199 (#5d): the star adapts to the ACTUAL background it sits on (the folder
        // artwork's color) — explicitly NOT the iPad's dark/light mode.
        // V201 (#3a): while a menu/dim overlay is open the effective backdrop is darker,
        // so the measured luminance is blended with the overlay's REAL dim factor.
        let base = PenPalette.color(folder.colorHex)
        var lr: CGFloat = 0, lg: CGFloat = 0, lb: CGFloat = 0, la: CGFloat = 1
        if !base.getRed(&lr, green: &lg, blue: &lb, alpha: &la) {
            var white: CGFloat = 0
            if base.getWhite(&white, alpha: &la) { lr = white; lg = white; lb = white }
        }
        // V203 (#5e): the star adapts to the HOME BACKGROUND (the theme), NOT the folder
        // cover ("den Ordnerstern an den Hintergrund statt an den Ordner anpassen").
        _ = lr; _ = lg; _ = lb
        var lum = traitCollection.userInterfaceStyle == .dark ? 0.1 : 0.9
        if menuOverlayDimmed {
            lum *= max(0, 1 - menuOverlayDimAlpha)
        }
        let onDark = lum < 0.36
        let assetName: String
        if folder.isFavorite {
            assetName = "B02FavoriteStarYellow"
        } else {
            assetName = onDark ? "B02FavoriteStarOpenWhite" : "B02FavoriteStarOpenBlack"
        }
        if let img = UIImage(named: assetName, in: .module, compatibleWith: traitCollection) {
            favoriteIconView.image = img.withRenderingMode(.alwaysOriginal)
        } else {
            let sym = folder.isFavorite ? "star.fill" : "star"
            let tint: UIColor = folder.isFavorite ? .systemYellow : (onDark ? .white : .black)
            favoriteIconView.image = UIImage(systemName: sym)?
                .withTintColor(tint, renderingMode: .alwaysOriginal)
        }
        favoriteIconView.alpha = folder.isFavorite ? 1.0 : 0.62
        favoriteButton.backgroundColor = .clear
        // V201 (#3b): contrast halo — the star can NEVER disappear on a matching
        // background ("weißer Stern auf weißem Grund nicht sichtbar").
        favoriteIconView.layer.shadowColor = (onDark ? UIColor.white : UIColor.black).cgColor
        favoriteIconView.layer.shadowOpacity = 0.6
        favoriteIconView.layer.shadowRadius = 2.2
        favoriteIconView.layer.shadowOffset = .zero
        favoriteIconView.layer.masksToBounds = false
    }

    /// V201 (#3a): a menu/dim overlay is covering the home screen (true) or gone (false).
    /// `dimAlpha` is the overlay's ACTUAL backdrop alpha, read by the home screen.
    var menuOverlayDimmed: Bool = false
    var menuOverlayDimAlpha: CGFloat = 0.42
    func applyMenuOverlayDimming(_ dimmed: Bool, dimAlpha: CGFloat) {
        menuOverlayDimmed = dimmed
        menuOverlayDimAlpha = dimAlpha
        refreshFavoriteArtwork()
    }

    private func updateSelectionBadge(animated: Bool) {
        favoriteButton.isHidden = isSelectionMode
        selectBadgeView.isHidden = !isSelectionMode || isMultiSelected
        // V199 (#6f): checked state = the exact Mehr-Vorlagen checkmark design.
        selectionCheckBadge.isHidden = !(isSelectionMode && isMultiSelected)
        selectionCheckBadge.isChecked = isSelectionMode && isMultiSelected
        if isSelectionMode {
            let cfg = UIImage.SymbolConfiguration(pointSize: 25, weight: .bold)
            if isMultiSelected {
            } else {
                let dark = traitCollection.userInterfaceStyle == .dark
                selectBadgeView.image = UIImage(systemName: "circle", withConfiguration: cfg)?
                    .withTintColor(dark ? UIColor.white.withAlphaComponent(0.72) : UIColor.black.withAlphaComponent(0.38),
                                   renderingMode: .alwaysOriginal)
                selectBadgeView.layer.shadowOpacity = 0
            }
            if animated {
                selectBadgeView.transform = CGAffineTransform(scaleX: 0.78, y: 0.78)
                UIView.animate(withDuration: 0.22, delay: 0,
                               usingSpringWithDamping: 0.68, initialSpringVelocity: 0.2,
                               options: [.beginFromCurrentState, .allowUserInteraction]) {
                    self.selectBadgeView.transform = .identity
                }
            }
        }
        updateIconAppearance(animated: animated)
    }

    /// V191 (#12): Rich springy finger tap/press animation on folder cards.
    // V198 (#5e/#5f): ONE unified hover box over the whole folder cell; click only darkens
    // (background strongly, icon graphic too) and NEVER changes size. Drop-target feedback
    // (drag & drop) is unchanged.
    private func updateIconAppearance(animated: Bool) {
        let dark = traitCollection.userInterfaceStyle == .dark
        let cellHovered = isIconHovered || isMetaHovered
        let pressed = isIconPressed || isMetaPressed
        let bgColor: UIColor
        if pressed {
            bgColor = dark
                ? UIColor.white.withAlphaComponent(0.26)
                : UIColor.black.withAlphaComponent(0.20)
        } else if isSelectionMode && isMultiSelected {
            bgColor = AppTheme.penSelection.withAlphaComponent(dark ? 0.24 : 0.14)
        } else if cellHovered {
            bgColor = dark
                ? UIColor.white.withAlphaComponent(0.10)
                : UIColor.black.withAlphaComponent(0.06)
        } else {
            bgColor = .clear
        }
        // V198 (#5f): no size change on click/hover — only the drop-target highlight scales.
        let scale: CGFloat = isDropTargetActive ? 1.08 : 1.0
        let targetAlpha: CGFloat = isDropTargetActive ? 0.72 : 1.0
        let apply = {
            self.iconHighlightView.backgroundColor = bgColor
            self.graphicView.transform = CGAffineTransform(scaleX: scale, y: scale)
            self.alpha = targetAlpha
        }
        if animated {
            UIView.animate(withDuration: isIconPressed ? 0.14 : 0.30, delay: 0,
                           usingSpringWithDamping: isIconPressed ? 0.80 : 0.62,
                           initialSpringVelocity: isIconPressed ? 0.0 : 0.35,
                           options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: apply)
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            apply()
            CATransaction.commit()
        }
    }

    private func updateMetaAppearance(animated: Bool) {
        // V198 (#5e): no own meta hover box — the unified cell box covers everything.
        // V190 (#9): Down-chevron MUST NEVER change color on hover or press!
        let chevronTint = AppTheme.muted.resolvedColor(with: traitCollection)
        let apply = {
            self.metaControl.backgroundColor = .clear
            self.chevronImageView.tintColor = chevronTint
        }
        if animated {
            UIView.animate(withDuration: 0.12, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: apply)
        } else {
            apply()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let h = bounds.height
        guard w > 16, h > 16 else { return }

        let padTop: CGFloat = 10
        let iconAreaH = max(56, floor(h * 0.55))
        let iconW = min(w - 22, round(iconAreaH * 1.24))
        let iconH = round(iconW / 1.24)
        let iconX = round((w - iconW) * 0.5)
        let iconY = padTop + round((iconAreaH - iconH) * 0.5)

        iconTapControl.frame = CGRect(x: 4, y: 2, width: w - 8, height: padTop + iconAreaH + 2)
        // V198 (#5e): unified hover box around the WHOLE folder cell (icon + name + chevron).
        iconHighlightView.frame = CGRect(x: 2, y: 2, width: w - 4, height: h - 4)
        // V228 (#8b): Das Press-Overlay wurde nie positioniert (Frame .zero) —
        // sein Alpha-Wechsel blieb unsichtbar. Jetzt wie die Highlight-Box.
        cellPressOverlay.frame = CGRect(x: 2, y: 2, width: w - 4, height: h - 4)
        let localGraphicCenter = CGPoint(
            x: iconX - iconTapControl.frame.minX + iconW * 0.5,
            y: iconY - iconTapControl.frame.minY + iconH * 0.5
        )
        graphicView.bounds = CGRect(x: 0, y: 0, width: iconW, height: iconH)
        graphicView.center = localGraphicCenter

        // V199 (#5e): favorite star with a bit MORE distance to the top-right corner.
        let starBtnSide: CGFloat = 28
        let starIconSide: CGFloat = 24
        let starX = max(2, min(w - starBtnSide - 6, iconX + iconW - starBtnSide + 4))
        let starY = max(4, iconY - 2)
        favoriteButton.frame = CGRect(x: starX, y: starY, width: starBtnSide, height: starBtnSide)
        favoriteIconView.transform = .identity
        favoriteIconView.frame = CGRect(
            x: round((starBtnSide - starIconSide) * 0.5),
            y: round((starBtnSide - starIconSide) * 0.5),
            width: starIconSide,
            height: starIconSide
        )
        // V200 (#5g) / V201 (#3h): multi-select badges sit INSIDE the folder graphic at
        // its bottom center ("unten in das Blatt, nicht unter dem Namen").
        let selectBadgeSide: CGFloat = 30
        let selectBadgeFrame = CGRect(x: iconX + (iconW - selectBadgeSide) * 0.5,
                                      y: iconY + iconH - selectBadgeSide - 5,
                                      width: selectBadgeSide, height: selectBadgeSide)
        selectBadgeView.frame = selectBadgeFrame
        selectionCheckBadge.frame = selectBadgeFrame

        // V190 (#9): Entire lower region across the FULL folder width is tappable regardless of
        // name length; text wraps up to 2 lines cleanly with static-color downward chevron.
        let metaTop = iconY + iconH + 11
        let fullMetaW = max(48, w - 4)
        let chevronW: CGFloat = 12
        let chevronGap: CGFloat = 4
        let padMetaX: CGFloat = 8
        let maxTextW = max(32, fullMetaW - padMetaX * 2 - chevronW - chevronGap)
        let fit = nameLabel.sizeThatFits(CGSize(width: maxTextW, height: 39))
        let textW = min(maxTextW, ceil(fit.width))
        let textH = min(38, max(17, ceil(fit.height)))
        let metaH = max(30, min(h - metaTop - 1, textH + 8))
        // V201 (#3g): name/„Notizbuch“/chevron are vertically CENTERED in the free band
        // below the cover — they used to sit too high right under the artwork.
        let metaY = min(h - metaH - 1, metaTop + max(0, ((h - metaTop) - metaH) * 0.5))
        metaControl.frame = CGRect(
            x: round((w - fullMetaW) * 0.5),
            y: round(metaY),
            width: fullMetaW,
            height: metaH
        )
        let groupW = textW + chevronGap + chevronW
        let groupStartX = round((fullMetaW - groupW) * 0.5)
        nameLabel.frame = CGRect(
            x: groupStartX,
            y: round((metaH - textH) * 0.5),
            width: textW,
            height: textH
        )
        chevronImageView.frame = CGRect(
            x: nameLabel.frame.maxX + chevronGap,
            y: round((metaH - 11) * 0.5) + 0.5,
            width: chevronW,
            height: 11
        )
    }

    // MARK: - Touch / Hover Actions

    // V198 (#5e): hover/press on ANY part of the cell drives the ONE unified box.
    private func refreshUnifiedAppearance(animated: Bool) {
        updateIconAppearance(animated: animated)
        updateMetaAppearance(animated: animated)
        // V199 (#5a): clear grey press background — instant on press-down, instant off on tap.
        let pressed = isIconPressed || isMetaPressed
        let apply = { self.cellPressOverlay.alpha = pressed ? 1 : 0 }
        if animated && !pressed {
            // V200 (#5b): SMOOTH fade-out (0.16 s) instead of the 1 ms flicker.
            UIView.animate(withDuration: 0.16, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction], animations: apply)
        } else {
            apply()
        }
    }

    /// V199 (#5b): clear any lingering press state immediately (open/menu transitions must
    /// never carry the grey background along).
    func clearPressedState() {
        pressFadeWork?.cancel()
        isIconPressed = false
        isMetaPressed = false
        metaMarkPinned = false
        cellPressOverlay.alpha = 0
        // V204 (#2a): OHNE diesen Refresh blieb der gedrückte Meta-Hintergrund sichtbar,
        // obwohl die Flags schon false waren („sobald man wegklickt, geht die Markierung
        // nicht weg").
        refreshUnifiedAppearance(animated: true)
    }

    /// V200 (#5b/d): the press background STAYS visible through a normal tap and then fades
    /// out smoothly — a quick tap used to clear it instantly (invisible), only long-presses
    /// showed it at all ("nur bei langdruck").
    private var pressFadeWork: DispatchWorkItem?
    fileprivate func schedulePressFade(after delay: TimeInterval) {
        pressFadeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.isIconPressed = false
            self.isMetaPressed = false
            self.metaMarkPinned = false
            UIView.animate(withDuration: 0.16, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.cellPressOverlay.alpha = 0
            }
            self.refreshUnifiedAppearance(animated: true)
        }
        pressFadeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    @objc private func iconTouchDown() {
        isIconPressed = true
        refreshUnifiedAppearance(animated: false) // Instant darken!
    }

    @objc private func iconTouchUp() {
        isIconPressed = false
        refreshUnifiedAppearance(animated: true)
    }

    @objc private func handleGraphicPress(_ g: UILongPressGestureRecognizer) {
        switch g.state {
        case .began:
            isIconPressed = true
            refreshUnifiedAppearance(animated: false) // Instant darken!
        case .ended, .cancelled, .failed:
            isIconPressed = false
            refreshUnifiedAppearance(animated: true)
        default:
            break
        }
    }

    @objc private func iconTapped() {
        // V202 (#3a): the grey press background lingers "bis das Dokument offen ist" (V201
        // #3f) ONLY when something actually opens — a plain click/selection must fade out
        // right on release ("manchmal nachdem man loslässt noch grau"). The open path keeps
        // a bounded carry so it can never stick.
        if isSelectionMode {
            schedulePressFade(after: 0.22)
            HomePencilHaptics.tap(in: self, strong: false)
            onToggleSelect?(folder)
        } else {
            schedulePressFade(after: 1.4)
            HomePencilHaptics.tap(in: self, strong: true)
            onOpen?(folder)
        }
    }

    @objc private func handleIconHover(_ g: UIHoverGestureRecognizer) {
        let now = (g.state == .began || g.state == .changed)
        if now && !isIconHovered { HomePencilHaptics.hoverEntered(in: self) }
        isIconHovered = now
        refreshUnifiedAppearance(animated: true)
    }

    @objc private func metaTouchDown() {
        isMetaPressed = true
        refreshUnifiedAppearance(animated: false) // Instant darken!
    }

    @objc private func metaTouchUp() {
        // V204 (#2a): eine gepinnte Markierung (Menü offen) überlebt touchUp/Cancel —
        // auch bei Apple Pencil („Mit Apple Pencil geht der Hintergrund sofort weg").
        guard !metaMarkPinned else { return }
        isMetaPressed = false
        refreshUnifiedAppearance(animated: true)
    }

    @objc private func metaTapped() {
        // V204 (#2a): die Markierung BLEIBT nach dem Tippen sichtbar (Finger UND Pencil)
        // und geht erst beim Wegtippen weg (Menü-Schluss -> clearPressedState).
        HomePencilHaptics.tap(in: metaControl)
        if isSelectionMode {
            schedulePressFade(after: 0.22)
            onToggleSelect?(folder)
            return
        }
        metaMarkPinned = true
        isMetaPressed = true
        refreshUnifiedAppearance(animated: true)
        // V190 (#15): Anchor action menu to the ENTIRE card (`self`) so it appears cleanly
        // ABOVE or BELOW the whole item — never overlapping the folder's name!
        onTapMenu?(folder, self)
    }

    @objc private func handleMetaHover(_ g: UIHoverGestureRecognizer) {
        let now = (g.state == .began || g.state == .changed)
        if now && !isMetaHovered { HomePencilHaptics.hoverEntered(in: metaControl) }
        isMetaHovered = now
        refreshUnifiedAppearance(animated: true)
    }

    @objc private func favoritePressChanged() {
        // V190 (#9) / V191 (#7): Zero animation on favorite star press/release.
        favoriteIconView.transform = .identity
    }

    @objc private func favoriteTapped() {
        guard !isSelectionMode else { onToggleSelect?(folder); return }
        HomePencilHaptics.tap(in: favoriteButton, strong: !folder.isFavorite)
        // V190 (#9): Instant toggle with ZERO animation.
        favoriteIconView.layer.removeAllAnimations()
        favoriteIconView.transform = .identity
        onToggleFavorite?(folder)
    }

    // MARK: - UIDragInteractionDelegate (Initiated on `graphicView`, lifts ENTIRE cell or selected batch!)

    func dragInteraction(_ interaction: UIDragInteraction, itemsForBeginning session: UIDragSession) -> [UIDragItem] {
        isIconPressed = false
        updateIconAppearance(animated: false)
        if isSelectionMode {
            guard isMultiSelected, let multi = makeMultiDragItems?(folder, session), !multi.isEmpty else {
                return []
            }
            HomePencilHaptics.tap(in: graphicView, strong: true)
            return multi
        }
        HomePencilHaptics.tap(in: graphicView, strong: true)
        let provider = NSItemProvider()
        let idData = Data(folder.id.uuidString.utf8)
        provider.registerDataRepresentation(forTypeIdentifier: Self.dragTypeIdentifier, visibility: .ownProcess) { completion in
            completion(idData, nil)
            return nil
        }
        let item = UIDragItem(itemProvider: provider)
        item.localObject = folder.id
        return [item]
    }

    func dragInteraction(_ interaction: UIDragInteraction, previewForLifting item: UIDragItem, session: UIDragSession) -> UITargetedDragPreview? {
        if item.previewProvider != nil { return nil }
        // V190 (#9): Dragging a folder lifts icon + text + chevron TOGETHER as one unit!
        // V200 (#5e): OWN lift look — soft rounded silhouette with a real shadow instead of
        // Apple's default lift-ghost ("Apple Lift Animation durch eigene ersetzen").
        let params = UIDragPreviewParameters()
        params.backgroundColor = .clear
        let r = bounds.insetBy(dx: -4, dy: -4)
        params.visiblePath = UIBezierPath(roundedRect: r, cornerRadius: 18)
        params.shadowPath = UIBezierPath(roundedRect: r, cornerRadius: 18)
        return UITargetedDragPreview(view: self, parameters: params)
    }

    func dragInteraction(_ interaction: UIDragInteraction, sessionWillBegin session: UIDragSession) {
        if isSelectionMode { onMultiDragSessionChanged?(true) }
        UIView.animate(withDuration: 0.14) {
            self.alpha = 0.28
        }
    }

    func dragInteraction(_ interaction: UIDragInteraction, session: UIDragSession, didEndWith operation: UIDropOperation) {
        if isSelectionMode { onMultiDragSessionChanged?(false) }
        UIView.animate(withDuration: 0.18) {
            self.alpha = 1.0
        }
    }

    // MARK: - UIDropInteractionDelegate

    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
        session.localDragSession != nil &&
            session.hasItemsConforming(toTypeIdentifiers: [Self.dragTypeIdentifier, HomeNotebookCellView.dragTypeIdentifier])
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
        if let batch = session.items.first?.localObject as? HomeDraggedBatch {
            let ok = canAcceptBatchDrop?(batch, folder.id) ?? false
            setDropTargetActive(ok)
            return UIDropProposal(operation: ok ? .move : .forbidden)
        }
        if let docDrag = session.items.first?.localObject as? HomeDraggedDocumentID {
            let ok = canAcceptDocumentDrop?(docDrag.id, folder.id) ?? true
            setDropTargetActive(ok)
            return UIDropProposal(operation: ok ? .move : .forbidden)
        }
        guard let draggedID = session.items.first?.localObject as? UUID,
              canAcceptDrop?(draggedID, folder.id) == true else {
            setDropTargetActive(false)
            return UIDropProposal(operation: .forbidden)
        }
        setDropTargetActive(true)
        return UIDropProposal(operation: .move)
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidExit session: UIDropSession) {
        setDropTargetActive(false)
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnd session: UIDropSession) {
        setDropTargetActive(false)
    }

    func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
        setDropTargetActive(false)
        if let batch = session.items.first?.localObject as? HomeDraggedBatch {
            HomePencilHaptics.confirmImpact(in: self)
            onDropBatch?(batch, folder.id)
            return
        }
        if let docDrag = session.items.first?.localObject as? HomeDraggedDocumentID {
            HomePencilHaptics.confirmImpact(in: self)
            onDropDocument?(docDrag.id, folder.id)
            return
        }
        guard let draggedID = session.items.first?.localObject as? UUID else { return }
        HomePencilHaptics.confirmImpact(in: self)
        onDropFolder?(draggedID, folder.id)
    }

    private func setDropTargetActive(_ active: Bool) {
        guard isDropTargetActive != active else { return }
        isDropTargetActive = active
        if active { HomePencilHaptics.hoverEntered(in: self) }
        updateIconAppearance(animated: true)
    }
}

extension HomeFolderCellView: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }
}

// MARK: - V189 (#18): Folder Action Menu Styled Like Editor Tab Menu (`RoundedActionButton` Groups)

final class HomeFolderActionMenuOverlay: UIView, UITextFieldDelegate {
    var onLiveRename: ((String) -> Void)?
    var onEdit: (() -> Void)?
    var onUnpack: (() -> Void)?
    var onMove: (() -> Void)?
    var onCopy: (() -> Void)?
    var onPaste: (() -> Void)?
    var onDelete: (() -> Void)?
    var onDismiss: (() -> Void)?

    var anchorRect: CGRect
    private let folder: HomeFolderItem
    private let hasChildren: Bool
    private let canPaste: Bool

    private let backdrop = UIView()
    private let bubble = AccessoryBubble(frame: .zero)
    private let titleField = UITextField()

    // Group 1: Ordner anpassen + Inhalte raus
    private let editButton = RoundedActionButton(frame: .zero)
    private let g1Divider = UIView()
    private let unpackButton = RoundedActionButton(frame: .zero)

    // Group 2: Bewegen + Kopieren + Einfügen
    private let moveButton = RoundedActionButton(frame: .zero)
    private let g2MoveDivider = UIView()
    private let copyButton = RoundedActionButton(frame: .zero)
    private let g2Divider = UIView()
    private let pasteButton = RoundedActionButton(frame: .zero)

    // Group 3: In den Papierkorb (destructive red)
    private let deleteButton = RoundedActionButton(frame: .zero)

    init(frame: CGRect, folder: HomeFolderItem, anchorRect: CGRect, hasChildren: Bool, canPaste: Bool) {
        self.folder = folder
        self.anchorRect = anchorRect
        self.hasChildren = hasChildren
        self.canPaste = canPaste
        super.init(frame: frame)
        backgroundColor = .clear

        backdrop.backgroundColor = .clear
        backdrop.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(dismissTapped)))
        addSubview(backdrop)

        bubble.clipsContentToBody = true
        bubble.prefersExactPointerPosition = true
        bubble.pointerEdge = .top
        bubble.contentView.isScrollEnabled = false
        addSubview(bubble)

        // Exact Editor Tab Menu inline title field
        titleField.text = folder.name
        titleField.placeholder = "Ordnername"
        titleField.font = AppTheme.futuraDemi(14.5)
        titleField.textColor = AppTheme.ink
        titleField.backgroundColor = AppTheme.hover
        titleField.layer.cornerRadius = 10
        titleField.layer.cornerCurve = .continuous
        titleField.layer.borderWidth = 0.7
        titleField.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 1))
        titleField.leftViewMode = .always
        titleField.clearButtonMode = .whileEditing
        titleField.returnKeyType = .done
        titleField.autocapitalizationType = .sentences
        titleField.delegate = self
        titleField.addTarget(self, action: #selector(titleEditingChanged), for: .editingChanged)
        bubble.contentView.addSubview(titleField)

        // Group 1: Ordner anpassen (`B02FolderGreen`) + Inhalte raus (`B02FolderExtractGreen`)
        editButton.setLabel("Ordner anpassen")
        editButton.setLeadingIcon(Self.scaledIcon("B02FolderGreen", fallback: "folder.badge.gearshape", color: AppTheme.penSelection, traits: traitCollection))
        editButton.usesFullPillCorners = true
        editButton.customCornerRadius = 22
        editButton.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        editButton.showsArrow = false
        editButton.addTarget(self, action: #selector(editTapped), for: .touchUpInside)
        bubble.contentView.addSubview(editButton)

        unpackButton.setLabel("Inhalte raus")
        unpackButton.setLeadingIcon(Self.scaledIcon("B02FolderExtractGreen", fallback: "folder.badge.minus", color: AppTheme.penSelection, traits: traitCollection))
        unpackButton.usesFullPillCorners = true
        unpackButton.customCornerRadius = 22
        unpackButton.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        unpackButton.showsArrow = false
        unpackButton.isEnabled = hasChildren
        unpackButton.alpha = hasChildren ? 1.0 : 0.42
        unpackButton.addTarget(self, action: #selector(unpackTapped), for: .touchUpInside)
        bubble.contentView.addSubview(unpackButton)

        g1Divider.backgroundColor = AppTheme.border
        g1Divider.isUserInteractionEnabled = false
        bubble.contentView.addSubview(g1Divider)

        // Group 2: Bewegen (`B04MoveBookGreen`) + Kopieren (`B01Copy`) + Einfügen (`B01Paste`)
        moveButton.setLabel("Bewegen")
        moveButton.setLeadingIcon(Self.scaledIcon("B04MoveBookGreen", fallback: "folder", color: AppTheme.penSelection, traits: traitCollection))
        moveButton.usesFullPillCorners = true
        moveButton.customCornerRadius = 22
        moveButton.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        moveButton.showsArrow = false
        moveButton.addTarget(self, action: #selector(moveTapped), for: .touchUpInside)
        bubble.contentView.addSubview(moveButton)

        g2MoveDivider.backgroundColor = AppTheme.border
        g2MoveDivider.isUserInteractionEnabled = false
        bubble.contentView.addSubview(g2MoveDivider)

        copyButton.setLabel("Kopieren")
        copyButton.setLeadingIcon(Self.scaledIcon("B01Copy", fallback: "doc.on.doc", color: AppTheme.penSelection, traits: traitCollection))
        copyButton.usesFullPillCorners = true
        copyButton.customCornerRadius = 22
        copyButton.layer.maskedCorners = []
        copyButton.showsArrow = false
        copyButton.addTarget(self, action: #selector(copyTapped), for: .touchUpInside)
        bubble.contentView.addSubview(copyButton)

        pasteButton.setLabel("Einfügen")
        pasteButton.setLeadingIcon(Self.scaledIcon("B01Paste", fallback: "doc.on.clipboard", color: AppTheme.penSelection, traits: traitCollection))
        pasteButton.usesFullPillCorners = true
        pasteButton.customCornerRadius = 22
        pasteButton.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        pasteButton.showsArrow = false
        pasteButton.isEnabled = canPaste
        pasteButton.alpha = canPaste ? 1.0 : 0.42
        pasteButton.addTarget(self, action: #selector(pasteTapped), for: .touchUpInside)
        bubble.contentView.addSubview(pasteButton)

        g2Divider.backgroundColor = AppTheme.border
        g2Divider.isUserInteractionEnabled = false
        bubble.contentView.addSubview(g2Divider)

        // Group 3: In den Papierkorb (red trash icon)
        deleteButton.setLabel("In den Papierkorb", destructive: true)
        deleteButton.setLeadingIcon(Self.scaledIcon("B01Delete", fallback: "trash", color: .systemRed, traits: traitCollection))
        deleteButton.usesFullPillCorners = true
        deleteButton.customCornerRadius = 22
        deleteButton.layer.maskedCorners = [
            .layerMinXMinYCorner, .layerMaxXMinYCorner,
            .layerMinXMaxYCorner, .layerMaxXMaxYCorner
        ]
        deleteButton.showsArrow = false
        deleteButton.addTarget(self, action: #selector(deleteTapped), for: .touchUpInside)
        bubble.contentView.addSubview(deleteButton)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.refreshBorderColors()
        }
        refreshBorderColors()
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:folder:anchorRect:hasChildren:canPaste:)") }

    private static func scaledIcon(_ assetName: String, fallback: String, color: UIColor, traits: UITraitCollection) -> UIImage? {
        let size: CGFloat = 20
        if let raw = UIImage(named: assetName, in: .module, compatibleWith: traits) {
            return UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { _ in
                raw.draw(in: CGRect(x: 0, y: 0, width: size, height: size))
            }.withRenderingMode(.alwaysOriginal)
        }
        return UIImage(systemName: fallback,
                       withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))?
            .withTintColor(color, renderingMode: .alwaysOriginal)
    }

    private func refreshBorderColors() {
        titleField.layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
        g1Divider.backgroundColor = AppTheme.border.resolvedColor(with: traitCollection)
        g2MoveDivider.backgroundColor = AppTheme.border.resolvedColor(with: traitCollection)
        g2Divider.backgroundColor = AppTheme.border.resolvedColor(with: traitCollection)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdrop.frame = bounds

        let popW: CGFloat = 264
        let pad: CGFloat = 12
        let listW = popW - pad * 2
        let rowH: CGFloat = 44
        let groupGap: CGFloat = 10
        let fieldH: CGFloat = 38
        let g1Y: CGFloat = 12 + fieldH + 10
        let g2Y: CGFloat = g1Y + rowH * 2 + groupGap
        let g3Y: CGFloat = g2Y + rowH * 3 + groupGap
        let bodyH: CGFloat = g3Y + rowH + 12
        let arrowH: CGFloat = 12
        let popH: CGFloat = bodyH + arrowH

        let spaceBelow = bounds.height - anchorRect.maxY - 16
        let showAbove = spaceBelow < popH && anchorRect.minY > popH + 16
        bubble.pointerEdge = showAbove ? .bottom : .top

        let x = max(14, min(bounds.width - popW - 14, round(anchorRect.midX - popW * 0.5)))
        let y: CGFloat = showAbove
            ? max(16, round(anchorRect.minY - popH - 6))
            : min(bounds.height - popH - 16, round(anchorRect.maxY + 6))
        bubble.pointerX = anchorRect.midX - x
        bubble.setAnchorSafeFrame(CGRect(x: x, y: y, width: popW, height: popH))
        bubble.layoutIfNeeded()
        bubble.contentView.contentSize = CGSize(width: popW, height: bodyH)

        titleField.frame = CGRect(x: pad, y: 12, width: listW, height: fieldH)
        editButton.setRestingFrame(CGRect(x: pad, y: g1Y, width: listW, height: rowH))
        unpackButton.setRestingFrame(CGRect(x: pad, y: g1Y + rowH, width: listW, height: rowH))
        // V191 (#11): Separators span edge-to-edge across the actual option width.
        g1Divider.frame = CGRect(x: pad, y: g1Y + rowH - 0.35, width: listW, height: 0.7)

        moveButton.setRestingFrame(CGRect(x: pad, y: g2Y, width: listW, height: rowH))
        g2MoveDivider.frame = CGRect(x: pad, y: g2Y + rowH - 0.35, width: listW, height: 0.7)
        copyButton.setRestingFrame(CGRect(x: pad, y: g2Y + rowH, width: listW, height: rowH))
        pasteButton.setRestingFrame(CGRect(x: pad, y: g2Y + rowH * 2, width: listW, height: rowH))
        g2Divider.frame = CGRect(x: pad, y: g2Y + rowH * 2 - 0.35, width: listW, height: 0.7)

        deleteButton.setRestingFrame(CGRect(x: pad, y: g3Y, width: listW, height: rowH))
    }

    func presentAnimated() {
        setNeedsLayout()
        layoutIfNeeded()
        bubble.pinAnimationToPointer()
        bubble.alpha = 0
        bubble.transform = CGAffineTransform(scaleX: 0.88, y: 0.88)
        UIView.animate(withDuration: 0.24, delay: 0,
                       usingSpringWithDamping: 0.88, initialSpringVelocity: 0.08,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.bubble.alpha = 1
            self.bubble.transform = .identity
        }
    }

    func dismissAnimated(completion: (() -> Void)? = nil) {
        endEditing(true)
        UIView.animate(withDuration: 0.15, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseIn]) {
            self.bubble.alpha = 0
            self.bubble.transform = CGAffineTransform(scaleX: 0.90, y: 0.90)
        } completion: { _ in
            self.removeFromSuperview()
            completion?()
        }
    }

    @objc private func titleEditingChanged() {
        if let txt = titleField.text, txt.count > HomeFolderItem.maxNameLength {
            titleField.text = String(txt.prefix(HomeFolderItem.maxNameLength))
        }
        let clean = HomeFolderStore.sanitizedName(titleField.text ?? "")
        if !clean.isEmpty {
            onLiveRename?(clean)
        }
    }

    func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
        let current = textField.text ?? ""
        guard let swiftRange = Range(range, in: current) else { return true }
        return current.replacingCharacters(in: swiftRange, with: string).count <= HomeFolderItem.maxNameLength
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        onDismiss?()
        return true
    }

    @objc private func editTapped() { HomePencilHaptics.tap(in: editButton); onEdit?() }
    @objc private func unpackTapped() { HomePencilHaptics.tap(in: unpackButton); onUnpack?() }
    @objc private func moveTapped() { HomePencilHaptics.tap(in: moveButton); onMove?() }
    @objc private func copyTapped() { HomePencilHaptics.tap(in: copyButton, strong: true); onCopy?() }
    @objc private func pasteTapped() { HomePencilHaptics.tap(in: pasteButton, strong: true); onPaste?() }
    @objc private func deleteTapped() { HomePencilHaptics.tap(in: deleteButton, strong: true); onDelete?() }
    @objc private func dismissTapped() { onDismiss?() }
}

// MARK: - V190 (#13): Notebook Drag Token, Home Notebook Card & Notebook Action Menu

final class HomeDraggedDocumentID {
    let id: UUID
    init(_ id: UUID) { self.id = id }
}

/// Interactive Home-screen notebook card visually aligned with `HomeFolderCellView`:
/// • Displays custom cover (if set) OR lazy cached page-1 thumbnail, ALWAYS with a crisp rightward shadow.
/// • Tapping the preview opens the notebook in the editor (with zoom transition from `previewHost`).
/// • Top-right favorite star shifted down & left, ~2× larger (`31 pt`), ZERO animation on toggle.
/// • Full-width lower tap region wrapping long names onto 2 lines + static-color downward chevron.
/// • Drag lifts the ENTIRE cell (preview + name + chevron together) into any folder or breadcrumb.
final class HomeNotebookCellView: UIView, UIDragInteractionDelegate {
    static let dragTypeIdentifier = "de.mertastudios.goodnotes.homenotebook.id"

    private(set) var document: HomeDocumentItem
    var onOpen: ((HomeDocumentItem, UIView) -> Void)?
    var onTapMenu: ((HomeDocumentItem, UIView) -> Void)?
    var onToggleFavorite: ((HomeDocumentItem) -> Void)?
    /// V191 (#12): Selection mode state, toggle callback, and batch drag hooks.
    var isSelectionMode: Bool = false {
        // V203 (#3b): entering/leaving selection mode shows every badge at once — the
        // per-cell spring bounce made the whole grid flicker ("Beim Öffnen flackert die
        // Auswahl noch immer ... sie soll bleiben"). Toggling a single selection keeps
        // its bounce via `isMultiSelected`.
        didSet { updateSelectionBadge(animated: false) }
    }
    var isMultiSelected: Bool = false {
        didSet { updateSelectionBadge(animated: true) }
    }
    var onToggleSelect: ((HomeDocumentItem) -> Void)?
    var makeMultiDragItems: ((HomeDocumentItem, UIDragSession) -> [UIDragItem]?)?
    var onMultiDragSessionChanged: ((Bool) -> Void)?

    private let previewHighlightView = UIView()
    private let previewTapControl = UIControl()
    let previewShadowHost = UIView()
    private let pageEdgeDepthLayer = CALayer()
    private let previewClipView = UIView()
    private let previewImageView = UIImageView()
    // V198 (#5f): darkens the cover on click (no size change).
    private let previewDimView = UIView()
    private let placeholderSpinner = UIActivityIndicatorView(style: .medium)

    private let favoriteButton = UIButton(type: .custom)
    private let favoriteIconView = UIImageView()
    private let selectBadgeView = UIImageView()
    // V199 (#6f): checked state uses the EXACT Mehr-Vorlagen checkmark design.
    private let selectionCheckBadge = SelectionCircleBadge()

    private let metaControl = UIControl()
    private let nameLabel = UILabel()
    private let chevronImageView = UIImageView()

    private var isPreviewHovered = false
    private var isPreviewPressed = false
    // V199 (#5a): ONE clear grey press background over the whole item — instant on touch-down.
    private let cellPressOverlay = UIView()
    private var isMetaHovered = false
    private var isMetaPressed = false
    /// V204 (#2a): die Meta-Markierung (Pfeil+Name) bleibt nach dem Tippen sichtbar —
    /// bei Finger UND Apple Pencil — und geht erst beim Wegtippen (Menü zu) weg.
    private var metaMarkPinned = false
    private var loadedRevision: UInt64 = 0
    private var loadedHasCover: Bool = false

    init(document: HomeDocumentItem) {
        self.document = document
        super.init(frame: .zero)
        backgroundColor = .clear
        clipsToBounds = false

        previewHighlightView.layer.cornerRadius = 18
        previewHighlightView.layer.cornerCurve = .continuous
        previewHighlightView.isUserInteractionEnabled = false
        previewHighlightView.backgroundColor = .clear
        addSubview(previewHighlightView)

        previewTapControl.backgroundColor = .clear
        previewTapControl.addTarget(self, action: #selector(previewTouchDown), for: [.touchDown, .touchDragEnter])
        previewTapControl.addTarget(self, action: #selector(previewTouchUp), for: [.touchUpOutside, .touchCancel, .touchDragExit])
        previewTapControl.addTarget(self, action: #selector(previewTapped), for: .touchUpInside)
        previewTapControl.addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handlePreviewHover(_:))))
        previewTapControl.accessibilityLabel = "Notizbuch \(document.name)"
        addSubview(previewTapControl)

        // Subtle stacked page thickness peek along the right edge
        pageEdgeDepthLayer.cornerCurve = .continuous
        pageEdgeDepthLayer.cornerRadius = 7
        previewShadowHost.layer.addSublayer(pageEdgeDepthLayer)

        previewShadowHost.backgroundColor = .clear
        previewShadowHost.clipsToBounds = false
        previewShadowHost.isUserInteractionEnabled = true
        previewShadowHost.layer.shadowColor = UIColor.black.cgColor
        // V190 (#13): Every notebook card always casts a refined shadow toward the RIGHT.
        previewShadowHost.layer.shadowOffset = CGSize(width: 7.5, height: 3.5)
        previewShadowHost.layer.shadowRadius = 8.5
        previewShadowHost.layer.shadowOpacity = 0.24

        let tapPrev = UITapGestureRecognizer(target: self, action: #selector(previewTapped))
        let pressPrev = UILongPressGestureRecognizer(target: self, action: #selector(handlePreviewPress(_:)))
        pressPrev.minimumPressDuration = 0.0
        pressPrev.cancelsTouchesInView = false
        pressPrev.delegate = self
        previewShadowHost.addGestureRecognizer(tapPrev)
        previewShadowHost.addGestureRecognizer(pressPrev)
        previewShadowHost.addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handlePreviewHover(_:))))
        let drag = UIDragInteraction(delegate: self)
        drag.isEnabled = true
        previewShadowHost.addInteraction(drag)
        cellPressOverlay.isUserInteractionEnabled = false
        cellPressOverlay.alpha = 0
        cellPressOverlay.layer.cornerRadius = 14
        cellPressOverlay.layer.cornerCurve = .continuous
        cellPressOverlay.backgroundColor = UIColor.black.withAlphaComponent(0.11)
        addSubview(cellPressOverlay)
        previewTapControl.addSubview(previewShadowHost)

        previewClipView.backgroundColor = .white
        previewClipView.layer.cornerRadius = 8.5
        previewClipView.layer.cornerCurve = .continuous
        // V198 (#5a): the notebook preview is rounded ONLY top-right + bottom-right (left
        // corners square — like a book spine); the right shadow stays rounded (untouched).
        previewClipView.layer.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        previewClipView.clipsToBounds = true
        previewClipView.layer.borderWidth = 0.65
        previewClipView.isUserInteractionEnabled = false
        previewShadowHost.addSubview(previewClipView)

        previewImageView.contentMode = .scaleAspectFill
        previewImageView.clipsToBounds = true
        previewImageView.isUserInteractionEnabled = false
        previewClipView.addSubview(previewImageView)

        // V198 (#5f): press darkens the cover image itself (no size change anywhere on click).
        previewDimView.backgroundColor = .black
        previewDimView.alpha = 0
        previewDimView.isUserInteractionEnabled = false
        previewClipView.addSubview(previewDimView)

        placeholderSpinner.hidesWhenStopped = true
        placeholderSpinner.isUserInteractionEnabled = false
        previewClipView.addSubview(placeholderSpinner)

        // Favorite star — ~2× larger, shifted down & left, ZERO hover/tap animation! (V191 #7)
        favoriteButton.backgroundColor = .clear
        favoriteButton.accessibilityLabel = document.isFavorite ? "Aus Favoriten entfernen" : "Zu Favoriten hinzufügen"
        favoriteButton.addTarget(self, action: #selector(favoriteTapped), for: .touchUpInside)
        favoriteIconView.contentMode = .scaleAspectFit
        favoriteIconView.isUserInteractionEnabled = false
        favoriteButton.addSubview(favoriteIconView)
        addSubview(favoriteButton)

        selectBadgeView.contentMode = .scaleAspectFit
        selectBadgeView.isUserInteractionEnabled = false
        selectBadgeView.isHidden = true
        addSubview(selectBadgeView)
        selectionCheckBadge.browseSelectedStyle = true
        selectionCheckBadge.isUserInteractionEnabled = false
        selectionCheckBadge.isHidden = true
        addSubview(selectionCheckBadge)

        // Full-width lower tap region (name + static-color downward chevron)
        metaControl.layer.cornerRadius = 10
        metaControl.layer.cornerCurve = .continuous
        metaControl.backgroundColor = .clear
        metaControl.addTarget(self, action: #selector(metaTouchDown), for: [.touchDown, .touchDragEnter])
        metaControl.addTarget(self, action: #selector(metaTouchUp), for: [.touchUpOutside, .touchCancel, .touchDragExit])
        metaControl.addTarget(self, action: #selector(metaTapped), for: .touchUpInside)
        metaControl.addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleMetaHover(_:))))
        metaControl.accessibilityLabel = "Optionen für \(document.name)"
        addSubview(metaControl)

        nameLabel.text = document.name
        nameLabel.font = AppTheme.futuraDemi(13.5)
        nameLabel.textAlignment = .center
        nameLabel.numberOfLines = 2
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.isUserInteractionEnabled = false
        metaControl.addSubview(nameLabel)

        let chevCfg = UIImage.SymbolConfiguration(pointSize: 10.5, weight: .light)
        chevronImageView.image = UIImage(systemName: "chevron.down", withConfiguration: chevCfg)?.withRenderingMode(.alwaysTemplate)
        chevronImageView.contentMode = .scaleAspectFit
        chevronImageView.isUserInteractionEnabled = false
        metaControl.addSubview(chevronImageView)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.refreshTheme()
        }
        refreshTheme()
        requestThumbnailIfNeeded(force: true)
    }

    required init?(coder: NSCoder) { fatalError("Use init(document:)") }

    func configure(with updated: HomeDocumentItem) {
        let needsThumb = (updated.id != document.id) ||
            (updated.contentRevision != loadedRevision) ||
            (updated.hasCover != loadedHasCover) ||
            (previewImageView.image == nil)
        let aspectChanged = abs(updated.previewAspectRatio - document.previewAspectRatio) > 0.01
        self.document = updated
        nameLabel.text = updated.name
        previewTapControl.accessibilityLabel = "Notizbuch \(updated.name)"
        metaControl.accessibilityLabel = "Optionen für \(updated.name)"
        favoriteButton.accessibilityLabel = updated.isFavorite ? "Aus Favoriten entfernen" : "Zu Favoriten hinzufügen"
        UIView.performWithoutAnimation {
            self.favoriteIconView.transform = .identity
            self.refreshFavoriteArtwork()
        }
        if aspectChanged {
            setNeedsLayout()
        }
        if needsThumb {
            requestThumbnailIfNeeded(force: false)
        }
        setNeedsLayout()
    }

    func requestThumbnailIfNeeded(force: Bool) {
        let rev = document.contentRevision
        let hasCover = document.hasCover
        if let cached = DocumentLibraryStore.shared.cachedThumbnail(for: document) {
            previewImageView.image = cached
            loadedRevision = rev
            loadedHasCover = hasCover
            placeholderSpinner.stopAnimating()
            // V201 (#3b): the cached path used to keep the star computed from the OLD
            // placeholder image (white star on white cover / black on black).
            refreshFavoriteArtwork()
            return
        }
        if !force && loadedRevision == rev && loadedHasCover == hasCover && previewImageView.image != nil {
            return
        }
        if previewImageView.image == nil {
            placeholderSpinner.startAnimating()
        }
        DocumentLibraryStore.shared.loadThumbnail(for: document) { [weak self] docID, image in
            guard let self, self.document.id == docID else { return }
            self.placeholderSpinner.stopAnimating()
            if let image {
                self.previewImageView.image = image
                self.loadedRevision = rev
                self.loadedHasCover = hasCover
                // V199 (#5d): re-evaluate the favorite star against the real cover now.
                self.refreshFavoriteArtwork()
            }
        }
    }

    func refreshTheme() {
        let dark = traitCollection.userInterfaceStyle == .dark
        nameLabel.textColor = AppTheme.ink.resolvedColor(with: traitCollection)
        chevronImageView.tintColor = AppTheme.muted.resolvedColor(with: traitCollection)
        previewClipView.layer.borderColor = (dark ? UIColor.white : UIColor.black)
            .withAlphaComponent(dark ? 0.16 : 0.12).cgColor
        pageEdgeDepthLayer.backgroundColor = (dark
            ? UIColor(white: 0.28, alpha: 0.90)
            : UIColor(white: 0.90, alpha: 0.95)).cgColor
        previewShadowHost.layer.shadowOpacity = dark ? 0.48 : 0.25
        placeholderSpinner.color = UIColor.systemGray
        refreshFavoriteArtwork()
        updateSelectionBadge(animated: false)
        updatePreviewAppearance(animated: false)
        updateMetaAppearance(animated: false)
    }

    private func refreshFavoriteArtwork() {
        // V199 (#5d): the star adapts to the ACTUAL cover background (thumbnail brightness)
        // — explicitly NOT the iPad's dark/light mode.
        // V201 (#3b): measured in the star's own top-right backdrop REGION (a mostly white
        // cover with a dark left column used to flip the star white on white), and blended
        // with the menu overlay's REAL dim factor while any menu is open (#3a).
        var lum = Self.starBackdropLuminance(previewImageView.image) ?? 0.92
        if menuOverlayDimmed {
            lum *= max(0, 1 - menuOverlayDimAlpha)
        }
        let onDark = lum < 0.36
        if document.isFavorite {
            favoriteIconView.image = BlattwerkArtwork.fixed("B02FavoriteStarYellow", traits: traitCollection)
                ?? UIImage(systemName: "star.fill")?.withTintColor(.systemYellow, renderingMode: .alwaysOriginal)
            favoriteIconView.alpha = 1.0
        } else {
            let name = onDark ? "B02FavoriteStarOpenWhite" : "B02FavoriteStarOpenBlack"
            favoriteIconView.image = BlattwerkArtwork.fixed(name, traits: traitCollection)
                ?? UIImage(systemName: "star")?.withTintColor(onDark ? .white : .black, renderingMode: .alwaysOriginal)
            favoriteIconView.alpha = 0.56
        }
        // V201 (#3b): contrast halo — never invisible on a matching background.
        favoriteIconView.layer.shadowColor = (onDark ? UIColor.white : UIColor.black).cgColor
        favoriteIconView.layer.shadowOpacity = 0.6
        favoriteIconView.layer.shadowRadius = 2.2
        favoriteIconView.layer.shadowOffset = .zero
        favoriteIconView.layer.masksToBounds = false
    }

    /// V201 (#3a): menu/dim overlay state (see HomeFolderCellView).
    var menuOverlayDimmed: Bool = false
    var menuOverlayDimAlpha: CGFloat = 0.42
    func applyMenuOverlayDimming(_ dimmed: Bool, dimAlpha: CGFloat) {
        menuOverlayDimmed = dimmed
        menuOverlayDimAlpha = dimAlpha
        refreshFavoriteArtwork()
    }

    /// V201 (#3b): average luminance (0...1) of the star's ACTUAL top-right backdrop region.
    /// Drawn into an explicit-RGBA 1×1 bitmap (channel order is guaranteed, the V199
    /// renderer-byte-order guess was fragile) — a whole-image average misclassified covers
    /// with mixed brightness ("weißer Stern auf weißem Grund").
    private static func starBackdropLuminance(_ image: UIImage?) -> CGFloat? {
        guard let image, image.size.width > 0, image.size.height > 0 else { return nil }
        let size = image.size
        let crop = CGRect(x: size.width * 0.68, y: 0,
                          width: size.width * 0.32, height: size.height * 0.30)
        var pixel: [UInt8] = [0, 0, 0, 255]
        let cs = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let ctx = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8,
                                  bytesPerRow: 4, space: cs, bitmapInfo: bitmapInfo.rawValue),
              let cg = image.cgImage else { return nil }
        let s = 1.0 / max(1, max(crop.width, crop.height))
        ctx.scaleBy(x: s, y: s)
        ctx.translateBy(x: -crop.minX, y: -crop.minY)
        ctx.interpolationQuality = .low
        ctx.draw(cg, in: CGRect(origin: .zero, size: size))
        let r = CGFloat(pixel[0]) / 255
        let g = CGFloat(pixel[1]) / 255
        let b = CGFloat(pixel[2]) / 255
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    private func updateSelectionBadge(animated: Bool) {
        favoriteButton.isHidden = isSelectionMode
        selectBadgeView.isHidden = !isSelectionMode || isMultiSelected
        // V199 (#6f): checked state = the exact Mehr-Vorlagen checkmark design.
        selectionCheckBadge.isHidden = !(isSelectionMode && isMultiSelected)
        selectionCheckBadge.isChecked = isSelectionMode && isMultiSelected
        if isSelectionMode {
            let cfg = UIImage.SymbolConfiguration(pointSize: 25, weight: .bold)
            if isMultiSelected {
            } else {
                let dark = traitCollection.userInterfaceStyle == .dark
                selectBadgeView.image = UIImage(systemName: "circle", withConfiguration: cfg)?
                    .withTintColor(dark ? UIColor.white.withAlphaComponent(0.75) : UIColor.black.withAlphaComponent(0.38),
                                   renderingMode: .alwaysOriginal)
                selectBadgeView.layer.shadowOpacity = 0
            }
            if animated {
                selectBadgeView.transform = CGAffineTransform(scaleX: 0.78, y: 0.78)
                UIView.animate(withDuration: 0.22, delay: 0,
                               usingSpringWithDamping: 0.68, initialSpringVelocity: 0.2,
                               options: [.beginFromCurrentState, .allowUserInteraction]) {
                    self.selectBadgeView.transform = .identity
                }
            }
        }
        updatePreviewAppearance(animated: animated)
    }

    /// V191 (#12): Rich springy finger tap/press animation on notebook cards.
    // V198 (#5e/#5f): ONE unified hover box around everything that belongs together (cover
    // preview + name + down chevron) — hover on any part lights the whole cell. Clicking
    // darkens (background strongly, cover and preview image too) and NEVER changes any size.
    private func updatePreviewAppearance(animated: Bool) {
        let dark = traitCollection.userInterfaceStyle == .dark
        let cellHovered = isPreviewHovered || isMetaHovered
        let pressed = isPreviewPressed || isMetaPressed
        let bg: UIColor
        if pressed {
            bg = (dark ? UIColor.white : UIColor.black).withAlphaComponent(dark ? 0.26 : 0.20)
        } else if isSelectionMode && isMultiSelected {
            bg = AppTheme.penSelection.withAlphaComponent(dark ? 0.24 : 0.14)
        } else if cellHovered {
            bg = (dark ? UIColor.white : UIColor.black).withAlphaComponent(dark ? 0.10 : 0.06)
        } else {
            bg = .clear
        }
        let dimAlpha: CGFloat = pressed ? 0.22 : 0
        let apply = {
            self.previewHighlightView.backgroundColor = bg
            self.previewShadowHost.transform = .identity // V198 (#5f): NEVER scale on click/hover!
            self.previewDimView.alpha = dimAlpha
        }
        if animated {
            UIView.animate(withDuration: 0.16, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: apply)
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            apply()
            CATransaction.commit()
        }
    }

    private func updateMetaAppearance(animated: Bool) {
        // V198 (#5e): the meta row has NO hover/press box of its own — the unified cell box
        // (`previewHighlightView`) covers everything. V190 (#9): chevron color never changes.
        let chevronTint = AppTheme.muted.resolvedColor(with: traitCollection)
        let apply = {
            self.metaControl.backgroundColor = .clear
            self.chevronImageView.tintColor = chevronTint
        }
        if animated {
            UIView.animate(withDuration: 0.12, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: apply)
        } else {
            apply()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let h = bounds.height
        guard w > 16, h > 16 else { return }

        let padTop: CGFloat = 6
        let previewAreaH = max(62, floor(h * 0.60))
        let maxW = max(44, w - 26)
        let maxH = previewAreaH
        let aspect = document.previewAspectRatio // H / W
        var cardW = maxW
        var cardH = cardW * aspect
        if cardH > maxH {
            cardH = maxH
            cardW = cardH / aspect
        }
        cardW = max(40, round(cardW))
        cardH = max(40, round(cardH))
        let cardX = round((w - cardW) * 0.5) - 1.5
        let cardY = padTop + (previewAreaH - cardH) // align bottom edges cleanly with sibling cards!

        previewTapControl.frame = CGRect(x: 4, y: 2, width: w - 8, height: padTop + previewAreaH + 2)
        // V198 (#5e): the unified hover box surrounds EVERYTHING that belongs together —
        // cover preview, name and down chevron — one single highlight for the whole cell.
        previewHighlightView.frame = CGRect(x: 2, y: 2, width: w - 4, height: h - 4)
        let localCenter = CGPoint(
            x: cardX - previewTapControl.frame.minX + cardW * 0.5,
            y: cardY - previewTapControl.frame.minY + cardH * 0.5
        )
        previewShadowHost.bounds = CGRect(x: 0, y: 0, width: cardW, height: cardH)
        previewShadowHost.center = localCenter
        previewShadowHost.layer.shadowPath = UIBezierPath(
            roundedRect: CGRect(x: 2, y: 1, width: cardW + 2.5, height: cardH - 1),
            cornerRadius: 8.5
        ).cgPath
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pageEdgeDepthLayer.frame = CGRect(x: cardW - 5, y: 3, width: 7.5, height: max(12, cardH - 6))
        CATransaction.commit()
        previewClipView.frame = previewShadowHost.bounds
        previewImageView.frame = previewClipView.bounds
        previewDimView.frame = previewClipView.bounds
        placeholderSpinner.center = CGPoint(x: cardW * 0.5, y: cardH * 0.5)

        // V199 (#5e): favorite star with a bit MORE distance to the top-right corner.
        let starBtnSide: CGFloat = 28
        let starIconSide: CGFloat = 24
        let starX = max(2, min(w - starBtnSide - 6, cardX + cardW - starBtnSide - 2))
        let starY = max(4, cardY + 2)
        favoriteButton.frame = CGRect(x: starX, y: starY, width: starBtnSide, height: starBtnSide)
        favoriteIconView.transform = .identity
        favoriteIconView.frame = CGRect(
            x: round((starBtnSide - starIconSide) * 0.5),
            y: round((starBtnSide - starIconSide) * 0.5),
            width: starIconSide,
            height: starIconSide
        )
        // V200 (#5g) / V201 (#3h): multi-select badges sit INSIDE the sheet (Blatt) at
        // its bottom center ("unten in das Blatt, nicht unter dem Namen").
        let selectBadgeSide: CGFloat = 30
        let selectBadgeFrame = CGRect(x: cardX + (cardW - selectBadgeSide) * 0.5,
                                      y: cardY + cardH - selectBadgeSide - 7,
                                      width: selectBadgeSide, height: selectBadgeSide)
        selectBadgeView.frame = selectBadgeFrame
        selectionCheckBadge.frame = selectBadgeFrame

        // Full-width lower tap region across the entire card width
        let metaTop = padTop + previewAreaH + 8
        let fullMetaW = max(48, w - 4)
        let chevronW: CGFloat = 12
        let chevronGap: CGFloat = 4
        let padMetaX: CGFloat = 8
        let maxTextW = max(32, fullMetaW - padMetaX * 2 - chevronW - chevronGap)
        let fit = nameLabel.sizeThatFits(CGSize(width: maxTextW, height: 39))
        let textW = min(maxTextW, ceil(fit.width))
        let textH = min(38, max(17, ceil(fit.height)))
        let metaH = max(30, min(h - metaTop - 1, textH + 8))
        // V201 (#3g): name/„Notizbuch“/chevron are vertically CENTERED in the free band
        // below the cover — they used to sit too high right under the artwork.
        let metaY = min(h - metaH - 1, metaTop + max(0, ((h - metaTop) - metaH) * 0.5))
        metaControl.frame = CGRect(
            x: round((w - fullMetaW) * 0.5),
            y: round(metaY),
            width: fullMetaW,
            height: metaH
        )
        let groupW = textW + chevronGap + chevronW
        let groupStartX = round((fullMetaW - groupW) * 0.5)
        nameLabel.frame = CGRect(
            x: groupStartX,
            y: round((metaH - textH) * 0.5),
            width: textW,
            height: textH
        )
        chevronImageView.frame = CGRect(
            x: nameLabel.frame.maxX + chevronGap,
            y: round((metaH - 11) * 0.5) + 0.5,
            width: chevronW,
            height: 11
        )
    }

    // V198 (#5e): hover/press on ANY part of the cell drives the ONE unified box — every
    // handler refreshes both halves of the shared appearance state.
    private func refreshUnifiedAppearance(animated: Bool) {
        updatePreviewAppearance(animated: animated)
        updateMetaAppearance(animated: animated)
        // V199 (#5a): clear grey press background — instant on press-down, instant off on tap.
        let pressed = isPreviewPressed || isMetaPressed
        let apply = { self.cellPressOverlay.alpha = pressed ? 1 : 0 }
        if animated && !pressed {
            // V200 (#5b): SMOOTH fade-out (0.16 s) instead of the 1 ms flicker.
            UIView.animate(withDuration: 0.16, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction], animations: apply)
        } else {
            apply()
        }
    }

    /// V199 (#5b): clear any lingering press state immediately.
    func clearPressedState() {
        pressFadeWork?.cancel()
        isPreviewPressed = false
        isMetaPressed = false
        metaMarkPinned = false
        cellPressOverlay.alpha = 0
        // V204 (#2a): Refresh nicht vergessen — sonst bleibt der Meta-Hintergrund stehen.
        refreshUnifiedAppearance(animated: true)
    }

    /// V200 (#5c): the press background STAYS until the document is open (smooth fade after
    /// the open transition) — V199 cleared it instantly on tap (user-reversed).
    private var pressFadeWork: DispatchWorkItem?
    fileprivate func schedulePressFade(after delay: TimeInterval) {
        pressFadeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.isPreviewPressed = false
            self.isMetaPressed = false
            self.metaMarkPinned = false
            UIView.animate(withDuration: 0.16, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.cellPressOverlay.alpha = 0
            }
            self.refreshUnifiedAppearance(animated: true)
        }
        pressFadeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
    @objc private func previewTouchDown() {
        isPreviewPressed = true
        refreshUnifiedAppearance(animated: false)
    }
    @objc private func previewTouchUp() {
        isPreviewPressed = false
        refreshUnifiedAppearance(animated: true)
    }
    @objc private func handlePreviewPress(_ g: UILongPressGestureRecognizer) {
        switch g.state {
        case .began:
            isPreviewPressed = true
            refreshUnifiedAppearance(animated: false)
        case .ended, .cancelled, .failed:
            isPreviewPressed = false
            refreshUnifiedAppearance(animated: true)
        default:
            break
        }
    }
    @objc private func previewTapped() {
        // V200 (#5c) — V199-UMKEHRUNG: the press background STAYS until the document is open
        // ("Der Klick Hintergrund soll da bleiben bis das Dokument offen ist"). Safety fade
        // after the open transition completes. Selection toggles just fade shortly after.
        schedulePressFade(after: isSelectionMode ? 0.22 : 1.4)
        HomePencilHaptics.tap(in: previewShadowHost)
        if isSelectionMode {
            onToggleSelect?(document)
        } else {
            onOpen?(document, previewShadowHost)
        }
    }
    @objc private func handlePreviewHover(_ g: UIHoverGestureRecognizer) {
        let now = (g.state == .began || g.state == .changed)
        if now && !isPreviewHovered { HomePencilHaptics.hoverEntered(in: previewShadowHost) }
        isPreviewHovered = now
        refreshUnifiedAppearance(animated: true)
    }
    @objc private func metaTouchDown() {
        isMetaPressed = true
        refreshUnifiedAppearance(animated: false)
    }
    @objc private func metaTouchUp() {
        // V204 (#2a): gepinnte Markierung überlebt touchUp/Cancel (auch Apple Pencil).
        guard !metaMarkPinned else { return }
        isMetaPressed = false
        refreshUnifiedAppearance(animated: true)
    }
    @objc private func metaTapped() {
        // V204 (#2a): Markierung bleibt nach dem Tippen sichtbar — erst Wegtippen löscht.
        HomePencilHaptics.tap(in: metaControl)
        if isSelectionMode {
            schedulePressFade(after: 0.22)
            onToggleSelect?(document)
            return
        }
        metaMarkPinned = true
        isMetaPressed = true
        refreshUnifiedAppearance(animated: true)
        // V190 (#15): Anchor to ENTIRE cell so menu sits ABOVE or BELOW, never over the name!
        onTapMenu?(document, self)
    }
    @objc private func handleMetaHover(_ g: UIHoverGestureRecognizer) {
        let now = (g.state == .began || g.state == .changed)
        if now && !isMetaHovered { HomePencilHaptics.hoverEntered(in: metaControl) }
        isMetaHovered = now
        refreshUnifiedAppearance(animated: true)
    }
    @objc private func favoriteTapped() {
        guard !isSelectionMode else { onToggleSelect?(document); return }
        HomePencilHaptics.tap(in: favoriteButton, strong: !document.isFavorite)
        favoriteIconView.layer.removeAllAnimations()
        favoriteIconView.transform = .identity
        onToggleFavorite?(document)
    }

    // MARK: - UIDragInteractionDelegate (Lifts ENTIRE cell or selected batch!)

    func dragInteraction(_ interaction: UIDragInteraction, itemsForBeginning session: UIDragSession) -> [UIDragItem] {
        isPreviewPressed = false
        updatePreviewAppearance(animated: false)
        if isSelectionMode {
            guard isMultiSelected, let multi = makeMultiDragItems?(document, session), !multi.isEmpty else {
                return []
            }
            HomePencilHaptics.tap(in: previewShadowHost, strong: true)
            return multi
        }
        HomePencilHaptics.tap(in: previewShadowHost, strong: true)
        let provider = NSItemProvider()
        let idData = Data(document.id.uuidString.utf8)
        provider.registerDataRepresentation(forTypeIdentifier: Self.dragTypeIdentifier, visibility: .ownProcess) { completion in
            completion(idData, nil)
            return nil
        }
        let item = UIDragItem(itemProvider: provider)
        item.localObject = HomeDraggedDocumentID(document.id)
        return [item]
    }

    func dragInteraction(_ interaction: UIDragInteraction, previewForLifting item: UIDragItem, session: UIDragSession) -> UITargetedDragPreview? {
        if item.previewProvider != nil { return nil }
        // V200 (#5e): OWN lift look — soft rounded silhouette with a real shadow instead of
        // Apple's default lift-ghost.
        let params = UIDragPreviewParameters()
        params.backgroundColor = .clear
        let r = bounds.insetBy(dx: -4, dy: -4)
        params.visiblePath = UIBezierPath(roundedRect: r, cornerRadius: 18)
        params.shadowPath = UIBezierPath(roundedRect: r, cornerRadius: 18)
        return UITargetedDragPreview(view: self, parameters: params)
    }

    func dragInteraction(_ interaction: UIDragInteraction, sessionWillBegin session: UIDragSession) {
        if isSelectionMode { onMultiDragSessionChanged?(true) }
        UIView.animate(withDuration: 0.14) { self.alpha = 0.28 }
    }

    func dragInteraction(_ interaction: UIDragInteraction, session: UIDragSession, didEndWith operation: UIDropOperation) {
        if isSelectionMode { onMultiDragSessionChanged?(false) }
        UIView.animate(withDuration: 0.18) { self.alpha = 1.0 }
    }
}

extension HomeNotebookCellView: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }
}

/// V190 (#13/#15): Popover action menu for Home notebooks positioned ABOVE or BELOW the entire card
/// (never over the name): Inline Name, Exportieren, Kopieren, Einfügen, In den Papierkorb.
final class HomeNotebookActionMenuOverlay: UIView, UITextFieldDelegate {
    var onLiveRename: ((String) -> Void)?
    /// V203 (#5d): "In neuem Fenster öffnen" — real iPadOS multi-window.
    var onOpenInNewWindow: (() -> Void)?
    var onExport: (() -> Void)?
    var onMove: (() -> Void)?
    var onCopy: (() -> Void)?
    var onPaste: (() -> Void)?
    var onDelete: (() -> Void)?
    var onDismiss: (() -> Void)?

    var anchorRect: CGRect
    private let backdropButton = UIControl()
    private let bubble = AccessoryBubble(frame: .zero)
    private let titleField = UITextField()
    private let newWindowButton = RoundedActionButton(frame: .zero)
    private let exportButton = RoundedActionButton(frame: .zero)
    private let g1Divider = UIView()
    private let moveButton = RoundedActionButton(frame: .zero)
    private let g2MoveDivider = UIView()
    private let copyButton = RoundedActionButton(frame: .zero)
    private let pasteButton = RoundedActionButton(frame: .zero)
    private let g2Divider = UIView()
    private let deleteButton = RoundedActionButton(frame: .zero)
    private let canPaste: Bool

    init(frame: CGRect, document: HomeDocumentItem, anchorRect: CGRect, canPaste: Bool) {
        self.anchorRect = anchorRect
        self.canPaste = canPaste
        super.init(frame: frame)
        backgroundColor = .clear

        backdropButton.backgroundColor = .clear
        backdropButton.addTarget(self, action: #selector(dismissTapped), for: .touchUpInside)
        addSubview(backdropButton)

        bubble.clipsToBounds = false
        bubble.contentView.isScrollEnabled = false
        addSubview(bubble)

        titleField.text = document.name
        titleField.placeholder = "Name"
        titleField.font = AppTheme.futuraDemi(15)
        titleField.textAlignment = .left
        titleField.borderStyle = .none
        titleField.layer.cornerRadius = 11
        titleField.layer.cornerCurve = .continuous
        titleField.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 12, height: 1))
        titleField.leftViewMode = .always
        titleField.clearButtonMode = .whileEditing
        titleField.returnKeyType = .done
        titleField.delegate = self
        titleField.addTarget(self, action: #selector(titleEditingChanged), for: .editingChanged)
        bubble.contentView.addSubview(titleField)

        let symCfg = UIImage.SymbolConfiguration(pointSize: 16.5, weight: .medium)
        let green = AppTheme.penSelection

        // V191 (#18): Real Blattwerk icons across the entire Home notebook dropdown menu.
        let expIcon = BlattwerkArtwork.fixed("B02ExportGreen", traits: traitCollection)
            ?? UIImage(systemName: "square.and.arrow.up", withConfiguration: symCfg)?.withTintColor(green, renderingMode: .alwaysOriginal)
        // V197 (#6): "Dokument anpassen" was removed — the title is edited directly in the text
        // field at the top of this menu ("mach den Titel richtig den man in der Textbox bearbeiten
        // kann. Mach es wie bei Ordnern"), so the extra window duplicated nothing but confusion.
        // V203 (#5d): "In neuem Fenster öffnen" — top row of the first group.
        let nwIcon = BlattwerkArtwork.fixed("B01OpenInNewWindowGreen", traits: traitCollection)
            ?? UIImage(systemName: "macwindow.badge.plus", withConfiguration: symCfg)?
                .withTintColor(green, renderingMode: .alwaysOriginal)
        configureRow(newWindowButton, title: "In neuem Fenster öffnen", icon: nwIcon,
                     corners: [.layerMinXMinYCorner, .layerMaxXMinYCorner], radius: 13)
        newWindowButton.addTarget(self, action: #selector(newWindowTapped), for: .touchUpInside)
        bubble.contentView.addSubview(newWindowButton)
        configureRow(exportButton, title: "Exportieren", icon: expIcon,
                     corners: [.layerMinXMaxYCorner, .layerMaxXMaxYCorner], radius: 13)
        exportButton.addTarget(self, action: #selector(exportTapped), for: .touchUpInside)
        bubble.contentView.addSubview(exportButton)
        bubble.contentView.addSubview(g1Divider)

        // V191 (#14): "Bewegen" with B04MoveBookGreen
        let moveIcon = BlattwerkArtwork.fixed("B04MoveBookGreen", traits: traitCollection)
            ?? UIImage(systemName: "folder", withConfiguration: symCfg)?.withTintColor(green, renderingMode: .alwaysOriginal)
        configureRow(moveButton, title: "Bewegen", icon: moveIcon,
                     corners: [.layerMinXMinYCorner, .layerMaxXMinYCorner], radius: 13)
        moveButton.addTarget(self, action: #selector(moveTapped), for: .touchUpInside)
        bubble.contentView.addSubview(moveButton)
        bubble.contentView.addSubview(g2MoveDivider)

        let copyIcon = BlattwerkArtwork.fixed("B01Copy", traits: traitCollection)
            ?? UIImage(systemName: "doc.on.doc", withConfiguration: symCfg)?.withTintColor(green, renderingMode: .alwaysOriginal)
        configureRow(copyButton, title: "Kopieren", icon: copyIcon,
                     corners: [], radius: 13)
        copyButton.addTarget(self, action: #selector(copyTapped), for: .touchUpInside)
        bubble.contentView.addSubview(copyButton)

        let pasteIcon = BlattwerkArtwork.fixed("B01Paste", traits: traitCollection)
            ?? UIImage(systemName: "doc.on.clipboard", withConfiguration: symCfg)?.withTintColor(green, renderingMode: .alwaysOriginal)
        configureRow(pasteButton, title: "Einfügen", icon: pasteIcon,
                     corners: [.layerMinXMaxYCorner, .layerMaxXMaxYCorner], radius: 13)
        pasteButton.isEnabled = canPaste
        pasteButton.alpha = canPaste ? 1.0 : 0.42
        pasteButton.addTarget(self, action: #selector(pasteTapped), for: .touchUpInside)
        bubble.contentView.addSubview(pasteButton)
        bubble.contentView.addSubview(g2Divider)

        let trashIcon = BlattwerkArtwork.fixed("B01Delete", traits: traitCollection)
            ?? UIImage(systemName: "trash", withConfiguration: symCfg)?.withTintColor(.systemRed, renderingMode: .alwaysOriginal)
        configureRow(deleteButton, title: "In den Papierkorb", icon: trashIcon,
                     corners: [.layerMinXMinYCorner, .layerMaxXMinYCorner,
                               .layerMinXMaxYCorner, .layerMaxXMaxYCorner],
                     radius: 13, destructive: true)
        deleteButton.addTarget(self, action: #selector(deleteTapped), for: .touchUpInside)
        bubble.contentView.addSubview(deleteButton)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.refreshTheme()
        }
        refreshTheme()
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:document:anchorRect:canPaste:)") }

    private func configureRow(_ btn: RoundedActionButton,
                              title: String,
                              icon: UIImage?,
                              corners: CACornerMask,
                              radius: CGFloat,
                              destructive: Bool = false) {
        btn.setLabel(title, destructive: destructive)
        if let icon {
            let scaled = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { _ in
                let sz = icon.size
                let scale = min(20 / max(1, sz.width), 20 / max(1, sz.height))
                let w = sz.width * scale, h = sz.height * scale
                icon.draw(in: CGRect(x: (20 - w) * 0.5, y: (20 - h) * 0.5, width: w, height: h))
            }.withRenderingMode(.alwaysOriginal)
            btn.setLeadingIcon(scaled)
        }
        // V215 (#4): „nicht so abgerundet wie typisch andere Optionen der App" —
        // typische App-Optionen = volle Kapsel r = 22 wie die Settings-Zeilen.
        btn.usesFullPillCorners = true
        btn.customCornerRadius = 22
        btn.layer.maskedCorners = corners
        btn.showsArrow = false
    }

    private func refreshTheme() {
        // V209 (#5): Zeilen-Hintergründe EXAKT wie im Ordner-Menü (siehe unten).
        let dark = traitCollection.userInterfaceStyle == .dark
        titleField.backgroundColor = AppTheme.hover.resolvedColor(with: traitCollection)
        titleField.textColor = AppTheme.ink.resolvedColor(with: traitCollection)
        titleField.tintColor = AppTheme.penSelection
        // V209 (#5): „Der Hintergrund fehlt. IMMER NOCH. Soll GENAU wie im Ordner-Menü sein." —
        // V207 hatte die Zeilen transparent gemacht (`restingColor = .clear`). Das Ordner-Menü
        // lässt `restingColor = AppTheme.modeRest` (RoundedActionButton-Default) — GENAU das
        // füllt die Zeilen. Jetzt identisch zum Ordner-Menü.
        for btn in [newWindowButton, exportButton, moveButton, copyButton, pasteButton, deleteButton] {
            btn.restingColor = AppTheme.modeRest
            btn.hoverSurfaceColor = AppTheme.hover
            btn.pressedSurfaceColor = AppTheme.pressed
        }
        let divColor = (dark ? UIColor.white : UIColor.black).withAlphaComponent(dark ? 0.12 : 0.09)
        g1Divider.backgroundColor = divColor
        g2MoveDivider.backgroundColor = divColor
        g2Divider.backgroundColor = divColor
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdropButton.frame = bounds
        let popW: CGFloat = 246
        let pad: CGFloat = 12
        let listW = popW - pad * 2
        let rowH: CGFloat = 44
        let groupGap: CGFloat = 10
        let fieldH: CGFloat = 38
        let g1Y: CGFloat = 12 + fieldH + 10
        // V203 (#5d): group 1 = "In neuem Fenster öffnen" + "Exportieren".
        let g2Y: CGFloat = g1Y + rowH * 2 + groupGap
        let g3Y: CGFloat = g2Y + rowH * 3 + groupGap
        let bodyH: CGFloat = g3Y + rowH + 12
        let arrowH: CGFloat = 12
        let popH: CGFloat = bodyH + arrowH

        // V190 (#15): Place strictly BELOW or ABOVE the entire card rect (`anchorRect`),
        // NEVER overlapping the notebook's title!
        let spaceBelow = bounds.height - anchorRect.maxY - 16
        let showAbove = spaceBelow < popH && anchorRect.minY > popH + 16
        bubble.pointerEdge = showAbove ? .bottom : .top

        let x = max(14, min(bounds.width - popW - 14, round(anchorRect.midX - popW * 0.5)))
        let y: CGFloat = showAbove
            ? max(16, round(anchorRect.minY - popH - 6))
            : min(bounds.height - popH - 16, round(anchorRect.maxY + 6))
        bubble.pointerX = anchorRect.midX - x
        bubble.setAnchorSafeFrame(CGRect(x: x, y: y, width: popW, height: popH))
        bubble.layoutIfNeeded()
        bubble.contentView.contentSize = CGSize(width: popW, height: bodyH)

        titleField.frame = CGRect(x: pad, y: 12, width: listW, height: fieldH)
        newWindowButton.setRestingFrame(CGRect(x: pad, y: g1Y, width: listW, height: rowH))
        exportButton.setRestingFrame(CGRect(x: pad, y: g1Y + rowH, width: listW, height: rowH))
        // V191 (#11): Full-width edge-to-edge menu separators.
        // V205 (#2): die Trennlinie ZWISCHEN „In neuem Fenster öffnen" und „Exportieren"
        // war eine Zeile zu tief (unter der ganzen Gruppe) — sie rutschte nach unten.
        g1Divider.frame = CGRect(x: pad, y: g1Y + rowH - 0.35, width: listW, height: 0.7)

        moveButton.setRestingFrame(CGRect(x: pad, y: g2Y, width: listW, height: rowH))
        g2MoveDivider.frame = CGRect(x: pad, y: g2Y + rowH - 0.35, width: listW, height: 0.7)
        copyButton.setRestingFrame(CGRect(x: pad, y: g2Y + rowH, width: listW, height: rowH))
        pasteButton.setRestingFrame(CGRect(x: pad, y: g2Y + rowH * 2, width: listW, height: rowH))
        g2Divider.frame = CGRect(x: pad, y: g2Y + rowH * 2 - 0.35, width: listW, height: 0.7)

        deleteButton.setRestingFrame(CGRect(x: pad, y: g3Y, width: listW, height: rowH))
    }

    func presentAnimated() {
        setNeedsLayout()
        layoutIfNeeded()
        bubble.pinAnimationToPointer()
        bubble.alpha = 0
        bubble.transform = CGAffineTransform(scaleX: 0.88, y: 0.88)
        UIView.animate(withDuration: 0.24, delay: 0,
                       usingSpringWithDamping: 0.88, initialSpringVelocity: 0.08,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.bubble.alpha = 1
            self.bubble.transform = .identity
        }
    }

    func dismissAnimated(completion: (() -> Void)? = nil) {
        endEditing(true)
        UIView.animate(withDuration: 0.15, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseIn]) {
            self.bubble.alpha = 0
            self.bubble.transform = CGAffineTransform(scaleX: 0.90, y: 0.90)
        } completion: { _ in
            self.removeFromSuperview()
            completion?()
        }
    }

    @objc private func titleEditingChanged() {
        if let txt = titleField.text, txt.count > HomeDocumentItem.maxNameLength {
            titleField.text = String(txt.prefix(HomeDocumentItem.maxNameLength))
        }
        let clean = (titleField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.isEmpty {
            onLiveRename?(String(clean.prefix(HomeDocumentItem.maxNameLength)))
        }
    }

    func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
        let current = textField.text ?? ""
        guard let swiftRange = Range(range, in: current) else { return true }
        return current.replacingCharacters(in: swiftRange, with: string).count <= HomeDocumentItem.maxNameLength
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        onDismiss?()
        return true
    }

    // V203 (#5d): open this notebook in a real, smaller iPadOS app window.
    @objc private func newWindowTapped() { HomePencilHaptics.tap(in: newWindowButton); onOpenInNewWindow?() }

    @objc private func exportTapped() { HomePencilHaptics.tap(in: exportButton); onExport?() }
    @objc private func moveTapped() { HomePencilHaptics.tap(in: moveButton); onMove?() }
    @objc private func copyTapped() { HomePencilHaptics.tap(in: copyButton, strong: true); onCopy?() }
    @objc private func pasteTapped() { HomePencilHaptics.tap(in: pasteButton, strong: true); onPaste?() }
    @objc private func deleteTapped() { HomePencilHaptics.tap(in: deleteButton, strong: true); onDelete?() }
    @objc private func dismissTapped() { onDismiss?() }
}
