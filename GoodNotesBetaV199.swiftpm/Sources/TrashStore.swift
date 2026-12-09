import Foundation
import UIKit

/// V199 (#14): Trash model. A trashed PAGE belongs to a notebook and remembers which one, so
/// restoring it can put it back — and so finally deleting a notebook can remove its pages too.
struct TrashedPageRecord: Codable, Equatable, Identifiable {
    var id: UUID                // the original page id (also the file name on disk)
    var documentID: UUID        // owning notebook
    var documentName: String    // shown under the card
    var pageIndex: Int          // position it came from (restore tries this first)
    var trashedAt: Date
    var wasBookmarked: Bool
    var templateTitle: String?  // e.g. "Kariert 5 mm", for the card subtitle
    /// Aspect ratio of the page, so the grid can lay the card out before any image exists.
    var aspectRatio: CGFloat
}

extension DocumentLibraryStore {

    // MARK: - Trash queries

    /// Notebooks in the trash, newest first.
    func trashedNotebooks() -> [HomeDocumentItem] {
        trashedDocuments().sorted { ($0.trashedAt ?? .distantPast) > ($1.trashedAt ?? .distantPast) }
    }

    /// Trashed pages, newest first. Persisted next to the library index.
    func trashedPages() -> [TrashedPageRecord] {
        trashedPagesSorted
    }

    func trashedPage(withID id: UUID) -> TrashedPageRecord? {
        trashedPagesSorted.first(where: { $0.id == id })
    }

    // MARK: - Moving pages to the trash

    /// Moves a single page of a notebook to the trash. The page FILE is moved aside (not deleted),
    /// so restoring is a pure file move and cannot lose ink.
    func movePageToTrash(documentID: UUID,
                         pageID: UUID,
                         pageIndex: Int,
                         aspectRatio: CGFloat,
                         wasBookmarked: Bool,
                         templateTitle: String?,
                         sourceWindowID: UUID? = nil) {
        guard let doc = document(withID: documentID) else { return }
        movePageFileToTrash(documentID: documentID, pageID: pageID)
        let record = TrashedPageRecord(id: pageID,
                                       documentID: documentID,
                                       documentName: doc.name,
                                       pageIndex: max(0, pageIndex),
                                       trashedAt: Date(),
                                       wasBookmarked: wasBookmarked,
                                       templateTitle: templateTitle,
                                       aspectRatio: min(2.2, max(0.45, aspectRatio)))
        mutateTrashedPages { pages in
            pages.removeAll { $0.id == pageID }
            pages.append(record)
        }
        postLibraryChanged(sourceWindowID: sourceWindowID, documentID: documentID)
    }

    /// Called when deleting several pages at once (sidebar multi-select).
    func movePagesToTrash(documentID: UUID,
                          pages: [(id: UUID, index: Int, aspect: CGFloat, bookmarked: Bool, title: String?)],
                          sourceWindowID: UUID? = nil) {
        guard let doc = document(withID: documentID), !pages.isEmpty else { return }
        for p in pages { movePageFileToTrash(documentID: documentID, pageID: p.id) }
        let now = Date()
        mutateTrashedPages { records in
            let ids = Set(pages.map(\.id))
            records.removeAll { ids.contains($0.id) }
            for p in pages {
                records.append(TrashedPageRecord(id: p.id,
                                                 documentID: documentID,
                                                 documentName: doc.name,
                                                 pageIndex: max(0, p.index),
                                                 trashedAt: now,
                                                 wasBookmarked: p.bookmarked,
                                                 templateTitle: p.title,
                                                 aspectRatio: min(2.2, max(0.45, p.aspect))))
            }
        }
        postLibraryChanged(sourceWindowID: sourceWindowID, documentID: documentID)
    }

    // MARK: - Restoring

    /// Restores a notebook. Returns `false` when it could not be restored.
    @discardableResult
    func restoreNotebookFromTrash(id: UUID, sourceWindowID: UUID? = nil) -> Bool {
        var ok = false
        stateLock.lock()
        if let idx = documents.firstIndex(where: { $0.id == id }), documents[idx].isTrashed {
            documents[idx].isTrashed = false
            documents[idx].trashedAt = nil
            documents[idx].updatedAt = Date()
            ok = true
        }
        stateLock.unlock()
        if ok {
            scheduleSaveIndex()
            postLibraryChanged(sourceWindowID: sourceWindowID, documentID: id)
        }
        return ok
    }

