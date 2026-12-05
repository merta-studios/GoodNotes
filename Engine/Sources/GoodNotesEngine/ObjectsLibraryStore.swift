import CoreGraphics
import Foundation
import UIKit

/// V98 (#13): Persistent object & sticker library backing the "Objekte" tool and
/// Lasso "Objekt erstellen" flow.
public struct SavedObject: Codable, Identifiable, Equatable {
    public enum PayloadKind: String, Codable {
        case bundledSticker
        case customImage
        case editableElements
    }

    public var id: UUID
    public var kind: PayloadKind
    /// Asset catalog name for bundled stickers (`Sticker01`...`Sticker59`).
    public var bundledAssetName: String?
    /// PNG filename inside `ObjectsLibrary/images/` for `.customImage` objects.
    public var imageFileName: String?
    /// PNG filename inside `ObjectsLibrary/images/` for `.editableElements` square/tight previews.
    public var previewFileName: String?
    /// Exact editable canvas strokes (shifted so `sourceBounds.origin` sits at `(0, 0)`).
    public var strokes: [InkStroke]?
    /// Original normalized visual bounds size (`width`, `height`) in page coordinates.
    public var sourceBoundsWidth: Double?
    public var sourceBoundsHeight: Double?
    /// Maps embedded `InkStroke` image asset UUIDs (string) -> PNG filenames on disk so
    /// editable objects containing images restore cleanly after restarting the app.
    public var embeddedImageFiles: [String: String]?

    public var sourceBoundsSize: CGSize {
        CGSize(width: max(1e-4, CGFloat(sourceBoundsWidth ?? 0.2)),
               height: max(1e-4, CGFloat(sourceBoundsHeight ?? 0.2)))
    }
}

public struct ObjectCategory: Codable, Identifiable, Equatable {
    public var id: UUID
    public var name: String
    public var objects: [SavedObject]
}

private struct PersistedObjectsLibrary: Codable {
    var version: Int = 1
    var categories: [ObjectCategory]
    var recentObjectIDs: [UUID]
}

public final class ObjectsLibraryStore {
    public static let shared = ObjectsLibraryStore()
    public static let didChangeNotification = Notification.Name("GoodNotesObjectsLibraryDidChange")

    public static let maxCategories = 30
    public static let maxObjectsPerCategory = 50
    public static let maxRecentObjects = 30

    public private(set) var categories: [ObjectCategory] = []
    public private(set) var recentObjectIDs: [UUID] = []

    private let thumbCache = NSCache<NSString, UIImage>()
    private let fileManager = FileManager.default
    private let baseDirectory: URL
    private let imagesDirectory: URL
    private let metadataURL: URL

    private init() {
        let root = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        baseDirectory = root.appendingPathComponent("GoodNotesObjectsLibrary", isDirectory: true)
        imagesDirectory = baseDirectory.appendingPathComponent("images", isDirectory: true)
        metadataURL = baseDirectory.appendingPathComponent("library.json")
        thumbCache.countLimit = 220
        try? fileManager.createDirectory(at: imagesDirectory, withIntermediateDirectories: true)
        loadFromDiskOrSeedDefaults()
    }

    // MARK: - Compatibility Rules

    /// V98 (#13): Compatible element types for "Objekt erstellen":
    /// Haupt Stift (Fineliner/Kugelschreiber/Füller), Textmarker, Bleistift, Tape,
    /// Shapes, Formen (incl. Dynamic Curves/Elbows), Bilder, and Text. Nothing else (e.g. Sticky Notes).
    public static func isObjectCompatible(_ stroke: InkStroke) -> Bool {
        if stroke.isNote || stroke.isTable { return false }
        if stroke.isImage { return true }
        if stroke.isText { return true }
        if stroke.shape != nil { return true }
        switch stroke.tool {
        case .fineliner, .highlighter, .pencil, .tape, .drawShape:
            return true
        case .eraser, .lasso:
            return false
        }
    }

