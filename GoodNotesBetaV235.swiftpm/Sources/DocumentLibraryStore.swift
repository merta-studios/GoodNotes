import CoreGraphics
import Foundation
import UIKit

// MARK: - V190 (#13): Scalable Persistent Document Library & Multi-Window Live Sync

/// Lightweight catalog entry persisted in `library_index_v1.json`.
/// Never embeds strokes, pages, or images so libraries with 1,000+ documents × 1,000+ pages
/// open instantaneously with minimal memory usage.
struct HomeDocumentItem: Codable, Equatable, Identifiable {
    let id: UUID
    var name: String
    var parentID: UUID?
    var isFavorite: Bool
    var isTrashed: Bool
    var trashedAt: Date?
    let createdAt: Date
    var updatedAt: Date
    var pageCount: Int
    var hasCover: Bool
    /// Height / Width ratio of the custom cover image (when `hasCover == true`).
    var coverAspectRatio: CGFloat
    /// Height / Width ratio of page 0 (used for shadow/frame layout before thumbnail decodes).
    var firstPageAspectRatio: CGFloat
    /// Remembered ONLY for closed tabs so re-opening jumps to the last page fully zoomed out.
    var lastClosedPageIndex: Int
    /// Last-known revision counter bumped on every saved content mutation.
    var contentRevision: UInt64

    static let maxNameLength = 50

    var previewAspectRatio: CGFloat {
        let raw = hasCover ? coverAspectRatio : firstPageAspectRatio
        return min(2.2, max(0.45, raw.isFinite && raw > 0.1 ? raw : 1.414))
    }

    init(id: UUID = UUID(),
         name: String,
         parentID: UUID? = nil,
         isFavorite: Bool = false,
         isTrashed: Bool = false,
         trashedAt: Date? = nil,
         createdAt: Date = Date(),
         updatedAt: Date = Date(),
         pageCount: Int = 1,
         hasCover: Bool = false,
         coverAspectRatio: CGFloat = 1.414,
         firstPageAspectRatio: CGFloat = 1.414,
         lastClosedPageIndex: Int = 0,
         contentRevision: UInt64 = 1) {
        self.id = id
        self.name = name
        self.parentID = parentID
        self.isFavorite = isFavorite
        self.isTrashed = isTrashed
        self.trashedAt = trashedAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.pageCount = max(1, pageCount)
        self.hasCover = hasCover
        self.coverAspectRatio = coverAspectRatio
        self.firstPageAspectRatio = firstPageAspectRatio
        self.lastClosedPageIndex = max(0, lastClosedPageIndex)
        self.contentRevision = contentRevision
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, parentID, isFavorite, isTrashed, trashedAt, createdAt, updatedAt,
             pageCount, hasCover, coverAspectRatio, firstPageAspectRatio,
             lastClosedPageIndex, contentRevision
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        parentID = try c.decodeIfPresent(UUID.self, forKey: .parentID)
        isFavorite = try c.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        isTrashed = try c.decodeIfPresent(Bool.self, forKey: .isTrashed) ?? false
        trashedAt = try c.decodeIfPresent(Date.self, forKey: .trashedAt)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
        pageCount = max(1, try c.decodeIfPresent(Int.self, forKey: .pageCount) ?? 1)
        hasCover = try c.decodeIfPresent(Bool.self, forKey: .hasCover) ?? false
        coverAspectRatio = try c.decodeIfPresent(CGFloat.self, forKey: .coverAspectRatio) ?? 1.414
        firstPageAspectRatio = try c.decodeIfPresent(CGFloat.self, forKey: .firstPageAspectRatio) ?? 1.414
        lastClosedPageIndex = max(0, try c.decodeIfPresent(Int.self, forKey: .lastClosedPageIndex) ?? 0)
        contentRevision = try c.decodeIfPresent(UInt64.self, forKey: .contentRevision) ?? 1
    }
}

/// Lightweight per-page geometry & navigation metadata embedded inside `manifest.json`
/// so opening even a 1,000+ page notebook preloads ONLY page sizes (never full ink/strokes!).
struct PersistedPageDimension: Codable, Equatable {
    var id: UUID
    var widthMM: Double
    var heightMM: Double
    var isBookmarked: Bool
    var outlineTitle: String?

    init(id: UUID,
         widthMM: Double,
         heightMM: Double,
         isBookmarked: Bool = false,
         outlineTitle: String? = nil) {
        self.id = id
        self.widthMM = widthMM.isFinite && widthMM > 1 ? widthMM : 148
        self.heightMM = heightMM.isFinite && heightMM > 1 ? heightMM : 210
        self.isBookmarked = isBookmarked
        self.outlineTitle = outlineTitle
    }
}

/// Ordered page manifest stored per document at `Documents/<docID>/manifest.json`.
struct DocumentPageManifest: Codable {
    var version: Int = 2
    var documentID: UUID
    var pageIDs: [UUID]
    var pageDimensions: [PersistedPageDimension]?
    var contentRevision: UInt64
    var updatedAt: Date
}

/// Result of lazy skeleton loading: `pages` has exact length & per-page dimensions/bookmarks/outlines
/// so vertical scrolling & scrollbar match the full document immediately, while pages whose IDs are
/// in `unloadedPageIDs` load their template background & strokes asynchronously on demand.
struct LazyDocumentLoadResult {
    let pages: [NotebookPage]
    let unloadedPageIDs: Set<UUID>
    /// V220 (#1): „ULTRA KRITISCH … ein einziges Blatt eine leere A5-Seite!!!" — true wenn
    /// die Lieferung der NOTFALL-Platzhalter ist (Inhalt existiert auf Disk, war aber nicht
    /// lesbar). Solche Seiten dürfen NIEMALS als echter Inhalt behandelt/gespeichert werden.
    var usedFallback: Bool = false
}

/// Persisted full live state for an OPEN Bar-1 tab.
/// When a tab is CLOSED, this record is removed and ONLY `HomeDocumentItem.lastClosedPageIndex`
/// is retained (so re-opening returns to that page fully zoomed out).
struct PersistedBar1Tab: Codable, Equatable {
    var id: UUID
    var documentID: UUID
    var title: String
    var activePageIndex: Int
    var zoomScale: CGFloat
    var contentOffsetX: CGFloat
    var contentOffsetY: CGFloat
    var hasCustomViewport: Bool
    var sidebarVisible: Bool
    /// V215 (#10): Zustand der zweiten Seitenleiste („Dokument durchsuchen").
    var searchSidebarVisible: Bool
    /// V216 (G7): Such-Query der „Dokument durchsuchen"-Seitenleiste pro Tab.
    var searchSidebarQuery: String
    var rulerVisible: Bool
    var rulerCenterNormX: CGFloat
    var rulerCenterNormY: CGFloat
    var rulerAngle: CGFloat
    var zoomViewActive: Bool
    var zoomRectDoc: CGRect?
    /// V235 (#3e): Handschrift-Übungsdokument — der Tab bleibt nach einem
    /// Neustart als solcher erhalten (eingeschränkte Werkzeuge/Chrome).
    var isHandwritingTemplateTab: Bool = false

    init(id: UUID = UUID(),
         documentID: UUID,
         title: String,
         activePageIndex: Int = 0,
         zoomScale: CGFloat = 1.0,
         contentOffsetX: CGFloat = 0,
         contentOffsetY: CGFloat = 0,
         hasCustomViewport: Bool = false,
         sidebarVisible: Bool = false,
         searchSidebarVisible: Bool = false,
         searchSidebarQuery: String = "",
         rulerVisible: Bool = false,
         rulerCenterNormX: CGFloat = 0.5,
         rulerCenterNormY: CGFloat = 0.5,
         rulerAngle: CGFloat = 0,
         zoomViewActive: Bool = false,
         zoomRectDoc: CGRect? = nil,
         isHandwritingTemplateTab: Bool = false) {
        self.id = id
        self.documentID = documentID
        self.title = title
        self.activePageIndex = max(0, activePageIndex)
        self.zoomScale = zoomScale
        self.contentOffsetX = contentOffsetX
        self.contentOffsetY = contentOffsetY
        self.hasCustomViewport = hasCustomViewport
        self.sidebarVisible = sidebarVisible
        self.searchSidebarVisible = searchSidebarVisible
        self.searchSidebarQuery = searchSidebarQuery
        self.rulerVisible = rulerVisible
        self.rulerCenterNormX = rulerCenterNormX
        self.rulerCenterNormY = rulerCenterNormY
        self.rulerAngle = rulerAngle
        self.zoomViewActive = zoomViewActive
        self.zoomRectDoc = zoomRectDoc
        self.isHandwritingTemplateTab = isHandwritingTemplateTab
    }

    /// V215 (#10): Abwärtskompatibles Decoding — ältere Tab-Dateien kennen
    /// `searchSidebarVisible` noch nicht (Default: false).
    private enum CodingKeys: String, CodingKey {
        case id, documentID, title, activePageIndex, zoomScale, contentOffsetX,
             contentOffsetY, hasCustomViewport, sidebarVisible, searchSidebarVisible, searchSidebarQuery,
             rulerVisible, rulerCenterNormX, rulerCenterNormY, rulerAngle,
             zoomViewActive, zoomRectDoc, isHandwritingTemplateTab
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(UUID.self, forKey: .id),
            documentID: try c.decode(UUID.self, forKey: .documentID),
            title: try c.decode(String.self, forKey: .title),
            activePageIndex: try c.decodeIfPresent(Int.self, forKey: .activePageIndex) ?? 0,
            zoomScale: try c.decodeIfPresent(CGFloat.self, forKey: .zoomScale) ?? 1.0,
            contentOffsetX: try c.decodeIfPresent(CGFloat.self, forKey: .contentOffsetX) ?? 0,
            contentOffsetY: try c.decodeIfPresent(CGFloat.self, forKey: .contentOffsetY) ?? 0,
            hasCustomViewport: try c.decodeIfPresent(Bool.self, forKey: .hasCustomViewport) ?? false,
            sidebarVisible: try c.decodeIfPresent(Bool.self, forKey: .sidebarVisible) ?? false,
            searchSidebarVisible: try c.decodeIfPresent(Bool.self, forKey: .searchSidebarVisible) ?? false,
            // V232 (#1): Die Sucheingabe wird über App-Neustarts NICHT
            // wiederhergestellt (gespeicherter Wert wird ignoriert) — wohl
            // aber der offene Such-Modus pro Tab (`searchSidebarVisible`).
            // Innerhalb einer Sitzung bleibt die Eingabe pro Tab erhalten
            // (NotebookView-Snapshots unberührt).
            searchSidebarQuery: "",
            rulerVisible: try c.decodeIfPresent(Bool.self, forKey: .rulerVisible) ?? false,
            rulerCenterNormX: try c.decodeIfPresent(CGFloat.self, forKey: .rulerCenterNormX) ?? 0.5,
            rulerCenterNormY: try c.decodeIfPresent(CGFloat.self, forKey: .rulerCenterNormY) ?? 0.5,
            rulerAngle: try c.decodeIfPresent(CGFloat.self, forKey: .rulerAngle) ?? 0,
            zoomViewActive: try c.decodeIfPresent(Bool.self, forKey: .zoomViewActive) ?? false,
            zoomRectDoc: try c.decodeIfPresent(CGRect.self, forKey: .zoomRectDoc),
            // V235 (#3e): Ältere Sitzungen kennen das Flag noch nicht.
            isHandwritingTemplateTab: try c.decodeIfPresent(Bool.self, forKey: .isHandwritingTemplateTab) ?? false
        )
    }
}

struct PersistedTabSession: Codable, Equatable {
    var tabs: [PersistedBar1Tab]
    var activeTabID: UUID?
}

/// Payload broadcast across `UIWindowScene`s whenever another window modifies a document's pages.
final class DocumentRemoteSyncPayload {
    let sourceWindowID: UUID
    let documentID: UUID
    let revision: UInt64
    let pages: [NotebookPage]
    let dirtyPageIDs: Set<UUID>?

    init(sourceWindowID: UUID,
         documentID: UUID,
         revision: UInt64,
         pages: [NotebookPage],
         dirtyPageIDs: Set<UUID>?) {
        self.sourceWindowID = sourceWindowID
        self.documentID = documentID
        self.revision = revision
        self.pages = pages
        self.dirtyPageIDs = dirtyPageIDs
    }
}

/// Singleton high-performance document catalog, per-page persistence engine, thumbnail cache,
/// persistent Bar-1 tab session store, and cross-window live sync coordinator.
/// V196 (#16): Result of reading `library_index_v1.json` at launch.
/// Drives whether the index may be rewritten at all — see `libraryIndexUnreadable`.
private enum LibraryIndexRead {
    case missing
    case decoded
    case unreadable
}

final class DocumentLibraryStore: @unchecked Sendable {
    static let shared = DocumentLibraryStore()

    static let libraryDidChangeNotification = Notification.Name("GoodNotes.DocumentLibraryStore.libraryDidChange")
    static let tabsDidChangeNotification = Notification.Name("GoodNotes.DocumentLibraryStore.tabsDidChange")
    static let documentContentDidChangeNotification = Notification.Name("GoodNotes.DocumentLibraryStore.documentContentDidChange")
    static let thumbnailDidUpdateNotification = Notification.Name("GoodNotes.DocumentLibraryStore.thumbnailDidUpdate")