    /// Restores a trashed page.
    ///
    /// - If the owning notebook is ALSO in the trash, the page stays in the trash (its notebook has
    ///   no visible page list to return to) — but it is remembered for that notebook again, so
    ///   restoring the notebook afterwards brings the page back with it.
    /// - If the notebook is gone for good, the page is dropped from the trash.
    @discardableResult
    func restorePageFromTrash(id: UUID, sourceWindowID: UUID? = nil) -> TrashedPageRestoreOutcome {
        guard let record = trashedPage(withID: id) else { return .notFound }
        guard let doc = document(withID: record.documentID) else {
            // Notebook permanently deleted → this orphan can never be re-inserted.
            mutateTrashedPages { $0.removeAll { $0.id == id } }
            return .orphanRemoved
        }
        if doc.isTrashed {
            // Keep it in the trash, but re-anchor it to the notebook so a later notebook restore
            // pulls it back in. Nothing to move on disk — the file is already in the trash folder.
            return .keptUntilNotebookRestored(documentName: doc.name)
        }
        movePageFileBackFromTrash(documentID: record.documentID, pageID: record.id)
        mutateTrashedPages { $0.removeAll { $0.id == id } }
        postLibraryChanged(sourceWindowID: sourceWindowID, documentID: record.documentID)
        return .restored(documentID: record.documentID, pageIndex: record.pageIndex)
    }

    // MARK: - Permanent deletion

    func permanentlyDeleteNotebook(id: UUID, sourceWindowID: UUID? = nil) {
        // Its pages go too — they belong to the notebook and can never be restored.
        mutateTrashedPages { $0.removeAll { $0.documentID == id } }
        deleteNotebookFiles(id: id)
        var changed = false
        stateLock.lock()
        let before = documents.count
        documents.removeAll { $0.id == id }
        changed = documents.count != before
        stateLock.unlock()
        if copiedDocumentID == id { copiedDocumentID = nil }
        if changed {
            scheduleSaveIndex(synchronous: true)
            postLibraryChanged(sourceWindowID: sourceWindowID, documentID: nil)
        }
    }

    func permanentlyDeletePage(id: UUID, sourceWindowID: UUID? = nil) {
        guard let record = trashedPage(withID: id) else { return }
        deleteTrashedPageFile(documentID: record.documentID, pageID: id)
        mutateTrashedPages { $0.removeAll { $0.id == id } }
        postLibraryChanged(sourceWindowID: sourceWindowID, documentID: record.documentID)
    }

    /// Empties the trash completely.
    func emptyTrash(sourceWindowID: UUID? = nil) {
        let notebooks = trashedNotebooks().map(\.id)
        let pages = trashedPagesSorted
        mutateTrashedPages { $0.removeAll() }
        for id in notebooks { deleteNotebookFiles(id: id) }
        for rec in pages { deleteTrashedPageFile(documentID: rec.documentID, pageID: rec.id) }
        if !notebooks.isEmpty {
            stateLock.lock()
            documents.removeAll { notebooks.contains($0.id) }
            stateLock.unlock()
        }
        scheduleSaveIndex(synchronous: true)
        postLibraryChanged(sourceWindowID: sourceWindowID, documentID: nil)
    }

    /// Restores everything that can be restored (notebooks first, then their pages).
    func restoreEntireTrash(sourceWindowID: UUID? = nil) {
        let notebooks = trashedNotebooks().map(\.id)
        for id in notebooks { restoreNotebookFromTrash(id: id, sourceWindowID: sourceWindowID) }
        // Now every page whose notebook is active again can come back.
        for rec in trashedPagesSorted {
            _ = restorePageFromTrash(id: rec.id, sourceWindowID: sourceWindowID)
        }
    }

    /// Settings → Hilfe → "Alle Dokumente löschen".
    func deleteAllDocumentsAndFolders(sourceWindowID: UUID? = nil) {
        // Everything, including the trash — this is the nuclear option and says so in its alert.
        mutateTrashedPages { $0.removeAll() }
        stateLock.lock()
        let allIDs = documents.map(\.id)
        documents.removeAll()
        tabSession = PersistedTabSession(tabs: [], activeTabID: nil)
        stateLock.unlock()
        for id in allIDs { deleteNotebookFiles(id: id) }
        copiedDocumentID = nil
        scheduleSaveIndex(synchronous: true)
        scheduleSaveTabs(immediate: true)
        postLibraryChanged(sourceWindowID: sourceWindowID, documentID: nil)
        postTabsChanged(sourceWindowID: sourceWindowID)
    }

    // MARK: - File plumbing

    private func trashPagesRootURL() -> URL {
        documentsDirURL.deletingLastPathComponent()
            .appendingPathComponent("TrashedPages", isDirectory: true)
    }