    public static func compatibleObjectStrokes(from strokes: [InkStroke]) -> [InkStroke] {
        strokes.filter { isObjectCompatible($0) }
    }

    // MARK: - Default Sticker Categories (59 Bundled Assets)

    private static func makeBundledRange(_ start: Int, _ end: Int) -> [SavedObject] {
        (start...end).map { idx in
            let asset = String(format: "Sticker%02d", idx)
            return SavedObject(
                id: deterministicStickerUUID(index: idx),
                kind: .bundledSticker,
                bundledAssetName: asset,
                imageFileName: nil,
                previewFileName: nil,
                strokes: nil,
                sourceBoundsWidth: nil,
                sourceBoundsHeight: nil,
                embeddedImageFiles: nil)
        }
    }

    private static func deterministicStickerUUID(index: Int) -> UUID {
        let hex = String(format: "00000098-0001-4000-8000-%012d", index)
        return UUID(uuidString: hex) ?? UUID()
    }

    private static func deterministicCategoryUUID(slot: Int) -> UUID {
        let hex = String(format: "00000098-0000-4000-8000-%012d", slot)
        return UUID(uuidString: hex) ?? UUID()
    }

    public static func defaultCategories() -> [ObjectCategory] {
        [
            ObjectCategory(
                id: deterministicCategoryUUID(slot: 1),
                name: "Formen für Mind Maps",
                objects: makeBundledRange(1, 20)),
            ObjectCategory(
                id: deterministicCategoryUUID(slot: 2),
                name: "Zurück in die Schule",
                objects: makeBundledRange(21, 32)),
            ObjectCategory(
                id: deterministicCategoryUUID(slot: 3),
                name: "Alltags-Sticker",
                objects: makeBundledRange(33, 59))
        ]
    }

    // MARK: - Queries

    public func recentObjects() -> [SavedObject] {
        var lookup: [UUID: SavedObject] = [:]
        for cat in categories {
            for obj in cat.objects {
                lookup[obj.id] = obj
            }
        }
        return recentObjectIDs.compactMap { lookup[$0] }
    }

    public func category(withID id: UUID) -> ObjectCategory? {
        categories.first(where: { $0.id == id })
    }

    public var canCreateCategory: Bool {
        categories.count < Self.maxCategories
    }

    public func canAddObject(toCategoryID id: UUID) -> Bool {
        guard let cat = category(withID: id) else { return false }
        return cat.objects.count < Self.maxObjectsPerCategory
    }

    // MARK: - Image Loading & Persistence Helpers

    public func thumbnailImage(for object: SavedObject) -> UIImage? {
        let cacheKey = NSString(string: object.id.uuidString)
        if let cached = thumbCache.object(forKey: cacheKey) {
            return cached
        }
        let image: UIImage?
        switch object.kind {
        case .bundledSticker:
            if let name = object.bundledAssetName {
                image = UIImage(named: name, in: GoodNotesEngineResources.bundle, compatibleWith: nil)
            } else {
                image = nil
            }
        case .customImage:
            if let file = object.imageFileName {
                image = loadPNG(named: file)
            } else {
                image = nil
            }
        case .editableElements:
            if let file = object.previewFileName {
                image = loadPNG(named: file)
            } else {
                image = nil
            }
        }
        if let image {
            thumbCache.setObject(image, forKey: cacheKey)
        }
        return image
    }

    public func insertableImage(for object: SavedObject) -> UIImage? {
        switch object.kind {
        case .bundledSticker:
            guard let name = object.bundledAssetName else { return nil }
            return UIImage(named: name, in: GoodNotesEngineResources.bundle, compatibleWith: nil)
        case .customImage:
            guard let file = object.imageFileName else { return nil }
            return loadPNG(named: file)
        case .editableElements:
            return nil
        }
    }

    public func ensureEmbeddedImagesRegistered(for object: SavedObject) {
        guard let embedded = object.embeddedImageFiles else { return }
        for (uuidString, fileName) in embedded {
            guard let uuid = UUID(uuidString: uuidString),
                  let image = loadPNG(named: fileName) else { continue }
            ImageAssetStore.shared.register(image, withID: uuid)
        }
    }

