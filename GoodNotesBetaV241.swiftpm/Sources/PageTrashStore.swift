import UIKit

// V210 (#6): Papierkorb für GELÖSCHTE EINZELSEITEN (Einstellungen → „Papierkorb",
// unter „Anderes", über „Hilfe"). Jede gelöschte Seite wird hier mit Name,
// Ursprungsdokument und Löschzeitpunkt gespeichert. Sortierung IMMER nach Löschzeit,
// neueste zuerst. Besonderheiten:
// • Wird ein Notizbuch gelöscht, werden alle Papierkorb-Seiten dieses Notizbuchs
//   ebenfalls endgültig entfernt (`purgePages(ofDocument:)`).
// • Ordner kommen NICHT in den Papierkorb — stattdessen werden alle Notizbücher aus
//   dem Ordner (inkl. Unterordnern) gelöscht (`moveDocumentsToTrash(inFolderIDs:)`).

struct TrashPageItem: Codable, Identifiable {
    var id: UUID
    /// Anzeigename („Seite 3 – Mathe").
    var name: String
    var deletedAt: Date
    /// Ursprungsdokument (Notizbuch).
    var documentID: UUID
    var documentName: String
    /// Ursprünglicher Seitenindex im Dokument.
    var originalIndex: Int
    /// Die gelöschte Seite selbst (Ink + Vorlage).
    var page: NotebookPage
}

final class PageTrashStore: @unchecked Sendable {
    static let shared = PageTrashStore()

    private(set) var items: [TrashPageItem] = []

    private let fileURL: URL
    private let queue = DispatchQueue(label: "PageTrashStore", qos: .utility)

    private init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let root = docs.appendingPathComponent("GoodNotesLibrary", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        fileURL = root.appendingPathComponent("page_trash_v1.json")
        load()
    }

    // MARK: - Laden/Speichern

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([TrashPageItem].self, from: data) {
            items = decoded.sorted { $0.deletedAt > $1.deletedAt }
        }
    }

    private func persistLocked() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(items) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    // MARK: - Öffentliche API

    /// Neueste zuerst.
    var sortedItems: [TrashPageItem] {
        items.sorted { $0.deletedAt > $1.deletedAt }
    }

    func addPage(_ page: NotebookPage, name: String, documentID: UUID, documentName: String,
                 originalIndex: Int) {
        let item = TrashPageItem(id: UUID(), name: name, deletedAt: Date(),
                                 documentID: documentID, documentName: documentName,
                                 originalIndex: originalIndex, page: page)
        queue.sync {
            items.append(item)
            items.sort { $0.deletedAt > $1.deletedAt }
            persistLocked()
        }
    }

    func item(id: UUID) -> TrashPageItem? {
        items.first { $0.id == id }
    }

    /// V239 (#9): Einträge zu einer Seite entfernen — Undo einer Löschung
    /// (Seite ist zurück im Dokument, der Papierkorb-Eintrag entfällt).
    func removeItem(forPageID pageID: UUID) {
        queue.sync {
            items.removeAll { $0.page.id == pageID }
            persistLocked()
        }
    }

    /// Endgültig entfernen (ohne Wiederherstellung).
    func purge(ids: [UUID]) {
        queue.sync {
            items.removeAll { ids.contains($0.id) }
            persistLocked()
        }
    }

    /// Besonderheit: Notizbuch-Löschung entfernt auch dessen Papierkorb-Seiten.
    func purgePages(ofDocument documentID: UUID) {
        queue.sync {
            items.removeAll { $0.documentID == documentID }
            persistLocked()
        }
    }

    // MARK: - Wiederherstellen / Bewegen

    @MainActor
    private func ensureDocumentParentExists(_ documentID: UUID) {
        // „wenn der Ordner zum Beispiel nicht mehr existiert kommt die Seite unter
        // ‚Dokumente' hin" — das Notizbuch wandert an die Wurzel.
        if let doc = DocumentLibraryStore.shared.document(withID: documentID),
           let parentID = doc.parentID,
           !HomeFolderStore.shared.allFolders.contains(where: { $0.id == parentID }) {
            DocumentLibraryStore.shared.moveDocument(id: documentID, toParent: nil,
                                                     sourceWindowID: UUID())
        }
    }

    @MainActor
    private func insertPage(_ page: NotebookPage, into documentID: UUID, at index: Int) {
        var pages = DocumentLibraryStore.shared.readPersistedPages(for: documentID) ?? []
        let clamped = min(max(0, index), pages.count)
        pages.insert(page, at: clamped)
        DocumentLibraryStore.shared.saveDocumentContent(
            documentID: documentID,
            pages: pages,
            dirtyPageIDs: [page.id],
            refreshPage0Thumbnail: clamped == 0,
            sourceWindowID: UUID())
    }

    /// Wiederherstellen: Seite zurück ins Ursprungsdokument an den ursprünglichen
    /// Platz. Existiert das Dokument nicht mehr (oder ist selbst im Papierkorb),
    /// wird ein NEUES Notizbuch mit der Seite unter „Dokumente" angelegt.
    @MainActor
    @discardableResult
    func restore(id: UUID) -> Bool {
        guard let item = self.item(id: id) else { return false }
        if let doc = DocumentLibraryStore.shared.document(withID: item.documentID),
           !doc.isTrashed {
            ensureDocumentParentExists(item.documentID)
            insertPage(item.page, into: item.documentID, at: item.originalIndex)
        } else {
            let newDoc = DocumentLibraryStore.shared.createNotebook(
                name: item.documentName,
                template: item.page.template,
                parentID: nil,
                initialPages: [item.page],
                sourceWindowID: UUID())
            _ = newDoc
        }
        purge(ids: [id])
        return true
    }

    /// Bewegen: die gelöschte Seite in ein ANDERES Notizbuch einfügen (an dessen Ende).
    @MainActor
    @discardableResult
    func move(id: UUID, toDocument targetDocID: UUID) -> Bool {
        guard let item = self.item(id: id) else { return false }
        guard let doc = DocumentLibraryStore.shared.document(withID: targetDocID),
              !doc.isTrashed else { return false }
        ensureDocumentParentExists(targetDocID)
        let pages = DocumentLibraryStore.shared.readPersistedPages(for: targetDocID) ?? []
        insertPage(item.page, into: targetDocID, at: pages.count)
        purge(ids: [id])
        return true
    }
}