    private func trashedPageStoredURL(documentID: UUID, pageID: UUID) -> URL {
        trashPagesRootURL()
            .appendingPathComponent(documentID.uuidString, isDirectory: true)
            .appendingPathComponent("\(pageID.uuidString).json")
    }

    private func movePageFileToTrash(documentID: UUID, pageID: UUID) {
        let fm = FileManager.default
        let src = pageFileURL(documentID: documentID, pageID: pageID)
        guard fm.fileExists(atPath: src.path) else { return }
        let dstDir = trashedPageStoredURL(documentID: documentID, pageID: pageID)
            .deletingLastPathComponent()
        try? fm.createDirectory(at: dstDir, withIntermediateDirectories: true)
        let dst = trashedPageStoredURL(documentID: documentID, pageID: pageID)
        try? fm.removeItem(at: dst)
        try? fm.moveItem(at: src, to: dst)
        // A stale .bak next to the original would resurrect a deleted page — drop it.
        try? fm.removeItem(at: pDir_bakURL(documentID: documentID, pageID: pageID))
    }

    private func movePageFileBackFromTrash(documentID: UUID, pageID: UUID) {
        let fm = FileManager.default
        let src = trashedPageStoredURL(documentID: documentID, pageID: pageID)
        guard fm.fileExists(atPath: src.path) else { return }
        let pagesDir = pagesFolderURL(for: documentID)
        try? fm.createDirectory(at: pagesDir, withIntermediateDirectories: true)
        let dst = pageFileURL(documentID: documentID, pageID: pageID)
        try? fm.removeItem(at: dst)
        try? fm.moveItem(at: src, to: dst)
        try? fm.removeItem(at: src.deletingLastPathComponent())
    }

    private func deleteTrashedPageFile(documentID: UUID, pageID: UUID) {
        try? FileManager.default.removeItem(
            at: trashedPageStoredURL(documentID: documentID, pageID: pageID))
    }

    private func deleteNotebookFiles(id: UUID) {
        let fm = FileManager.default
        try? fm.removeItem(at: documentFolderURL(for: id))
        // And any of its pages that sit in the trash folder.
        try? fm.removeItem(
            at: trashPagesRootURL().appendingPathComponent(id.uuidString, isDirectory: true))
    }

    // MARK: - Persistence of the page trash

    private var trashListURL: URL {
        documentsDirURL.deletingLastPathComponent()
            .appendingPathComponent("trashed_pages_v1.json")
    }

    /// Thread-safe read with the same generation backup used for the other small session files.
    var trashedPagesSorted: [TrashedPageRecord] {
        // NOTE: NSLock is not recursive — never call this while holding `stateLock`.
        loadTrashListIfNeeded()
        stateLock.lock()
        let snapshot = trashedPagesCache
        stateLock.unlock()
        return snapshot.sorted { $0.trashedAt > $1.trashedAt }
    }

    private func loadTrashListIfNeeded() {
        stateLock.lock()
        let alreadyLoaded = hasLoadedTrashList
        stateLock.unlock()
        guard !alreadyLoaded else { return }
        var records: [TrashedPageRecord] = []
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: trashListURL),
           let decoded = try? decoder.decode([TrashedPageRecord].self, from: data) {
            records = decoded
        } else if let data = try? Data(contentsOf: URL(fileURLWithPath: trashListURL.path + ".bak")),
                  let decoded = try? decoder.decode([TrashedPageRecord].self, from: data) {
            records = decoded
        }
        stateLock.lock()
        trashedPagesCache = records
        hasLoadedTrashList = true
        stateLock.unlock()
    }

    private func mutateTrashedPages(_ body: (inout [TrashedPageRecord]) -> Void) {
        loadTrashListIfNeeded()
        stateLock.lock()
        body(&trashedPagesCache)
        let snapshot = trashedPagesCache
        stateLock.unlock()
        saveTrashList(snapshot)
    }

    private func saveTrashList(_ records: [TrashedPageRecord]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(records) else { return }
        let url = trashListURL
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let existing = try? Data(contentsOf: url), !existing.isEmpty {
            try? existing.write(to: URL(fileURLWithPath: url.path + ".bak"), options: .atomic)
        }
        try? data.write(to: url, options: .atomic)
    }
}

/// Result of trying to restore a page from the trash.
enum TrashedPageRestoreOutcome: Equatable {
    case restored(documentID: UUID, pageIndex: Int)
    /// The notebook itself is in the trash — the page stays there until the notebook returns.
    case keptUntilNotebookRestored(documentName: String)
    case orphanRemoved
    case notFound
}