    /// Creates a `SavedObject` ready to be stored in a category.
    public func buildSavedObject(from compatibleStrokes: [InkStroke],
                          sourceBounds: CGRect,
                          previewImage: UIImage,
                          highResImage: UIImage?,
                          convertToImage: Bool) -> SavedObject? {
        let objID = UUID()
        if convertToImage {
            let finalImage = highResImage ?? previewImage
            let fileName = "obj_img_\(objID.uuidString).png"
            guard savePNG(finalImage, named: fileName) else { return nil }
            thumbCache.setObject(finalImage, forKey: NSString(string: objID.uuidString))
            return SavedObject(
                id: objID,
                kind: .customImage,
                bundledAssetName: nil,
                imageFileName: fileName,
                previewFileName: nil,
                strokes: nil,
                sourceBoundsWidth: nil,
                sourceBoundsHeight: nil,
                embeddedImageFiles: nil)
        }

        // Editable elements payload: shift strokes so sourceBounds.origin == (0, 0),
        // detach from any sticky note parent, unlock images, reset tape reveal, and
        // persist any embedded ImageAssetStore bitmaps to disk alongside.
        let dx = -sourceBounds.minX
        let dy = -sourceBounds.minY
        var embeddedMap: [String: String] = [:]
        let normalizedStrokes: [InkStroke] = compatibleStrokes.map { raw in
            var shifted = SelectionGeometry.translated(raw, dx: dx, dy: dy)
            shifted.noteParent = nil
            shifted.isLocked = false
            shifted.tapeRevealed = false
            if shifted.isImage {
                if let assetID = shifted.imageAssetID,
                   embeddedMap[assetID.uuidString] == nil,
                   let img = ImageAssetStore.shared.fullImage(for: assetID) {
                    let fname = "emb_\(assetID.uuidString).png"
                    if savePNG(img, named: fname) {
                        embeddedMap[assetID.uuidString] = fname
                    }
                }
                if let origID = shifted.originalImageAssetID,
                   origID != shifted.imageAssetID,
                   embeddedMap[origID.uuidString] == nil,
                   let origImg = ImageAssetStore.shared.fullImage(for: origID) {
                    let fname = "emb_\(origID.uuidString).png"
                    if savePNG(origImg, named: fname) {
                        embeddedMap[origID.uuidString] = fname
                    }
                }
            }
            return shifted
        }
        let previewName = "obj_prev_\(objID.uuidString).png"
        guard savePNG(previewImage, named: previewName) else { return nil }
        thumbCache.setObject(previewImage, forKey: NSString(string: objID.uuidString))
        return SavedObject(
            id: objID,
            kind: .editableElements,
            bundledAssetName: nil,
            imageFileName: nil,
            previewFileName: previewName,
            strokes: normalizedStrokes,
            sourceBoundsWidth: Double(max(1e-4, sourceBounds.width)),
            sourceBoundsHeight: Double(max(1e-4, sourceBounds.height)),
            embeddedImageFiles: embeddedMap.isEmpty ? nil : embeddedMap)
    }

    // MARK: - Mutations

    @discardableResult
    public func addObject(_ object: SavedObject, toCategoryID categoryID: UUID) -> Bool {
        guard let idx = categories.firstIndex(where: { $0.id == categoryID }) else { return false }
        guard categories[idx].objects.count < Self.maxObjectsPerCategory else { return false }
        categories[idx].objects.append(object)
        saveAndNotify()
        return true
    }

