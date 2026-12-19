import Foundation
import UIKit

// MARK: - V234 (#7e): Fertiggestellte Handschriften (Glyphen-Bibliothek)
//
// Beim „Handschrift fertig stellen“ werden die Striche je Schreibfeld des
// Übungsblatts als Glyphen extrahiert und HIER persistiert (die Sonder-Tabs
// selbst bleiben bewusst ungespeichert). Die Samples liegen zell-relativ
// vor (x/y in Zellbreiten-Einheiten, Ursprung = Feld-Oberkante links), damit
// sie später in beliebiger Größe gerendert werden können.

struct StoredHandwritingGlyph: Codable, Equatable {
    var character: String
    var strokes: [InkStroke]
}

struct StoredHandwriting: Codable, Equatable, Identifiable {
    var id: UUID
    var name: String
    var createdAt: Date
    var glyphs: [StoredHandwritingGlyph]

    var filledGlyphCount: Int { glyphs.filter { !$0.strokes.isEmpty }.count }
}

final class HandwritingFontStore {
    static let shared = HandwritingFontStore()
    static let didChangeNotification = Notification.Name("de.mertastudios.goodnotes.handwritingFontsDidChange")

    private let fileURL: URL
    private(set) var handwritings: [StoredHandwriting] = []

    private init() {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let libRoot = docs.appendingPathComponent("GoodNotesLibrary", isDirectory: true)
        fileURL = libRoot.appendingPathComponent("handwriting_fonts_v1.json")
        try? fm.createDirectory(at: libRoot, withIntermediateDirectories: true)
        load()
    }

    @discardableResult
    func add(name: String, glyphs: [StoredHandwritingGlyph]) -> StoredHandwriting {
        let entry = StoredHandwriting(id: UUID(), name: name, createdAt: Date(), glyphs: glyphs)
        handwritings.insert(entry, at: 0)
        save()
        return entry
    }

    func delete(id: UUID) {
        handwritings.removeAll { $0.id == id }
        save()
    }

    private func load() {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? dec.decode([StoredHandwriting].self, from: data) {
            handwritings = decoded
        }
    }

    private func save() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(handwritings) {
            try? data.write(to: fileURL, options: .atomic)
        }
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }
}