    static let sourceWindowIDKey = "sourceWindowID"
    static let documentIDKey = "documentID"
    static let syncPayloadKey = "syncPayload"

    private static let lastTemplateDefaultsKey = "goodnotes.notebook.lastUsedTemplate.v190"

    private let stateLock = NSLock()
    /// Serial background queue guaranteeing ordered, non-blocking, atomic file writes.
    private let ioQueue = DispatchQueue(label: "de.mertastudios.goodnotes.library.io", qos: .utility)
    private let thumbQueue = DispatchQueue(label: "de.mertastudios.goodnotes.library.thumb", qos: .userInitiated)

    private(set) var documents: [HomeDocumentItem] = []
    private(set) var tabSession: PersistedTabSession = PersistedTabSession(tabs: [], activeTabID: nil)
    /// In-app clipboard for "Kopieren" -> "Einfügen" of notebooks from Home.
    var copiedDocumentID: UUID?

    /// Bounded in-memory thumbnail cache so 1,000+ Home cards scroll smoothly without RAM blowup.
    private let thumbnailCache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 140
        c.totalCostLimit = 48 * 1024 * 1024
        return c
    }()

    private var inFlightThumbnailKeys = Set<String>()
    private var pendingTabSaveWork: DispatchWorkItem?

    /// V193 (#15): The newest page snapshot per document that is still queued for the
    /// background writer. `flushSynchronously()` (background / terminate) MUST write these
    /// to disk itself — previously only `library_index_v1.json` and `open_tabs_v1.json`
    /// were flushed, so pages and `manifest.json` could be lost on termination.
    private struct QueuedPageWrite {
        let pages: [NotebookPage]
        let dirtyPageIDs: Set<UUID>?
        let unloadedPageIDs: Set<UUID>
        let revision: UInt64
        let updatedAt: Date
    }
    private var queuedPageWrites: [UUID: QueuedPageWrite] = [:]

    /// V195 (#15): POSITIVE load latch. A document's in-memory page array may only be treated
    /// as the complete truth about that document once its real pages were read from disk.
    ///
    /// V193/V194 used the INVERSE ("not fully loaded" set), which silently defaulted every
    /// unknown document to "fully loaded". Exactly that default caused the bug this version fixes:
    /// after a relaunch every Bar-1 tab is restored lazily with NO pages, `saveActiveBar1TabState()`
    /// then wrote the working placeholder array into the tab and flipped `hasLoadedPages = true`,
    /// so `openDocument` short-circuited on the fast path and the editor showed one empty A5 sheet
    /// instead of loading the notebook — while a document without open tabs always took the
    /// loading path and was fine.
    ///
    /// The latch is now opt-in and is set by the store itself right after a genuinely complete
    /// read, so a restored-but-never-loaded document can never be written structurally over its
    /// own page files.
    private var pagesFullyLoaded: Set<UUID> = []

    /// V196 (#16): False until a window has adopted `open_tabs_v1.json`. While false the file is
    /// never written, so a window that never loaded the session cannot erase "what was open".
    private var tabSessionWritable = false

    /// Called by the window that owns the live session once it has restored it.
    func enableTabSessionWrites() {
        stateLock.lock()
        tabSessionWritable = true
        stateLock.unlock()
    }

    /// V196 (#16): Set when `library_index_v1.json` could not be read at launch. Every destructive
    /// bookkeeping path (orphan sweep, index rewrite from a partial list) stays disabled until the
    /// library has been reconstructed, so an unreadable index can never delete notebooks.
    private var libraryIndexUnreadable = false

    func markDocumentPagesLoaded(_ documentID: UUID) {
        stateLock.lock()
        pagesFullyLoaded.insert(documentID)
        stateLock.unlock()
    }

    func markDocumentPagesNotLoaded(_ documentID: UUID) {
        stateLock.lock()
        pagesFullyLoaded.remove(documentID)
        stateLock.unlock()
    }

    /// `true` only after this document's complete page set was read from disk in THIS process.
    func arePagesFullyLoaded(_ documentID: UUID) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return pagesFullyLoaded.contains(documentID)
    }

    private let rootURL: URL
    private let documentsDirURL: URL
    private let assetsDirURL: URL
    private let indexFileURL: URL
    private let tabsFileURL: URL
    /// V196 (#16): Previous generation of `open_tabs_v1.json` (see `loadTabSessionFromDisk`).
    private let tabsBackupURL: URL

    private init() {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        rootURL = docs.appendingPathComponent("GoodNotesLibrary", isDirectory: true)
        documentsDirURL = rootURL.appendingPathComponent("Documents", isDirectory: true)
        assetsDirURL = rootURL.appendingPathComponent("Assets", isDirectory: true)
        indexFileURL = rootURL.appendingPathComponent("library_index_v1.json")
        tabsFileURL = rootURL.appendingPathComponent("open_tabs_v1.json")
        tabsBackupURL = rootURL.appendingPathComponent("open_tabs_v1.json.bak")

        try? fm.createDirectory(at: documentsDirURL, withIntermediateDirectories: true)
        try? fm.createDirectory(at: assetsDirURL, withIntermediateDirectories: true)

        loadIndexAndTabsFromDisk()
        wireLazyAssetResolvers()
        let nc = NotificationCenter.default
        nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { [weak self] _ in
            self?.flushSynchronously()
        }
        nc.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: nil) { [weak self] _ in
            self?.flushSynchronously()
        }
        nc.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: nil) { [weak self] _ in
            self?.flushSynchronously()
        }
    }

    private func wireLazyAssetResolvers() {
        let assetsDir = self.assetsDirURL
        let loader: (UUID) -> UIImage? = { id in
            let png = assetsDir.appendingPathComponent("\(id.uuidString).png")
            if FileManager.default.fileExists(atPath: png.path),
               let data = try? Data(contentsOf: png),
               let img = UIImage(data: data) {
                return img
            }
            let jpg = assetsDir.appendingPathComponent("\(id.uuidString).jpg")
            if FileManager.default.fileExists(atPath: jpg.path),
               let data = try? Data(contentsOf: jpg),
               let img = UIImage(data: data) {
                return img
            }
            return nil
        }
        ImageAssetStore.shared.externalDiskLoader = loader
        PageTemplateImageCache.shared.externalDiskLoader = loader
        // V198 (#1): raw URL resolver so right-sized ImageIO decodes skip the full-res path.
        PageTemplateImageCache.shared.externalDiskURLResolver = { id in
            let jpg = assetsDir.appendingPathComponent("\(id.uuidString).jpg")
            if FileManager.default.fileExists(atPath: jpg.path) { return jpg }
            let png = assetsDir.appendingPathComponent("\(id.uuidString).png")
            if FileManager.default.fileExists(atPath: png.path) { return png }
            return nil
        }
    }

    // MARK: - Last-Used Paper Template (for "Notizbuch erstellen")

    var lastUsedNotebookTemplate: PageTemplateDescriptor {
        get {
            if let data = UserDefaults.standard.data(forKey: Self.lastTemplateDefaultsKey),
               let decoded = try? JSONDecoder().decode(PageTemplateDescriptor.self, from: data) {
                return decoded
            }
            if let recent = PageTemplateStore.shared.recentTemplates.first {
                return recent
            }
            return .defaultBlankA5
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: Self.lastTemplateDefaultsKey)
            }
        }
    }

    // MARK: - Paths

    private func fileExistsOnDisk(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    private func documentFolderURL(for id: UUID) -> URL {
        documentsDirURL.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    private func pagesFolderURL(for id: UUID) -> URL {
        documentFolderURL(for: id).appendingPathComponent("pages", isDirectory: true)
    }

    private func manifestURL(for id: UUID) -> URL {
        documentFolderURL(for: id).appendingPathComponent("manifest.json")
    }

    private func pageFileURL(documentID: UUID, pageID: UUID) -> URL {
        pagesFolderURL(for: documentID).appendingPathComponent("\(pageID.uuidString).json")
    }

    /// V195 (#15): Previous generation of a page file, written by `backupExistingPageFiles`.
    private func pDir_bakURL(documentID: UUID, pageID: UUID) -> URL {
        pagesFolderURL(for: documentID).appendingPathComponent("\(pageID.uuidString).json.bak")
    }

    private func coverFileURL(for id: UUID) -> URL {
        documentFolderURL(for: id).appendingPathComponent("cover.jpg")
    }

    private func coverThumbURL(for id: UUID) -> URL {
        documentFolderURL(for: id).appendingPathComponent("cover_thumb.jpg")
    }

    private func page0ThumbURL(for id: UUID) -> URL {
        documentFolderURL(for: id).appendingPathComponent("thumb_page0.jpg")
    }

    /// V227 (#4): OCR-Speicher des Dokuments (`Documents/<docID>/ocr/`) — ein
    /// `PageOCRRecord.json` pro Seite (erkannter Text + Bounding Boxes, Vision).
    /// Wird mit dem Dokumentordner gelöscht (Endgültig-löschen-Pfad bleibt sauber).
    func ocrFolderURL(for id: UUID) -> URL {
        documentFolderURL(for: id).appendingPathComponent("ocr", isDirectory: true)
    }

    // MARK: - Index & Session Load/Save (Lightweight — NEVER loads document pages!)

    private func makeEncoder() -> JSONEncoder {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        // V191 (#13): Never fail encoding an entire page/tab/index if a Pencil sample or
        // layout value ever contains NaN/Infinity (previously `try?` silently dropped writes!).
        enc.nonConformingFloatEncodingStrategy = .convertToString(
            positiveInfinity: "Infinity",
            negativeInfinity: "-Infinity",
            nan: "NaN"
        )
        return enc
    }

    private func makeDecoder() -> JSONDecoder {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        dec.nonConformingFloatDecodingStrategy = .convertFromString(
            positiveInfinity: "Infinity",
            negativeInfinity: "-Infinity",
            nan: "NaN"
        )
        return dec
    }

    /// V196 (#16): Writes `data` to `url` and keeps the previous content as `<name>.bak`.
    /// Used for the two small session files where losing the file means losing "what was open".
    private func atomicWriteKeepingGeneration(_ data: Data, to url: URL) {
        if let existing = try? Data(contentsOf: url), !existing.isEmpty {
            let bak = URL(fileURLWithPath: url.path + ".bak")
            try? existing.write(to: bak, options: .atomic)
        }
        atomicWrite(data, to: url)
    }

    private func atomicWrite(_ data: Data, to url: URL) {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        do {
            try data.write(to: url, options: [.atomic])
        } catch {
            // Fallback non-atomic write in case a file-lock prevented rename.
            try? data.write(to: url)
        }
    }

    private func loadIndexAndTabsFromDisk() {
        let dec = makeDecoder()
        // V196 (#16): `FileManager` is only needed further down (orphan recovery); the unused local
        // here produced the single compiler warning in the contracts run.
        let indexBackupURL = URL(fileURLWithPath: indexFileURL.path + ".bak")
        // V196 (#16): Distinguish three outcomes, because they need very different handling:
        //   .missing    – first launch, nothing on disk            -> empty library, safe to write
        //   .decoded    – read successfully (possibly via `.bak`)  -> the truth
        //   .unreadable – file exists but cannot be parsed         -> never overwrite it
        var indexRead: LibraryIndexRead = .missing

        if let data = (try? Data(contentsOf: indexFileURL)) ?? (try? Data(contentsOf: indexBackupURL)) {
            if let items = try? dec.decode([HomeDocumentItem].self, from: data) {
                documents = items
                indexRead = .decoded
            } else if let rawArray = (try? JSONSerialization.jsonObject(with: data)) as? [Any] {
                // V191 (#13): Per-item tolerant decoding so one malformed entry never wipes the library.
                documents = rawArray.compactMap { entry in
                    guard let objData = try? JSONSerialization.data(withJSONObject: entry) else { return nil }
                    return try? dec.decode(HomeDocumentItem.self, from: objData)
                }
                indexRead = .decoded
            } else {
                documents = []
                indexRead = .unreadable
            }
        } else {
            documents = []
            indexRead = .missing
        }
        // V196 (#16) LIBRARY SAFETY: If the index could not be read but document folders exist on
        // disk, the library is NOT empty — it is only unreadable. Remember that, because the orphan
        // recovery below plus any later index write would otherwise reduce a full library to the
        // few documents that happen to be recognised.
        // "Unreadable" must mean exactly that. A genuinely EMPTY library (the user
        // deleted every notebook, or a fresh install) is readable and must stay writable —
        // otherwise the index would be locked forever and new notebooks could never be saved.
        libraryIndexUnreadable = (indexRead == .unreadable)
        if libraryIndexUnreadable {
            NSLog("[DocumentLibraryStore] LIBRARY INDEX UNREADABLE — recovering, refusing to treat the library as empty.")
        }

        // V191 (#13): Recover any orphaned document directories whose `manifest.json` survived
        // an interrupted termination before `library_index_v1.json` flushed.
        let knownIDs = Set(documents.map(\.id))
        var recoveredAny = false
        let fm = FileManager.default
        if let subdirs = try? fm.contentsOfDirectory(at: documentsDirURL, includingPropertiesForKeys: nil) {
            for dir in subdirs {
                guard let docID = UUID(uuidString: dir.lastPathComponent),
                      !knownIDs.contains(docID) else { continue }
                let mURL = dir.appendingPathComponent("manifest.json")
                guard let mData = try? Data(contentsOf: mURL),
                      let manifest = try? dec.decode(DocumentPageManifest.self, from: mData),
                      !manifest.pageIDs.isEmpty else { continue }
                let firstDim = manifest.pageDimensions?.first
                let firstAspect: CGFloat = {
                    if let d = firstDim, d.widthMM > 1 {
                        return max(0.45, min(2.2, CGFloat(d.heightMM / d.widthMM)))
                    }
                    return CGFloat(InkGeometry.pageAspect)
                }()
                let hasCover = fm.fileExists(atPath: coverThumbURL(for: docID).path) ||
                    fm.fileExists(atPath: coverFileURL(for: docID).path)
                let recovered = HomeDocumentItem(
                    id: docID,
                    name: "Wiederhergestelltes Notizbuch",
                    parentID: nil,
                    isFavorite: false,
                    isTrashed: false,
                    trashedAt: nil,
                    createdAt: manifest.updatedAt,
                    updatedAt: manifest.updatedAt,
                    pageCount: manifest.pageIDs.count,
                    hasCover: hasCover,
                    coverAspectRatio: firstAspect,
                    firstPageAspectRatio: firstAspect,
                    lastClosedPageIndex: 0,
                    contentRevision: manifest.contentRevision
                )
                documents.append(recovered)
                recoveredAny = true
            }
        }
        if recoveredAny {
            // Only reachable when the index was readable — otherwise the guard in `scheduleSaveIndex`
            // keeps the original file untouched for recovery.
            scheduleSaveIndex(synchronous: true)
        }
        if libraryIndexUnreadable, !documents.isEmpty {
            NSLog("[DocumentLibraryStore] Rebuilt %ld document entr(ies) from manifests on disk while the index is unreadable.",
                  documents.count)
        }

        tabSession = loadTabSessionFromDisk(decoder: dec)
    }

    /// V196 (#16): Loads `open_tabs_v1.json` with genuine recovery instead of a silent `try?`.
    ///
    /// Previously a single unreadable byte — a crash mid-write, a full disk, a partially synced
    /// backup — dropped the whole tab session to "no tabs open", and the next save then overwrote
    /// the file with that emptiness. That is exactly how "the open tabs were suddenly gone" happens.
    /// Now:
    ///   1. primary file, 2. `.bak` copy, 3. per-tab tolerant decode (one corrupt tab only costs
    ///   that tab), 4. last resort: derive the open tabs from the library index. Nothing is ever
    ///   collapsed to "nothing was open" while any information is still readable.
    private func loadTabSessionFromDisk(decoder dec: JSONDecoder) -> PersistedTabSession {
        let fm = FileManager.default
        let validIDs = Set(documents.filter { !$0.isTrashed }.map(\.id))
        func sanitize(_ session: PersistedTabSession) -> PersistedTabSession {
            let filtered = session.tabs.filter { validIDs.contains($0.documentID) }
            let active = filtered.contains(where: { $0.id == session.activeTabID })
                ? session.activeTabID : filtered.first?.id
            return PersistedTabSession(tabs: filtered, activeTabID: active)
        }

        // 1. primary
        if let data = try? Data(contentsOf: tabsFileURL),
           let session = try? dec.decode(PersistedTabSession.self, from: data) {
            return sanitize(session)
        }

        // 2. previous generation
        if let data = try? Data(contentsOf: tabsBackupURL),
           let session = try? dec.decode(PersistedTabSession.self, from: data) {
            NSLog("[DocumentLibraryStore] RECOVERED open tabs from open_tabs_v1.json.bak.")
            return sanitize(session)
        }

        // 3. tolerant per-tab decode of a damaged primary file
        if let data = try? Data(contentsOf: tabsFileURL),
           let raw = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let rawTabs = raw["tabs"] as? [Any], !rawTabs.isEmpty {
            var recovered: [PersistedBar1Tab] = []
            for entry in rawTabs {
                guard let objData = try? JSONSerialization.data(withJSONObject: entry),
                      let tab = try? dec.decode(PersistedBar1Tab.self, from: objData) else { continue }
                recovered.append(tab)
            }
            if !recovered.isEmpty {
                NSLog("[DocumentLibraryStore] RECOVERED %ld of %ld tab(s) from a damaged open_tabs_v1.json.",
                      recovered.count, rawTabs.count)
                let activeRaw = raw["activeTabID"] as? String
                let activeID = activeRaw.flatMap { UUID(uuidString: $0) }
                return sanitize(PersistedTabSession(tabs: recovered, activeTabID: activeID))
            }
        }

        // 4. Nothing readable at all. Do NOT pretend "no tabs were open": there is no evidence for
        // that. Return an empty session but leave both files untouched so the next launch (or a
        // backup restore) can still recover them.
        if fm.fileExists(atPath: tabsFileURL.path) || fm.fileExists(atPath: tabsBackupURL.path) {
            NSLog("[DocumentLibraryStore] open_tabs_v1.json is unreadable — keeping the file for later recovery.")
        }
        return PersistedTabSession(tabs: [], activeTabID: nil)
    }

    private func scheduleSaveIndex(synchronous: Bool = false) {
        stateLock.lock()
        let snapshot = documents
        stateLock.unlock()
        if synchronous {
            // V195 (#15): The library index is the authority that decides which tabs survive the
            // next launch (`loadIndexAndTabsFromDisk` filters `open_tabs_v1.json` against it). A
            // newly created notebook is registered here BEFORE its authoring view persists the tab
            // that points at it, so the tab used to be dropped on relaunch. Writing the session
            // first makes the on-disk pair consistent in every ordering.
            writeTabSessionSynchronously()
        }
        let writeBlock = { [weak self, indexFileURL, snapshot] in
            guard let self else { return }
            // V196 (#16): never persist a list derived from an unreadable index. It would replace
            // the recoverable file with a shortened library.
            if self.libraryIndexUnreadable {
                NSLog("[DocumentLibraryStore] Index rewrite skipped — library index was unreadable.")
                return
            }
            let enc = self.makeEncoder()
            if let data = try? enc.encode(snapshot) {
                // V196 (#16): the index is the authority for "which notebooks exist" — never
                // replace it without keeping the previous generation recoverable.
                self.atomicWriteKeepingGeneration(data, to: indexFileURL)
            }
        }
        if synchronous {
            writeBlock()
        } else {
            ioQueue.async(execute: writeBlock)
        }
    }

    private func scheduleSaveTabs(immediate: Bool = false) {
        stateLock.lock()
        // V196 (#16): no window has adopted the session yet ⇒ the file stays as it is.
        guard tabSessionWritable else { stateLock.unlock(); return }
        let snapshot = tabSession
        stateLock.unlock()
        if immediate {
            ioQueue.async { [weak self, tabsFileURL] in
                guard let self else { return }
                let enc = self.makeEncoder()
                if let data = try? enc.encode(snapshot) {
                    // V196 (#16): keep the previous generation so a damaged file is always
                    // recoverable (see `loadTabSessionFromDisk`).
                    self.atomicWriteKeepingGeneration(data, to: tabsFileURL)
                }
            }
            return
        }
        pendingTabSaveWork?.cancel()
        let work = DispatchWorkItem { [weak self, tabsFileURL] in
            guard let self else { return }
            self.stateLock.lock()
            let latest = self.tabSession
            self.stateLock.unlock()
            let enc = self.makeEncoder()
            if let data = try? enc.encode(latest) {
                self.atomicWriteKeepingGeneration(data, to: tabsFileURL)
            }
        }
        pendingTabSaveWork = work
        ioQueue.asyncAfter(deadline: .now() + 0.14, execute: work)
    }

    /// V195 (#15): Writes `open_tabs_v1.json` synchronously and verifies it. The tab session is
    /// the only record that a notebook is currently OPEN — if it is lost, the notebook falls back
    /// to "closed" state and the exact per-tab viewport cannot be restored.
    private func writeTabSessionSynchronously() {
        stateLock.lock()
        guard tabSessionWritable else { stateLock.unlock(); return }
        let snapshot = tabSession
        stateLock.unlock()
        let enc = makeEncoder()
        guard let data = try? enc.encode(snapshot) else {
            NSLog("[DocumentLibraryStore] Could not encode tab session for synchronous write.")
            return
        }
        atomicWriteKeepingGeneration(data, to: tabsFileURL)
        verifyTabSessionOnDisk(expected: snapshot.tabs.count)
    }

    /// Cheap post-write check: the session file must exist, decode, and list the same tab count.
    /// A failure is only logged — it must never block the user's work — but it makes silent
    /// persistence loss visible in the device log instead of hiding behind `try?`.
    private func verifyTabSessionOnDisk(expected count: Int) {
        let dec = makeDecoder()
        guard let data = try? Data(contentsOf: tabsFileURL) else {
            NSLog("[DocumentLibraryStore] VERIFY FAILED: open_tabs_v1.json is missing after write.")
            return
        }
        guard let session = try? dec.decode(PersistedTabSession.self, from: data) else {
            NSLog("[DocumentLibraryStore] VERIFY FAILED: open_tabs_v1.json does not decode after write.")
            return
        }
        if session.tabs.count != count {
            NSLog("[DocumentLibraryStore] VERIFY: open_tabs_v1.json holds %ld of %ld tab(s).",
                  session.tabs.count, count)
        }
    }

    /// Blocks briefly until all queued background writes finish (called when entering background).
    /// V193 (#15): Also writes every still-pending PAGE snapshot plus its `manifest.json`
    /// synchronously. Previously only the index and the tab session were flushed here, so a
    /// notebook whose pages were still queued on `ioQueue` could be terminated with its pages
    /// (or the manifest) missing while its Home thumbnail was already up to date.
    func flushSynchronously() {
        stateLock.lock()
        let idxSnap = documents
        let tabSnap = tabSession
        let pendingPages = queuedPageWrites
        let indexUnreadable = libraryIndexUnreadable
        stateLock.unlock()
        pendingTabSaveWork?.cancel()
        pendingTabSaveWork = nil
        ioQueue.sync {
            // 1. Finish any page snapshot that is still waiting on the background queue.
            for (docID, work) in pendingPages {
                self.writePagesToDisk(work.pages,
                                      dirtyPageIDs: work.dirtyPageIDs,
                                      unloadedPageIDs: work.unloadedPageIDs,
                                      documentID: docID,
                                      revision: work.revision,
                                      updatedAt: work.updatedAt)
            }
            // 2. Index & tab session.
            let enc = self.makeEncoder()
            if indexUnreadable {
                NSLog("[DocumentLibraryStore] Flush kept the unreadable library index untouched.")
            } else if let d = try? enc.encode(idxSnap) {
                self.atomicWriteKeepingGeneration(d, to: self.indexFileURL)
            } else {
                NSLog("[DocumentLibraryStore] Could not encode library index during flush.")
            }
            if !self.tabSessionWritable {
                NSLog("[DocumentLibraryStore] Flush kept the tab session untouched — not adopted by any window.")
            } else if let t = try? enc.encode(tabSnap) {
                self.atomicWriteKeepingGeneration(t, to: self.tabsFileURL)
            } else {
                NSLog("[DocumentLibraryStore] Could not encode tab session during flush.")
            }
        }
        if !pendingPages.isEmpty {
            stateLock.lock()
            for docID in pendingPages.keys {
                queuedPageWrites.removeValue(forKey: docID)
            }
            stateLock.unlock()
        }
    }

    // MARK: - Queries

    func activeDocuments(in parentID: UUID?) -> [HomeDocumentItem] {
        stateLock.lock()
        defer { stateLock.unlock() }
        return documents.filter { !$0.isTrashed && $0.parentID == parentID }
    }

    func allActiveDocuments() -> [HomeDocumentItem] {
        stateLock.lock()
        defer { stateLock.unlock() }
        return documents.filter { !$0.isTrashed }
    }

    func trashedDocuments() -> [HomeDocumentItem] {
        stateLock.lock()
        defer { stateLock.unlock() }
        return documents.filter { $0.isTrashed }
    }

    func document(withID id: UUID) -> HomeDocumentItem? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return documents.first(where: { $0.id == id })
    }

    func currentTabSession() -> PersistedTabSession {
        stateLock.lock()
        defer { stateLock.unlock() }
        return tabSession
    }

    func sanitizeName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "Unbenannt" }
        return String(trimmed.prefix(HomeDocumentItem.maxNameLength))
    }

    // MARK: - Create / Import Notebook

    @discardableResult
    func createNotebook(name: String,
                        template: PageTemplateDescriptor,
                        coverImage: UIImage? = nil,
                        parentID: UUID? = nil,
                        initialPages: [NotebookPage]? = nil,
                        sourceWindowID: UUID? = nil) -> HomeDocumentItem {
        let cleanName = sanitizeName(name)
        let now = Date()
        let docID = UUID()
        let pagesToSave: [NotebookPage]
        if let initialPages, !initialPages.isEmpty {
            pagesToSave = initialPages
        } else if let coverImage, coverImage.size.width > 1, coverImage.size.height > 1 {
            // V203 (#7): the cover IS the first page — a completely normal page that can be
            // ordered, deleted, drawn on, and duplicated ("Umschlag verhält sich komplett
            // normal wie Papier"). A new notebook starts with the cover page + the chosen
            // paper template page (2 pages). The Home thumbnail simply renders page 1.
            pagesToSave = [
                NotebookPage(strokes: [], template: .importedImage(from: coverImage)),
                NotebookPage(strokes: [], template: template),
            ]
        } else {
            pagesToSave = [NotebookPage(strokes: [], template: template)]
        }
        lastUsedNotebookTemplate = template
        PageTemplateStore.shared.recordUsed(template)

        let firstAspect = max(0.45, min(2.2, pagesToSave[0].template.aspectRatio))
        let coverAspect: CGFloat
        if let cover = coverImage, cover.size.width > 1, cover.size.height > 1 {
            coverAspect = max(0.45, min(2.2, cover.size.height / cover.size.width))
        } else {
            coverAspect = firstAspect
        }

        let item = HomeDocumentItem(
            id: docID,
            name: cleanName,
            parentID: parentID,
            isFavorite: false,
            isTrashed: false,
            trashedAt: nil,
            createdAt: now,
            updatedAt: now,
            pageCount: pagesToSave.count,
            hasCover: coverImage != nil,
            coverAspectRatio: coverAspect,
            firstPageAspectRatio: firstAspect,
            lastClosedPageIndex: 0,
            contentRevision: 1
        )

        stateLock.lock()
        documents.insert(item, at: 0)
        stateLock.unlock()

        // Generate instant thumbnail for the Home grid right away.
        if let coverImage {
            let thumb = Self.makeScaledThumbnail(from: coverImage, maxLongEdge: 440)
            let key = self.thumbCacheKey(for: docID, hasCover: false, rev: 1)
            thumbnailCache.setObject(thumb, forKey: key as NSString, cost: Self.imageMemoryCost(thumb))
            ioQueue.async {
                self.writeCoverFiles(coverImage, thumb: thumb, for: docID)
            }
        } else if let p0 = pagesToSave.first {
            let aspect = firstAspect
            let tw: CGFloat = aspect >= 1 ? 300 : 380
            let th = max(80, round(tw * aspect))
            if let rendered = PassivePageRenderer.render(
                strokes: p0.strokes,
                template: p0.template,
                pixelSize: CGSize(width: tw, height: th),
                includeTemplate: true) {
                let key = self.thumbCacheKey(for: docID, hasCover: false, rev: 1)
                thumbnailCache.setObject(rendered, forKey: key as NSString, cost: Self.imageMemoryCost(rendered))
                let url = self.page0ThumbURL(for: docID)
                let docDir = self.documentFolderURL(for: docID)
                ioQueue.async {
                    try? FileManager.default.createDirectory(at: docDir, withIntermediateDirectories: true)
                    if let jpg = rendered.jpegData(compressionQuality: 0.84) {
                        try? jpg.write(to: url, options: .atomic)
                    }
                }
            }
        }

        // Write manifest + all initial pages + any imported image/PDF assets immediately
        // on the background serial queue (before any subsequent load for `docID` can run!).
        // Also persist the lightweight index right away so even an abrupt force-quit keeps the book.
        let initialSnapshot = pagesToSave
        var initialAssets: [(UUID, UIImage)] = []
        var seenInit = Set<UUID>()
        for pg in initialSnapshot {
            if let tplID = pg.template.importedImageID,
               seenInit.insert(tplID).inserted,
               !assetExistsOnDisk(tplID),
               let img = PageTemplateImageCache.shared.image(for: tplID) {
                initialAssets.append((tplID, img))
            }
            for s in pg.strokes {
                if let aid = s.imageAssetID, seenInit.insert(aid).inserted,
                   !assetExistsOnDisk(aid),
                   let img = ImageAssetStore.shared.fullImage(for: aid) {
                    initialAssets.append((aid, img))
                }
                if let oaid = s.originalImageAssetID, seenInit.insert(oaid).inserted,
                   !assetExistsOnDisk(oaid),
                   let img = ImageAssetStore.shared.fullImage(for: oaid) {
                    initialAssets.append((oaid, img))
                }
            }
        }
        scheduleSaveIndex(synchronous: true)
        // V195 (#15): A brand-new notebook's initial page list IS the complete truth (this
        // process just created it), so unlock structural writes before the first manifest write.
        markDocumentPagesLoaded(docID)
        // V205 (#7e): die ERSTEN Seiten (Umschlag = Seite 1 + Papier) SYNCHRON persistieren —
        // ein unmittelbar folgendes Öffnen darf das Manifest nie verfehlen (Fallback war
        // „eine leere Seite" statt Umschlag + Papier).
        let writeDone = DispatchSemaphore(value: 0)
        ioQueue.async {
            for (aid, img) in initialAssets {
                self.writeAssetIfMissing(img, id: aid)
            }
            self.writePagesToDisk(initialSnapshot,
                                  dirtyPageIDs: nil,
                                  unloadedPageIDs: [],
                                  documentID: docID,
                                  revision: 1,
                                  updatedAt: now)
            writeDone.signal()
        }
        writeDone.wait()
        postLibraryChanged(sourceWindowID: sourceWindowID, documentID: docID)
        return item
    }

    // MARK: - Async Lazy Document Loading (Never blocks Main Thread or preloads all docs)

    /// V191 (#13/#23): Loads ONLY `manifest.json` (page sizes, bookmarks, outlines) plus a small
    /// window around `initialPageIndex` so even a 1,000+ page notebook opens instantaneously
    /// with accurate full-document vertical scrollbar height while off-screen pages stay unloaded!
    func loadDocumentPageSkeletons(for documentID: UUID,
                                   initialPageIndex: Int = 0,
                                   radius: Int = 2,
                                   completion: @escaping (LazyDocumentLoadResult) -> Void) {
        ioQueue.async {
            let dec = self.makeDecoder()
            let mURL = self.manifestURL(for: documentID)
            guard let mData = try? Data(contentsOf: mURL),
                  let manifest = try? dec.decode(DocumentPageManifest.self, from: mData),
                  !manifest.pageIDs.isEmpty else {
                // V218 (#1): „Dokument komplett leer" — wenn das Manifest fehlt/leer/
                // unlesbar war, ersetzte der Fallback das GANZE Dokument durch EINE leere
                // Seite (die dann auch noch gespeichert werden konnte). JETZT: die
                // vorhandenen Seiten-DATEIEN rekonstruieren (besser unsortiert als weg),
                // den Latch ÖFFNEN (damit der nächste Struktur-Save das Manifest heilt)
                // und nur wenn WIRKLICH nichts da ist, den Platzhalter zeigen.
                if let recovered = self.readPersistedPages(for: documentID), !recovered.isEmpty {
                    // Latch ÖFFNEN — der nächste Struktur-Save schreibt ein neues, korrektes
                    // Manifest (Selbstheilung statt dauerhaft leeres Dokument).
                    self.markDocumentPagesLoaded(documentID)
                    NSLog("[DocumentLibraryStore] Skeleton fallback recovered %ld page(s) for %@.",
                          recovered.count, documentID.uuidString)
                    DispatchQueue.main.async {
                        completion(LazyDocumentLoadResult(pages: recovered, unloadedPageIDs: []))
                    }
                    return
                }
                self.markDocumentPagesNotLoaded(documentID)
                let fallback = [NotebookPage(strokes: [], template: .defaultBlankA5)]
                DispatchQueue.main.async {
                    completion(LazyDocumentLoadResult(pages: fallback, unloadedPageIDs: [],
                                                      usedFallback: true))
                }
                return
            }
            let total = manifest.pageIDs.count
            // Small documents (<= 6 pages) load all at once; larger documents lazy-load off-screen pages!
            if total <= 6 {
                let read = self.readPagesFromDiskChecked(for: documentID)
                DispatchQueue.main.async {
                    completion(LazyDocumentLoadResult(pages: read.pages, unloadedPageIDs: [],
                                                      usedFallback: read.isFallback))
                }
                return
            }
            let clamped = max(0, min(total - 1, initialPageIndex))
            let low = max(0, clamped - radius)
            let high = min(total - 1, clamped + radius)
            var dimByID: [UUID: PersistedPageDimension] = [:]
            if let dims = manifest.pageDimensions {
                for d in dims { dimByID[d.id] = d }
            }
            var result: [NotebookPage] = []
            result.reserveCapacity(total)
            var unloaded = Set<UUID>()
            for (idx, pid) in manifest.pageIDs.enumerated() {
                if idx >= low && idx <= high {
                    let pURL = self.pageFileURL(documentID: documentID, pageID: pid)
                    if let pData = try? Data(contentsOf: pURL),
                       let page = try? dec.decode(NotebookPage.self, from: pData) {
                        result.append(page)
                        continue
                    }
                }
                if let dim = dimByID[pid] {
                    let stubOrientation: PageOrientation = dim.widthMM > dim.heightMM ? .landscape : .portrait
                    let stubTemplate = PageTemplateDescriptor(
                        paperSize: .custom,
                        widthMillimeters: dim.widthMM,
                        heightMillimeters: dim.heightMM,
                        orientation: stubOrientation,
                        pattern: .blank,
                        paperColor: .white
                    )
                    let stub = NotebookPage(
                        id: pid,
                        widthMillimeters: dim.widthMM,
                        heightMillimeters: dim.heightMM,
                        template: stubTemplate,
                        strokes: [],
                        isBookmarked: dim.isBookmarked,
                        outlineTitle: dim.outlineTitle
                    )
                    result.append(stub)
                    unloaded.insert(pid)
                } else {
                    // Legacy v1 manifest without dimensions: read page lightweight or default A5 stub.
                    let pURL = self.pageFileURL(documentID: documentID, pageID: pid)
                    if let pData = try? Data(contentsOf: pURL),
                       let page = try? dec.decode(NotebookPage.self, from: pData) {
                        let wMM = page.template.physicalSizeMM.width
                        let hMM = page.template.physicalSizeMM.height
                        let stubOrientation: PageOrientation = wMM > hMM ? .landscape : .portrait
                        let stubTemplate = PageTemplateDescriptor(
                            paperSize: .custom,
                            widthMillimeters: wMM,
                            heightMillimeters: hMM,
                            orientation: stubOrientation,
                            pattern: .blank,
                            paperColor: .white
                        )
                        let stub = NotebookPage(
                            id: pid,
                            widthMillimeters: page.widthMillimeters,
                            heightMillimeters: page.heightMillimeters,
                            template: stubTemplate,
                            strokes: [],
                            isBookmarked: page.isBookmarked,
                            outlineTitle: page.outlineTitle
                        )
                        result.append(stub)
                        unloaded.insert(pid)
                    }
                }
            }
            if result.isEmpty {
                result = [NotebookPage(strokes: [], template: .defaultBlankA5)]
                unloaded.removeAll()
            }
            DispatchQueue.main.async {
                completion(LazyDocumentLoadResult(pages: result, unloadedPageIDs: unloaded))
            }
        }
    }

    /// Loads a single page asynchronously from disk (used while scrolling through lazy-loaded books).
    func loadSinglePage(documentID: UUID,
                        pageID: UUID,
                        completion: @escaping (NotebookPage?) -> Void) {
        ioQueue.async {
            let dec = self.makeDecoder()
            let pURL = self.pageFileURL(documentID: documentID, pageID: pageID)
            let page: NotebookPage? = autoreleasepool {
                if let data = try? Data(contentsOf: pURL),
                   let decoded = try? dec.decode(NotebookPage.self, from: data) {
                    return decoded
                }
                // V196 (#16): same previous-generation fallback as `readPersistedPages` — a lazy
                // page loaded while scrolling must be as recoverable as one loaded at open time.
                let bakURL = self.pDir_bakURL(documentID: documentID, pageID: pageID)
                if let data = try? Data(contentsOf: bakURL),
                   let decoded = try? dec.decode(NotebookPage.self, from: data) {
                    NSLog("[DocumentLibraryStore] Recovered lazy page %@ of %@ from its previous generation.",
                          pageID.uuidString, documentID.uuidString)
                    self.atomicWrite(data, to: pURL)
                    return decoded
                }
                return nil
            }
            DispatchQueue.main.async {
                completion(page)
            }
        }
    }

    func loadDocumentPages(for documentID: UUID,
                           completion: @escaping ([NotebookPage]) -> Void) {
        ioQueue.async {
            let loaded = self.readPagesFromDisk(for: documentID)
            DispatchQueue.main.async {
                completion(loaded)
            }
        }
    }

    /// V193 (#15): `nil` means "this document has NO persisted pages yet" (a genuinely new /
    /// empty notebook). It deliberately does NOT return a synthetic blank A5 page, because that
    /// synthetic page used to be written back over a real multi-page document.
    func readPersistedPages(for documentID: UUID) -> [NotebookPage]? {
        let dec = makeDecoder()
        let fm = FileManager.default
        let mURL = manifestURL(for: documentID)
        var orderedIDs: [UUID] = []
        if let mData = try? Data(contentsOf: mURL),
           let manifest = try? dec.decode(DocumentPageManifest.self, from: mData),
           !manifest.pageIDs.isEmpty {
            orderedIDs = manifest.pageIDs
        } else {
            // Recovery: if manifest.json was lost or corrupted, recover any persisted page files
            // (ordered by modification date so the reading order survives).
            let pDir = pagesFolderURL(for: documentID)
            if let files = try? fm.contentsOfDirectory(
                at: pDir,
                includingPropertiesForKeys: [.contentModificationDateKey]
            ) {
                // `.bak` copies have the extension "bak" and are therefore never listed here.
                let jsonFiles = files.filter { $0.pathExtension == "json" }.sorted { a, b in
                    let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]))?
                        .contentModificationDate ?? .distantPast
                    let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]))?
                        .contentModificationDate ?? .distantPast
                    return da < db
                }
                orderedIDs = jsonFiles.compactMap {
                    UUID(uuidString: $0.deletingPathExtension().lastPathComponent)
                }
                if !orderedIDs.isEmpty {
                    NSLog("[DocumentLibraryStore] manifest.json missing/corrupt for %@ — recovered %ld page file(s).",
                          documentID.uuidString, orderedIDs.count)
                }
            }
        }
        guard !orderedIDs.isEmpty else { return nil }
        var pages: [NotebookPage] = []
        pages.reserveCapacity(orderedIDs.count)
        var unreadable = 0
        for pid in orderedIDs {
            let pURL = pageFileURL(documentID: documentID, pageID: pid)
            if let pData = try? Data(contentsOf: pURL),
               let page = try? dec.decode(NotebookPage.self, from: pData) {
                pages.append(page)
                continue
            }
            // V195 (#15): The live page file is missing or undecodable. Fall back to the previous
            // generation (`<pageID>.json.bak`) that `backupExistingPageFiles` keeps, so a failed or
            // interrupted write costs the last edit instead of the whole page.
            let bakURL = pDir_bakURL(documentID: documentID, pageID: pid)
            if let bakData = try? Data(contentsOf: bakURL),
               let page = try? dec.decode(NotebookPage.self, from: bakData) {
                NSLog("[DocumentLibraryStore] Recovered page %@ of %@ from its previous generation.",
                      pid.uuidString, documentID.uuidString)
                // Promote the recovered copy so the document is whole again on disk.
                atomicWrite(bakData, to: pURL)
                pages.append(page)
                continue
            }
            unreadable += 1
            NSLog("[DocumentLibraryStore] Could not decode page %@ of %@.",
                  pid.uuidString, documentID.uuidString)
        }
        if unreadable > 0 {
            NSLog("[DocumentLibraryStore] %ld of %ld page file(s) of %@ were missing/unreadable.",
                  unreadable, orderedIDs.count, documentID.uuidString)
        }
        // A document with known page IDs but zero readable files is an ERROR, not a blank
        // notebook. Returning `nil` here keeps every other page file on disk untouched.
        guard !pages.isEmpty else {
            markDocumentPagesNotLoaded(documentID)
            return nil
        }
        // V195 (#15): Only a COMPLETE read unlocks structural writes for this document. If even
        // one page file was missing or unreadable the in-memory array is not the whole truth and
        // must never replace `manifest.json`.
        if unreadable == 0 {
            markDocumentPagesLoaded(documentID)
        } else {
            markDocumentPagesNotLoaded(documentID)
        }
        return pages
    }

    private func readPagesFromDisk(for documentID: UUID) -> [NotebookPage] {
        readPagesFromDiskChecked(for: documentID).pages
    }

    /// V220 (#1): wie `readPagesFromDisk`, meldet aber mit `isFallback`, ob die leere A5 ein
    /// NOTFALL-Platzhalter ist (Inhalt auf Disk vorhanden, aber nicht lesbar) statt echtes,
    /// neu angelegtes Dokument.
    private func readPagesFromDiskChecked(for documentID: UUID)
        -> (pages: [NotebookPage], isFallback: Bool) {
        if let loaded = readPersistedPages(for: documentID) { return (loaded, false) }
        // V195 (#15): No readable page could be produced. For a genuinely new notebook that is
        // fine (one blank sheet), but for a document that already HAS files on disk this is a
        // read error — the blank sheet must never be saved over the real content, so the load
        // latch stays closed and every structural write for it is refused.
        // V221 (#1): „EIN EINZIGES BLATT EINE EINZIGE LEERE A5 SEITE!!! Mein Hefter stand
        // auf dem Spiel" — der alte `else`-Zweig hielt JEDE Lese-/Listen-Störung für „neues
        // leeres Notizbuch" (isFallback = false + `markDocumentPagesLoaded` = Latch OFFEN).
        // Ein transienter Lesefehler (z.B. direkt nach dem Update) machte die Notfall-A5 zur
        // „echten" Seite — die Anzeige fror auf der leeren Seite ein UND der nächste
        // Struktur-Save konnte das echte Dokument per Orphan-Sweep überschreiben. JETZT gilt
        // „neu" NUR bei SICHER verifizierter Abwesenheit — jeder Fehler bleibt geschützter
        // Platzhalter (Latch ZU, nie speicherbar, Auto-Retry läuft weiter).
        if verifiedNoPersistedContent(documentID) {
            markDocumentPagesLoaded(documentID)
            return ([NotebookPage(strokes: [], template: .defaultBlankA5)], false)
        }
        NSLog("[DocumentLibraryStore] Document %@ unreadable — refusing to treat it as blank.",
              documentID.uuidString)
        return ([NotebookPage(strokes: [], template: .defaultBlankA5)], true)
    }

    /// V221 (#1): true NUR wenn die Abwesenheit von Inhalt SICHER VERIFIZIERT ist:
    /// keine Manifest-Datei, UND der Seiten-Ordner existiert nicht (wirklich neu) bzw.
    /// wurde erfolgreich gelistet und enthält keine Seiten-Datei. Jeder Listen-/Lesefehler
    /// liefert false (= unbekannt → geschützter Platzhalter statt „leeres Notizbuch").
    private func verifiedNoPersistedContent(_ documentID: UUID) -> Bool {
        let fm = FileManager.default
        if fm.fileExists(atPath: manifestURL(for: documentID).path) { return false }
        let pDir = pagesFolderURL(for: documentID)
        if !fm.fileExists(atPath: pDir.path) {
            // Ordner existiert nicht = wirklich neues Dokument (Anlage-Flow).
            return true
        }
        do {
            let files = try fm.contentsOfDirectory(at: pDir, includingPropertiesForKeys: nil)
            return !files.contains { $0.pathExtension == "json" }
        } catch {
            // Listung fehlgeschlagen = UNBEKANNT, nicht „neu".
            return false
        }
    }

    /// True when the document folder already holds a manifest or at least one page file.
    private func documentHasPersistedContent(_ documentID: UUID) -> Bool {
        let fm = FileManager.default
        if let d = try? Data(contentsOf: manifestURL(for: documentID)), !d.isEmpty { return true }
        if let files = try? fm.contentsOfDirectory(at: pagesFolderURL(for: documentID),
                                                   includingPropertiesForKeys: nil) {
            return files.contains { $0.pathExtension == "json" }
        }
        return false
    }

    // MARK: - Incremental Per-Page Auto-Save & Cross-Window Live Sync

    /// Persists ONLY modified pages (plus updated manifest & referenced image assets)
    /// on the serial background queue, then notifies sibling windows live.
    /// Pass `dirtyPageIDs == nil` when inserting/reordering/deleting pages or saving all.
    func saveDocumentContent(documentID: UUID,
                             pages: [NotebookPage],
                             dirtyPageIDs: Set<UUID>?,
                             unloadedPageIDs: Set<UUID> = [],
                             refreshPage0Thumbnail: Bool = false,
                             snapshotIsPlaceholder: Bool = false,
                             sourceWindowID: UUID) {
        guard !pages.isEmpty else { return }
        // V220 (#1): „Was wäre wohl passiert wenn ich auf der leeren Seite was geändert
        // hätte!!! Mein Hefter stand auf dem Spiel" — ein SYNTHETISCHER Platzhalter
        // (Notfall-A5 nach Lesefehler) wird NIEMALS geschrieben — weder per-page noch
        // strukturell. Sonst ersetzt er später echte Seiten.
        if snapshotIsPlaceholder {
            NSLog("[DocumentLibraryStore] Refusing to save synthetic placeholder snapshot for %@.",
                  documentID.uuidString)
            return
        }
        // V195 (#15) DATA-LOSS GUARD: a structural save rewrites `manifest.json` and sweeps away
        // every page file the snapshot does not contain. It is therefore only allowed for a
        // document whose COMPLETE page set was read from disk in this process.
        //
        // Note the deliberate downgrade instead of a hard refusal: when the pages are not known
        // to be loaded we still persist the pages we DO have, but only as individual page files
        // (`dirty  = all visible ids`), never as a new manifest and never with an orphan sweep.
        // That keeps newly drawn ink safe without ever risking a manifest/delete on a document
        // whose full page list this process has not seen.
        // V195 (#15): If this document already HAS content on disk but its pages were never read
        // into this process, the in-memory array is the placeholder/stub sheet shown while loading.
        // V217 (Speicher-Audit): die alte harte REFUSAL hat GENAU den Fall verworfen, in dem
        // Nutzer-Inhalt existiert („Muss sofort nach dem Zeichnen speichern"): Wer während des
        // Ladens zeichnete, dessen Striche wurden nie geschrieben. Stattdessen gilt jetzt das
        // Downgrade (per-Page, kein Manifest-Rewrite, kein Orphan-Sweep) + die bestehenden
        // Schutzmechanismen: `unloadedPageIDs`-Skip (kein Stub überschreibt je eine echte
        // Seite), `.bak`-Backups vor jedem Seiten-Write und die Manifest-Gate
        // (`completePageSet`) — „new ink is never at risk".
        if !arePagesFullyLoaded(documentID), documentHasPersistedContent(documentID) {
            NSLog("[DocumentLibraryStore] Save for %@ during load -> per-page downgrade (user ink preserved).",
                  documentID.uuidString)
        }
        let effectiveDirty: Set<UUID>?
        if dirtyPageIDs == nil, !arePagesFullyLoaded(documentID) {
            NSLog("[DocumentLibraryStore] Structural save for %@ downgraded to per-page save — full page set not loaded in this process.",
                  documentID.uuidString)
            effectiveDirty = Set(pages.map(\.id))
        } else if dirtyPageIDs == nil, !unloadedPageIDs.isEmpty,
                  let known = document(withID: documentID), pages.count < known.pageCount {
            // V220 (#1): Zweite Verteidigungslinie — ein struktureller Snapshot, der
            // KLEINER als die bekannte Seitenzahl ist, während noch Stubs nachgeladen
            // werden, ist nie ein legitimes Löschen, sondern ein verkürztes Arbeits-Array
            // („1 leere Seite überschreibt 13 echte"-Klasse). Dann NIEMALS das Manifest
            // neu schreiben — nur per-page persistieren.
            NSLog("[DocumentLibraryStore] Structural save for %@ downgraded — snapshot (%ld) smaller than known page count (%ld) with lazy stubs pending.",
                  documentID.uuidString, pages.count, known.pageCount)
            effectiveDirty = Set(pages.map(\.id))
        } else {
            effectiveDirty = dirtyPageIDs
        }
        let now = Date()
        let firstAspect = max(0.45, min(2.2, pages[0].template.aspectRatio))
        var newRevision: UInt64 = 1
        var shouldNotifyLibrary = false

        stateLock.lock()
        if let idx = documents.firstIndex(where: { $0.id == documentID }) {
            documents[idx].updatedAt = now
            let oldCount = documents[idx].pageCount
            let oldAspect = documents[idx].firstPageAspectRatio
            // V195 (#15): page count & first-page aspect describe the WHOLE document. A partial
            // snapshot (structural save downgraded above) must never overwrite them — otherwise a
            // 13-page notebook would advertise 1 page in the library and `lastClosedPageIndex`
            // would be clamped onto the placeholder.
            if effectiveDirty == nil {
                documents[idx].pageCount = pages.count
                documents[idx].firstPageAspectRatio = firstAspect
            }
            documents[idx].contentRevision &+= 1
            if documents[idx].contentRevision == 0 { documents[idx].contentRevision = 1 }
            newRevision = documents[idx].contentRevision
            shouldNotifyLibrary = effectiveDirty == nil &&
                ((oldCount != pages.count) || abs(oldAspect - firstAspect) > 0.01)
        } else {
            stateLock.unlock()
            // V195 (#15): Loud instead of silent — a save that lands here would vanish.
            NSLog("[DocumentLibraryStore] Save for unknown document %@ ignored.", documentID.uuidString)
            return
        }
        stateLock.unlock()

        let page0Snapshot = pages[0]
        let page0IsDirty = refreshPage0Thumbnail || effectiveDirty == nil ||
            (effectiveDirty?.contains(page0Snapshot.id) ?? false)

        // Capture snapshot of referenced images that are currently in memory so the background
        // queue can flush any newly-added assets to disk without touching UIKit off-thread.
        let pagesToInspect: [NotebookPage]
        if let dirty = effectiveDirty {
            pagesToInspect = pages.filter { dirty.contains($0.id) }
        } else {
            pagesToInspect = pages
        }
        var newAssetsToPersist: [(UUID, UIImage)] = []
        var seenAssets = Set<UUID>()
        for pg in pagesToInspect {
            if let tplID = pg.template.importedImageID,
               seenAssets.insert(tplID).inserted,
               !assetExistsOnDisk(tplID),
               let img = PageTemplateImageCache.shared.image(for: tplID) {
                newAssetsToPersist.append((tplID, img))
            }
            for stroke in pg.strokes {
                if let imgID = stroke.imageAssetID,
                   seenAssets.insert(imgID).inserted,
                   !assetExistsOnDisk(imgID),
                   let img = ImageAssetStore.shared.fullImage(for: imgID) {
                    newAssetsToPersist.append((imgID, img))
                }
                if let origID = stroke.originalImageAssetID,
                   seenAssets.insert(origID).inserted,
                   !assetExistsOnDisk(origID),
                   let img = ImageAssetStore.shared.fullImage(for: origID) {
                    newAssetsToPersist.append((origID, img))
                }
            }
        }

        let revCopy = newRevision
        // V193 (#15): Remember the newest pending snapshot so `flushSynchronously()` (app going to
        // the background / terminating) can guarantee pages + manifest reach the disk synchronously.
        stateLock.lock()
        queuedPageWrites[documentID] = QueuedPageWrite(
            pages: pages,
            dirtyPageIDs: effectiveDirty,
            unloadedPageIDs: unloadedPageIDs,
            revision: revCopy,
            updatedAt: now
        )
        stateLock.unlock()
        ioQueue.async {
            for (assetID, image) in newAssetsToPersist {
                self.writeAssetIfMissing(image, id: assetID)
            }
            self.writePagesToDisk(pages,
                                  dirtyPageIDs: effectiveDirty,
                                  unloadedPageIDs: unloadedPageIDs,
                                  documentID: documentID,
                                  revision: revCopy,
                                  updatedAt: now)
            self.stateLock.lock()
            self.queuedPageWrites.removeValue(forKey: documentID)
            self.stateLock.unlock()
        }
        if effectiveDirty == nil {
            scheduleSaveIndex(synchronous: true)
        } else {
            scheduleSaveIndex()
        }

        // V206 (#6): IMMER wenn sich die erste Seite ändert (auch Umschlag-Dokumente!).
        if page0IsDirty && !unloadedPageIDs.contains(page0Snapshot.id) {
            regeneratePage0Thumbnail(documentID: documentID, page0: page0Snapshot, revision: newRevision)
        }

        // Broadcast live document update to other windows displaying the SAME document!
        let payload = DocumentRemoteSyncPayload(
            sourceWindowID: sourceWindowID,
            documentID: documentID,
            revision: newRevision,
            pages: pages,
            dirtyPageIDs: effectiveDirty
        )
        DispatchQueue.main.async {
            NotificationCenter.default.post(
                name: Self.documentContentDidChangeNotification,
                object: self,
                userInfo: [
                    Self.sourceWindowIDKey: sourceWindowID,
                    Self.documentIDKey: documentID,
                    Self.syncPayloadKey: payload
                ]
            )
            if shouldNotifyLibrary {
                NotificationCenter.default.post(
                    name: Self.libraryDidChangeNotification,
                    object: self,
                    userInfo: [
                        Self.sourceWindowIDKey: sourceWindowID,
                        Self.documentIDKey: documentID
                    ]
                )
            }
        }
    }

    private func writePagesToDisk(_ pages: [NotebookPage],
                                  dirtyPageIDs: Set<UUID>?,
                                  unloadedPageIDs: Set<UUID> = [],
                                  documentID: UUID,
                                  revision: UInt64,
                                  updatedAt: Date) {
        let fm = FileManager.default
        let pDir = pagesFolderURL(for: documentID)
        try? fm.createDirectory(at: pDir, withIntermediateDirectories: true)
        let enc = makeEncoder()
        // V195 (#15): A page file is only ever replaced after the NEW content has been written
        // successfully, and the previous file is kept as `<pageID>.json.bak` until then. A full
        // disk, a kill during the write, or a bad encode can therefore no longer destroy the last
        // good copy of a page the user has drawn on.
        backupExistingPageFiles(in: pDir, for: pages, dirtyPageIDs: dirtyPageIDs)

        // V195 (#15): The manifest is the authority over which page files exist, and the orphan
        // sweep below deletes everything it does not list. Therefore BOTH are gated on the single
        // trustworthy fact we have: whether this process has read the document's complete page set
        // from disk. Page FILES are still written regardless — new ink is never at risk — but a
        // partially known page list can never redefine the document.
        let completePageSet = arePagesFullyLoaded(documentID)
        let keepIDs = Set(pages.map(\.id))
        for page in pages {
            let fileURL = pDir.appendingPathComponent("\(page.id.uuidString).json")
            // V191 (#23): NEVER overwrite an unloaded lazy stub onto an existing persisted page!
            if unloadedPageIDs.contains(page.id) && fm.fileExists(atPath: fileURL.path) {
                continue
            }
            let mustWrite: Bool
            if let dirty = dirtyPageIDs {
                mustWrite = dirty.contains(page.id) || !fm.fileExists(atPath: fileURL.path)
            } else {
                mustWrite = true
            }
            if mustWrite {
                // Ensure any imported template/canvas assets referenced by this page are persisted.
                if let tplID = page.template.importedImageID,
                   !assetExistsOnDisk(tplID),
                   let img = PageTemplateImageCache.shared.image(for: tplID) {
                    writeAssetIfMissing(img, id: tplID)
                }
                for s in page.strokes {
                    if let aid = s.imageAssetID,
                       !assetExistsOnDisk(aid),
                       let img = ImageAssetStore.shared.fullImage(for: aid) {
                        writeAssetIfMissing(img, id: aid)
                    }
                    if let oaid = s.originalImageAssetID,
                       !assetExistsOnDisk(oaid),
                       let img = ImageAssetStore.shared.fullImage(for: oaid) {
                        writeAssetIfMissing(img, id: oaid)
                    }
                }
                autoreleasepool {
                    do {
                        let data = try enc.encode(page)
                        self.atomicWrite(data, to: fileURL)
                    } catch {
                        NSLog("[DocumentLibraryStore] Failed to encode page %@: %@", page.id.uuidString, String(describing: error))
                    }
                }
            }
        }

        // Remove orphaned page files when pages were deleted.
        if dirtyPageIDs == nil, completePageSet,
           let contents = try? fm.contentsOfDirectory(at: pDir, includingPropertiesForKeys: nil) {
            for url in contents where url.pathExtension == "json" {
                let stem = url.deletingPathExtension().lastPathComponent
                if let uuid = UUID(uuidString: stem), !keepIDs.contains(uuid) {
                    try? fm.removeItem(at: url)
                    // V195 (#15): the previous generation of a truly deleted page goes too.
                    try? fm.removeItem(at: pDir_bakURL(documentID: documentID, pageID: uuid))
                }
            }
        }

        let dims = pages.map { pg in
            PersistedPageDimension(
                id: pg.id,
                widthMM: pg.template.physicalSizeMM.width,
                heightMM: pg.template.physicalSizeMM.height,
                isBookmarked: pg.isBookmarked,
                outlineTitle: pg.outlineTitle
            )
        }
        guard completePageSet else {
            // V195 (#15): A partial page set must not redefine the document, but bookmarks and
            // outline titles of the pages we just wrote DO have to reach the manifest — that is
            // what the lazy page skeletons read while off-screen pages are still unloaded.
            patchManifestDimensions(for: documentID,
                                    with: dims,
                                    revision: revision,
                                    updatedAt: updatedAt)
            NSLog("[DocumentLibraryStore] Manifest for %@ patched per page — complete page set not loaded in this process.",
                  documentID.uuidString)
            return
        }
        let manifest = DocumentPageManifest(
            version: 2,
            documentID: documentID,
            pageIDs: pages.map(\.id),
            pageDimensions: dims,
            contentRevision: revision,
            updatedAt: updatedAt
        )
        do {
            let mData = try enc.encode(manifest)
            atomicWrite(mData, to: manifestURL(for: documentID))
        } catch {
            NSLog("[DocumentLibraryStore] Failed to encode manifest for %@: %@", documentID.uuidString, String(describing: error))
        }
    }

    /// V195 (#15): Copies every page file that is about to be overwritten to `<pageID>.json.bak`
    /// before the new content is encoded. Cheap (same folder, only dirty pages), and it turns a
    /// failed or interrupted write into a recoverable situation instead of data loss.
    private func backupExistingPageFiles(in pDir: URL,
                                        for pages: [NotebookPage],
                                        dirtyPageIDs: Set<UUID>?) {
        let fm = FileManager.default
        let candidates: [NotebookPage]
        if let dirty = dirtyPageIDs {
            candidates = pages.filter { dirty.contains($0.id) }
        } else {
            candidates = pages
        }
        for page in candidates {
            let fileURL = pDir.appendingPathComponent("\(page.id.uuidString).json")
            guard fm.fileExists(atPath: fileURL.path) else { continue }
            let bakURL = pDir.appendingPathComponent("\(page.id.uuidString).json.bak")
            // Only keep ONE generation: the previous content of the page being replaced.
            try? fm.removeItem(at: bakURL)
            try? fm.copyItem(at: fileURL, to: bakURL)
        }
    }

    /// V195 (#15): Merges per-page metadata (bookmark flag, outline title, page size) into the
    /// existing `manifest.json` WITHOUT touching the page order or the page count. This keeps the
    /// outline and bookmark list correct for lazily restored documents, where a full manifest
    /// rewrite would be destructive.
    private func patchManifestDimensions(for documentID: UUID,
                                         with dims: [PersistedPageDimension],
                                         revision: UInt64,
                                         updatedAt: Date) {
        let dec = makeDecoder()
        guard let mData = try? Data(contentsOf: manifestURL(for: documentID)),
              var manifest = try? dec.decode(DocumentPageManifest.self, from: mData) else {
            return
        }
        // V218 (#1): „Tab gewechselt — Dokument leer" — wenn Struktur-Saves wegen
        // geschlossenem Latch auf Per-Page heruntergestuft wurden, kannte das Manifest
        // importierte Seiten NICHT und der Loader ersetzte sie durch EINE leere Seite
        // („komplett leer"). Bekannte Seiten werden weiterhin nie umsortiert — aber
        // SEITEN, DIE GESCHRIEBEN WURDEN, HÄNGEN WIR IMMER AN (Reihenfolge der
        // In-Memory-Liste). Verloren geht nichts mehr.
        let knownIDs = Set(manifest.pageIDs)
        let missing = dims.map { $0.id }.filter { !knownIDs.contains($0) }
        let patch = dims.filter { knownIDs.contains($0.id) }
        if patch.isEmpty && missing.isEmpty { return }
        if !missing.isEmpty {
            manifest.pageIDs.append(contentsOf: missing)
        }
        var byID: [UUID: PersistedPageDimension] = [:]
        for d in dims { byID[d.id] = d }
        var dims2 = manifest.pageDimensions ?? []
        var seen = Set<UUID>()
        for i in dims2.indices {
            if let updated = byID[dims2[i].id] {
                dims2[i] = updated
                seen.insert(dims2[i].id)
            }
        }
        for d in dims where !seen.contains(d.id) {
            dims2.append(d)
        }
        manifest.pageDimensions = dims2
        manifest.contentRevision = revision
        manifest.updatedAt = updatedAt
        let enc = makeEncoder()
        if let data = try? enc.encode(manifest) {
            atomicWrite(data, to: manifestURL(for: documentID))
        }
    }

    // MARK: - Asset Persistence (Lazy Global Pool)

    private func assetExistsOnDisk(_ id: UUID) -> Bool {
        let fm = FileManager.default
        let jpg = assetsDirURL.appendingPathComponent("\(id.uuidString).jpg").path
        if fm.fileExists(atPath: jpg) { return true }
        let png = assetsDirURL.appendingPathComponent("\(id.uuidString).png").path
        return fm.fileExists(atPath: png)
    }

    func persistAssetAsync(_ image: UIImage, id: UUID) {
        guard !assetExistsOnDisk(id) else { return }
        ioQueue.async {
            self.writeAssetIfMissing(image, id: id)
        }
    }

    /// V200 (#1): SYNCHRONOUS original-quality persist used by the PDF import pipeline —
    /// the import overlay only closes when every page is safely on disk ("während dem Laden
    /// in Ruhe alles geladen und gespeichert"). Runs on the CALLER's queue (use a background
    /// queue); `onComplete` fires after the write finished.
    func persistAssetAndWait(_ image: UIImage, id: UUID, onComplete: (() -> Void)? = nil) {
        if !assetExistsOnDisk(id) {
            writeAssetIfMissing(image, id: id)
        }
        onComplete?()
    }

    private func writeAssetIfMissing(_ image: UIImage, id: UUID) {
        guard !assetExistsOnDisk(id) else { return }
        autoreleasepool {
            let hasAlpha: Bool = {
                guard let alpha = image.cgImage?.alphaInfo else { return false }
                switch alpha {
                case .first, .last, .premultipliedFirst, .premultipliedLast:
                    return true
                default:
                    return false
                }
            }()
            if hasAlpha, let pngData = image.pngData() {
                let url = assetsDirURL.appendingPathComponent("\(id.uuidString).png")
                try? pngData.write(to: url, options: .atomic)
            } else if let jpgData = image.jpegData(compressionQuality: 0.95) {
                // V197 (#4): ORIGINAL quality — 0.90 visibly softened imported page
                // backgrounds and photos ("nicht runter schlechte Qualität machen").
                // V216 (#1): 0.95 statt 1.0 — bei 3400 px optisch identisch, aber viel
                // schneller zu enkodieren („die ladete nach dem Import ewig").
                let url = assetsDirURL.appendingPathComponent("\(id.uuidString).jpg")
                try? jpgData.write(to: url, options: .atomic)
            } else if let pngData = image.pngData() {
                let url = assetsDirURL.appendingPathComponent("\(id.uuidString).png")
                try? pngData.write(to: url, options: .atomic)
            }
        }
    }

    private func writeCoverFiles(_ cover: UIImage, thumb: UIImage, for docID: UUID) {
        let fm = FileManager.default
        let dir = documentFolderURL(for: docID)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        autoreleasepool {
            // V197 (#4): covers are shown large — keep ORIGINAL quality (old: 1600 px @ 0.88).
            let normalized = Self.makeScaledThumbnail(from: cover, maxLongEdge: 4096)
            if let full = normalized.jpegData(compressionQuality: 1.0) {
                try? full.write(to: coverFileURL(for: docID), options: .atomic)
            }
            if let small = thumb.jpegData(compressionQuality: 0.84) {
                try? small.write(to: coverThumbURL(for: docID), options: .atomic)
            }
        }
    }

    // MARK: - Metadata Mutations

    func renameDocument(id: UUID, to newName: String, sourceWindowID: UUID? = nil) {
        let clean = sanitizeName(newName)
        var changed = false
        var tabChanged = false
        stateLock.lock()
        if let idx = documents.firstIndex(where: { $0.id == id }),
           documents[idx].name != clean {
            documents[idx].name = clean
            documents[idx].updatedAt = Date()
            changed = true
        }
        for i in tabSession.tabs.indices where tabSession.tabs[i].documentID == id {
            if tabSession.tabs[i].title != clean {
                tabSession.tabs[i].title = clean
                tabChanged = true
            }
        }
        stateLock.unlock()
        if changed {
            scheduleSaveIndex()
            postLibraryChanged(sourceWindowID: sourceWindowID, documentID: id)
        }
        if tabChanged {
            scheduleSaveTabs(immediate: true)
            postTabsChanged(sourceWindowID: sourceWindowID)
        }
    }

    @discardableResult
    func toggleFavorite(id: UUID, sourceWindowID: UUID? = nil) -> Bool {
        var newState = false
        var changed = false
        stateLock.lock()
        if let idx = documents.firstIndex(where: { $0.id == id }) {
            documents[idx].isFavorite.toggle()
            newState = documents[idx].isFavorite
            changed = true
        }
        stateLock.unlock()
        if changed {
            scheduleSaveIndex()
            postLibraryChanged(sourceWindowID: sourceWindowID, documentID: id)
        }
        return newState
    }

    func moveDocument(id: UUID, toParent parentID: UUID?, sourceWindowID: UUID? = nil) {
        moveDocuments([id], toParent: parentID, sourceWindowID: sourceWindowID)
    }

    /// V191 (#12/#14): Batch-move multiple documents into a folder (or root `nil`).
    func moveDocuments(_ ids: Set<UUID>, toParent parentID: UUID?, sourceWindowID: UUID? = nil) {
        guard !ids.isEmpty else { return }
        var changed = false
        let now = Date()
        stateLock.lock()
        for idx in documents.indices where ids.contains(documents[idx].id) {
            if documents[idx].parentID != parentID {
                documents[idx].parentID = parentID
                documents[idx].updatedAt = now
                changed = true
            }
        }
        stateLock.unlock()
        if changed {
            scheduleSaveIndex(synchronous: true)
            postLibraryChanged(sourceWindowID: sourceWindowID, documentID: ids.first)
        }
    }

    /// V191 (#14): Appends ordered pages to the END of `targetDocumentID` directly on disk
    /// (works whether the target notebook is currently closed or open) and returns the new
    /// 0-based index of the first appended page via `completion`.
    func appendPages(_ incomingPages: [NotebookPage],
                     toDocumentID targetDocumentID: UUID,
                     sourceWindowID: UUID,
                     completion: @escaping (_ firstAppendedIndex: Int?, _ fullPages: [NotebookPage]?) -> Void) {
        guard !incomingPages.isEmpty else {
            completion(nil, nil)
            return
        }
        // Assign fresh unique page IDs so source & target never collide on disk during concurrent ops.
        let clonedPages: [NotebookPage] = incomingPages.map { src in
            var copy = src
            copy.id = UUID()
            return copy
        }
        var assetsToPersist: [(UUID, UIImage)] = []
        var seen = Set<UUID>()
        for pg in clonedPages {
            if let tplID = pg.template.importedImageID, seen.insert(tplID).inserted,
               !assetExistsOnDisk(tplID),
               let img = PageTemplateImageCache.shared.image(for: tplID) {
                assetsToPersist.append((tplID, img))
            }
            for s in pg.strokes {
                if let aid = s.imageAssetID, seen.insert(aid).inserted,
                   !assetExistsOnDisk(aid),
                   let img = ImageAssetStore.shared.fullImage(for: aid) {
                    assetsToPersist.append((aid, img))
                }
                if let oaid = s.originalImageAssetID, seen.insert(oaid).inserted,
                   !assetExistsOnDisk(oaid),
                   let img = ImageAssetStore.shared.fullImage(for: oaid) {
                    assetsToPersist.append((oaid, img))
                }
            }
        }
        ioQueue.async {
            for (aid, img) in assetsToPersist {
                self.writeAssetIfMissing(img, id: aid)
            }
            let existing = self.readPagesFromDisk(for: targetDocumentID)
            let firstAppended = existing.count
            let combined = existing + clonedPages
            let now = Date()
            var newRevision: UInt64 = 1
            self.stateLock.lock()
            if let idx = self.documents.firstIndex(where: { $0.id == targetDocumentID }) {
                self.documents[idx].pageCount = combined.count
                self.documents[idx].updatedAt = now
                self.documents[idx].contentRevision &+= 1
                if self.documents[idx].contentRevision == 0 { self.documents[idx].contentRevision = 1 }
                newRevision = self.documents[idx].contentRevision
            } else {
                self.stateLock.unlock()
                DispatchQueue.main.async { completion(nil, nil) }
                return
            }
            self.stateLock.unlock()

            let dirtyNew = Set(clonedPages.map(\.id))
            self.writePagesToDisk(combined,
                                  dirtyPageIDs: dirtyNew,
                                  unloadedPageIDs: [],
                                  documentID: targetDocumentID,
                                  revision: newRevision,
                                  updatedAt: now)
            self.scheduleSaveIndex(synchronous: true)
            let payload = DocumentRemoteSyncPayload(
                sourceWindowID: sourceWindowID,
                documentID: targetDocumentID,
                revision: newRevision,
                pages: combined,
                dirtyPageIDs: nil
            )
            DispatchQueue.main.async {
                NotificationCenter.default.post(
                    name: Self.documentContentDidChangeNotification,
                    object: self,
                    userInfo: [
                        Self.sourceWindowIDKey: sourceWindowID,
                        Self.documentIDKey: targetDocumentID,
                        Self.syncPayloadKey: payload
                    ]
                )
                NotificationCenter.default.post(
                    name: Self.libraryDidChangeNotification,
                    object: self,
                    userInfo: [
                        Self.sourceWindowIDKey: sourceWindowID,
                        Self.documentIDKey: targetDocumentID
                    ]
                )
                completion(firstAppended, combined)
            }
        }
    }

    /// V213 (#5): „Im Papierkorb landen keine Notizbücher" — gelöschte Notizbücher
    /// müssen im Papierkorb sichtbar WIEDERHERSTELLBAR sein.
    func restoreDocumentFromTrash(id: UUID, sourceWindowID: UUID? = nil) {
        stateLock.lock()
        guard let idx = documents.firstIndex(where: { $0.id == id }), documents[idx].isTrashed else {
            stateLock.unlock()
            return
        }
        documents[idx].isTrashed = false
        documents[idx].trashedAt = nil
        documents[idx].updatedAt = Date()
        stateLock.unlock()
        scheduleSaveIndex()
        postLibraryChanged(sourceWindowID: sourceWindowID, documentID: id)
    }

    /// V213 (#5): Notizbuch ENDGÜLTIG löschen — Seiten-Dateien, Manifest und
    /// Papierkorb-Reste dieses Dokuments mit entfernen.
    func purgeDocumentPermanently(id: UUID, sourceWindowID: UUID? = nil) {
        stateLock.lock()
        documents.removeAll { $0.id == id }
        let beforeCount = tabSession.tabs.count
        tabSession.tabs.removeAll { $0.documentID == id }
        let tabRemoved = beforeCount != tabSession.tabs.count
        if tabRemoved {
            if let active = tabSession.activeTabID,
               !tabSession.tabs.contains(where: { $0.id == active }) {
                tabSession.activeTabID = tabSession.tabs.first?.id
            }
        }
        stateLock.unlock()
        let fm = FileManager.default
        try? fm.removeItem(at: pagesFolderURL(for: id))
        try? fm.removeItem(at: manifestURL(for: id))
        PageTrashStore.shared.purgePages(ofDocument: id)
        if copiedDocumentID == id { copiedDocumentID = nil }
        scheduleSaveIndex()
        postLibraryChanged(sourceWindowID: sourceWindowID, documentID: id)
        if tabRemoved {
            scheduleSaveTabs(immediate: true)
            postTabsChanged(sourceWindowID: sourceWindowID)
        }
    }

    func moveDocumentToTrash(id: UUID, sourceWindowID: UUID? = nil) {
        var changed = false
        var tabRemoved = false
        stateLock.lock()
        if let idx = documents.firstIndex(where: { $0.id == id }), !documents[idx].isTrashed {
            documents[idx].isTrashed = true
            documents[idx].trashedAt = Date()
            documents[idx].updatedAt = Date()
            changed = true
        }
        let beforeCount = tabSession.tabs.count
        tabSession.tabs.removeAll { $0.documentID == id }
        if tabSession.tabs.count != beforeCount {
            tabRemoved = true
            if let active = tabSession.activeTabID,
               !tabSession.tabs.contains(where: { $0.id == active }) {
                tabSession.activeTabID = tabSession.tabs.first?.id
            }
        }
        stateLock.unlock()
        if copiedDocumentID == id { copiedDocumentID = nil }
        if changed {
            // V210 (#6): „wenn man ein Notizbuch löscht werden alle Seiten aus dem
            // Papierkorb auch gelöscht die zu diesem Notizbuch gehören".
            PageTrashStore.shared.purgePages(ofDocument: id)
            scheduleSaveIndex()
            postLibraryChanged(sourceWindowID: sourceWindowID, documentID: id)
        }
        if tabRemoved {
            scheduleSaveTabs(immediate: true)
            postTabsChanged(sourceWindowID: sourceWindowID)
        }
    }

    /// Moves all notebooks located inside the specified folder subtree to Trash (e.g. when a folder is trashed).
    func moveDocumentsToTrash(inFolderIDs folderIDs: Set<UUID>, sourceWindowID: UUID? = nil) {
        guard !folderIDs.isEmpty else { return }
        var trashedIDs = Set<UUID>()
        var tabRemoved = false
        let now = Date()
        stateLock.lock()
        for i in documents.indices where !documents[i].isTrashed {
            if let pid = documents[i].parentID, folderIDs.contains(pid) {
                documents[i].isTrashed = true
                documents[i].trashedAt = now
                documents[i].updatedAt = now
                trashedIDs.insert(documents[i].id)
            }
        }
        if !trashedIDs.isEmpty {
            let before = tabSession.tabs.count
            tabSession.tabs.removeAll { trashedIDs.contains($0.documentID) }
            if tabSession.tabs.count != before {
                tabRemoved = true
                if let active = tabSession.activeTabID,
                   !tabSession.tabs.contains(where: { $0.id == active }) {
                    tabSession.activeTabID = tabSession.tabs.first?.id
                }
            }
        }
        stateLock.unlock()
        // V210 (#6): Ordner-Löschung — Notizbücher aus dem Ordner (inkl. Unterordnern)
        // landen im Papierkorb; ihre Papierkorb-Seiten werden entfernt.
        for docID in trashedIDs {
            PageTrashStore.shared.purgePages(ofDocument: docID)
        }
        if let cid = copiedDocumentID, trashedIDs.contains(cid) { copiedDocumentID = nil }
        if !trashedIDs.isEmpty {
            scheduleSaveIndex()
            postLibraryChanged(sourceWindowID: sourceWindowID, documentID: nil)
        }
        if tabRemoved {
            scheduleSaveTabs(immediate: true)
            postTabsChanged(sourceWindowID: sourceWindowID)
        }
    }

    func updateLastClosedPageIndex(documentID: UUID, pageIndex: Int) {
        let clamped = max(0, pageIndex)
        var changed = false
        stateLock.lock()
        if let idx = documents.firstIndex(where: { $0.id == documentID }),
           documents[idx].lastClosedPageIndex != clamped {
            documents[idx].lastClosedPageIndex = clamped
            changed = true
        }
        stateLock.unlock()
        // V195 (#15): Synchronously — the user may close the last tab and immediately kill the app.
        // A dropped index write would lose the "reopen on this page" position.
        if changed { scheduleSaveIndex(synchronous: true) }
    }

    /// Duplicates a notebook (all pages, manifest, optional cover & thumbnail) into `targetParentID`.
    func duplicateDocument(id sourceID: UUID,
                           into targetParentID: UUID?,
                           sourceWindowID: UUID? = nil,
                           completion: ((HomeDocumentItem?) -> Void)? = nil) {
        guard let src = document(withID: sourceID), !src.isTrashed else {
            completion?(nil)
            return
        }
        let newID = UUID()
        let now = Date()
        let copyName = sanitizeName("\(src.name) Kopie")
        let newItem = HomeDocumentItem(
            id: newID,
            name: copyName,
            parentID: targetParentID,
            isFavorite: false,
            isTrashed: false,
            trashedAt: nil,
            createdAt: now,
            updatedAt: now,
            pageCount: src.pageCount,
            hasCover: src.hasCover,
            coverAspectRatio: src.coverAspectRatio,
            firstPageAspectRatio: src.firstPageAspectRatio,
            lastClosedPageIndex: 0,
            contentRevision: 1
        )
        let srcDir = documentFolderURL(for: sourceID)
        let dstDir = documentFolderURL(for: newID)

        ioQueue.async {
            let fm = FileManager.default
            if fm.fileExists(atPath: srcDir.path) {
                try? fm.copyItem(at: srcDir, to: dstDir)
                // Patch `documentID` inside copied manifest.
                let mURL = self.manifestURL(for: newID)
                let dec = self.makeDecoder()
                let enc = self.makeEncoder()
                if let mData = try? Data(contentsOf: mURL),
                   var manifest = try? dec.decode(DocumentPageManifest.self, from: mData) {
                    manifest.documentID = newID
                    manifest.contentRevision = 1
                    manifest.updatedAt = now
                    if let patched = try? enc.encode(manifest) {
                        try? patched.write(to: mURL, options: .atomic)
                    }
                }
            }
            self.stateLock.lock()
            self.documents.insert(newItem, at: 0)
            self.stateLock.unlock()
            self.scheduleSaveIndex()
            self.postLibraryChanged(sourceWindowID: sourceWindowID, documentID: newID)
            DispatchQueue.main.async {
                completion?(newItem)
            }
        }
    }

    // MARK: - Open Bar-1 Tab Session & Multi-Window Live Tab Sync

    /// V196 (#16): Merges this window's Bar-1 strip into the persisted session.
    ///
    /// The iPad can run several windows that all keep their own `bar1Tabs` in memory while only
    /// ONE session exists on disk. A plain replace therefore meant "last writer wins" — window B
    /// writing its two tabs silently deleted the four tabs window A had open, and after a relaunch
    /// those notebooks were no longer in the tab bar at all.
    ///
    /// This merge is additive per ID: existing tabs keep the position they already have on disk
    /// (so the visible order stays stable), new tabs are appended, and the caller's `activeTabID`
    /// wins only if it is actually part of the merged set.
    func mergeOpenTabs(_ incoming: [PersistedBar1Tab],
                       activeTabID: UUID?,
                       sourceWindowID: UUID,
                       broadcast: Bool,
                       immediateDiskWrite: Bool = false) {
        var changed = false
        var result: [PersistedBar1Tab] = []
        stateLock.lock()
        for tab in tabSession.tabs {
            if let updated = incoming.first(where: { $0.id == tab.id }) {
                if updated != tab { changed = true }
                result.append(updated)
            } else {
                // Tab belongs to another window: keep it exactly as persisted.
                result.append(tab)
            }
        }
        let knownIDs = Set(result.map(\.id))
        for tab in incoming where !knownIDs.contains(tab.id) {
            result.append(tab)
            changed = true
        }
        let resolvedActive: UUID?
        if let activeTabID, result.contains(where: { $0.id == activeTabID }) {
            resolvedActive = activeTabID
        } else {
            resolvedActive = result.first?.id
        }
        if resolvedActive != tabSession.activeTabID { changed = true }
        let merged = PersistedTabSession(tabs: result, activeTabID: resolvedActive)
        if merged != tabSession { changed = true }
        tabSession = merged
        stateLock.unlock()
        guard changed else { return }
        scheduleSaveTabs(immediate: immediateDiskWrite)
        if broadcast {
            postTabsChanged(sourceWindowID: sourceWindowID)
        }
    }

    /// V195 (#15): Removes a single tab from the persisted session.
    /// `mergeOpenTabs` can only *add* or update tabs, so without this a window that never loaded
    /// the restored session (the app always starts on Home) would silently re-create tabs the user
    /// just closed — "close all tabs" then had no lasting effect and a relaunch showed them again.
    func removeOpenTab(tabID: UUID) {
        var changed = false
        stateLock.lock()
        if tabSession.tabs.contains(where: { $0.id == tabID }) {
            tabSession.tabs.removeAll { $0.id == tabID }
            if tabSession.activeTabID == tabID {
                tabSession.activeTabID = tabSession.tabs.first?.id
            }
            changed = true
        }
        stateLock.unlock()
        guard changed else { return }
        scheduleSaveTabs(immediate: true)
    }

    /// Updates viewport / UI flags of a single open tab without causing heavy tab-strip broadcasts.
    func updateOpenTabState(_ updated: PersistedBar1Tab) {
        stateLock.lock()
        guard let idx = tabSession.tabs.firstIndex(where: { $0.id == updated.id }) else {
            stateLock.unlock()
            return
        }
        tabSession.tabs[idx] = updated
        stateLock.unlock()
        scheduleSaveTabs(immediate: false)
    }

    // MARK: - Lazy Cached Thumbnails (Cover OR Page 0)

    private func thumbCacheKey(for id: UUID, hasCover: Bool, rev: UInt64) -> String {
        // V206 (#6): das Home-Thumbnail zeigt IMMER die ERSTE SEITE (Umschlag ODER Papier)
        // — der eingefrorene „_cover"-Key überlebte Löschen/Verschieben des Umschlags
        // („immer noch der alte Umschlag"). `hasCover` bleibt für das Seitenverhältnis.
        "\(id.uuidString)_p0_\(rev)"
    }

    func cachedThumbnail(for item: HomeDocumentItem) -> UIImage? {
        let key = thumbCacheKey(for: item.id, hasCover: item.hasCover, rev: item.contentRevision)
        return thumbnailCache.object(forKey: key as NSString)
    }

    func loadThumbnail(for item: HomeDocumentItem, completion: @escaping (UUID, UIImage?) -> Void) {
        let key = thumbCacheKey(for: item.id, hasCover: item.hasCover, rev: item.contentRevision)
        if let hit = thumbnailCache.object(forKey: key as NSString) {
            completion(item.id, hit)
            return
        }
        stateLock.lock()
        let alreadyRunning = inFlightThumbnailKeys.contains(key)
        if !alreadyRunning { inFlightThumbnailKeys.insert(key) }
        stateLock.unlock()
        if alreadyRunning { return }

        thumbQueue.async {
            // V206 (#6): IMMER die echte ERSTE SEITE rendern (Umschlag = Seite 1 rendert
            // als .importedImage mit) — keine eingefrorenen Cover-Dateien mehr.
            var result: UIImage?
            do {
                // V206 (#6): die Disk-JPG ist revisionslos und kann nach dem Löschen/
                // Verschieben von Seiten VERALTET sein — immer aus dem Manifest rendern.
                if let page0 = self.readSingleFirstPageFromDisk(for: item.id) {
                    let aspect = max(0.45, min(2.2, page0.template.aspectRatio))
                    let tw: CGFloat = aspect >= 1 ? 300 : 380
                    let th = max(80, round(tw * aspect))
                    if let rendered = PassivePageRenderer.render(
                        strokes: page0.strokes,
                        template: page0.template,
                        pixelSize: CGSize(width: tw, height: th),
                        includeTemplate: true) {
                        let dir = self.documentFolderURL(for: item.id)
                        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                        if let jpg = rendered.jpegData(compressionQuality: 0.84) {
                            try? jpg.write(to: self.page0ThumbURL(for: item.id), options: .atomic)
                        }
                        result = rendered
                    }
                }
            }

            if let result {
                self.thumbnailCache.setObject(result, forKey: key as NSString, cost: Self.imageMemoryCost(result))
            }
            self.stateLock.lock()
            self.inFlightThumbnailKeys.remove(key)
            self.stateLock.unlock()

            DispatchQueue.main.async {
                completion(item.id, result)
            }
        }
    }

    private func readSingleFirstPageFromDisk(for documentID: UUID) -> NotebookPage? {
        let dec = makeDecoder()
        let mURL = manifestURL(for: documentID)
        guard let mData = try? Data(contentsOf: mURL),
              let manifest = try? dec.decode(DocumentPageManifest.self, from: mData),
              let firstID = manifest.pageIDs.first else { return nil }
        let pURL = pageFileURL(documentID: documentID, pageID: firstID)
        guard let pData = try? Data(contentsOf: pURL) else { return nil }
        return try? dec.decode(NotebookPage.self, from: pData)
    }

    private func regeneratePage0Thumbnail(documentID: UUID, page0: NotebookPage, revision: UInt64) {
        thumbQueue.async {
            let aspect = max(0.45, min(2.2, page0.template.aspectRatio))
            let tw: CGFloat = aspect >= 1 ? 300 : 380
            let th = max(80, round(tw * aspect))
            guard let rendered = PassivePageRenderer.render(
                strokes: page0.strokes,
                template: page0.template,
                pixelSize: CGSize(width: tw, height: th),
                includeTemplate: true) else { return }
            let key = self.thumbCacheKey(for: documentID, hasCover: false, rev: revision)
            self.thumbnailCache.setObject(rendered, forKey: key as NSString, cost: Self.imageMemoryCost(rendered))
            let url = self.page0ThumbURL(for: documentID)
            let dir = self.documentFolderURL(for: documentID)
            self.ioQueue.async {
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                if let jpg = rendered.jpegData(compressionQuality: 0.84) {
                    try? jpg.write(to: url, options: .atomic)
                }
            }
            DispatchQueue.main.async {
                NotificationCenter.default.post(
                    name: Self.thumbnailDidUpdateNotification,
                    object: self,
                    userInfo: [Self.documentIDKey: documentID]
                )
            }
        }
    }

    // MARK: - Helpers

    private static func makeScaledThumbnail(from image: UIImage, maxLongEdge: CGFloat) -> UIImage {
        let w = max(1, image.size.width)
        let h = max(1, image.size.height)
        let longEdge = max(w, h)
        let scale = min(1.0, maxLongEdge / longEdge)
        let target = CGSize(width: max(1, round(w * scale)), height: max(1, round(h * scale)))
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1.0
        fmt.opaque = true
        return UIGraphicsImageRenderer(size: target, format: fmt).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: target))
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    private static func imageMemoryCost(_ image: UIImage) -> Int {
        guard let cg = image.cgImage else { return 256 * 1024 }
        return cg.bytesPerRow * cg.height
    }

    private func postLibraryChanged(sourceWindowID: UUID?, documentID: UUID?) {
        DispatchQueue.main.async {
            var info: [AnyHashable: Any] = [:]
            if let sourceWindowID { info[Self.sourceWindowIDKey] = sourceWindowID }
            if let documentID { info[Self.documentIDKey] = documentID }
            NotificationCenter.default.post(name: Self.libraryDidChangeNotification, object: self, userInfo: info)
        }
    }

    private func postTabsChanged(sourceWindowID: UUID?) {
        DispatchQueue.main.async {
            var info: [AnyHashable: Any] = [:]
            if let sourceWindowID { info[Self.sourceWindowIDKey] = sourceWindowID }
            NotificationCenter.default.post(name: Self.tabsDidChangeNotification, object: self, userInfo: info)
        }
    }
}