    @discardableResult
    public func createCategory(name: String, initialObject: SavedObject) -> ObjectCategory? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, categories.count < Self.maxCategories else { return nil }
        let created = ObjectCategory(id: UUID(), name: trimmed, objects: [initialObject])
        categories.append(created)
        saveAndNotify()
        return created
    }

    public func renameCategory(id: UUID, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let idx = categories.firstIndex(where: { $0.id == id }) else { return }
        categories[idx].name = trimmed
        saveAndNotify()
    }

    public func deleteCategory(id: UUID) {
        guard let idx = categories.firstIndex(where: { $0.id == id }) else { return }
        categories.remove(at: idx)
        pruneRecentsAndOrphanFiles()
        saveAndNotify()
    }

    public func moveCategory(from sourceIndex: Int, to destinationIndex: Int) {
        guard categories.indices.contains(sourceIndex),
              categories.indices.contains(destinationIndex),
              sourceIndex != destinationIndex else { return }
        let item = categories.remove(at: sourceIndex)
        categories.insert(item, at: destinationIndex)
        saveAndNotify()
    }

    public func moveObject(inCategoryID categoryID: UUID, from sourceIndex: Int, to destinationIndex: Int) {
        guard let cIdx = categories.firstIndex(where: { $0.id == categoryID }),
              categories[cIdx].objects.indices.contains(sourceIndex),
              categories[cIdx].objects.indices.contains(destinationIndex),
              sourceIndex != destinationIndex else { return }
        let obj = categories[cIdx].objects.remove(at: sourceIndex)
        categories[cIdx].objects.insert(obj, at: destinationIndex)
        saveAndNotify()
    }

    public func deleteObject(objectID: UUID, inCategoryID categoryID: UUID) {
        guard let cIdx = categories.firstIndex(where: { $0.id == categoryID }),
              let oIdx = categories[cIdx].objects.firstIndex(where: { $0.id == objectID }) else { return }
        categories[cIdx].objects.remove(at: oIdx)
        pruneRecentsAndOrphanFiles()
        saveAndNotify()
    }

    /// Moves `objectID` to the top of "Zuletzt" (unique, max 30 entries).
    public func recordRecentUsage(of objectID: UUID) {
        let exists = categories.contains { cat in cat.objects.contains(where: { $0.id == objectID }) }
        guard exists else { return }
        recentObjectIDs.removeAll(where: { $0 == objectID })
        recentObjectIDs.insert(objectID, at: 0)
        if recentObjectIDs.count > Self.maxRecentObjects {
            recentObjectIDs = Array(recentObjectIDs.prefix(Self.maxRecentObjects))
        }
        saveAndNotify()
    }

    public func resetRecentCategory() {
        recentObjectIDs.removeAll()
        saveAndNotify()
    }

    public func resetAllCategories() {
        categories = Self.defaultCategories()
        recentObjectIDs.removeAll()
        thumbCache.removeAllObjects()
        pruneRecentsAndOrphanFiles()
        saveAndNotify()
    }

    // MARK: - Tight Alpha Trim Helper

    /// Crops a transparent RGBA image tightly around all non-transparent pixels with a tiny
    /// anti-aliasing pad so object previews and converted images sit edge-to-edge cleanly.
    public static func tightTrimmedImage(_ image: UIImage, paddingFraction: CGFloat = 0.015) -> UIImage {
        guard let cg = image.cgImage else { return image }
        let width = cg.width
        let height = cg.height
        guard width > 4, height > 4 else { return image }

        let bytesPerRow = width * 4
        var buffer = [UInt8](repeating: 0, count: bytesPerRow * height)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &buffer,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))

        var minX = width
        var minY = height
        var maxX = -1
        var maxY = -1
        for y in 0..<height {
            let rowOffset = y * bytesPerRow
            for x in 0..<width {
                if buffer[rowOffset + x * 4 + 3] > 4 {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }
        guard maxX >= minX, maxY >= minY else { return image }
        let contentW = maxX - minX + 1
        let contentH = maxY - minY + 1
        let pad = max(2, Int(ceil(CGFloat(max(contentW, contentH)) * paddingFraction)))
        let cropX = max(0, minX - pad)
        let cropY = max(0, minY - pad)
        let cropMaxX = min(width - 1, maxX + pad)
        let cropMaxY = min(height - 1, maxY + pad)
        let cropRect = CGRect(x: cropX, y: cropY,
                              width: max(1, cropMaxX - cropX + 1),
                              height: max(1, cropMaxY - cropY + 1))
        guard let cropped = cg.cropping(to: cropRect) else { return image }
        return UIImage(cgImage: cropped, scale: image.scale, orientation: .up)
    }

    // MARK: - Disk I/O

    private func loadFromDiskOrSeedDefaults() {
        if let data = try? Data(contentsOf: metadataURL),
           let decoded = try? JSONDecoder().decode(PersistedObjectsLibrary.self, from: data) {
            categories = decoded.categories
            recentObjectIDs = decoded.recentObjectIDs
            pruneRecentsOnly()
        } else {
            categories = Self.defaultCategories()
            recentObjectIDs = []
            saveToDisk()
        }
    }

    private func pruneRecentsOnly() {
        let validIDs = Set(categories.flatMap { $0.objects.map(\.id) })
        recentObjectIDs = recentObjectIDs.filter { validIDs.contains($0) }
        if recentObjectIDs.count > Self.maxRecentObjects {
            recentObjectIDs = Array(recentObjectIDs.prefix(Self.maxRecentObjects))
        }
    }

    private func pruneRecentsAndOrphanFiles() {
        pruneRecentsOnly()
        var referencedFiles = Set<String>()
        for cat in categories {
            for obj in cat.objects {
                if let f = obj.imageFileName { referencedFiles.insert(f) }
                if let f = obj.previewFileName { referencedFiles.insert(f) }
                if let emb = obj.embeddedImageFiles {
                    for f in emb.values { referencedFiles.insert(f) }
                }
            }
        }
        if let existing = try? fileManager.contentsOfDirectory(atPath: imagesDirectory.path) {
            for file in existing where !referencedFiles.contains(file) {
                try? fileManager.removeItem(at: imagesDirectory.appendingPathComponent(file))
            }
        }
    }

    private func savePNG(_ image: UIImage, named fileName: String) -> Bool {
        guard let data = image.pngData() else { return false }
        let url = imagesDirectory.appendingPathComponent(fileName)
        do {
            try fileManager.createDirectory(at: imagesDirectory, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private func loadPNG(named fileName: String) -> UIImage? {
        let url = imagesDirectory.appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    private func saveToDisk() {
        let payload = PersistedObjectsLibrary(categories: categories, recentObjectIDs: recentObjectIDs)
        guard let data = try? JSONEncoder().encode(payload) else { return }
        try? fileManager.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        try? data.write(to: metadataURL, options: .atomic)
    }

    private func saveAndNotify() {
        saveToDisk()
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }
}

/// Clean flat transparency checkerboard background (ZERO inner shadow), adapting crisply to
/// both Light and Dark Mode. Shared by "Objekte" grid tiles and the "Objekt erstellen" preview.
public final class TransparencyCheckerboardView: UIView {
    public var tileSize: CGFloat = 10 { didSet { setNeedsDisplay() } }

    public override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = true
        clipsToBounds = true
        contentMode = .redraw
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.setNeedsDisplay()
        }
    }

    public required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    public override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let dark = traitCollection.userInterfaceStyle == .dark
        let c1 = dark ? UIColor(white: 0.24, alpha: 1) : UIColor(white: 0.96, alpha: 1)
        let c2 = dark ? UIColor(white: 0.18, alpha: 1) : UIColor(white: 0.87, alpha: 1)
        let side = max(6, tileSize)
        c1.setFill()
        ctx.fill(bounds)
        c2.setFill()
        let cols = Int(ceil(bounds.width / side))
        let rows = Int(ceil(bounds.height / side))
        for row in 0..<rows {
            let startCol = (row % 2 == 0) ? 1 : 0
            for col in stride(from: startCol, to: cols, by: 2) {
                ctx.fill(CGRect(x: CGFloat(col) * side, y: CGFloat(row) * side,
                                width: side, height: side))
            }
        }
    }
}
